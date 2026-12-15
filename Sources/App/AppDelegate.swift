import AppKit
import KeyboardShortcuts
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private var window: NSPanel!
    private var workspace: Workspace!
    private let captureItem = NSMenuItem(title: "Capture Formula", action: #selector(snip), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        workspace = Workspace()
        installMenus()
        KeyboardShortcuts.onKeyUp(for: .captureFormula) { [weak self] in self?.snip() }
        workspace.refreshShortcut()
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 558, height: 458),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "LatexOCR"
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
        window.setFrameAutosaveName("LatexOCR Inspector")
        workspace.showWindow = { [weak self] active in self?.present(active) }
        workspace.hideWindow = { [weak self] in
            guard let window = self?.window, window.isVisible else { return false }
            window.orderOut(nil)
            return true
        }
        workspace.warmUp()
        present(true)
    }

    private func installMenus() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "function", accessibilityDescription: "LatexOCR")
        item.button?.toolTip = "LatexOCR"
        let menu = NSMenu()
        menu.delegate = self
        captureItem.target = self
        menu.addItem(captureItem)
        func add(_ name: String, _ action: Selector, key: String = "") {
            menu.addItem(withTitle: name, action: action, keyEquivalent: key).target = self
        }
        add("Open Image…", #selector(openImage), key: "o")
        add("Recognize Clipboard Image", #selector(pasteImage))
        menu.addItem(.separator())
        add("Show LatexOCR", #selector(showApp))
        add("History", #selector(history))
        add("Settings…", #selector(settings), key: ",")
        menu.addItem(.separator())
        add("Quit LatexOCR", #selector(quit), key: "q")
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

    private func present(_ activate: Bool) {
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
    @objc private func snip() { workspace.snip() }
    @objc private func openImage() { workspace.openFile() }
    @objc private func pasteImage() { workspace.pasteImage() }
    @objc private func quit() { NSApp.terminate(nil) }
}
