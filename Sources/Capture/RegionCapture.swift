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
    let sourceRect: CGRect

    init?(displayID: CGDirectDisplayID, screenFrame: CGRect, selection: CGRect) {
        let rect = selection.standardized.intersection(screenFrame)
        guard !rect.isNull, rect.width >= 4, rect.height >= 4 else { return nil }
        self.displayID = displayID
        sourceRect = CGRect(
            x: rect.minX - screenFrame.minX,
            y: screenFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        ).integral
    }

    func configuration(scale: CGFloat) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = Int((sourceRect.width * scale).rounded())
        config.height = Int((sourceRect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        return config
    }
}

@MainActor
final class RegionCapture: NSObject {
    private var panels: [SelectionPanel] = []
    private var continuation: CheckedContinuation<CaptureRegion?, Never>?
    private var session: UUID?

    func select() async throws -> CGImage? {
        cancel()
        guard !Task.isCancelled else { return nil }
        let id = UUID()
        session = id
        defer { if session == id { session = nil } }

        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw CaptureError.permissionDenied
        }

        let region = try await withTaskCancellationHandler {
            try await chooseRegion(for: id)
        } onCancel: {
            Task { @MainActor in
                if self.session == id { self.cancel() }
            }
        }
        guard let region, session == id, !Task.isCancelled else { return nil }

        // Capture once, after all overlays are gone. No full-display images are retained.
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard session == id, !Task.isCancelled else { return nil }
            guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else {
                throw CaptureError.displayUnavailable
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = region.configuration(scale: CGFloat(filter.pointPixelScale))
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return session == id && !Task.isCancelled ? image : nil
        } catch let error as SCStreamError where error.code == .userDeclined {
            throw CaptureError.permissionDenied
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
