import AppKit
import SwiftUI
import XCTest
@testable import LatexOCR

@MainActor
final class PanelTests: XCTestCase {
    private func exercise(installed: [Workspace.Model]? = nil,
                          operation: @escaping ModelOperation.Execute = ModelOperation.perform,
                          _ test: @MainActor (Workspace, NSPasteboard) async throws -> Void) async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let clipboard = NSPasteboard.withUniqueName()
        defer {
            defaults.removePersistentDomain(forName: name)
            clipboard.releaseGlobally()
        }
        let workspace = Workspace(clipboard: clipboard, defaults: defaults,
                                  history: FormulaHistory(url: FileManager.default.temporaryDirectory.appending(path: name)),
                                  installedModels: installed, performModelOperation: operation)
        defer {
            workspace.cancelJob()
            workspace.releaseMemory()
            workspace.clearHistory()
        }
        try await test(workspace, clipboard)
    }

    private func waitForModelJob(_ workspace: Workspace) async throws {
        for _ in 0..<200 where workspace.job != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(workspace.job)
        XCTAssertNil(workspace.modelOperation)
    }

    func testRestoreBothDefaultsAndRemoveLastModelPreservesSource() async throws {
        var calls = [Workspace.Model]()
        try await exercise(installed: [], operation: { operation, model, progress in
            calls.append(model)
            XCTAssertTrue(operation == .restore || operation == .remove)
            progress(1)
        }) { workspace, board in
            workspace.page = .models
            workspace.restoreDefaultModels()
            workspace.removeModel(.glm)
            try await self.waitForModelJob(workspace)
            XCTAssertEqual(calls, [.paddle, .paddleBF16])
            XCTAssertEqual(workspace.models.primary, .paddle)
            XCTAssertEqual(workspace.models.retry, .paddleBF16)
            XCTAssertTrue(workspace.restoredDefaults)
            workspace.restore("x^2")
            for model in ModelSelection.defaultModels {
                workspace.removeModel(model)
                try await self.waitForModelJob(workspace)
            }
            XCTAssertFalse(workspace.ready)
            XCTAssertFalse(workspace.restoredDefaults)
            XCTAssertTrue(workspace.hasResult)
            workspace.copy()
            XCTAssertEqual(board.string(forType: .string), "x^2")
            workspace.snip()
            XCTAssertEqual(workspace.page, .models)
        }
    }

    func testPartialRestoreDoesNotChangePrimaryOrRetry() async throws {
        try await exercise(installed: [.glm], operation: { _, model, _ in
            if model == .paddleBF16 { throw RecognitionError.missingModel }
        }) { workspace, _ in
            workspace.restoreDefaultModels()
            try await self.waitForModelJob(workspace)
            XCTAssertEqual(workspace.models.installed, [.paddle, .glm])
            XCTAssertEqual(workspace.models.primary, .glm)
            XCTAssertEqual(workspace.models.retry, .glm)
            XCTAssertFalse(workspace.restoredDefaults)
            XCTAssertTrue(workspace.error?.contains("BF16") == true)
        }
    }

    func testCancellingRestoreKeepsExclusiveAccessUntilItStops() async throws {
        var calls = [Workspace.Model]()
        try await exercise(installed: [.glm, .qwen], operation: { _, model, _ in
            calls.append(model)
            try await Task.sleep(for: .seconds(20))
        }) { workspace, _ in
            workspace.restoreDefaultModels()
            for _ in 0..<100 where calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            workspace.cancelJob()
            workspace.install(.qwen4B)
            try await self.waitForModelJob(workspace)
            XCTAssertEqual(calls, [.paddle])
            XCTAssertNil(workspace.error)
            XCTAssertEqual(workspace.models.installed, [.glm, .qwen])
        }
    }

    func testAlternateTypesettingCopiesPrimaryWithoutRetry() async throws {
        try XCTSkipUnless(ModelStore(model: .paddle).installed, "Requires the Paddle model")
        try await exercise { workspace, clipboard in
            workspace.autoRetry = true
            let fixtures = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appending(path: "images")
            for name in ["piecewise", "aligned"] {
                clipboard.clearContents()
                let image = try ImagePreprocessor.read(fixtures.appending(path: name + ".png"))
                workspace.recognize(image, fromCapture: true)
                for _ in 0..<600 where workspace.job != nil { try await Task.sleep(for: .milliseconds(50)) }
                XCTAssertNil(workspace.job, name)
                XCTAssertNil(workspace.error, name)
                XCTAssertNil(workspace.warning, name)
                XCTAssertNil(workspace.alternate, name)
                XCTAssertEqual(workspace.reading, .paddle, name)
                XCTAssertNotNil(workspace.preview, name)
                XCTAssertTrue(workspace.copied, name)
                XCTAssertEqual(clipboard.string(forType: .string), workspace.latex, name)
            }
        }
    }

    func testModelRetention() {
        let small = ModelResidency(ram: 8 << 30)
        let engine = small.borrow(.paddle, primary: .paddle)
        XCTAssertTrue(engine === small.borrow(.paddle, primary: .paddle))
        _ = small.borrow(.glm, primary: .paddle)
        XCTAssertNil(small.retained)
        let large = ModelResidency(ram: 24 << 30)
        _ = large.borrow(.paddle, primary: .paddle)
        _ = large.borrow(.glm, primary: .paddle)
        XCTAssertEqual(large.retained, .paddle)
        large.idle(.short)
        large.idle(.immediate)
        XCTAssertNil(large.retained)
    }

    func testEditsOnlyExportLatestPreview() async throws {
        try await exercise { workspace, clipboard in
            workspace.restore("a+b")
            for _ in 0..<120 where !workspace.canExport { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertTrue(workspace.canExport)
            workspace.edit("a+c")
            XCTAssertFalse(workspace.canExport)
            workspace.edit("a+d")
            workspace.copy()
            XCTAssertEqual(clipboard.string(forType: .string), "a+d")
            for _ in 0..<100 where !workspace.canExport { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertTrue(workspace.preview?.mathML.contains("a+d") == true)
            XCTAssertTrue(workspace.copied)
            workspace.edit("")
            XCTAssertNil(workspace.preview)
            XCTAssertFalse(workspace.copyReady)
        }
    }

    func testLongPastePreservesSourceButSkipsPreviewAndHistory() async throws {
        try await exercise { workspace, clipboard in
            workspace.keepHistory = true
            let text = String(repeating: "x", count: FormulaHistory.maxLength + 1)
            workspace.restore(text)
            workspace.copy()
            XCTAssertEqual(clipboard.string(forType: .string), text)
            XCTAssertNotNil(workspace.warning)
            XCTAssertNil(workspace.preview)
            XCTAssertFalse(workspace.canExport)
            XCTAssertTrue(workspace.history.items.isEmpty)
        }
    }

    func testPressureDuringReadAndRapidReplacement() async throws {
        try XCTSkipUnless(ModelStore(model: .paddle).installed, "Requires the Paddle model")
        try await exercise { workspace, _ in
            let image = try ImagePreprocessor.read(integralURL())
            workspace.autoRetry = false
            workspace.warmUp()
            for _ in 0..<5 {
                workspace.recognize(image)
                try await Task.sleep(for: .milliseconds(18))
            }
            workspace.releaseMemory()
            for _ in 0..<600 where workspace.job != nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertNil(workspace.job)
            XCTAssertNil(workspace.error)
            XCTAssertNil(workspace.retainedReader)
            XCTAssertTrue(workspace.latex.contains("int"))
            XCTAssertTrue(workspace.canExport)
        }
    }

    private func integralURL() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).resourceURL).appending(path: "images/integral.png")
    }

    func testCancelledPasteAndNewClipboardOwner() async throws {
        try XCTSkipUnless(ModelStore(model: .paddle).installed, "Requires the Paddle model")
        try await exercise { workspace, clipboard in
            XCTAssertEqual(workspace.models.primary, .paddle)
            workspace.lifetime = .immediate
            workspace.warmUp()
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertNil(workspace.retainedReader, "Per-read mode must wait for a real crop")
            workspace.autoRetry = false
            let data = try Data(contentsOf: integralURL())
            XCTAssertTrue(clipboard.setData(data, forType: .png))
            workspace.pasteImage()
            workspace.cancelJob()
            workspace.pasteImage()
            clipboard.clearContents()
            XCTAssertTrue(clipboard.setString("Keep this", forType: .string))
            for _ in 0..<600 where workspace.job != nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertNil(workspace.job)
            XCTAssertNil(workspace.error)
            XCTAssertTrue(workspace.latex.contains("int"))
            XCTAssertNil(workspace.retainedReader)
            XCTAssertEqual(clipboard.string(forType: .string), "Keep this")
            XCTAssertFalse(workspace.copied)
        }
    }

    func testPickerTitlesRefreshWithoutLeavingSettings() async throws {
        try await exercise { workspace, _ in
            let original: AppLanguage = AppLanguage.isChinese ? .chinese : .english
            defer { original.activate() }
            workspace.page = .settings
            workspace.language = .english
            workspace.setDefaultFormat(.inline)
            workspace.lifetime = .short
            let view = NSHostingView(rootView: WorkspaceView(model: workspace))
            view.sizingOptions = []
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: WorkspaceView.size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            window.isReleasedWhenClosed = false
            defer { window.close() }

            // SwiftUI caches native picker titles independently of the row
            // labels. Compare only the two selected values, away from switches.
            @MainActor func values(_ language: AppLanguage) async throws -> [Data] {
                workspace.language = language
                try await Task.sleep(for: .milliseconds(300))
                view.layoutSubtreeIfNeeded()
                XCTAssertEqual(workspace.page, .settings)
                XCTAssertEqual(workspace.lifetime, .short)
                XCTAssertEqual(workspace.smartCopy.fallback, .inline)
                let frame = view.bounds
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: frame))
                view.cacheDisplay(in: frame, to: rep)
                let image = try XCTUnwrap(rep.cgImage)
                let scale = CGFloat(image.width) / frame.width
                let shift: CGFloat = workspace.conflict ? 15 : 0
                return try [CGFloat(142), CGFloat(320)].map { y in
                    let region = CGRect(x: 440, y: y + shift, width: 100, height: 20)
                        .applying(.init(scaleX: scale, y: scale))
                    let crop = try XCTUnwrap(image.cropping(to: region))
                    return try XCTUnwrap(NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]))
                }
            }
            let initial = try await values(.english)
            let chinese = try await values(.chinese)
            let restored = try await values(.english)
            for i in initial.indices {
                XCTAssertNotEqual(initial[i], chinese[i], "Picker \(i) still shows English")
                XCTAssertNotEqual(chinese[i], restored[i], "Picker \(i) still shows Chinese")
            }
        }
    }

    func testPanelLayouts() async throws {
        try await exercise { workspace, board in
            let view = NSHostingView(rootView: WorkspaceView(model: workspace))
            view.sizingOptions = []
            let window = WorkspacePanel()
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.contentView = view
            window.isReleasedWhenClosed = false
            defer { window.close() }
            @MainActor func shot(_ name: String, _ mode: NSAppearance.Name = .aqua,
                                 size: CGSize? = nil) async throws {
                let frame = NSRect(origin: .zero, size: size ?? WorkspaceView.size)
                window.setContentSize(frame.size)
                window.appearance = NSAppearance(named: mode)
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(300))
                XCTAssertEqual(view.bounds.size, frame.size)
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: frame))
                view.cacheDisplay(in: frame, to: rep)
                let store = name.hasPrefix("store-")
                let data = try XCTUnwrap(rep.representation(using: store ? .jpeg : .png,
                                                           properties: store ? [.compressionFactor: 1.0] : [:]))
                let item = XCTAttachment(data: data, uniformTypeIdentifier: store ? "public.jpeg" : "public.png")
                item.name = name
                item.lifetime = .keepAlways
                add(item)
            }
            defer { AppLanguage.english.activate() }
            workspace.language = .english
            try await shot("home")
            try await shot("home-small", size: WorkspaceView.minimumSize)
            try await shot("night", .darkAqua)
            workspace.page = .models
            try await shot("models")
            try await shot("store-models", size: CGSize(width: 640, height: 400))
            try await shot("models-small", size: WorkspaceView.minimumSize)
            workspace.page = .settings
            try await shot("settings")
            workspace.page = .history
            try await shot("history")
            workspace.language = .chinese
            try await shot("history-cn")
            workspace.page = .settings
            try await shot("settings-cn")
            workspace.page = .models
            try await shot("models-cn")
            try await shot("store-models-cn", size: CGSize(width: 640, height: 400))
            try await shot("models-cn-small", .darkAqua, size: WorkspaceView.minimumSize)
            workspace.page = .formula
            try await shot("home-cn")
            workspace.language = .english
            if workspace.models.installed.contains(.paddle) {
                workspace.autoRetry = false
                workspace.recognize(try ImagePreprocessor.read(integralURL()))
                for _ in 0..<600 where workspace.job != nil { try await Task.sleep(for: .milliseconds(50)) }
                try await shot("result")
                try await shot("result-dark", .darkAqua)
                try await shot("store-result", size: CGSize(width: 640, height: 400))
                // SwiftUI ignores mouse events until the panel has been ordered in.
                window.alphaValue = 0
                window.orderFront(nil)
                defer { window.orderOut(nil) }
                @MainActor func click(x: CGFloat, y: CGFloat) async throws {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y),
                            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                        window.sendEvent(event)
                        try await Task.sleep(for: .milliseconds(40))
                    }
                }
                try await click(x: view.bounds.width - 105, y: view.bounds.height - 68) // Show original
                XCTAssertTrue(workspace.showOriginal)
                try await shot("original")
                try await shot("original-small", .darkAqua, size: WorkspaceView.minimumSize)
                try await click(x: view.bounds.width - 68, y: 30) // Copy original
                let png = try XCTUnwrap(board.data(forType: .png))
                let stamp = board.changeCount
                let selection = try XCTUnwrap(window.firstResponder as? OriginalImageSelection.SelectionView)
                let editor = try XCTUnwrap(visibleEditor(view))
                XCTAssertTrue(window.makeFirstResponder(editor))
                XCTAssertTrue(window.firstResponder === editor)
                let center = selection.convert(NSPoint(x: selection.bounds.midX, y: selection.bounds.midY), to: nil)
                try await click(x: center.x, y: center.y)
                XCTAssertTrue(window.firstResponder === selection)
                XCTAssertTrue(selection.tryToPerform(NSSelectorFromString("copy:"), with: nil))
                XCTAssertNotEqual(board.changeCount, stamp)
                XCTAssertEqual(board.data(forType: .png), png)
                XCTAssertTrue(workspace.copied)
                board.clearContents()
                workspace.refreshCopyState()
                workspace.language = .chinese
                try await shot("original-cn-small", size: WorkspaceView.minimumSize)
                try await shot("original-cn-dark", .darkAqua)
                workspace.language = .english
                for (key, code) in [("1", UInt16(18)), ("\r", UInt16(36))] {
                    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
                    XCTAssertTrue(view.performKeyEquivalent(with: event))
                    try await Task.sleep(for: .milliseconds(40))
                }
                XCTAssertFalse(workspace.showOriginal)
                XCTAssertEqual(board.string(forType: .string), workspace.latex)
                let source = workspace.latex
                workspace.chooseFormat(.display)
                try await shot("result-small", size: WorkspaceView.minimumSize)
                try await shot("result-large", size: CGSize(width: 850, height: 600))
                XCTAssertEqual(workspace.latex, source)
                XCTAssertEqual(workspace.format, .display)
                workspace.chooseFormat(.plainText)
                XCTAssertEqual(workspace.format, .plainText)
                try await shot("result-text", size: WorkspaceView.minimumSize)
                workspace.chooseFormat(.mathML)
                try await shot("result-mathml", .darkAqua)
                workspace.chooseFormat(.png)
                try await shot("result-png", .darkAqua)
                workspace.language = .chinese
                workspace.chooseFormat(.plainText)
                try await shot("result-text-cn")
                workspace.chooseFormat(.inline)
                try await shot("result-cn-small", .darkAqua, size: WorkspaceView.minimumSize)
                try await shot("result-cn")
                try await shot("result-cn-dark", .darkAqua)
                try await shot("store-result-cn", size: CGSize(width: 640, height: 400))
                workspace.language = .english
                workspace.keepHistory = true
                workspace.copy()
                workspace.edit(#"\frac{1}{"#)
                try await Task.sleep(for: .milliseconds(300))
                try await shot("error")
                workspace.page = .history
                try await shot("saved")
                workspace.page = .models
                try await shot("active")
                workspace.releaseMemory()
                XCTAssertNil(workspace.retainedReader)
            }

            // Check the text view itself. A format badge alone isn't enough.
            @MainActor func visibleEditor(_ root: NSView) -> NSTextView? {
                if let text = root as? NSTextView, !text.isHiddenOrHasHiddenAncestor { return text }
                for child in root.subviews {
                    if let found = visibleEditor(child) { return found }
                }
                return nil
            }
            let source = #"\begin{aligned}&一场雨过后,教学楼前的石板路还湿着。 \\&小周收起手中的伞,推开了图书馆的大门。\end{aligned}"#
            workspace.language = .chinese
            workspace.restore(source)
            for _ in 0..<100 where workspace.preview == nil { try await Task.sleep(for: .milliseconds(50)) }
            for (option, name, expected) in [
                (FormulaFormat.display, "display-prose", "$$\n\(source)\n$$"),
                (.inline, "inline-prose", "$\(source)$"),
                (.plainText, "text-prose", "一场雨过后,教学楼前的石板路还湿着。\n小周收起手中的伞,推开了图书馆的大门。"),
                (.latex, "latex-prose", source)
            ] {
                workspace.chooseFormat(option)
                try await shot(name, size: WorkspaceView.minimumSize)
                let editor = try XCTUnwrap(visibleEditor(view))
                XCTAssertEqual(editor.string, expected)
                XCTAssertEqual(editor.isEditable, option == .latex)
                XCTAssertEqual(workspace.latex, source)
                if option == .display, let manager = editor.layoutManager, let container = editor.textContainer {
                    manager.ensureLayout(for: container)
                    XCTAssertLessThanOrEqual(manager.usedRect(for: container).height, editor.visibleRect.height + 1)
                }
            }
        }
    }
}
