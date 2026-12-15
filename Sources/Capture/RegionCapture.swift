import AppKit
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case permissionDenied
    case displayUnavailable
    case timedOut

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return L("Allow LatexOCR in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen LatexOCR.",
                     "请在「系统设置」→「隐私与安全」→「录屏与系统录音」中允许 LatexOCR 录屏，然后退出并重新打开 LatexOCR。")
        case .displayUnavailable:
            return L("The selected screen is unavailable. Try selecting the formula again.",
                     "所选屏幕不可用。请重新框选公式。")
        case .timedOut:
            return L("Screen capture took too long. Try again or open an image.", "截图超时。请重试或打开图片。")
        }
    }
}

/// AppKit uses a bottom-left origin. ScreenCaptureKit takes display-local points
/// measured from the top left, even on screens above or left of the main screen.
struct CaptureRegion {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let screenRect: CGRect
    let sourceRect: CGRect

    static func isValidDrag(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && rect.width >= 4 && rect.height >= 4
    }

    init?(displayID: CGDirectDisplayID, screenFrame: CGRect, selection: CGRect) {
        guard !screenFrame.isEmpty, !screenFrame.isInfinite,
              !selection.isNull, !selection.isInfinite,
              selection.minX.isFinite, selection.minY.isFinite,
              selection.maxX.isFinite, selection.maxY.isFinite else { return nil }
        let clipped = selection.standardized.intersection(screenFrame)
        guard Self.isValidDrag(clipped) else { return nil }
        self.displayID = displayID
        self.screenFrame = screenFrame
        // Round in the same local coordinate system as the drag, even when a
        // display's origin is fractional. Never expand onto a neighboring screen.
        let local = clipped.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
            .integral.intersection(CGRect(origin: .zero, size: screenFrame.size))
        screenRect = local.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY)
        sourceRect = CGRect(x: local.minX, y: screenFrame.height - local.maxY,
                            width: local.width, height: local.height)
    }

    /// Use identical rounding for the readout and screenshot. Limit unusually
    /// large captures to the same maximum edge as file imports before allocation.
    static func pixelSize(of rect: CGRect, scale: CGFloat) -> CGSize {
        let points = rect.integral.size
        guard points.width.isFinite, points.height.isFinite,
              points.width > 0, points.height > 0 else { return .zero }
        let native = scale.isFinite && scale > 0 ? scale : 1
        let factor = min(native, 4096 / max(points.width, points.height))
        return CGSize(width: max(1, (points.width * factor).rounded()),
                      height: max(1, (points.height * factor).rounded()))
    }

    func configuration(scale: CGFloat) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        let size = Self.pixelSize(of: sourceRect, scale: scale)
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.showsCursor = false
        config.captureResolution = .best
        return config
    }
}

@MainActor
final class RegionCapture: NSObject {
    /// Global AppKit coordinates for placing the result beside the source.
    private(set) var lastScreenRect: CGRect?
    private var panels: [SelectionPanel] = []
    private let displayEvents: NotificationCenter
    private let workspaceEvents: NotificationCenter

    typealias Snapshot = @MainActor @Sendable (CaptureRegion) async throws -> CGImage
    private struct Session {
        let id: UUID
        let continuation: CheckedContinuation<CGImage?, Error>
        var prepare: Task<Snapshot, Error>?
        var read: Task<Void, Never>?
        var timeout: Task<Void, Never>?
        var observers: [(NotificationCenter, NSObjectProtocol)] = []
        var acceptingInput = true
    }
    private var session: Session?

    init(displayEvents: NotificationCenter = .default, workspaceEvents: NotificationCenter? = nil) {
        self.displayEvents = displayEvents
        self.workspaceEvents = workspaceEvents ?? NSWorkspace.shared.notificationCenter
        super.init()
    }

    func select(onDrag: @escaping () -> Void = {}, onShortcut: @escaping () -> Void = {}) async throws -> CGImage? {
        try await select(
            access: { CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() },
            prepare: Self.prepareSnapshot
        ) { complete in
            try showPanels(onDrag: onDrag, onShortcut: onShortcut, complete: complete)
        }
    }

    /// Enumerate only metadata during the drag. Resolve the display again at
    /// mouse-up to avoid reading a different screen after a reconfiguration.
    private static func prepareSnapshot() async throws -> Snapshot {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        return { region in
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard NSScreen.screens.contains(where: {
                $0.deviceDescription[key] as? CGDirectDisplayID == region.displayID && $0.frame == region.screenFrame
            }), let display = content.displays.first(where: { $0.displayID == region.displayID })
            else { throw CaptureError.displayUnavailable }
            // Exclude our app as well as ordering the panels out. WindowServer
            // might not have presented a new frame yet.
            let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
            let config = region.configuration(scale: CGFloat(filter.pointPixelScale))
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
    }

    /// A system callback can outlive its request. A single continuation spans
    /// both phases so cancellation never has to wait for ScreenCaptureKit.
    func select(access: () -> Bool, prepare: @escaping @MainActor () async throws -> Snapshot,
                timeout: Duration = .seconds(8),
                choose: (@escaping (CaptureRegion?) -> Void) throws -> Void) async throws -> CGImage? {
        guard !Task.isCancelled else { return nil }
        cancel()
        lastScreenRect = nil
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                // The system permission prompt can run a nested event loop.
                // Establish ownership before calling it so a cancellation wins.
                session = Session(id: id, continuation: continuation)
                let granted = access()
                guard session?.id == id else { return }
                guard !Task.isCancelled else { finish(id, .success(nil)); return }
                guard granted else { finish(id, .failure(CaptureError.permissionDenied)); return }
                session?.prepare = Task { [weak self] in
                    do {
                        try Task.checkCancellation()
                        guard self?.session?.id == id else { throw CancellationError() }
                        return try await prepare()
                    } catch {
                        self?.finish(id, .failure(error))
                        throw error
                    }
                }
                observeChanges(id: id)
                guard isSelecting(id) else { return }
                do {
                    try choose { [weak self] region in
                        self?.selected(region, id: id, timeout: timeout)
                    }
                    // A task cancelled during panel creation may already have
                    // queued its cancellation handler behind the metadata task.
                    if Task.isCancelled { finish(id, .success(nil)) }
                } catch {
                    finish(id, .failure(error))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(id, .success(nil)) }
        }
    }

