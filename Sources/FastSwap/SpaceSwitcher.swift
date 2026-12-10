import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import CoreGraphics
import FastSwapCore

struct SpaceInfo {
    let ids: [UInt64]
    let currentIndex: Int
    /// Display UUID, so a prediction made on one display is never applied to another.
    let display: String?
}

final class SpaceSwitcher: ObservableObject {
    static let shared = SpaceSwitcher()

    /// Live Accessibility state, so the UI never shows a stale permission.
    @Published private(set) var isTrusted = AXIsProcessTrusted()

    private let swipe = DockSwipe(macOSMajor: Prefs.macOSMajorVersion(),
                                  naturalScrolling: Prefs.naturalScrolling,
                                  travelOverride: Prefs.travelOverride)
    private var predictedIndex: Int?
    private var predictedDisplay: String?
    private var predictedAt = Date.distantPast
    private var predictionWindow: TimeInterval { swipe.augmented ? 0.4 : 0.25 }
    var usesAugmentedPath: Bool { swipe.augmented }
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var housekeeping: Timer?

    // MARK: - Lifecycle

    func start() {
        applySystemShortcuts()
        registerHotKeys()
        if !AXIsProcessTrusted() {
            let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
        refreshPermissions()
        // One timer does the three jobs that must survive the whole session:
        // notice a grant, install the tap once trust exists, and heal a tap the
        // system disabled under load.
        housekeeping = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.refreshPermissions()
        }
    }

    func stop() {
        housekeeping?.invalidate()
        for ref in hotKeyRefs { UnregisterEventHotKey(ref) }
        hotKeyRefs = []
        // Hand the native animated shortcuts back: nothing is intercepting them now.
        setSymbolicHotKeys(enabled: true)
    }

    /// Disabling the native Ctrl+arrow shortcuts is required, or the system
    /// consumes the combo first and plays its own animation.
    func applySystemShortcuts() {
        setSymbolicHotKeys(enabled: !Prefs.keysEnabled)
    }

    // MARK: - Switching

    func switchSpace(right: Bool) {
        guard let info = spaceInfo() else {
            swipe.post(right: right)
            return
        }
        var current = info.currentIndex
        // The gesture commits asynchronously, so trust our own prediction briefly
        // and a rapid second press is not blocked by a stale "at the edge" reading.
        if let predicted = predictedIndex, predictedDisplay == info.display,
           Date().timeIntervalSince(predictedAt) < predictionWindow {
            current = predicted
        }
        guard let target = adjacentIndex(current: current, right: right, count: info.ids.count)
        else { return }
        swipe.post(right: right)
        predictedIndex = target
        predictedDisplay = info.display
        predictedAt = Date()
    }

    /// Space list for the display the switch will land on — the Dock routes a
    /// swipe to the display under the pointer, not the one holding keyboard focus.
    private func spaceInfo() -> SpaceInfo? {
        let displays = SLSCopyManagedDisplaySpaces(mainConnection)
            .takeRetainedValue() as! [[String: Any]]

        func info(_ display: [String: Any], current: UInt64) -> SpaceInfo? {
            guard let spaces = display["Spaces"] as? [[String: Any]] else { return nil }
            let ids = spaces.compactMap { ($0["id64"] as? NSNumber)?.uint64Value }
            guard let index = ids.firstIndex(of: current) else { return nil }
            return SpaceInfo(ids: ids, currentIndex: index,
                             display: display["Display Identifier"] as? String)
        }

        if displays.count > 1, let uuid = cursorDisplayUUID(),
           let display = displays.first(where: { ($0["Display Identifier"] as? String) == uuid }),
           let current = (display["Current Space"] as? [String: Any])?["id64"] as? NSNumber,
           let result = info(display, current: current.uint64Value) {
            return result
        }

        let active = SLSGetActiveSpace(mainConnection)
        for display in displays {
            if let result = info(display, current: active) { return result }
        }
        return nil
    }

