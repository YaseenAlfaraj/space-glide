/// The release speed to write for the "Release speed" modes, or nil to keep
/// the native release (too slow to be a swipe, or already faster than target).
package func adjustedVelocity(_ speed: Double, target: Double) -> Double? {
    guard speed.isFinite, abs(speed) >= 0.35, abs(speed) < target else { return nil }
    return speed < 0 ? -target : target
}
