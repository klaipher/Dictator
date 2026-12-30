// `Int32(x)` ends the test run when a floating-point x is NaN, infinite or does not fit. These conversions do not: NaN gives 0,
// a value outside the type gives the nearest one the type has. For integers use the standard `init(clamping:)`.

extension Int {
    init(saturating value: Double) {
        self = Int(exactly: value.rounded(.towardZero)) ?? (value > 0 ? .max : value < 0 ? .min : 0)
    }
}

extension Int64 {
    init(saturating value: Double) {
        self = Int64(exactly: value.rounded(.towardZero)) ?? (value > 0 ? .max : value < 0 ? .min : 0)
    }
}

extension Int32 {
    init(saturating value: Double) {
        self = Int32(exactly: value.rounded(.towardZero)) ?? (value > 0 ? .max : value < 0 ? .min : 0)
    }
}
