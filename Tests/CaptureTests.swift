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
        }
    }

    func testReverseDragClampsAtEdgesAndRoundsOut() throws {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let selection = CGRect(x: 50.25, y: 820, width: -100, height: -80.25)
        let region = try XCTUnwrap(CaptureRegion(displayID: 1, screenFrame: screen, selection: selection))
        XCTAssertEqual(region.sourceRect, CGRect(x: 0, y: 0, width: 51, height: 61))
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
}
