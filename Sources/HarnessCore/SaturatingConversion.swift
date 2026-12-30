// `UInt64(x)` ends the app when a floating-point x is NaN, infinite or does not fit. These conversions do not: NaN gives 0, a
// value outside the type gives the nearest one the type has. Inside the range the result is the same as `UInt64(x)`. For
// integers use the standard `init(clamping:)`.

extension Int {
    init(saturating value: Double) {
        self = Int(exactly: value.rounded(.towardZero)) ?? (value > 0 ? .max : value < 0 ? .min : 0)
    }

    init(saturating value: Float) {
        self.init(saturating: Double(value))
    }
}

extension UInt64 {
    init(saturating value: Double) {
        self = UInt64(exactly: value.rounded(.towardZero)) ?? (value > 0 ? .max : 0)
    }
}
