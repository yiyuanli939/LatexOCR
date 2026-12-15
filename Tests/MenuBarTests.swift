import AppKit
import XCTest
@testable import LatexOCR

@MainActor
final class MenuBarTests: XCTestCase {
    #if DEBUG
    func testDebugHostHasSeparateIdentityFromInstalledApp() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "org.latexocr.LatexOCR.debug")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "LatexOCR Debug")
    }
    #endif

    func testMinimizingRetainsCurrentEditAndPreview() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let workspace = Workspace(clipboard: board)
        var hidden = 0
        workspace.hideWindow = { hidden += 1; return true }
        workspace.restore(#"\int x\,dx"#)
        let before = board.changeCount
        workspace.minimizeToMenuBar()
        for _ in 0..<120 where workspace.preview == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(hidden, 1)
        XCTAssertEqual(workspace.latex, #"\int x\,dx"#)
        XCTAssertTrue(workspace.canExport)
        workspace.windowPresented()
        XCTAssertEqual(board.changeCount, before)
    }

    func testHotkeyBeforeSelectionCanBeCancelledWithoutPromptOrModel() async throws {
        try XCTSkipUnless(ModelStore.Model.allCases.contains(where: { ModelStore(model: $0).installed }))
        let workspace = Workspace()
        var visible = true
        var restored = 0
        workspace.hideWindow = { defer { visible = false }; return visible }
        workspace.showWindow = { _ in visible = true; restored += 1 }
        workspace.minimizeToMenuBar()
        workspace.captureShortcut()
        workspace.captureShortcut()
        XCTAssertTrue(workspace.capturing)
        workspace.snip()
        XCTAssertFalse(workspace.capturing)
        await Task.yield()
        XCTAssertFalse(visible)
        XCTAssertNil(workspace.retainedReader)
        XCTAssertEqual(restored, 0)
        XCTAssertNil(workspace.error)
    }

    func testReplacingSelectionNeverRestoresOldWindow() async throws {
        let workspace = Workspace()
        try XCTSkipUnless(workspace.ready)
        var shown = 0
        workspace.hideWindow = { true }
        workspace.showWindow = { _ in shown += 1 }
        workspace.snip()
        workspace.restore("new")
        await Task.yield()
        XCTAssertEqual(shown, 0)
        XCTAssertFalse(workspace.capturing)
        XCTAssertEqual(workspace.latex, "new")
        workspace.edit("")
    }

    func testPermissionChangeDoesNotEraseOtherErrorsOrRelaunch() {
        let workspace = Workspace()
        workspace.requestRestart = { XCTFail("Never restart without a click") }
        workspace.refreshPermission { XCTFail("No notice"); return false }
        workspace.reportCaptureFailure(CaptureError.permissionDenied)
        workspace.refreshPermission { false }
        XCTAssertTrue(workspace.permissionDenied)
        workspace.refreshPermission { true }
        XCTAssertFalse(workspace.permissionDenied)
        XCTAssertNil(workspace.error)
        workspace.reportCaptureFailure(CaptureError.timedOut)
        workspace.refreshPermission { XCTFail("Unrelated error"); return true }
        XCTAssertEqual(workspace.error, CaptureError.timedOut.localizedDescription)
    }

    func testUpdateFeedIsSignedAndBoundToThisApp() throws {
        let bundle = Bundle.main
        let url = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String)
        XCTAssertEqual(url, "https://raw.githubusercontent.com/yiyuanli939/LatexOCR/main/appcast.xml")
        let key = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)
        XCTAssertEqual(Data(base64Encoded: key)?.count, 32)
        for flag in ["SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction",
                     "SUEnableAutomaticChecks", "SUAutomaticallyUpdate"] {
            XCTAssertEqual(bundle.object(forInfoDictionaryKey: flag) as? Bool, true, flag)
        }
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "SUScheduledCheckInterval") as? Int, 86400)
        XCTAssertFalse(Workspace().updates.canCheck, "No polling until AppDelegate starts the updater")
    }
}
