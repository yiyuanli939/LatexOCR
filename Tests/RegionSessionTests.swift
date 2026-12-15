import AppKit
import XCTest
@testable import LatexOCR

/// Exercise the session with synthetic permissions and images, without
/// opening a panel or asking the system for access to the screen.
final class RegionSessionTests: XCTestCase {
    func testDragThresholdMatchesCropThresholdBeforeRounding() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        for size in [CGSize.zero, CGSize(width: 3.99, height: 20),
                     CGSize(width: 20, height: 3.99), CGSize(width: 4, height: 4)] {
            let rect = CGRect(origin: CGPoint(x: 1, y: 1), size: size)
            let crop = CaptureRegion(displayID: 1, screenFrame: bounds, selection: rect)
            XCTAssertEqual(CaptureRegion.isValidDrag(rect), size.width >= 4 && size.height >= 4)
            XCTAssertEqual(CaptureRegion.isValidDrag(rect), crop != nil)
        }
    }

    @MainActor
    func testCancellationDuringPermissionCheckDoesNotStartSelection() async throws {
        let events = NotificationCenter()
        let capture = RegionCapture(displayEvents: events, workspaceEvents: events)
        let result = try await capture.select(access: {
            capture.cancel()
            return true
        }, prepare: {
            XCTFail("Cancelled permission check must not enumerate screens")
            throw CaptureError.displayUnavailable
        }, choose: { finish in
            XCTFail("Cancelled permission check must not open panels")
            finish(nil)
        })
        XCTAssertNil(result)
    }

    @MainActor
    func testImmediateDismissalSkipsQueuedMetadataRequest() async throws {
        let events = NotificationCenter()
        let capture = RegionCapture(displayEvents: events, workspaceEvents: events)
        for cancelTask in [false, true] {
            let task = Task { @MainActor in
                try await capture.select(access: { true }, prepare: {
                    XCTFail("A dismissed selector must not begin a pending system call")
                    throw CaptureError.displayUnavailable
                }, choose: { finish in
                    if cancelTask {
                        withUnsafeCurrentTask { $0?.cancel() }
                    } else {
                        finish(nil)
                    }
                })
            }
            let result = try await task.value
            XCTAssertNil(result)
            await Task.yield()
            XCTAssertNil(capture.lastScreenRect)
        }
    }

    @MainActor
    func testLateMetadataErrorCannotDismissReplacement() async throws {
        let events = NotificationCenter()
        let capture = RegionCapture(displayEvents: events, workspaceEvents: events)
        let region = try XCTUnwrap(CaptureRegion(displayID: 1,
            screenFrame: CGRect(x: 0, y: 0, width: 200, height: 100),
            selection: CGRect(x: 20, y: 20, width: 40, height: 24)))
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 24, bitsPerComponent: 8,
                                              bytesPerRow: 40, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let image = try XCTUnwrap(context.makeImage())
        let started = expectation(description: "First enumeration started")
        let failed = expectation(description: "First enumeration returned a late error")
        var pending: CheckedContinuation<Void, Never>?
        let first = Task { @MainActor in
            try await capture.select(access: { true }, prepare: {
                await withCheckedContinuation { continuation in
                    pending = continuation
                    started.fulfill()
                }
                failed.fulfill()
                throw CaptureError.displayUnavailable
            }, choose: { _ in })
        }
        await fulfillment(of: [started], timeout: 2)
        let result = try await capture.select(access: { true }, prepare: {
            pending?.resume()
            await self.fulfillment(of: [failed], timeout: 2)
            return { _ in image }
        }, choose: { finish in finish(region) })
        let previous = try await first.value
        XCTAssertNil(previous)
        XCTAssertTrue(result === image)
        XCTAssertEqual(capture.lastScreenRect, region.screenRect)
    }
}
