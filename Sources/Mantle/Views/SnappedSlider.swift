import SwiftUI

extension Binding where Value == Double {
    /// Rounds what the slider writes to a multiple of `step` (from the range's start).
    ///
    /// Use this instead of `Slider(…, step:)`. On macOS, `step:` draws one tick mark per
    /// step under the track; with dozens of steps (fan rpm, minutes, pixels) they smear into
    /// a jagged grey bar. Snapping the value keeps the plain, smooth track.
    func snapped(to step: Double, in range: ClosedRange<Double>) -> Binding<Double> {
        Binding(get: { wrappedValue }, set: { newValue in
            let snapped = range.lowerBound + ((newValue - range.lowerBound) / step).rounded() * step
            wrappedValue = Swift.min(Swift.max(snapped, range.lowerBound), range.upperBound)
        })
    }
}
