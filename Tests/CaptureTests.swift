import XCTest
import ScreenCaptureKit
@testable import LatexOCR

final class CaptureTests: XCTestCase {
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
}
