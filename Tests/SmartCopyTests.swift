import AppKit
import ImageIO
import XCTest
@testable import LatexOCR

@MainActor
final class SmartCopyTests: XCTestCase {
    private let reader = CopyApp(id: "com.apple.Preview", name: "Preview")
    private let notes = CopyApp(id: "md.obsidian", name: "Obsidian")
    private let word = CopyApp(id: "com.microsoft.Word", name: "Word")
    private let slides = CopyApp(id: "com.apple.iWork.Keynote", name: "Keynote")

    private func exercise(_ body: @MainActor (Workspace, NSPasteboard, UserDefaults) async throws -> Void) async throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        let workspace = Workspace(clipboard: board, defaults: prefs,
                                  history: FormulaHistory(url: FileManager.default.temporaryDirectory.appending(path: suite)))
        defer {
            workspace.cancelJob()
            workspace.releaseMemory()
            board.releaseGlobally()
            prefs.removePersistentDomain(forName: suite)
        }
        try await body(workspace, board, prefs)
    }

    private func read(_ workspace: Workspace, switchTo: CopyApp? = nil, duringRead: () -> Void = {}) async throws {
        try XCTSkipUnless(ModelStore(model: .paddle).installed, "Requires the Paddle model")
        let root = try XCTUnwrap(Bundle(for: Self.self).resourceURL)
        let image = try ImagePreprocessor.read(root.appending(path: "images/integral.png"))
        workspace.recognize(image, fromCapture: true)
        duringRead()
        if let switchTo { workspace.applicationActivated(switchTo) }
        for _ in 0..<600 where workspace.job != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(workspace.job)
        XCTAssertNil(workspace.warning)
        XCTAssertNil(workspace.error)
        XCTAssertNotNil(workspace.preview)
    }

    func testPresetsFallbackAndPersistence() async throws {
        try await exercise { workspace, _, defaults in
            let browser = CopyApp(id: "com.apple.Safari", name: "Safari")
            let expected: [String: FormulaFormat] = [
                "notion.id": .latex,
                "md.obsidian": .inline, "abnerworks.Typora": .display, "TeXShop": .latex,
                "com.microsoft.Word": .mathML, "com.microsoft.PowerPoint": .png, "com.apple.iWork.Keynote": .png
            ]
            workspace.setDefaultFormat(.display)
            for (id, format) in expected {
                XCTAssertEqual(workspace.smartCopy.format(for: CopyApp(id: id, name: id)), format)
            }
            XCTAssertEqual(workspace.smartCopy.format(for: browser), .display)
            workspace.setRule(.latex, for: browser)
            workspace.setRule(nil, for: notes)
            let restored = SmartCopy(defaults: defaults)
            XCTAssertEqual(restored.format(for: browser), .latex)
            XCTAssertEqual(restored.format(for: notes), .display)
            XCTAssertEqual(restored.fallback, .display)
            XCTAssertTrue(restored.apps.contains { $0.id == browser.id })
            workspace.resetRule(for: notes)
            workspace.resetRule(for: browser)
            XCTAssertEqual(workspace.smartCopy.format(for: notes), .inline)
            XCTAssertEqual(workspace.smartCopy.format(for: browser), .display)
            XCTAssertEqual(workspace.smartCopy.apps.count, expected.count)
        }
    }

    func testSwitchFromNotesToNotionRemovesDelimiters() async throws {
        try await exercise { workspace, board, _ in
            workspace.setDefaultFormat(.display)
            workspace.applicationActivated(notes)
            try await read(workspace)
            XCTAssertEqual(board.string(forType: .string), "$\(workspace.latex)$")
            let notion = CopyApp(id: "notion.id", name: "Notion")
            workspace.applicationActivated(notion)
            XCTAssertEqual(workspace.format, .latex)
            XCTAssertEqual(board.string(forType: .string), workspace.latex)
            XCTAssertFalse(workspace.latex.contains("$"))
            XCTAssertEqual(workspace.smartCopy.fallback, .display)
            workspace.setRule(.inline, for: notion)
            XCTAssertEqual(workspace.format, .inline)
            workspace.resetRule(for: notion)
            XCTAssertEqual(workspace.format, .latex)
        }
    }

    func testGlobalOffAndTemporaryChoice() async throws {
        try await exercise { workspace, clipboard, defaults in
            workspace.applicationActivated(notes)
            workspace.restore("a+b")
            XCTAssertEqual(workspace.format, .inline)
            workspace.chooseFormat(.display)
            workspace.copy()
            XCTAssertEqual(clipboard.string(forType: .string), "$$\na+b\n$$")
            workspace.applicationActivated(word)
            XCTAssertEqual(workspace.format, .display)
            workspace.applicationActivated(notes)
            workspace.restore("a-b")
            XCTAssertEqual(workspace.format, .inline)
            workspace.chooseFormat(.display)
            workspace.setRule(workspace.format, for: notes)
            XCTAssertNil(workspace.temporaryFormat)
            XCTAssertEqual(SmartCopy(defaults: defaults).format(for: notes), .display)
            workspace.setSmartCopy(false)
            workspace.applicationActivated(word)
            workspace.restore("a")
            XCTAssertEqual(workspace.format, .latex)
            workspace.chooseFormat(.inline)
            let saved = SmartCopy(defaults: defaults)
            XCTAssertFalse(saved.enabled)
            XCTAssertEqual(saved.format(for: slides), .inline)
        }
    }

    func testSwitchingFormatsAfterRecognitionReusesOneResult() async throws {
        try await exercise { workspace, board, _ in
            workspace.applicationActivated(reader)
            try await read(workspace)
            let source = workspace.latex
            let preview = try XCTUnwrap(workspace.preview)
            let stamp = board.changeCount
            workspace.chooseFormat(.latex)
            workspace.applicationActivated(word)
            XCTAssertEqual(board.changeCount, stamp, "Pinning the selected format should not write again")
            XCTAssertEqual(workspace.temporaryFormat, .latex)
            workspace.chooseFormat(.inline)
            XCTAssertEqual(board.string(forType: .string), "$\(source)$")
            XCTAssertEqual(workspace.outputText, board.string(forType: .string))
            workspace.chooseFormat(.display)
            XCTAssertEqual(board.string(forType: .string), "$$\n\(source)\n$$")
            XCTAssertEqual(workspace.outputText, board.string(forType: .string))
            workspace.chooseFormat(.plainText)
            XCTAssertEqual(workspace.format, .plainText)
            XCTAssertEqual(workspace.outputText, board.string(forType: .string))
            XCTAssertEqual(workspace.outputText, preview.plainText)
            XCTAssertFalse(preview.plainText.contains("\\"))
            workspace.chooseFormat(.mathML)
            XCTAssertEqual(board.string(forType: .string), preview.mathML)
            XCTAssertEqual(workspace.outputText, board.string(forType: .string))
            workspace.chooseFormat(.png)
            XCTAssertNil(workspace.outputText)
            XCTAssertTrue(workspace.previewInk === preview.ink)
            XCTAssertNotNil(board.data(forType: .png))
            workspace.useAutomaticFormat()
            XCTAssertEqual(board.string(forType: .string), source)
            XCTAssertEqual(workspace.latex, source)
            XCTAssertTrue(workspace.preview?.ink === preview.ink)
            XCTAssertNil(workspace.job)
        }
    }

    func testPlainTextUsesLatestEditAndPreservesTheSource() async throws {
        try await exercise { workspace, board, defaults in
            workspace.autoCopy = false
            workspace.setRule(.plainText, for: reader)
            workspace.applicationActivated(reader)
            workspace.restore(#"E=mc^2"#)
            XCTAssertEqual(SmartCopy(defaults: defaults).format(for: reader), .plainText)
            for _ in 0..<120 where !workspace.copyReady { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(workspace.outputText, "E = mc²")
            workspace.copy()
            XCTAssertEqual(board.string(forType: .string), "E = mc²")
            XCTAssertNil(board.data(forType: .png))
            let stamp = board.changeCount
            workspace.edit(#"\alpha_1+\beta^2"#)
            XCTAssertNil(workspace.outputText)
            XCTAssertNil(workspace.previewInk)
            XCTAssertFalse(workspace.copyReady)
            workspace.copy()
            XCTAssertEqual(board.changeCount, stamp)
            for _ in 0..<120 where !workspace.copyReady { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(workspace.outputText, "α₁ + β²")
            XCTAssertEqual(board.changeCount, stamp)
            workspace.copy()
            XCTAssertEqual(board.string(forType: .string), workspace.outputText)
            workspace.chooseFormat(.latex)
            XCTAssertEqual(workspace.outputText, #"\alpha_1+\beta^2"#)
            workspace.useAutomaticFormat()
            XCTAssertEqual(workspace.outputText, "α₁ + β²")
            workspace.edit(#"\cancel{x}"#)
            for _ in 0..<120 where workspace.preview == nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertFalse(workspace.copyReady)
            XCTAssertNil(workspace.outputText)
            XCTAssertTrue(workspace.canExport)
            workspace.chooseFormat(.latex)
            XCTAssertEqual(workspace.outputText, #"\cancel{x}"#)
        }
    }

    func testInlinePreviewIsCompactAndDoesNotReplaceExportImage() async throws {
        try await exercise { workspace, board, _ in
            workspace.restore(#"\sum_{i=1}^{n}\frac{1}{i}"#)
            for _ in 0..<120 where workspace.preview == nil { try await Task.sleep(for: .milliseconds(50)) }
            let display = try XCTUnwrap(workspace.previewInk)
            workspace.chooseFormat(.inline)
            await workspace.prepareInlinePreview()
            let inline = try XCTUnwrap(workspace.previewInk)
            XCTAssertLessThan(inline.height, display.height)
            XCTAssertEqual(workspace.outputText, #"$\sum_{i=1}^{n}\frac{1}{i}$"#)
            workspace.chooseFormat(.display)
            XCTAssertTrue(workspace.previewInk === display)
            workspace.chooseFormat(.inline)
            XCTAssertTrue(workspace.previewInk === inline)
            workspace.chooseFormat(.png)
            XCTAssertTrue(workspace.previewInk === display)
            workspace.copy()
            board.clearContents()
            board.setString("other app", forType: .string)
            workspace.chooseFormat(.plainText)
            XCTAssertEqual(workspace.format, .plainText)
            XCTAssertEqual(board.string(forType: .string), "other app")
        }
    }

    func testFormatAfterEditKeepsEditedTextUntilManualCopy() async throws {
        try await exercise { workspace, board, _ in
            workspace.autoCopy = false
            workspace.restore("x")
            workspace.copy()
            let stamp = board.changeCount
            workspace.edit("x+1")
            workspace.chooseFormat(.inline)
            workspace.chooseFormat(.png)
            workspace.chooseFormat(.mathML)
            XCTAssertEqual(workspace.format, .inline)
            XCTAssertEqual(workspace.latex, "x+1")
            XCTAssertEqual(board.changeCount, stamp)
            workspace.copy()
            XCTAssertEqual(board.string(forType: .string), "$x+1$")
            workspace.chooseFormat(.display)
            XCTAssertFalse(workspace.copied)
            XCTAssertEqual(board.string(forType: .string), "$x+1$")
            workspace.copy()
            XCTAssertEqual(board.string(forType: .string), "$$\nx+1\n$$")
        }
    }

    func testCopyOriginalPreservesColorAndSizeBeforeRecognitionFinishes() async throws {
        try await exercise { workspace, board, _ in
            let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8,
                bytesPerRow: 32, space: rgb,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
            workspace.recognize(try XCTUnwrap(context.makeImage()))
            XCTAssertTrue(workspace.copyReady)
            workspace.copy()
            XCTAssertTrue(workspace.copied)
            XCTAssertNil(board.string(forType: .string))
            let bytes = try XCTUnwrap(board.data(forType: .png))
            let image = try XCTUnwrap(NSBitmapImageRep(data: bytes))
            XCTAssertEqual(image.pixelsWide, 8)
            XCTAssertEqual(image.pixelsHigh, 4)
            let color = try XCTUnwrap(image.colorAt(x: 0, y: 0))
            XCTAssertEqual(color.redComponent, 1, accuracy: 0.01)
            XCTAssertEqual(color.greenComponent, 0, accuracy: 0.01)
            XCTAssertEqual(color.blueComponent, 0, accuracy: 0.01)
        }
    }

    func testManualOriginalCopySurvivesAppAndFormatSwitches() async throws {
        try await exercise { workspace, board, _ in
            workspace.applicationActivated(reader)
            try await read(workspace)
            let original = try XCTUnwrap(workspace.source)
            let preview = try XCTUnwrap(workspace.preview)
            workspace.showOriginal = true
            XCTAssertFalse(workspace.copied)
            XCTAssertEqual(board.string(forType: .string), workspace.latex)
            workspace.copy()
            XCTAssertTrue(workspace.copied)
            let bytes = try XCTUnwrap(board.data(forType: .png))
            let image = try XCTUnwrap(NSBitmapImageRep(data: bytes))
            XCTAssertEqual(image.pixelsWide, original.width)
            XCTAssertEqual(image.pixelsHigh, original.height)
            let stamp = board.changeCount
            workspace.applicationActivated(notes)
            XCTAssertEqual(workspace.format, .latex)
            workspace.chooseFormat(.png)
            XCTAssertFalse(workspace.showOriginal)
            XCTAssertFalse(workspace.copied)
            XCTAssertEqual(board.changeCount, stamp)
            workspace.copy()
            XCTAssertNotEqual(try XCTUnwrap(board.data(forType: .png)), bytes)
            workspace.showOriginal = true
            workspace.copy(mathML: true)
            XCTAssertEqual(board.string(forType: .string), preview.mathML)
        }
    }

    func testRecognitionDoesNotReplaceAnOriginalCopiedDuringTheRead() async throws {
        try await exercise { workspace, board, _ in
            var stamp = 0
            try await read(workspace) {
                workspace.copy()
                stamp = board.changeCount
            }
            XCTAssertFalse(workspace.showOriginal)
            XCTAssertFalse(workspace.copied)
            XCTAssertEqual(board.changeCount, stamp)
            XCTAssertNotNil(board.data(forType: .png))
            workspace.showOriginal = true
            XCTAssertTrue(workspace.copied)
            workspace.restore("x+y")
            XCTAssertFalse(workspace.showOriginal)
            workspace.copy()
            XCTAssertEqual(board.string(forType: .string), "x+y")
            XCTAssertNil(board.data(forType: .png))
        }
    }

    func testImageIsTransparentAndEditsCannotCopyAnOldPreview() async throws {
        try await exercise { workspace, board, _ in
            workspace.applicationActivated(slides)
            workspace.restore(#"\frac{1}{2}"#)
            for _ in 0..<120 where !workspace.copyReady { try await Task.sleep(for: .milliseconds(50)) }
            workspace.copy()
            XCTAssertEqual(workspace.format, .png)
            let bytes = try XCTUnwrap(board.data(forType: .png))
            let src = try XCTUnwrap(CGImageSourceCreateWithData(bytes as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
            XCTAssertEqual(image.width, workspace.preview?.ink.width)
            XCTAssertEqual(image.height, workspace.preview?.ink.height)
            let ctx = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let rgba = try XCTUnwrap(ctx.data?.assumingMemoryBound(to: UInt8.self))
            let alpha = withExtendedLifetime(ctx) {
                stride(from: 3, to: image.width * image.height * 4, by: 4).map { rgba[$0] }
            }
            XCTAssertEqual(alpha.min(), 0)
            XCTAssertGreaterThan(alpha.max() ?? 0, 160)
            let stamp = board.changeCount
            workspace.edit(#"\frac{"#)
            workspace.copy()
            XCTAssertFalse(workspace.copyReady)
            XCTAssertEqual(board.changeCount, stamp)
            workspace.chooseFormat(.latex)
            XCTAssertTrue(workspace.copyReady)
        }
    }

    func testDestinationDuringReadAndOneSwitchOnly() async throws {
        try await exercise { workspace, board, _ in
            workspace.applicationActivated(reader)
            try await read(workspace, switchTo: notes)
            XCTAssertEqual(board.string(forType: .string), "$\(workspace.latex)$")
            workspace.applicationActivated(word)
            XCTAssertEqual(workspace.format, .mathML)
            let xml = try XCTUnwrap(board.string(forType: .string))
            XCTAssertTrue(xml.hasPrefix("<math"))
            XCTAssertTrue(xml.contains("<mfrac>"))
            workspace.applicationActivated(slides)
            XCTAssertEqual(board.string(forType: .string), xml)
        }
    }

    func testNewClipboardOwnerAndExpiredSwitch() async throws {
        try await exercise { workspace, board, _ in
            workspace.applicationActivated(reader)
            try await read(workspace)
            board.clearContents()
            board.setString("Newer item", forType: .string)
            workspace.applicationActivated(slides)
            XCTAssertEqual(board.string(forType: .string), "Newer item")
            XCTAssertFalse(workspace.copied)
            workspace.applicationActivated(reader)
            try await read(workspace)
            let stamp = board.changeCount
            workspace.applicationActivated(word, now: .now.advanced(by: .seconds(31)))
            XCTAssertEqual(board.changeCount, stamp)
            XCTAssertEqual(board.string(forType: .string), workspace.latex)
        }
    }

    func testFirstSwitchCanProducePNGAndManualCopyFreezesIt() async throws {
        try await exercise { workspace, board, _ in
            workspace.applicationActivated(reader)
            try await read(workspace)
            workspace.applicationActivated(slides)
            XCTAssertEqual(workspace.format, .png)
            XCTAssertNotNil(board.data(forType: .png))
            XCTAssertNil(board.string(forType: .string))
            try await read(workspace)
            workspace.copy()
            let stamp = board.changeCount
            workspace.applicationActivated(notes)
            XCTAssertEqual(board.changeCount, stamp)
            XCTAssertNotNil(board.data(forType: .png))
        }
    }

    func testNoAdaptationAfterManualCopyOrWhenDisabled() async throws {
        try await exercise { workspace, board, _ in
            workspace.applicationActivated(reader)
            try await read(workspace)
            workspace.chooseFormat(.inline)
            workspace.copy()
            let stamp = board.changeCount
            workspace.applicationActivated(slides)
            XCTAssertEqual(board.changeCount, stamp)
            workspace.setFollowSwitch(false)
            workspace.applicationActivated(notes)
            try await read(workspace, switchTo: slides)
            workspace.applicationActivated(word)
            XCTAssertEqual(board.string(forType: .string), "$\(workspace.latex)$")
            workspace.autoCopy = false
            let last = board.changeCount
            try await read(workspace)
            XCTAssertEqual(board.changeCount, last)
        }
    }
}
