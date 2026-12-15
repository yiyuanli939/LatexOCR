import AppKit
import XCTest
@testable import LatexOCR

final class AppTests: XCTestCase {
    private var fixtures: URL {
        Bundle(for: AppTests.self).resourceURL!.appending(path: "images", directoryHint: .isDirectory)
    }

    func testEmptyAndTooSmall() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 40, bitsPerComponent: 8,
                                            bytesPerRow: 100, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let blank = try XCTUnwrap(context.makeImage())
        XCTAssertThrowsError(try ImagePreprocessor.prepare(blank))
        XCTAssertThrowsError(try ImagePreprocessor.read(fixtures.appending(path: "absent.png")))
    }

    func testLightAndDarkProduceSimilarInk() throws {
        func image(_ name: String) throws -> CGImage {
            try ImagePreprocessor.prepare(ImagePreprocessor.read(fixtures.appending(path: name + ".png")))
        }
        let light = try image("integral")
        let dark = try image("dark-integral")
        XCTAssertGreaterThan(try XCTUnwrap(VisualVerifier.similarity(source: light, rendered: dark)), 0.94)
    }

    func testHistory() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "history.json")
        var history = FormulaHistory(url: url)
        for i in 0..<35 { try history.record("x+\(i)") }
        try history.record("x+9")
        XCTAssertEqual(history.items.first, "x+9")
        XCTAssertEqual(history.items.count, 30)
        XCTAssertEqual(FormulaHistory(url: url).items, history.items)
        try history.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(history.items.isEmpty)
    }

    func testSHA256AndMissingWeights() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let store = ModelStore(directory: dir)
        XCTAssertFalse(store.installed)
        try Data("abc".utf8).write(to: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(try ModelStore.digest(dir), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testModelPreferencesAndSwapping() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var choice = ModelSelection(defaults: defaults, installed: [])
        choice.didInstall(.qwen)
        XCTAssertEqual(choice.primary, .qwen)
        XCTAssertEqual(choice.retry, .qwen)
        choice.didInstall(.glm)
        XCTAssertEqual(choice.retry, .glm)
        choice.selectPrimary(.glm)
        XCTAssertEqual(choice.retry, .qwen)
        choice.selectPrimary(.qwen4B)
        XCTAssertEqual(choice.primary, .glm, "An absent model cannot be selected")
        choice.didInstall(.qwen4B)
        choice.selectRetry(.qwen4B)
        let restored = ModelSelection(defaults: defaults, installed: ModelStore.Model.allCases)
        XCTAssertEqual(restored.primary, .glm)
        XCTAssertEqual(restored.retry, .qwen4B)
        choice.selectRetry(.glm)
        choice.selectPrimary(.qwen)
        XCTAssertEqual(choice.retry, .qwen, "Same-model retry should follow the primary model")
        let missing = ModelSelection(defaults: defaults, installed: [.glmBF16])
        XCTAssertEqual(missing.primary, .glmBF16)
        XCTAssertEqual(missing.retry, .glmBF16)
    }

    func testModelCatalogAndPreviousSettings() throws {
        let models = ModelStore.Model.allCases
        XCTAssertEqual(Set(models.map(\.slug)).count, models.count)
        XCTAssertEqual(Set(models.map { ModelStore(model: $0).directory }).count, models.count)
        XCTAssertTrue(models.allSatisfy { $0.revision.count == 40 })
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "useSecondReader")
        let choice = ModelSelection(defaults: defaults, installed: models)
        XCTAssertEqual(choice.primary, .paddle)
        XCTAssertEqual(choice.retry, .paddle)
    }

    func testRemovingModelsPreservesValidChoicesAndReplacesMissingOnes() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var models = ModelSelection(defaults: defaults, installed: ModelStore.Model.allCases)
        models.selectPrimary(.glm)
        models.selectRetry(.qwen)
        models.didRemove(.glmBF16)
        models.didRemove(.glmBF16)
        XCTAssertEqual(models.primary, .glm)
        XCTAssertEqual(models.retry, .qwen)
        models.didRemove(.glm)
        XCTAssertEqual(models.primary, .paddle)
        XCTAssertEqual(models.retry, .qwen)
        models.didRemove(.qwen)
        XCTAssertEqual(models.retry, .qwen4B, "Prefer another family before changing precision")
        let restored = ModelSelection(defaults: defaults, installed: models.installed)
        XCTAssertEqual(restored.primary, .paddle)
        XCTAssertEqual(restored.retry, .qwen4B)
        XCTAssertEqual(defaults.string(forKey: "primaryModel"), restored.primary.slug)
        XCTAssertEqual(defaults.string(forKey: "retryModel"), restored.retry.slug)
        models.selectRetry(.paddleBF16)
        models.didRemove(.paddle)
        XCTAssertEqual(models.primary, .paddleBF16)
        XCTAssertEqual(models.retry, .qwen4B, "A distinct retry remains distinct after promotion")
    }

    func testExplicitSameModelRetrySurvivesRemovalAndReinstall() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var models = ModelSelection(defaults: defaults, installed: ModelSelection.defaultModels)
        models.selectRetry(.paddle)
        models.didRemove(.paddle)
        XCTAssertEqual(models.primary, .paddleBF16)
        XCTAssertEqual(models.retry, .paddleBF16)
        var restored = ModelSelection(defaults: defaults, installed: models.installed)
        restored.didInstall(.paddle)
        XCTAssertEqual(restored.primary, .paddleBF16)
        XCTAssertEqual(restored.retry, .paddleBF16)
    }

    func testRemovingLastModelClearsChoicesAndAllowsFreshInstalls() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var models = ModelSelection(defaults: defaults, installed: ModelSelection.defaultModels)
        models.selectPrimary(.paddleBF16)
        models.didRemove(.paddleBF16)
        XCTAssertEqual(models.primary, .paddle)
        XCTAssertEqual(models.retry, .paddle)
        models.didInstall(.paddleBF16)
        XCTAssertEqual(models.retry, .paddleBF16)
        models.didRemove(.paddle)
        models.didRemove(.paddleBF16)
        XCTAssertTrue(models.installed.isEmpty)
        XCTAssertEqual(models.primary, .preferred)
        XCTAssertEqual(models.retry, .preferred)
        XCTAssertNil(defaults.object(forKey: "primaryModel"))
        XCTAssertNil(defaults.object(forKey: "retryModel"))
        var restored = ModelSelection(defaults: defaults, installed: [])
        restored.didInstall(.qwen)
        restored.didInstall(.paddle)
        XCTAssertEqual(restored.primary, .qwen)
        XCTAssertEqual(restored.retry, .paddle)
    }

    func testRestoreDefaultModelsRequiresBothDownloadsAndKeepsOtherWeights() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ModelSelection.defaultModels, [.paddle, .paddleBF16])
        XCTAssertEqual(Array(ModelStore.Model.allCases.prefix(2)), ModelSelection.defaultModels)
        var models = ModelSelection(defaults: defaults, installed: [.glm, .paddle])
        models.selectPrimary(.glm)
        models.restoreDefaults()
        XCTAssertEqual(models.primary, .glm)
        XCTAssertEqual(models.retry, .paddle)
        models.didInstall(.paddleBF16)
        models.restoreDefaults()
        XCTAssertEqual(models.installed, [.paddle, .paddleBF16, .glm])
        XCTAssertEqual(models.primary, .paddle)
        XCTAssertEqual(models.retry, .paddleBF16)
        let restored = ModelSelection(defaults: defaults, installed: models.installed)
        XCTAssertEqual(restored.primary, .paddle)
        XCTAssertEqual(restored.retry, .paddleBF16)
    }

    @MainActor
    func testOfflinePreviewAndInvalidSyntax() async throws {
        let renderer = FormulaRenderer()
        let result = try await renderer.render(#"\int_0^1 x^2(1-x)^3\,dx=\frac{1}{60}"#)
        XCTAssertTrue(result.mathML.contains("<mfrac>"))
        let image = try ImagePreprocessor.read(fixtures.appending(path: "integral.png"))
        let score = try XCTUnwrap(VisualVerifier.similarity(source: image, rendered: result.ink))
        XCTAssertGreaterThan(score, 0.80)
        do {
            _ = try await renderer.render(#"\frac{"#)
            XCTFail("An incomplete fraction must not pass KaTeX validation")
        } catch PreviewError.invalid {}
    }

    @MainActor
    func testClipboardFormats() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let workspace = Workspace(clipboard: board, defaults: preferences)
        workspace.restore("a^2")
        workspace.chooseFormat(.display)
        workspace.copy()
        XCTAssertEqual(board.string(forType: .string), "$$\na^2\n$$")
        workspace.edit("b_3")
        workspace.chooseFormat(.inline)
        workspace.copy()
        XCTAssertEqual(board.string(forType: .string), "$b_3$")
        workspace.chooseFormat(.latex)
        workspace.copy()
        XCTAssertEqual(board.string(forType: .string), "b_3")
    }

    @MainActor
    func testRecognitionToPrivateClipboard() async throws {
        try XCTSkipUnless(ModelStore(model: .glm).installed, "Download GLM-OCR for the integration test.")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set("glm", forKey: "primaryModel")
        let model = Workspace(clipboard: board, defaults: preferences)
        func finish() async throws {
            for _ in 0..<600 {
                if model.job == nil { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            model.cancelJob()
            XCTFail("Recognition timed out")
        }
        let warmup = try ImagePreprocessor.read(fixtures.appending(path: "warmup.png"))
        model.recognize(warmup)
        try await finish()
        XCTAssertNil(model.error)
        XCTAssertTrue(model.latex.contains("25"), model.latex)
        XCTAssertTrue(model.copied, model.warning ?? "No result copied")
        XCTAssertEqual(board.string(forType: .string), model.latex)
        XCTAssertNotNil(model.preview)
        let dark = try ImagePreprocessor.read(fixtures.appending(path: "dark-integral.png"))
        model.recognize(dark)
        board.clearContents()
        board.setString("Newer content", forType: .string)
        try await finish()
        XCTAssertNil(model.error)
        XCTAssertTrue(model.latex.contains(#"\int"#), model.latex)
        XCTAssertTrue(model.latex.contains(#"\frac{1}{60}"#), model.latex)
        XCTAssertEqual(board.string(forType: .string), "Newer content")
        model.copy(mathML: true)
        XCTAssertTrue(board.string(forType: .string)?.contains("<math") == true)
    }
}

extension AppTests {
    func testPaddleModelChoices() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let installed: [ModelStore.Model] = [.paddle, .paddleBF16, .qwen]
        var choice = ModelSelection(defaults: defaults, installed: installed)
        XCTAssertEqual(choice.primary.slug, "paddle")
        XCTAssertEqual(choice.retry, .qwen, "Prefer a different model family by default")
        choice.selectRetry(.paddleBF16)
        XCTAssertEqual(choice.retry.slug, "paddle-bf16")
        choice.selectPrimary(.paddleBF16)
        let restored = ModelSelection(defaults: defaults, installed: installed)
        XCTAssertEqual(restored.primary, .paddleBF16)
        XCTAssertEqual(restored.retry, .paddle)
        XCTAssertFalse(restored.primary.prefersDetailed)
    }

    func testPaddleResizeAndImagePositions() throws {
        for (w, h) in [(5, 9), (238, 98), (702, 140), (4088, 4000), (1024, 4096)] {
            let size = try PaddleInput.size(width: w, height: h)
            XCTAssertEqual(size.width % 28, 0)
            XCTAssertEqual(size.height % 28, 0)
            XCTAssertTrue((112_896...1_003_520).contains(size.width * size.height))
        }
        XCTAssertThrowsError(try PaddleInput.size(width: 0, height: 20))
        XCTAssertThrowsError(try PaddleInput.size(width: 201, height: 1))

        let positions = PaddleModel.promptPositions(rows: 2, columns: 3)
        let start = PaddleVocabulary.prefix.count
        XCTAssertEqual(positions.count, start + 6 + PaddleVocabulary.suffix.count)
        XCTAssertEqual(positions[start - 1], SIMD3(repeating: start - 1))
        XCTAssertEqual(positions[start + 2], SIMD3(start, start, start + 2))
        XCTAssertEqual(positions[start + 3], SIMD3(start, start + 1, start))
        XCTAssertEqual(positions[start + 6], SIMD3(repeating: start + 3))
    }

    func testPaddleVocabulary() throws {
        let store = ModelStore(model: .paddle)
        try XCTSkipUnless(store.installed, "Install PaddleOCR-VL 1.8 8-bit for the tokenizer test.")
        let vocabulary = try PaddleVocabulary(directory: store.directory)
        XCTAssertEqual(try vocabulary.decode([59352, 93514, 23, 13 + 0xcf, 13 + 0x80]), "Formula Recognition\nπ")
        XCTAssertEqual(try vocabulary.decode([8066]), try vocabulary.decode([97020]))
        XCTAssertThrowsError(try vocabulary.decode([13 + 0xcf]))
        XCTAssertThrowsError(try vocabulary.decode([100273]))
        XCTAssertThrowsError(try vocabulary.decode([103424]))
    }

    @MainActor
    func testPaddleFirstReadAndBF16Retry() async throws {
        try XCTSkipUnless(ModelStore(model: .paddle).installed && ModelStore(model: .paddleBF16).installed,
                          "Install both PaddleOCR-VL models for the precision switch test.")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = Workspace(clipboard: board, defaults: defaults)
        workspace.selectPrimary(.paddle)
        workspace.selectRetry(.paddleBF16)
        workspace.autoRetry = false
        let image = try ImagePreprocessor.read(fixtures.appending(path: "dark-integral.png"))
        for retry in [false, true] {
            board.clearContents()
            board.setString("keep", forType: .string)
            workspace.recognize(image, retry: retry)
            for _ in 0..<600 {
                if workspace.job == nil { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertNil(workspace.job)
            XCTAssertNil(workspace.error)
            XCTAssertNil(workspace.warning)
            XCTAssertNotNil(workspace.preview)
            let expected: ModelStore.Model = retry ? .paddleBF16 : .paddle
            XCTAssertEqual(workspace.readerName, expected.title)
            XCTAssertTrue(workspace.latex.contains(#"\int"#), workspace.latex)
            XCTAssertTrue(workspace.latex.contains(#"\frac{1}{60}"#), workspace.latex)
            XCTAssertEqual(board.string(forType: .string), retry ? "keep" : workspace.latex)
        }
    }

    @MainActor
    func testFixturePreview() async throws {
        let data = try Data(contentsOf: fixtures.deletingLastPathComponent().appending(path: "cases.json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        let renderer = FormulaRenderer()
        for (name, fixture) in cases {
            let source = try ImagePreprocessor.read(fixtures.appending(path: name + ".png"))
            let latex = try XCTUnwrap(fixture["latex"] as? String)
            let rendered = try await renderer.render(latex)
            let similarity = try XCTUnwrap(VisualVerifier.similarity(source: source, rendered: rendered.ink))
            XCTAssertGreaterThan(similarity, 0.70, name)
        }
    }
}

extension AppTests {
    @MainActor
    func testOptionalSecondReader() async throws {
        let store = ModelStore(model: .qwen)
        try XCTSkipUnless(store.installed && ModelStore().installed, "Both local models are required.")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let model = Workspace(clipboard: board, defaults: preferences)
        model.selectRetry(.qwen)
        let image = try ImagePreprocessor.read(fixtures.appending(path: "warmup.png"))
        board.setString("keep", forType: .string)
        model.recognize(image, retry: true)
        for _ in 0..<600 {
            if model.job == nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(model.job)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.readerName, ModelStore.Model.qwen.title)
        XCTAssertTrue(model.latex.contains("25"), model.latex)
        XCTAssertNotNil(model.preview)
        XCTAssertEqual(board.string(forType: .string), "keep")
    }

    @MainActor
    func testAutomaticRetryOnlyReplacesWarningsWithCleanResults() {
        func result(_ latex: String, _ warning: String? = nil) -> Workspace.Candidate {
            .init(latex: latex, preview: nil, warning: warning, reader: .glm)
        }
        let primary = result("a")
        XCTAssertFalse(result("b").preferred(over: primary))
        XCTAssertFalse(result("b}", "Unbalanced").preferred(over: primary))
        XCTAssertTrue(primary.preferred(over: result("b}", "Unbalanced")))
        XCTAssertFalse(result("b}", "Unbalanced").preferred(over: result("c}", "Unbalanced")))
        XCTAssertTrue(Workspace.needsSecondRead(result("x^{2", "Unbalanced")))
    }
}

extension AppTests {
    func testResultPlacementPrefersClearSpaceOnTheCaptureDisplay() {
        let screen = CGRect(x: -1440, y: -340, width: 1440, height: 900)
        let size = CGSize(width: 536, height: 386)
        for selection in [CGRect(x: -1400, y: 240, width: 260, height: 70),
                          CGRect(x: -380, y: -320, width: 320, height: 80),
                          CGRect(x: -1300, y: 400, width: 1100, height: 80),
                          CGRect(x: -1300, y: -260, width: 1100, height: 80)] {
            let result = ResultPlacement.frame(for: selection, size: size, visible: screen)
            XCTAssertTrue(screen.contains(result))
            XCTAssertFalse(selection.intersects(result))
        }
        XCTAssertTrue(screen.contains(ResultPlacement.frame(for: screen, size: size, visible: screen)))
    }

    @MainActor
    func testFormatSwitchRespectsNewerClipboardItem() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let workspace = Workspace(clipboard: board, defaults: prefs)
        workspace.restore("x^2")
        workspace.copy()
        workspace.chooseFormat(.inline)
        XCTAssertEqual(board.string(forType: .string), "$x^2$")
        board.clearContents()
        board.setString("another app", forType: .string)
        workspace.chooseFormat(.display)
        XCTAssertFalse(workspace.copied)
        XCTAssertEqual(board.string(forType: .string), "another app")
    }

    @MainActor
    func testPlainTextAvoidsSlowSecondRead() {
        let text = Workspace.Candidate(latex: #"\begin{array}{l}OCRTests:[test]\\:[LatexOCRTests]\\\end{array}"#,
                                       preview: nil, warning: "Check result", reader: .glm)
        let math = Workspace.Candidate(latex: #"a=b+c"#, preview: nil, warning: nil, reader: .glm)
        XCTAssertFalse(Workspace.needsSecondRead(text))
        XCTAssertFalse(Workspace.needsSecondRead(math))
    }

    @MainActor
    func testDismissalOnlyForSuccessfulCaptureAndCancelDiscardsUnfinishedRead() async throws {
        try XCTSkipUnless(ModelStore().installed, "Install PaddleOCR to exercise capture completion")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = Workspace(clipboard: board, defaults: prefs)
        let sample = try ImagePreprocessor.read(fixtures.appending(path: "warmup.png"))
        var dismissCount = 0
        model.didCopyCapture = { dismissCount += 1 }
        model.hideAfterCopy = true
        model.recognize(sample, fromCapture: true)
        model.cancelJob()
        XCTAssertNil(model.source)
        XCTAssertNil(model.job)
        XCTAssertEqual(dismissCount, 0)
        model.recognize(sample, fromCapture: true)
        for _ in 0..<600 {
            if model.job == nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(model.error)
        XCTAssertEqual(dismissCount, 1)
        XCTAssertEqual(board.string(forType: .string), model.latex)
        XCTAssertTrue(model.canExport)
        model.edit("b")
        XCTAssertFalse(model.canExport)
        XCTAssertFalse(model.copied)
    }
}
