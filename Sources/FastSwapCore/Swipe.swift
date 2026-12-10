import CoreGraphics
import Darwin
import Foundation

/// Undocumented CGEvent fields the Dock uses to carry a trackpad swipe.
public enum SwipeField {
    public static let cgsEventType = field(55)
    public static let hidType = field(110)
    public static let swipeMask = field(115)
    public static let swipeMotion = field(123)
    public static let swipeProgress = field(124)
    public static let swipePositionX = field(125)
    public static let swipePositionY = field(126)
    public static let swipeVelocityX = field(129)
    public static let swipeVelocityY = field(130)
    public static let gesturePhase = field(132)

    private static func field(_ number: UInt32) -> CGEventField {
        unsafeBitCast(number, to: CGEventField.self)
    }
}

public enum SwipeConstant {
    public static let dockControlEvent: Int64 = 30
    public static let gestureEvent: Int64 = 29
    public static let dockSwipeHID: Int64 = 23
    public static let horizontalMotion: Int64 = 1
    /// CGEvent field number that carries the raw IOHID queue blob the Dock validates on 27.
    public static let rawPayloadField: Int = 4205
    /// Tags our synthetic events so the event tap lets them back out untouched.
    public static let syntheticTag: Int64 = 0x4653_5750 // 'FSWP'
    public static let flingVelocity = 9999.0
    public static let legacyVelocity = 2000.0
}

public enum GesturePhase: Int64 {
    case began = 1, changed = 2, ended = 4, cancelled = 8
}

/// Builds the synthetic Dock swipe that moves one space.
///
/// Switching through the Dock's own pipeline keeps Mission Control, focus,
/// wallpaper and Dock state consistent; the travel left to animate is what makes
/// it look instant.
///
/// `travel` is the measured knob for blank/black landings. Near-zero travel
/// commits the switch with nothing moved, and WindowServer then sometimes never
/// composites the destination (not even its wallpaper). 0.1 still cuts in a
/// single frame (~17ms) and measured 0/40 black landings on 27.
public struct DockSwipe {
    public let augmented: Bool
    public let travel: Double
    private let postedSign: Double

    public init(macOSMajor: Int, naturalScrolling: Bool, travelOverride: Double? = nil) {
        augmented = macOSMajor >= 27
        postedSign = (macOSMajor >= 27 && !naturalScrolling) ? -1 : 1
        travel = travelOverride ?? Self.defaultTravel(augmented: augmented)
    }

    public static func defaultTravel(augmented: Bool) -> Double {
        augmented ? 0.1 : 1e-4
    }

    public func post(right: Bool) {
        guard let events = sequence(right: right) else { return }
        for event in events {
            event.post(tap: .cgSessionEventTap)
        }
    }

    /// began/changed/ended, each dock event followed by its companion gesture
    /// event on 27. Returns nil instead of a partial sequence: a truncated one
    /// leaves the Dock mid-gesture on a blank space.
    func sequence(right: Bool) -> [CGEvent]? {
        var events: [CGEvent] = []
        for phase in [GesturePhase.began, .changed, .ended] {
            guard var dock = dockEvent(phase, right: right) else { return nil }
            if augmented {
                guard let augmentedEvent = Self.augment(dock) else { return nil }
                // The serialize round-trip in augment() drops the user-data tag.
                augmentedEvent.setIntegerValueField(.eventSourceUserData,
                                                    value: SwipeConstant.syntheticTag)
                dock = augmentedEvent
                guard let companion = companionEvent() else { return nil }
                events.append(dock)
                events.append(companion)
            } else {
                events.append(dock)
            }
        }
        return events
    }

    func dockEvent(_ phase: GesturePhase, right: Bool) -> CGEvent? {
        guard let event = CGEvent(source: nil) else { return nil }
        let sign = directionSign(right)
        event.setIntegerValueField(SwipeField.cgsEventType, value: SwipeConstant.dockControlEvent)
        event.setIntegerValueField(SwipeField.hidType, value: SwipeConstant.dockSwipeHID)
        event.setIntegerValueField(SwipeField.gesturePhase, value: phase.rawValue)
        event.setIntegerValueField(SwipeField.swipeMotion, value: SwipeConstant.horizontalMotion)
        event.setDoubleValueField(SwipeField.swipeProgress, value: travel * sign)
        event.setIntegerValueField(.eventSourceUserData, value: SwipeConstant.syntheticTag)
        if augmented {
            event.setDoubleValueField(SwipeField.swipePositionX, value: 0.1)
            if phase == .ended {
                event.setDoubleValueField(SwipeField.swipeVelocityX,
                                          value: SwipeConstant.flingVelocity * sign)
            }
        } else {
            event.setDoubleValueField(SwipeField.swipeVelocityX,
                                      value: SwipeConstant.legacyVelocity * sign)
            event.setDoubleValueField(SwipeField.swipeVelocityY,
                                      value: SwipeConstant.legacyVelocity * sign)
        }
        return event
    }

