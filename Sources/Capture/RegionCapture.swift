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

    init?(displayID: CGDirectDisplayID, screenFrame: CGRect, selection: CGRect) {
        guard !screenFrame.isEmpty, !screenFrame.isInfinite,
              !selection.isNull, !selection.isInfinite,
              selection.minX.isFinite, selection.minY.isFinite,
              selection.maxX.isFinite, selection.maxY.isFinite else { return nil }
        let clipped = selection.standardized.intersection(screenFrame)
        guard !clipped.isNull, clipped.width >= 4, clipped.height >= 4 else { return nil }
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
        let prepare: Task<Snapshot, Error>
        var read: Task<Void, Never>?
        var timeout: Task<Void, Never>?
    }
    private var session: Session?

    init(displayEvents: NotificationCenter = .default, workspaceEvents: NotificationCenter? = nil) {
        self.displayEvents = displayEvents
        self.workspaceEvents = workspaceEvents ?? NSWorkspace.shared.notificationCenter
        super.init()
    }

    func select() async throws -> CGImage? {
        try await select(
            access: { CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() },
            prepare: Self.prepareSnapshot, choose: showPanels
        )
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
        guard access() else { throw CaptureError.permissionDenied }
        guard !Task.isCancelled else { return nil }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let metadata = Task { [weak self] in
                    do { return try await prepare() }
                    catch {
                        self?.finish(id, .failure(error))
                        throw error
                    }
                }
                session = Session(id: id, continuation: continuation, prepare: metadata)
                observeChanges()
                do {
                    try choose { [weak self] region in
                        self?.selected(region, id: id, timeout: timeout)
                    }
                } catch {
                    finish(id, .failure(error))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(id, .success(nil)) }
        }
    }

    private func selected(_ region: CaptureRegion?, id: UUID, timeout: Duration) {
        guard let current = session, current.id == id, current.read == nil else { return }
        guard let region else { cancel(); return }
        dismissPanels()
        // Only time the system calls after mouse-up. The user can take as long
        // as they need to position a selection.
        session?.timeout = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish(id, .failure(CaptureError.timedOut))
        }
        session?.read = Task { [weak self, metadata = current.prepare] in
            do {
                let snapshot = try await metadata.value
                try Task.checkCancellation()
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

    private func observeChanges() {
        displayEvents.addObserver(
            self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspaceEvents.addObserver(
                self, selector: #selector(displayChanged), name: name, object: nil
            )
        }
    }

    @objc private func displayChanged(_ notification: Notification) {
        cancel()
    }

    private func showPanels(_ complete: @escaping (CaptureRegion?) -> Void) throws {
        panels = NSScreen.screens.compactMap { SelectionPanel(screen: $0, completion: complete) }
        guard let first = panels.first else { throw CaptureError.displayUnavailable }
        let pointer = NSEvent.mouseLocation
        let active = panels.first(where: { $0.frame.contains(pointer) }) ?? first
        active.showHint(awayFrom: pointer)
        NSCursor.crosshair.push()
        for panel in panels where session != nil { panel.orderFrontRegardless() }
        if session != nil { active.makeKey() }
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
        current.prepare.cancel()
        displayEvents.removeObserver(self)
        workspaceEvents.removeObserver(self)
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
