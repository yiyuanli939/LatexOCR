import AppKit
import KeyboardShortcuts
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var item: NSStatusItem!
    private var window: NSPanel!
    private var workspace: Workspace!
    private let captureItem = NSMenuItem(title: "Capture Formula", action: #selector(snip), keyEquivalent: "")
    private var autoHide: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        workspace = Workspace()
        installMenus()
        KeyboardShortcuts.onKeyDown(for: .captureFormula) { [weak self] in self?.snip() }
        workspace.refreshShortcut()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(retryShortcutIfNeeded),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil
        )
        window = NSPanel(contentRect: NSRect(origin: .zero, size: WorkspaceView.size),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "LatexOCR"
        window.delegate = self
        window.animationBehavior = .none
        window.backgroundColor = .windowBackgroundColor
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let content = NSHostingView(rootView: WorkspaceView(model: workspace))
        content.sizingOptions = []
        window.contentView = content
        window.center()
        workspace.placeResult = { [weak self] rect in
            guard let window = self?.window,
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) })
            else { return }
            let frame = ResultPlacement.frame(for: rect, size: window.frame.size, visible: screen.visibleFrame)
            window.setFrameOrigin(frame.origin)
        }
        workspace.didCopyCapture = { [weak self] in self?.scheduleDismissal() }
        workspace.showWindow = { [weak self] active in self?.present(active) }
        workspace.hideWindow = { [weak self] in
            self?.autoHide?.cancel()
            guard let window = self?.window, window.isVisible else { return false }
            window.orderOut(nil)
            return true
        }
        workspace.warmUp()
        present(true)
    }

    private func scheduleDismissal() {
        autoHide?.cancel()
        autoHide = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, workspace.copied, workspace.page == .formula,
                  workspace.job == nil, !window.isKeyWindow,
                  !window.frame.contains(NSEvent.mouseLocation) else { return }
            window.orderOut(nil)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        autoHide?.cancel()
        workspace.refreshCopyState()
    }

    func windowWillClose(_ notification: Notification) {
        autoHide?.cancel()
        if workspace.job != .downloading { workspace.cancelJob() }
    }

    private func installMenus() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "function", accessibilityDescription: "LatexOCR")
        item.button?.toolTip = "LatexOCR"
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
        add("Open Image…", #selector(openImage), "photo", key: "o")
        add("Paste Image", #selector(pasteImage), "doc.on.clipboard")
        menu.addItem(.separator())
        add("Show LatexOCR", #selector(showApp), "macwindow")
        add("History", #selector(history), "clock.arrow.circlepath")
        add("Models…", #selector(models), "cpu")
        add("Settings…", #selector(settings), "gearshape", key: ",")
        menu.addItem(.separator())
        add("Quit LatexOCR", #selector(quit), "power", key: "q")
        item.menu = menu

        // Menu-bar apps still need an Edit menu for native text input shortcuts.
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit LatexOCR", action: #selector(quit), keyEquivalent: "q").target = self
        main.addItem(NSMenuItem())
        main.items.last?.submenu = app
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"),
                                    ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                    ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        main.addItem(NSMenuItem())
        main.items.last?.submenu = edit
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        workspace.refreshShortcut()
        captureItem.title = workspace.shortcut.isEmpty || workspace.conflict
            ? "Capture Formula" : "Capture Formula     \(workspace.shortcut)"
    }

    @objc private func retryShortcutIfNeeded(_ notification: Notification) {
        // Another menu-bar utility may have owned the key at launch.
        if workspace.conflict { workspace.refreshShortcut() }
    }

    private func present(_ activate: Bool) {
        autoHide?.cancel()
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

    @objc private func showApp() { workspace.page = .formula; present(true) }
    @objc private func settings() { workspace.page = .settings; present(true) }
    @objc private func history() { workspace.page = .history; present(true) }
    @objc private func models() { workspace.page = .models; present(true) }
    @objc private func snip() { workspace.snip() }
    @objc private func openImage() { workspace.openFile() }
    @objc private func pasteImage() { workspace.pasteImage() }
    @objc private func quit() { NSApp.terminate(nil) }
}
