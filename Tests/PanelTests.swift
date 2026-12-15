import AppKit
import SwiftUI
import XCTest
@testable import LatexOCR

@MainActor
final class PanelTests: XCTestCase {
    private func exercise(_ test: @MainActor (Workspace, NSPasteboard) async throws -> Void) async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let clipboard = NSPasteboard.withUniqueName()
        defer {
            defaults.removePersistentDomain(forName: name)
            clipboard.releaseGlobally()
        }
        let workspace = Workspace(clipboard: clipboard, defaults: defaults,
                                  history: FormulaHistory(url: FileManager.default.temporaryDirectory.appending(path: name)))
        defer {
            workspace.cancelJob()
            workspace.releaseMemory()
            workspace.clearHistory()
        }
        try await test(workspace, clipboard)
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
        try await exercise { workspace, _ in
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
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                let item = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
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
            workspace.page = .formula
            try await shot("home-cn")
            workspace.language = .english
            if workspace.models.installed.contains(.paddle) {
                workspace.autoRetry = false
                workspace.recognize(try ImagePreprocessor.read(integralURL()))
                for _ in 0..<600 where workspace.job != nil { try await Task.sleep(for: .milliseconds(50)) }
                try await shot("result")
                try await shot("result-dark", .darkAqua)
                let source = workspace.latex
                workspace.chooseFormat(.display)
                try await shot("result-small", size: WorkspaceView.minimumSize)
                try await shot("result-large", size: CGSize(width: 850, height: 600))
                XCTAssertEqual(workspace.latex, source)
                XCTAssertEqual(workspace.format, .display)
                workspace.language = .chinese
                workspace.chooseFormat(.inline)
                try await shot("result-cn-small", .darkAqua, size: WorkspaceView.minimumSize)
                try await shot("result-cn")
                try await shot("result-cn-dark", .darkAqua)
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
        }
    }
}
