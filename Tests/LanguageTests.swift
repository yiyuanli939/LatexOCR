import AppKit
import XCTest
@testable import LatexOCR

final class LanguageTests: XCTestCase {
    func testPreferredLanguageOrder() {
        XCTAssertTrue(AppLanguage.system.usesChinese(preferred: ["fr-FR", "zh-Hans-CN", "en-US"]))
        XCTAssertTrue(AppLanguage.system.usesChinese(preferred: ["zh-Hant-TW", "en-US"]))
        XCTAssertFalse(AppLanguage.system.usesChinese(preferred: ["en-GB", "zh-CN"]))
        XCTAssertFalse(AppLanguage.system.usesChinese(preferred: []))
        XCTAssertTrue(AppLanguage.chinese.usesChinese(preferred: ["en-US"]))
        XCTAssertFalse(AppLanguage.english.usesChinese(preferred: ["zh-CN"]))
    }

    @MainActor
    func testLiveSwitchPreservesFormulaAndCopySettings() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let board = NSPasteboard.withUniqueName()
        let original: AppLanguage = AppLanguage.isChinese ? .chinese : .english
        defer {
            original.activate()
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: name)
        }
        defaults.set("unknown", forKey: "interfaceLanguage")
        let workspace = Workspace(clipboard: board, defaults: defaults)
        XCTAssertEqual(workspace.language, .system)
        var changes = 0
        workspace.languageChanged = { changes += 1 }
        workspace.language = .english
        let notion = CopyApp(id: "notion.id", name: "Notion")
        workspace.setRule(.display, for: notion)
        workspace.applicationActivated(notion)
        workspace.restore(#"\frac{1}{"#)
        for _ in 0..<120 where workspace.warning == nil { try await Task.sleep(for: .milliseconds(50)) }
        let warning = try XCTUnwrap(workspace.warning)
        if workspace.ready {
            workspace.pasteImage()
            XCTAssertEqual(workspace.error, "Copy an image to the clipboard first.")
        }
        let stamp = board.changeCount
        workspace.language = .chinese
        workspace.language = .chinese
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(workspace.latex, #"\frac{1}{"#)
        XCTAssertEqual(board.changeCount, stamp)
        XCTAssertNotEqual(try XCTUnwrap(workspace.warning), warning)
        if workspace.ready { XCTAssertEqual(workspace.error, "请先复制一张图像。") }
        let reopened = Workspace(clipboard: board, defaults: defaults)
        XCTAssertEqual(reopened.language, .chinese)
        XCTAssertEqual(reopened.smartCopy.format(for: notion), .display)
        workspace.language = .english
        XCTAssertEqual(workspace.warning, warning)
        XCTAssertEqual(workspace.format, .display)
    }
}
