import AppKit
import XCTest
import ScreenCaptureKit
@testable import LatexOCR

final class CaptureTests: XCTestCase {
    @MainActor
    func testShortcutGateAcceptsFirstPressAndDoesNotExtendTheIntervalForDuplicates() {
        let gate = CaptureShortcutGate()
        let start = ContinuousClock.Instant.now
        XCTAssertTrue(gate.shouldTrigger(at: start))
        XCTAssertFalse(gate.shouldTrigger(at: start))
        XCTAssertFalse(gate.shouldTrigger(at: start + .milliseconds(119)))
        XCTAssertTrue(gate.shouldTrigger(at: start + .milliseconds(120)))
        XCTAssertFalse(gate.shouldTrigger(at: start + .milliseconds(125)))
        XCTAssertTrue(gate.shouldTrigger(at: start + .milliseconds(300)))
    }

    @MainActor
    func testWorkspaceMinimizeButtonAndSystemCommandsShareOneAction() throws {
        let panel = WorkspacePanel()
        XCTAssertTrue(panel.styleMask.contains([.titled, .closable, .miniaturizable, .fullSizeContentView]))
        XCTAssertTrue(panel.styleMask.contains(.resizable))
        XCTAssertEqual(panel.contentMinSize, WorkspaceView.minimumSize)
        XCTAssertEqual(panel.contentView?.bounds.size, WorkspaceView.size)
        let button = try XCTUnwrap(panel.standardWindowButton(.miniaturizeButton))
        XCTAssertTrue(button.isEnabled)
        XCTAssertTrue(button.target === panel)
        var calls = 0
        panel.onMinimize = { calls += 1 }
        XCTAssertTrue(button.sendAction(button.action, to: button.target))
        XCTAssertEqual(calls, 1)
        panel.performMiniaturize(nil)
        XCTAssertEqual(calls, 2)
        panel.miniaturize(nil)
        XCTAssertEqual(calls, 3)
        XCTAssertFalse(panel.isMiniaturized)
    }

    @MainActor
    func testUserSizeSurvivesTemporaryScreenFitAndResetsAcrossLaunches() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let panel = WorkspacePanel(sizeDefaults: defaults)
        let custom = CGSize(width: 738, height: 515)
        panel.setContentSize(custom)
        panel.rememberUserSize()
        XCTAssertEqual(panel.preferredSize, custom)

