import AppKit
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case permissionDenied
    case displayUnavailable

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Allow LatexOCR in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen LatexOCR."
        case .displayUnavailable:
            return "The selected screen is unavailable. Try selecting the formula again."
        }
    }
}

/// AppKit uses a bottom-left origin. ScreenCaptureKit takes display-local points
/// measured from the top left, even on screens above or left of the main screen.
struct CaptureRegion {
    let displayID: CGDirectDisplayID
    let screenRect: CGRect
    let sourceRect: CGRect

    init?(displayID: CGDirectDisplayID, screenFrame: CGRect, selection: CGRect) {
        let clipped = selection.standardized.intersection(screenFrame)
        guard !clipped.isNull, clipped.width >= 4, clipped.height >= 4 else { return nil }
        self.displayID = displayID
        let rect = clipped.integral
        screenRect = rect
        sourceRect = CGRect(
            x: rect.minX - screenFrame.minX,
            y: screenFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Use identical rounding for the on-screen dimensions and the screenshot.
    static func pixelSize(of rect: CGRect, scale: CGFloat) -> CGSize {
        let points = rect.integral.size
        return CGSize(width: (points.width * scale).rounded(), height: (points.height * scale).rounded())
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
    private var continuation: CheckedContinuation<CaptureRegion?, Never>?
    private var session: UUID?

    func select() async throws -> CGImage? {
        cancel()
        lastScreenRect = nil
        guard !Task.isCancelled else { return nil }
        let id = UUID()
        session = id
        defer { if session == id { session = nil } }

        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw CaptureError.permissionDenied
        }

        // Let WindowServer enumerate the displays while the user draws the
        // selection. This requests metadata only. No pixels are read yet.
        let displays = Task {
            try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        }
        defer { displays.cancel() }
        let region = try await withTaskCancellationHandler {
            try await chooseRegion(for: id)
        } onCancel: {
            Task { @MainActor in
                if self.session == id { self.cancel() }
            }
        }
        guard let region, session == id, !Task.isCancelled else { return nil }

        do {
            let content = try await displays.value
            guard session == id, !Task.isCancelled else { return nil }
            guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else {
                throw CaptureError.displayUnavailable
            }
            // The panels have been ordered out. Also exclude this app to avoid
            // a stale overlay if the compositor has not presented its next frame.
            let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
            let config = region.configuration(scale: CGFloat(filter.pointPixelScale))
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard session == id, !Task.isCancelled else { return nil }
            lastScreenRect = region.screenRect
            return image
        } catch {
            guard session == id, !Task.isCancelled else { return nil }
            if (error as? SCStreamError)?.code == .userDeclined { throw CaptureError.permissionDenied }
            throw error
        }
    }

    func cancel() {
        session = nil
        finish(nil)
    }

    private func chooseRegion(for id: UUID) async throws -> CaptureRegion? {
        guard session == id, !Task.isCancelled else { return nil }
        panels = NSScreen.screens.compactMap { screen in
            SelectionPanel(screen: screen) { [weak self] region in
                guard self?.session == id else { return }
                self?.finish(region)
            }
        }
        guard let first = panels.first else { throw CaptureError.displayUnavailable }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            NotificationCenter.default.addObserver(
                self, selector: #selector(displayChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil
            )
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(displayChanged),
                name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
            )
            let pointer = NSEvent.mouseLocation
            let active = panels.first(where: { $0.frame.contains(pointer) }) ?? first
            for panel in panels { panel.orderFrontRegardless() }
            active.makeKey()
            NSCursor.crosshair.push()
        }
    }

    @objc private func displayChanged(_ notification: Notification) {
        cancel()
    }

    private func finish(_ region: CaptureRegion?) {
        guard let continuation else { return }
        self.continuation = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for panel in panels { panel.orderOut(nil) }
        NSCursor.pop()
        panels.removeAll()
        continuation.resume(returning: region)
    }
}
