#if !MAC_APP_STORE
import AppKit
import Combine
import Sparkle

/// Started by the menu bar app only. CLI recognition and tests never contact the feed.
@MainActor
final class AppUpdates: NSObject, ObservableObject, @MainActor SPUStandardUserDriverDelegate {
    private var controller: SPUStandardUpdaterController?
    private var observations = Set<AnyCancellable>()
    @Published private(set) var canCheck = false
    @Published private(set) var checks = false
    @Published private(set) var downloads = false
    @Published private(set) var pending = false
    var reminder: (Bool) -> Void = { _ in }

    func start() {
        guard controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil,
                                                       userDriverDelegate: self)
        self.controller = controller
        let updater = controller.updater
        controller.startUpdater()
        updater.publisher(for: \.canCheckForUpdates).sink { [weak self] in self?.canCheck = $0 }
            .store(in: &observations)
        updater.publisher(for: \.automaticallyChecksForUpdates).sink { [weak self] in self?.checks = $0 }
            .store(in: &observations)
        updater.publisher(for: \.automaticallyDownloadsUpdates).sink { [weak self] in self?.downloads = $0 }
            .store(in: &observations)
    }

    func setChecks(_ value: Bool) { controller?.updater.automaticallyChecksForUpdates = value }
    func setDownloads(_ value: Bool) { controller?.updater.automaticallyDownloadsUpdates = value }

    func check() {
        guard let controller, controller.updater.canCheckForUpdates else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    // An LSUIElement app has no Dock icon. Indicate background discoveries
    // in the status item rather than interrupting the user's frontmost app.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                  state: SPUUserUpdateState) {
        if !handleShowingUpdate {
            pending = true
            reminder(true)
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        clearReminder()
    }

    func standardUserDriverWillFinishUpdateSession() { clearReminder() }

    private func clearReminder() {
        guard pending else { return }
        pending = false
        reminder(false)
    }
}
#endif