        let visible = CGRect(x: -600, y: 0, width: 600, height: 420)
        panel.setFrame(ResultPlacement.fitting(panel.frame, in: visible), display: false)
        XCTAssertEqual(panel.preferredSize, custom)
        let reopened = WorkspacePanel(sizeDefaults: defaults)
        XCTAssertEqual(reopened.preferredSize, custom)
        reopened.restoreDefaultSize()
        XCTAssertEqual(reopened.frame.size, WorkspaceView.size)
        XCTAssertEqual(WorkspacePanel(sizeDefaults: defaults).preferredSize, WorkspaceView.size)
    }

    func testResultPlacementFitsSmallerScreenAndKeepsSizeWhenOnlyMarginsAreTight() {
        let visible = CGRect(x: -820, y: 52, width: 820, height: 560)
        let crop = CGRect(x: -242, y: 251, width: 128, height: 90)
        for size in [CGSize(width: 812, height: 559), CGSize(width: 1000, height: 390),
                     CGSize(width: 590, height: 900), CGSize(width: 1280, height: 800)] {
            let result = ResultPlacement.frame(for: crop, size: size, visible: visible)
            XCTAssertTrue(visible.contains(result))
            XCTAssertEqual(result.width, min(size.width, visible.width))
            XCTAssertEqual(result.height, min(size.height, visible.height))
        }
    }

    @MainActor
    func testWorkspaceMinimizeHidesWithoutClosingOrUsingTheDock() {
        let panel = WorkspacePanel()
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: panel, queue: nil
        ) { _ in XCTFail("Minimizing must not close the workspace") }
        defer {
            NotificationCenter.default.removeObserver(observer)
            panel.orderOut(nil)
        }
        panel.orderFront(nil)
        XCTAssertTrue(panel.isVisible)
        panel.performMiniaturize(nil)
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.isMiniaturized)
    }

    @MainActor
    func testWorkspaceMinimizeHintUpdatesWithoutRecreatingThePanel() throws {
        let original: AppLanguage = AppLanguage.isChinese ? .chinese : .english
        defer { original.activate() }
        AppLanguage.english.activate()
        let panel = WorkspacePanel()
        let button = try XCTUnwrap(panel.standardWindowButton(.miniaturizeButton))
        XCTAssertEqual(button.toolTip, "Minimize to Menu Bar")
        AppLanguage.chinese.activate()
        panel.refreshLanguage()
        XCTAssertEqual(button.toolTip, "最小化到菜单栏")
    }

    @MainActor
    func testPanelShortcutRespectsCustomBindingRecorderAndKeyUp() throws {
        func key(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [.control, .command],
                                            timestamp: 0, windowNumber: 0, context: nil, characters: "m",
                                            charactersIgnoringModifiers: "m", isARepeat: false, keyCode: 46))
        }
        let down = try key(.keyDown)
        XCTAssertTrue(CaptureKeyPanel.matches(down, shortcut: .init(.m, modifiers: [.control, .command]),
                                              inFieldEditor: false))
        XCTAssertFalse(CaptureKeyPanel.matches(down, shortcut: .init(.m, modifiers: [.control, .command]),
                                               inFieldEditor: true))
        XCTAssertFalse(CaptureKeyPanel.matches(down, shortcut: .init(.k, modifiers: [.control, .command]),
                                               inFieldEditor: false))
        XCTAssertFalse(CaptureKeyPanel.matches(down, shortcut: nil, inFieldEditor: false))
        XCTAssertFalse(CaptureKeyPanel.matches(try key(.keyUp), shortcut: .init(.m, modifiers: [.control, .command]),
                                               inFieldEditor: false))
    }

    func testSelectionUsesTheChosenDisplaysOrigin() throws {
        // Same region on screens to the left, above, and below the main screen.
        for offset in [CGPoint(x: -1440, y: 100), CGPoint(x: 50, y: 900), CGPoint(x: 0, y: -900)] {
            let screen = CGRect(origin: offset, size: CGSize(width: 1440, height: 900))
            let selection = CGRect(x: offset.x + 30, y: offset.y + 700, width: 110, height: 80)
            let region = try XCTUnwrap(CaptureRegion(displayID: 7, screenFrame: screen, selection: selection))
            XCTAssertEqual(region.displayID, 7)
            XCTAssertEqual(region.sourceRect, CGRect(x: 30, y: 120, width: 110, height: 80))
            XCTAssertEqual(region.screenRect, selection)
        }
    }

    func testReverseDragClampsAtEdgesAndRoundsOut() throws {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let selection = CGRect(x: 50.25, y: 820, width: -100, height: -80.25)
        let region = try XCTUnwrap(CaptureRegion(displayID: 1, screenFrame: screen, selection: selection))
        XCTAssertEqual(region.sourceRect, CGRect(x: 0, y: 0, width: 51, height: 61))
        XCTAssertEqual(region.screenRect, CGRect(x: 0, y: 739, width: 51, height: 61))
    }

    func testAccidentalClicksAndOutsideDragsCancel() {
        let screen = CGRect(x: 0, y: 0, width: 100, height: 100)
        for rect in [CGRect.zero, CGRect(x: 10, y: 90, width: 2, height: 8),
                     CGRect(x: 110, y: 40, width: 12, height: 24)] {
            XCTAssertNil(CaptureRegion(displayID: 1, screenFrame: screen, selection: rect))
        }
    }

    func testOnlyOutputSizeUsesRetinaScale() throws {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let selection = CGRect(x: 58, y: 44, width: 201, height: 60)
        let region = try XCTUnwrap(CaptureRegion(displayID: 1, screenFrame: screen, selection: selection))
        for scale in [1, 2] {
            let config = region.configuration(scale: CGFloat(scale))
            XCTAssertEqual(config.sourceRect, CGRect(x: 58, y: 696, width: 201, height: 60))
            XCTAssertEqual(config.width, 201 * scale)
            XCTAssertEqual(config.height, 60 * scale)
            XCTAssertFalse(config.showsCursor)
        }
    }

    func testPixelReadoutMatchesFractionalDragOnSecondaryDisplay() throws {
        let screen = CGRect(x: -1920, y: 50, width: 1920, height: 1080)
        let drag = CGRect(x: 19.5, y: 483.75, width: 98.75, height: 48.5)
        let global = drag.offsetBy(dx: screen.minX, dy: screen.minY)
        let region = try XCTUnwrap(CaptureRegion(displayID: 2, screenFrame: screen, selection: global))
        let config = region.configuration(scale: 2)
        let size = CaptureRegion.pixelSize(of: drag, scale: 2)
        XCTAssertEqual(size, CGSize(width: 200, height: 100))
        XCTAssertEqual(config.width, Int(size.width))
        XCTAssertEqual(config.height, Int(size.height))
        XCTAssertEqual(region.screenRect, global.integral)
    }

    func testFractionalDisplayOriginAndMalformedCoordinates() throws {
        let screen = CGRect(x: -899.5, y: -720.25, width: 900, height: 720)
        let local = CGRect(x: 1.5, y: 1.25, width: 905, height: 735)
        let crop = local.offsetBy(dx: screen.minX, dy: screen.minY)
        let region = try XCTUnwrap(CaptureRegion(displayID: 9, screenFrame: screen, selection: crop))
        XCTAssertTrue(screen.contains(region.screenRect))
        XCTAssertEqual(region.sourceRect, CGRect(x: 1, y: 0, width: 899, height: 719))
        XCTAssertNil(CaptureRegion(displayID: 1, screenFrame: screen, selection: .infinite))
        XCTAssertNil(CaptureRegion(displayID: 1, screenFrame: screen,
                                   selection: CGRect(x: CGFloat.nan, y: 1, width: 100, height: 10)))
        XCTAssertEqual(CaptureRegion.pixelSize(of: CGRect(x: 0, y: 0, width: 42, height: 23), scale: .nan),
                       CGSize(width: 42, height: 23))
    }

    func testLargeCaptureLimitsAllocationWithoutChangingSelection() throws {
        let image = CGRect(x: 20, y: 45, width: 3840, height: 2160)
        let screen = CGRect(x: 0, y: 0, width: 4096, height: 2304)
        let region = try XCTUnwrap(CaptureRegion(displayID: 3, screenFrame: screen, selection: image))
        let config = region.configuration(scale: 2)
        XCTAssertEqual(config.sourceRect.size, image.size)
        XCTAssertEqual(config.width, 4096)
        XCTAssertEqual(config.height, 2304)
        XCTAssertEqual(CaptureRegion.pixelSize(of: image, scale: 2), CGSize(width: 4096, height: 2304))
        XCTAssertEqual(CaptureRegion.pixelSize(of: image, scale: 1), image.size)
    }

    func testSmallPointerMovementOnlyRepaintsTheMovingEdges() {
        let initial = CGRect(x: 100, y: 100, width: 900, height: 600)
        let updated = CGRect(x: 100, y: 100, width: 902, height: 603)
        let strips = SelectionLayout.changedEdges(from: initial, to: updated)
        XCTAssertEqual(strips.count, 2)
        for point in [CGPoint(x: 1002, y: 99), CGPoint(x: 1002, y: 703), CGPoint(x: 99, y: 703)] {
            XCTAssertTrue(strips.contains { $0.contains(point) })
        }
        XCTAssertFalse(strips.contains { $0.contains(CGPoint(x: 500, y: 300)) })
        XCTAssertTrue(SelectionLayout.changedEdges(from: initial, to: initial).isEmpty)
        XCTAssertTrue(SelectionLayout.changedEdges(from: updated, to: nil).contains { $0.contains(updated) })
    }

    func testPixelReadoutFollowsEachMovingCorner() throws {
        let bounds = CGRect(x: 0, y: 0, width: 960, height: 600)
        let rect = CGRect(x: 200, y: 200, width: 350, height: 160)
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                let badge = try XCTUnwrap(SelectionLayout.measurementFrame(
                    size: CGSize(width: 88, height: 24), selection: rect, pointer: CGPoint(x: x, y: y), bounds: bounds
                ))
                XCTAssertEqual(badge.midX, x)
                XCTAssertTrue(bounds.contains(badge))
                XCTAssertTrue(y == rect.minY ? badge.maxY < rect.minY : badge.minY > rect.maxY)
            }
        }
    }

    func testPixelReadoutUsesSideOrHidesWhenThereIsNoSpace() throws {
        let bounds = CGRect(x: 0, y: 0, width: 960, height: 600)
        let size = CGSize(width: 88, height: 24)
        let rect = CGRect(x: 0, y: 0, width: 650, height: 600)
        let badge = try XCTUnwrap(SelectionLayout.measurementFrame(
            size: size, selection: rect, pointer: CGPoint(x: 650, y: 600), bounds: bounds
        ))
        XCTAssertTrue(bounds.contains(badge))
        XCTAssertGreaterThan(badge.minX, rect.maxX)
        XCTAssertNil(SelectionLayout.measurementFrame(size: size, selection: bounds, pointer: .zero, bounds: bounds))
    }

    @MainActor
    func testCancelledSelectionNeverRequestsScreenAccess() async throws {
        let capture = RegionCapture()
        let task = Task { @MainActor in try await capture.select() }
        task.cancel() // Still on the main actor, before the selection can start.
        let image = try await task.value
        XCTAssertNil(image)
        XCTAssertNil(capture.lastScreenRect)
    }

    private func sampleRegion() throws -> CaptureRegion {
        try XCTUnwrap(CaptureRegion(displayID: 7, screenFrame: CGRect(x: -900, y: 0, width: 900, height: 600),
                                    selection: CGRect(x: -800, y: 100, width: 200, height: 120)))
    }

    @MainActor
    func testPermissionFailuresBeforeAndAfterPreflight() async throws {
        let events = NotificationCenter()
        let capture = RegionCapture(displayEvents: events, workspaceEvents: events)
        for granted in [false, true] {
            do {
                _ = try await capture.select(access: { granted }, prepare: {
                    XCTAssertTrue(granted)
                    throw SCStreamError(.userDeclined)
                }, choose: { _ in XCTAssertTrue(granted) })
                XCTFail("A denied request must report a permission failure")
            } catch CaptureError.permissionDenied {}
            XCTAssertNil(capture.lastScreenRect)
        }
    }

    @MainActor
    func testDisplayAndSpaceChangesAfterMouseUpDiscardTheRead() async throws {
        let events = NotificationCenter()
        let capture = RegionCapture(displayEvents: events, workspaceEvents: events)
        let region = try sampleRegion()
        for name in [NSApplication.didChangeScreenParametersNotification,
                     NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            let image = try await capture.select(access: { true }, prepare: {
                return { _ in
                    events.post(name: name, object: nil)
                    throw CaptureError.displayUnavailable
                }
            }, choose: { finish in finish(region) })
            XCTAssertNil(image)
            XCTAssertNil(capture.lastScreenRect)
        }
    }

    @MainActor
    func testTimeoutAndStaleCallbacksDoNotInterruptNextRead() async throws {
        let events = NotificationCenter()
        let capture = RegionCapture(displayEvents: events, workspaceEvents: events)
        let region = try sampleRegion()
        var oldFinish: ((CaptureRegion?) -> Void)?
        do {
            _ = try await capture.select(access: { true }, prepare: {
                try await Task.sleep(for: .seconds(10))
                throw CaptureError.displayUnavailable
            }, timeout: .milliseconds(20), choose: { finish in
                oldFinish = finish
                finish(region)
            })
            XCTFail("A stalled display service should time out")
        } catch CaptureError.timedOut {}

        let context = try XCTUnwrap(CGContext(data: nil, width: 24, height: 18, bitsPerComponent: 8,
                                              bytesPerRow: 24, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let sample = try XCTUnwrap(context.makeImage())
        let result = try await capture.select(access: { true }, prepare: {
            return { _ in sample }
        }, choose: { finish in
            oldFinish?(nil)
            finish(region)
            finish(nil)
        })
        XCTAssertTrue(result === sample)
        XCTAssertEqual(capture.lastScreenRect, region.screenRect)
    }

    @MainActor
    func testCancelWhileMetadataIsSuspendedNeverStartsARead() async throws {
        let events = NotificationCenter()
        let capture = RegionCapture(displayEvents: events, workspaceEvents: events)
        let region = try sampleRegion()
        var resume: CheckedContinuation<Void, Never>?
        let started = expectation(description: "Preparing metadata")
        let task = Task { @MainActor in
            try await capture.select(access: { true }, prepare: {
                await withCheckedContinuation { continuation in
                    resume = continuation
                    started.fulfill()
                }
                return { _ in
                    XCTFail("A cancelled request must not take a screenshot")
                    throw CaptureError.displayUnavailable
                }
            }, choose: { finish in finish(region) })
        }
        await fulfillment(of: [started], timeout: 2)
        defer { resume?.resume() }
        task.cancel()
        let result = try await task.value
        XCTAssertNil(result)
        XCTAssertNil(capture.lastScreenRect)
    }
}