    private func cursorDisplayUUID() -> String? {
        guard let location = CGEvent(source: nil)?.location else { return nil }
        var displayID = CGDirectDisplayID()
        var matched: UInt32 = 0
        guard CGGetDisplaysWithPoint(location, 1, &displayID, &matched) == .success,
              matched > 0,
              let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    // MARK: - Hotkeys

    private func registerHotKeys() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard Prefs.keysEnabled else { return noErr }
            SpaceSwitcher.shared.switchSpace(right: hotKeyID.id == 2)
            return noErr
        }, 1, &eventType, nil, nil)

        for (id, keyCode) in [(UInt32(1), UInt32(kVK_LeftArrow)),
                              (UInt32(2), UInt32(kVK_RightArrow))] {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x4653_5750), id: id) // 'FSWP'
            let status = RegisterEventHotKey(keyCode, UInt32(controlKey), hotKeyID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { hotKeyRefs.append(ref) }
        }
    }

    private func setSymbolicHotKeys(enabled: Bool) {
        // Live state only: writing defaults alone does not affect the running session.
        typealias SetHotKey = @convention(c) (Int32, Bool) -> Int32
        let framework = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        if let handle = dlopen(framework, RTLD_LAZY),
           let symbol = dlsym(handle, "SLSSetSymbolicHotKeyEnabled") {
            let set = unsafeBitCast(symbol, to: SetHotKey.self)
            _ = set(79, enabled) // move left a space, Ctrl+Left
            _ = set(81, enabled) // move right a space, Ctrl+Right
        }
        // Persisted state for future logins.
        for (hotKey, keyCode) in [(79, 123), (81, 124)] {
            let entry = "{enabled = \(enabled ? 1 : 0); value = { parameters = (65535, \(keyCode), 8650752); type = standard; };}"
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            process.arguments = ["write", "com.apple.symbolichotkeys",
                                 "AppleSymbolicHotKeys", "-dict-add",
                                 String(hotKey), entry]
            try? process.run()
            process.waitUntilExit()
        }
    }

    // MARK: - Accessibility

    private func refreshPermissions() {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted { isTrusted = trusted }
        guard trusted else { return }
        _ = installSwipeTapIfTrusted()
        if let tap = swipeTap, !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func installSwipeTapIfTrusted() -> Bool {
        guard swipeTap == nil, AXIsProcessTrusted() else { return swipeTap != nil }
        installSwipeTap()
        return swipeTap != nil
    }

    // MARK: - Swipe interception

    private func installSwipeTap() {
        guard swipeTap == nil else { return }
        let mask = (CGEventMask(1) << SwipeConstant.dockControlEvent)
            | (CGEventMask(1) << SwipeConstant.gestureEvent)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: mask,
                                          callback: swipeTapCallback,
                                          userInfo: nil)
        else {
            log("swipe event tap unavailable (Accessibility not granted)")
            return
        }
        log("swipe event tap installed")
        swipeTap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}

// MARK: - Event tap state (C callback cannot capture)

private var swipeTap: CFMachPort?
private var swipeTracking = false
private var swipeFired = false

private func resetSwipeTracking() {
    swipeTracking = false
    swipeFired = false
}

private let swipeTapCallback: CGEventTapCallBack = { _, type, event, _ in
    let pass = Unmanaged.passUnretained(event)

    if type == .tapDisabledByUserInput || type == .tapDisabledByTimeout {
        resetSwipeTracking()
        if AXIsProcessTrusted(), let tap = swipeTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return pass
    }

    let eventType = event.getIntegerValueField(SwipeField.cgsEventType)

    // Let our own synthetic events through without re-intercepting them.
    if (eventType == SwipeConstant.dockControlEvent
        || eventType == SwipeConstant.gestureEvent)
        && event.getIntegerValueField(.eventSourceUserData) == SwipeConstant.syntheticTag {
        return pass
    }

    let isHorizontalSwipe = eventType == SwipeConstant.dockControlEvent
        && event.getIntegerValueField(SwipeField.hidType) == SwipeConstant.dockSwipeHID
        && event.getIntegerValueField(SwipeField.swipeMotion) == SwipeConstant.horizontalMotion

    guard isHorizontalSwipe else {
        // Suppress companion gesture events belonging to a swipe we intercept.
        if eventType == SwipeConstant.gestureEvent && swipeTracking { return nil }
        return pass
    }

    guard Prefs.swipeEnabled else { return pass }

    switch event.getIntegerValueField(SwipeField.gesturePhase) {
    case GesturePhase.began.rawValue:
        swipeTracking = true
        swipeFired = false
        return nil
    case GesturePhase.changed.rawValue:
        if swipeTracking && !swipeFired {
            let progress = event.getDoubleValueField(SwipeField.swipeProgress)
            if progress != 0 {
                swipeFired = true
                SpaceSwitcher.shared.switchSpace(right: isRightSwipe(progress))
            }
        }
        return swipeTracking ? nil : pass
    case GesturePhase.ended.rawValue:
        let wasTracking = swipeTracking
        if swipeTracking && !swipeFired {
            let velocity = event.getDoubleValueField(SwipeField.swipeVelocityX)
            if velocity != 0 {
                SpaceSwitcher.shared.switchSpace(right: isRightSwipe(velocity))
            }
        }
        resetSwipeTracking()
        // On 27 let the real terminal event through (fields cleared) so the Dock
        // can close its native gesture state after our synthetic sequence ran.
        if SpaceSwitcher.shared.usesAugmentedPath && wasTracking {
            event.setDoubleValueField(SwipeField.swipeVelocityX, value: 0)
            event.setDoubleValueField(SwipeField.swipeVelocityY, value: 0)
            event.setDoubleValueField(SwipeField.swipeProgress, value: 0)
            return pass
        }
        return wasTracking ? nil : pass
    case GesturePhase.cancelled.rawValue:
        resetSwipeTracking()
        return nil
    default:
        return swipeTracking ? nil : pass
    }
}
