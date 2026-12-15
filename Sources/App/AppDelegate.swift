import AppKit
import KeyboardShortcuts
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var item: NSStatusItem!
    private var window: WorkspacePanel!
    private var workspace: Workspace!
    private let captureItem = NSMenuItem(title: L("Capture Formula", "截取公式"), action: #selector(snip), keyEquivalent: "")
    #if !MAC_APP_STORE && !DEBUG
    private var updateItem: NSMenuItem?
    #endif
    private var minimizeItem: NSMenuItem?
    private var restartPending = false
    private var autoHide: Task<Void, Never>?
    private var pressure: DispatchSourceMemoryPressure?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        workspace = Workspace()
        workspace.language.activate()
        workspace.languageChanged = { [weak self] in
            self?.window.refreshLanguage()
            self?.installMenus()
        }
        workspace.requestRestart = { [weak self] in self?.restartForAccess() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activeAppChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        if let app = CopyApp(NSWorkspace.shared.frontmostApplication) { workspace.applicationActivated(app) }
        let monitor = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        monitor.setEventHandler { [weak self] in self?.workspace.releaseMemory() }
        pressure = monitor
        monitor.resume()
        installMenus()
        KeyboardShortcuts.onKeyDown(for: .captureFormula) { [weak self] in self?.handleShortcut() }
        workspace.refreshShortcut()
        for name in [NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(retryShortcutIfNeeded), name: name, object: nil
            )
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(retryShortcutIfNeeded), name: NSMenu.didEndTrackingNotification, object: nil
        )
        window = WorkspacePanel(sizeDefaults: .standard)
        window.onCaptureKey = { [weak self] in self?.handleShortcut() }
        window.onMinimize = { [weak self] in self?.workspace.minimizeToMenuBar() }
        window.title = "LatexOCR"
        window.delegate = self
        window.animationBehavior = .none
        window.backgroundColor = Ink.background
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let content = NSHostingView(rootView: WorkspaceView(model: workspace))
        // The panel already sets contentMinSize including our custom title bar.
        // A SwiftUI minimum here adds the system title-bar inset a second time.
        content.sizingOptions = []
        window.contentView = content
        window.center()
        workspace.placeResult = { [weak self] rect in
            guard let window = self?.window,
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) })
            else { return }
            let frame = ResultPlacement.frame(for: rect, size: window.preferredSize, visible: screen.visibleFrame)
            window.setFrame(frame, display: false)
        }
        workspace.didCopyCapture = { [weak self] in self?.scheduleDismissal() }
        workspace.showWindow = { [weak self] active in self?.present(active) }
        workspace.hideWindow = { [weak self] in
            self?.autoHide?.cancel()
            guard let window = self?.window, window.isVisible else { return false }
            window.orderOut(nil)
            return true
        }
        if workspace.lifetime == .always { workspace.warmUp() }
        present(true)
        #if !MAC_APP_STORE && !DEBUG
        workspace.updates.reminder = { [weak self] pending in self?.updateStatusIcon(pending) }
        workspace.updates.start()
        #endif
    }

    private func scheduleDismissal() {
        autoHide?.cancel()
        autoHide = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, workspace.copied, workspace.page == .formula,
                  workspace.job == nil, !window.isKeyWindow,
                  !window.frame.contains(NSEvent.mouseLocation) else { return }
            window.orderOut(nil)
            if workspace.lifetime == .immediate { workspace.releaseMemory() }
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow, panel === window else { return }
        workspace.panelVisible = panel.occlusionState.contains(.visible)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        autoHide?.cancel()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        window.rememberUserSize()
        window.fitToScreenIfNeeded()
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if window.isVisible { window.fitToScreenIfNeeded() }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        window?.fitToScreenIfNeeded()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        autoHide?.cancel()
        workspace.refreshCopyState()
        workspace.refreshPermission()
    }

    func windowWillClose(_ notification: Notification) {
        autoHide?.cancel()
        if workspace.job != .downloading { workspace.cancelJob() }
    }

    #if !MAC_APP_STORE && !DEBUG
    private func updateStatusIcon(_ pending: Bool) {
        let symbol = pending ? "arrow.down.circle.fill" : "function"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LatexOCR")
        item.button?.toolTip = pending ? L("LatexOCR update available", "LatexOCR 有可用更新") : "LatexOCR"
    }
    #endif

    private func installMenus() {
        if item == nil { item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength) }
        captureItem.menu?.removeItem(captureItem)
        captureItem.title = L("Capture Formula", "截取公式")
        #if MAC_APP_STORE || DEBUG
        item.button?.image = NSImage(systemSymbolName: "function", accessibilityDescription: "LatexOCR")
        item.button?.toolTip = "LatexOCR"
        #else
        updateStatusIcon(workspace.updates.pending)
        #endif
        let menu = NSMenu()
        menu.delegate = self
        captureItem.target = self
        captureItem.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil)
        menu.addItem(captureItem)
        func add(_ name: String, _ action: Selector, _ symbol: String, key: String = "") {
            let entry = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
            entry.target = self
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        add(L("Open Image…", "打开图像…"), #selector(openImage), "photo", key: "o")
        add(L("Paste Image", "粘贴图像"), #selector(pasteImage), "doc.on.clipboard")
        menu.addItem(.separator())
        add(L("Show LatexOCR", "显示 LatexOCR"), #selector(showApp), "macwindow")
        add(L("Minimize to Menu Bar", "最小化到菜单栏"), #selector(minimize), "minus", key: "m")
        minimizeItem = menu.items.last
        add(L("Restore Default Window Size", "恢复默认窗口大小"), #selector(resetSize), "arrow.down.right.and.arrow.up.left")
        add(L("History", "历史记录"), #selector(history), "clock.arrow.circlepath")
        add(L("Models…", "模型…"), #selector(models), "cpu")
        add(L("Settings…", "设置…"), #selector(settings), "gearshape", key: ",")
        menu.addItem(.separator())
        #if !MAC_APP_STORE && !DEBUG
        add(L("Check for Updates…", "检查更新…"), #selector(checkUpdates), "arrow.triangle.2.circlepath")
        updateItem = menu.items.last
        #endif
        add(L("Quit LatexOCR", "退出 LatexOCR"), #selector(quit), "power", key: "q")
        item.menu = menu

        // Menu-bar apps still need an Edit menu for native text input shortcuts.
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: L("Settings…", "设置…"), action: #selector(settings), keyEquivalent: ",").target = self
        app.addItem(withTitle: L("Minimize to Menu Bar", "最小化到菜单栏"), action: #selector(minimize), keyEquivalent: "m").target = self
        app.addItem(withTitle: L("Close", "关闭"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: L("Quit LatexOCR", "退出 LatexOCR"), action: #selector(quit), keyEquivalent: "q").target = self
        main.addItem(NSMenuItem())
        main.items.last?.submenu = app
        let edit = NSMenu(title: L("Edit", "编辑"))
        for (title, action, key) in [(L("Undo", "撤销"), "undo:", "z"), (L("Redo", "重做"), "redo:", "Z"),
                                    (L("Cut", "剪切"), "cut:", "x"), (L("Copy", "复制"), "copy:", "c"),
                                    (L("Paste", "粘贴"), "paste:", "v"), (L("Select All", "全选"), "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        main.addItem(NSMenuItem())
        main.items.last?.submenu = edit
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        workspace.refreshShortcut()
        minimizeItem?.isHidden = window?.isVisible != true
        #if !MAC_APP_STORE && !DEBUG
        updateItem?.title = workspace.updates.pending
            ? L("Update LatexOCR…", "更新 LatexOCR…") : L("Check for Updates…", "检查更新…")
        #endif
        captureItem.title = workspace.shortcut.isEmpty || workspace.conflict
            ? L("Capture Formula", "截取公式") : L("Capture Formula", "截取公式") + "     " + workspace.shortcut
    }

    @objc private func activeAppChanged(_ notification: Notification) {
        guard workspace.smartCopy.enabled,
              let app = CopyApp(notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        else { return }
        workspace.applicationActivated(app)
    }

    @objc private func retryShortcutIfNeeded(_ notification: Notification) {
        // Registration can change when Carbon resumes after menu tracking.
        DispatchQueue.main.async { [weak self] in self?.workspace.refreshShortcut() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        workspace?.refreshShortcut()
        workspace?.refreshPermission()
    }

    private func handleShortcut() {
        item.menu?.cancelTracking()
        workspace.captureShortcut()
    }

    private func restartForAccess() {
        guard !restartPending, workspace.job == nil, !workspace.capturing else { return }
        if workspace.hasResult {
            let alert = NSAlert()
            alert.messageText = L("Restart LatexOCR?", "重启 LatexOCR？")
            alert.informativeText = L("The current image and formula will close. Copy any edits first.",
                                      "重启会清除当前图片和公式。请先复制需要保留的内容。")
            alert.addButton(withTitle: L("Cancel", "取消"))
            alert.addButton(withTitle: L("Restart", "重启"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        restartPending = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
            [weak self] app, error in
            Task { @MainActor in
                self?.restartPending = false
                if let error { NSAlert(error: error).runModal(); return }
                if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func present(_ activate: Bool) {
        autoHide?.cancel()
        workspace.windowPresented()
        workspace.refreshCopyState()
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            // Keep keyboard focus in the source application for immediate paste.
            window.orderFrontRegardless()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window != nil { present(true) }
        return true
    }

    @objc private func showApp() { present(true) }
    @objc private func resetSize() {
        window.restoreDefaultSize()
        present(true)
    }
    @objc private func minimize() { workspace.minimizeToMenuBar() }
    #if !MAC_APP_STORE && !DEBUG
    @objc private func checkUpdates() { workspace.updates.check() }
    #endif
    @objc private func settings() { workspace.page = .settings; present(true) }
    @objc private func history() { workspace.page = .history; present(true) }
    @objc private func models() { workspace.page = .models; present(true) }
    @objc private func snip() { workspace.snip() }
    @objc private func openImage() { workspace.openFile() }
    @objc private func pasteImage() { workspace.pasteImage() }
    @objc private func quit() { NSApp.terminate(nil) }
}
