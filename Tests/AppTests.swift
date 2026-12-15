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
        XCTAssertEqual(choice.primary, .glm)
        XCTAssertEqual(choice.retry, .glm)
    }

    @MainActor
    func testOfflinePreviewAndInvalidSyntax() async throws {
        let renderer = FormulaRenderer()
        let result = try await renderer.render(#"\int_0^1 x^2(1-x)^3\,dx=\frac{1}{60}"#)
        XCTAssertTrue(result.mathML.contains("<mfrac>"))
        let image = try ImagePreprocessor.read(fixtures.appending(path: "integral.png"))
        let score = try XCTUnwrap(VisualVerifier.similarity(source: image, rendered: result.image))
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
        workspace.format = .display
        workspace.copy()
        XCTAssertEqual(board.string(forType: .string), "$$\na^2\n$$")
        workspace.edit("b_3")
        workspace.format = .inline
        workspace.copy()
        XCTAssertEqual(board.string(forType: .string), "$b_3$")
        workspace.format = .latex
        workspace.copy()
        XCTAssertEqual(board.string(forType: .string), "b_3")
    }

    @MainActor
    func testRecognitionToPrivateClipboard() async throws {
        try XCTSkipUnless(ModelStore().installed, "Download GLM-OCR for the integration test.")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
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
    @MainActor
    func testFixturePreview() async throws {
        let data = try Data(contentsOf: fixtures.deletingLastPathComponent().appending(path: "cases.json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        let renderer = FormulaRenderer()
        for (name, fixture) in cases {
            let source = try ImagePreprocessor.read(fixtures.appending(path: name + ".png"))
            let latex = try XCTUnwrap(fixture["latex"] as? String)
            let rendered = try await renderer.render(latex)
            let similarity = try XCTUnwrap(VisualVerifier.similarity(source: source, rendered: rendered.image))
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
    func testAutomaticRetryRanking() {
        func result(_ latex: String, _ score: Double, _ warning: String? = nil) -> Workspace.Candidate {
            .init(latex: latex, preview: nil, warning: warning, similarity: score, reader: .glm)
        }
        let primary = result("a", 0.60)
        XCTAssertFalse(result("b", 0.63).preferred(over: primary))
        XCTAssertTrue(result("b", 0.9).preferred(over: primary))
        XCTAssertFalse(result("b}", 0.99, "Unbalanced").preferred(over: primary))
        XCTAssertTrue(primary.preferred(over: result("b}", 0.9, "Unbalanced")))
    }
}
