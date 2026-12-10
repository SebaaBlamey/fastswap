import CoreGraphics
import XCTest
@testable import FastSwapCore

final class DockSwipeTests: XCTestCase {
    // MARK: - IOHID payload (macOS 27)

    func testBeganPayloadLayout() throws {
        let swipe = DockSwipe(macOSMajor: 27, naturalScrolling: true)
        let event = try XCTUnwrap(swipe.dockEvent(.began, right: true))
        let payload = DockSwipe.iohidPayload(for: event)

        XCTAssertEqual(payload.count, 68)
        XCTAssertEqual(u32(payload, 24), 1)                 // event_count
        XCTAssertEqual(u32(payload, 28), 40)                // gesture record size
        XCTAssertEqual(u32(payload, 32), 23)                // fluid-touch gesture type
        XCTAssertEqual(u32(payload, 36), 1 << 24)           // phase in options
        XCTAssertEqual(u16(payload, 60), 1)                 // horizontal motion
        XCTAssertEqual(u16(payload, 62), 3)                 // dock flavor
        XCTAssertEqual(i32(payload, 64), -6553)             // right = negative progress
    }

    func testEndedPayloadCarriesVelocityRecord() throws {
        let swipe = DockSwipe(macOSMajor: 27, naturalScrolling: true)
        let event = try XCTUnwrap(swipe.dockEvent(.ended, right: true))
        let payload = DockSwipe.iohidPayload(for: event)

        XCTAssertEqual(payload.count, 96)
        XCTAssertEqual(u32(payload, 24), 2)                 // event_count
        XCTAssertEqual(u32(payload, 68), 28)                // velocity record size
        XCTAssertEqual(u32(payload, 72), 9)                 // velocity type
        XCTAssertEqual(i32(payload, 84), -655_294_464)      // -9999 fling, fixed1616
    }

    func testNaturalScrollingOffMirrorsPostedSignOn27() throws {
        let swipe = DockSwipe(macOSMajor: 27, naturalScrolling: false)
        let event = try XCTUnwrap(swipe.dockEvent(.changed, right: true))
        XCTAssertEqual(i32(DockSwipe.iohidPayload(for: event), 64), 6553)
    }

    // MARK: - Legacy path (macOS 26)

    func testLegacySequenceHasNoCompanions() throws {
        let swipe = DockSwipe(macOSMajor: 26, naturalScrolling: true)
        let events = try XCTUnwrap(swipe.sequence(right: false))
        XCTAssertEqual(events.count, 3)
        for event in events {
            XCTAssertEqual(event.getIntegerValueField(SwipeField.cgsEventType),
                           SwipeConstant.dockControlEvent)
        }
        let payload = DockSwipe.iohidPayload(for: events[0])
        XCTAssertEqual(i32(payload, 64), -6)                // 1e-4 travel, left
    }

    // MARK: - macOS 27 event pairing

    func testSequencePairsEachPhaseWithCompanion() throws {
        let swipe = DockSwipe(macOSMajor: 27, naturalScrolling: true)
        let events = try XCTUnwrap(swipe.sequence(right: true))
        XCTAssertEqual(events.count, 6)
        for index in stride(from: 1, to: events.count, by: 2) {
            XCTAssertEqual(events[index].getIntegerValueField(SwipeField.cgsEventType),
                           SwipeConstant.gestureEvent)
            XCTAssertEqual(events[index].getIntegerValueField(.eventSourceUserData),
                           SwipeConstant.syntheticTag)
        }
    }

    func testAugmentAppendsTaggedPayload() throws {
        let swipe = DockSwipe(macOSMajor: 27, naturalScrolling: true)
        let event = try XCTUnwrap(swipe.dockEvent(.began, right: true))
        let serialized = try XCTUnwrap(event.data as Data?)
        let augmented = try XCTUnwrap(DockSwipe.augmentedData(for: event))

        XCTAssertEqual(augmented.count, serialized.count + 4 + 68)
        XCTAssertEqual(Array(augmented.prefix(4)), [0, 0, 0, 2])
        XCTAssertEqual(Array(augmented.suffix(72).prefix(4)), [0x00, 0x44, 0x10, 0x6D])
        // Everything after the timestamp is deterministic.
        XCTAssertEqual(Array(augmented.suffix(60)),
                       Array(DockSwipe.iohidPayload(for: event).suffix(60)))
    }

    // MARK: - Travel override

    func testTravelOverrideSurvives() throws {
        let swipe = DockSwipe(macOSMajor: 27, naturalScrolling: true, travelOverride: 0.2)
        XCTAssertEqual(swipe.travel, 0.2)
        let event = try XCTUnwrap(swipe.dockEvent(.changed, right: false))
        XCTAssertEqual(i32(DockSwipe.iohidPayload(for: event), 64), 13107)
    }

    // MARK: - Space math

    func testAdjacentIndexClampsAtEdges() {
        XCTAssertEqual(adjacentIndex(current: 1, right: true, count: 3), 2)
        XCTAssertEqual(adjacentIndex(current: 1, right: false, count: 3), 0)
        XCTAssertNil(adjacentIndex(current: 2, right: true, count: 3))
        XCTAssertNil(adjacentIndex(current: 0, right: false, count: 3))
    }

    func testSwipeDirection() {
        XCTAssertTrue(isRightSwipe(0.65))
        XCTAssertFalse(isRightSwipe(-0.57))
        XCTAssertFalse(isRightSwipe(0))
    }

    // MARK: - Terminal-state regression: the sequence must never be partial

    func testSequenceIsCompleteOrNil() throws {
        for right in [true, false] {
            let events = try XCTUnwrap(DockSwipe(macOSMajor: 27, naturalScrolling: true)
                .sequence(right: right))
            XCTAssertEqual(events.count, 6)
            let phases = stride(from: 0, to: events.count, by: 2).map {
                events[$0].getIntegerValueField(SwipeField.gesturePhase)
            }
            XCTAssertEqual(phases, [1, 2, 4])
        }
    }
}

// MARK: - Little-endian readers

private func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
    UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
}

private func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
    UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
        | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
}

private func i32(_ bytes: [UInt8], _ offset: Int) -> Int32 {
    Int32(bitPattern: u32(bytes, offset))
}
