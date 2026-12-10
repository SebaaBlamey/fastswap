/// Index of the space one step away, or nil at the first/last space.
/// Clamping here also avoids the rubber-band bounce the Dock would otherwise play.
public func adjacentIndex(current: Int, right: Bool, count: Int) -> Int? {
    let target = current + (right ? 1 : -1)
    return (target >= 0 && target < count) ? target : nil
}

/// A real trackpad swipe carries positive progress and velocity when it travels right.
public func isRightSwipe(_ direction: Double) -> Bool {
    direction > 0
}