    /// Measured asymmetry, do not "tidy" it: on 26 the Dock reads positive
    /// progress as a rightward swipe, on 27 it is inverted, and natural scrolling
    /// off mirrors the posted sign again on 27 only.
    private func directionSign(_ right: Bool) -> Double {
        augmented ? (right ? -1 : 1) * postedSign : (right ? 1 : -1)
    }

    private func companionEvent() -> CGEvent? {
        guard let event = CGEvent(source: nil) else { return nil }
        event.setIntegerValueField(.eventSourceUserData, value: SwipeConstant.syntheticTag)
        event.setIntegerValueField(SwipeField.cgsEventType, value: SwipeConstant.gestureEvent)
        return event
    }
}

// MARK: - macOS 27 IOHID payload

extension DockSwipe {
    static func fixed1616(_ value: Double) -> Int32 {
        let fixed = Int32(truncatingIfNeeded: Int64(value * 65536.0))
        if fixed == 0 && value != 0 { return value > 0 ? 1 : -1 }
        return fixed
    }

    /// Serialized IOHID queue the Dock validates synthetic swipes against on 27:
    /// a queue header, a fluid-touch gesture record and, on motion/end, a
    /// velocity record. Layout reverse-engineered from joshuarli/iss (ISC).
    static func iohidPayload(for event: CGEvent) -> [UInt8] {
        let phase = event.getIntegerValueField(SwipeField.gesturePhase)
        let motion = event.getIntegerValueField(SwipeField.swipeMotion)
        let progress = event.getDoubleValueField(SwipeField.swipeProgress)
        let positionX = event.getDoubleValueField(SwipeField.swipePositionX)
        let positionY = event.getDoubleValueField(SwipeField.swipePositionY)
        let velocityX = event.getDoubleValueField(SwipeField.swipeVelocityX)
        let velocityY = event.getDoubleValueField(SwipeField.swipeVelocityY)
        let mask = event.getIntegerValueField(SwipeField.swipeMask)
        // Required on 27 even when the velocities are zero on non-ended phases.
        let includeVelocity = velocityX != 0 || velocityY != 0
            || phase == GesturePhase.ended.rawValue

        var payload = [UInt8]()
        let timestamp = event.timestamp
        payload.le(timestamp != 0 ? timestamp : mach_absolute_time())
        payload.le(UInt64(0))                              // sender_id
        payload.le(UInt32(0))                              // options
        payload.le(UInt32(0))                              // attribute_length
        payload.le(UInt32(includeVelocity ? 2 : 1))        // event_count
        // IOHIDFluidTouchGestureData: 16-byte base + fields
        payload.le(UInt32(40))                             // base.size
        payload.le(UInt32(23))                             // base.type = fluid-touch gesture
        payload.le(UInt32((UInt32(truncatingIfNeeded: phase) & 0xFF) << 24)) // base.options
        payload.append(contentsOf: [0, 0, 0, 0])           // base.depth + reserved
        payload.le(fixed1616(positionX))
        payload.le(fixed1616(positionY))
        payload.le(Int32(0))                               // position_z
        payload.le(UInt32(truncatingIfNeeded: mask))       // swipe_mask
        payload.le(UInt16(truncatingIfNeeded: motion))     // gesture_motion
        payload.le(UInt16(3))                              // gesture_flavor = Dock primary
        payload.le(fixed1616(progress))                    // swipe_progress
        if includeVelocity {
            // IOHIDVelocityEventData: 16-byte base + 3 fixed velocities
            payload.le(UInt32(28))                         // base.size
            payload.le(UInt32(9))                          // base.type = velocity
            payload.le(UInt32(0))                          // base.options
            payload.append(contentsOf: [1, 0, 0, 0])       // base.depth = 1 + reserved
            payload.le(fixed1616(velocityX))
            payload.le(fixed1616(velocityY))
            payload.le(Int32(0))                           // velocity_z
        }
        return payload
    }

    /// Appends the raw IOHID payload under field 4205. The plain setters cannot
    /// write it, so the event is serialized, extended and rebuilt. Returns nil
    /// rather than a payload-less event so a partial sequence is never posted.
    static func augmentedData(for event: CGEvent) -> [UInt8]? {
        guard let serialized = event.data else { return nil }
        var bytes = [UInt8](serialized as Data)
        guard bytes.count >= 4, bytes[0] == 0, bytes[1] == 0, bytes[2] == 0, bytes[3] == 2
        else { return nil }
        let payload = iohidPayload(for: event)
        let length = payload.count
        bytes.append(UInt8((length >> 8) & 0xFF))
        bytes.append(UInt8(length & 0xFF))
        bytes.append(UInt8((SwipeConstant.rawPayloadField >> 8) & 0xFF))
        bytes.append(UInt8(SwipeConstant.rawPayloadField & 0xFF))
        bytes.append(contentsOf: payload)
        return bytes
    }

    static func augment(_ event: CGEvent) -> CGEvent? {
        guard let bytes = augmentedData(for: event) else { return nil }
        return CGEvent(withDataAllocator: nil, data: Data(bytes) as CFData)
    }
}

extension Array where Element == UInt8 {
    mutating func le(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func le(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func le(_ value: UInt64) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func le(_ value: Int32) {
        le(UInt32(bitPattern: value))
    }
}