    private func isSelecting(_ id: UUID) -> Bool {
        session?.id == id && session?.acceptingInput == true
    }

    private func selected(_ region: CaptureRegion?, id: UUID, timeout: Duration) {
        guard isSelecting(id), let metadata = session?.prepare else { return }
        guard let region else { finish(id, .success(nil)); return }
        // Ordering windows out can synchronously trigger AppKit notifications.
        session?.acceptingInput = false
        dismissPanels()
        guard session?.id == id else { return }
        // Only time the system calls after mouse-up. The user can take as long
        // as they need to position a selection.
        session?.timeout = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish(id, .failure(CaptureError.timedOut))
        }
        session?.read = Task { [weak self] in
            do {
                let snapshot = try await metadata.value
                try Task.checkCancellation()
                guard self?.session?.id == id else { return }
                let image = try await snapshot(region)
                try Task.checkCancellation()
                guard self?.session?.id == id else { return }
                self?.lastScreenRect = region.screenRect
                self?.finish(id, .success(image))
            } catch {
                self?.finish(id, .failure(error))
            }
        }
    }

    func cancel() {
        if let id = session?.id { finish(id, .success(nil)) }
    }

    private func observeChanges(id: UUID) {
        func observe(_ center: NotificationCenter, _ name: Notification.Name) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish(id, .success(nil)) }
            }
            session?.observers.append((center, token))
        }
        observe(displayEvents, NSApplication.didChangeScreenParametersNotification)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspaceEvents, name)
        }
    }

    private func showPanels(onDrag: @escaping () -> Void, onShortcut: @escaping () -> Void,
                            complete: @escaping (CaptureRegion?) -> Void) throws {
        guard let id = session?.id else { return }
        let pointer = NSEvent.mouseLocation
        var screens = NSScreen.screens
        if let index = screens.firstIndex(where: { $0.frame.contains(pointer) }) {
            screens.swapAt(0, index)
        }
        var started = false
        let beginDrag = { [weak self] in
            guard self?.isSelecting(id) == true, !started else { return }
            started = true
            onDrag()
        }
        let shortcut = { [weak self] in
            guard self?.isSelecting(id) == true else { return }
            onShortcut()
        }
        // Present the pointer's display before allocating other full-screen
        // windows. Cover all displays in this turn to catch cross-screen clicks.
        for screen in screens {
            guard isSelecting(id) else { return }
            guard let panel = SelectionPanel(screen: screen, onDrag: beginDrag, onShortcut: shortcut,
                                             completion: complete) else { continue }
            guard isSelecting(id) else { return }
            let active = panels.isEmpty
            if active { panel.showHint(awayFrom: pointer) }
            guard isSelecting(id) else { return }
            panels.append(panel)
            if active { NSCursor.crosshair.push() }
            panel.orderFrontRegardless()
            if active && isSelecting(id) { panel.makeKey() }
        }
        if isSelecting(id), panels.isEmpty { throw CaptureError.displayUnavailable }
    }

    private func dismissPanels() {
        guard !panels.isEmpty else { return }
        let visible = panels
        panels.removeAll()
        for panel in visible { panel.orderOut(nil) }
        NSCursor.pop()
    }

    private func finish(_ id: UUID, _ result: Result<CGImage?, Error>) {
        guard let current = session, current.id == id else { return }
        session = nil
        current.timeout?.cancel()
        current.read?.cancel()
        current.prepare?.cancel()
        for (center, token) in current.observers { center.removeObserver(token) }
        dismissPanels()
        if case .failure(let error) = result {
            // ScreenCaptureKit can surface a plain NSError, for which the
            // conditional cast to SCStreamError fails even with this domain.
            let failure = error as NSError
            guard failure.domain == SCStreamError.errorDomain else {
                current.continuation.resume(throwing: error)
                return
            }
            switch SCStreamError.Code(rawValue: failure.code) {
            case .userDeclined: current.continuation.resume(throwing: CaptureError.permissionDenied)
            case .userStopped, .systemStoppedStream: current.continuation.resume(returning: nil)
            case .noDisplayList, .noCaptureSource: current.continuation.resume(throwing: CaptureError.displayUnavailable)
            default: current.continuation.resume(throwing: error)
            }
        } else {
            current.continuation.resume(with: result)
        }
    }
}
