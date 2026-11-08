import Foundation

/// What one device says about the numbers one of its capabilities takes: the bounds and the step, in the STORED unit
/// (°C for temperatures, percent for percentages, kelvin for colour temperature). Any part may be unknown. Filled by
/// the HomeKit mapping from the characteristic's metadata (`HAPMetadata` min / max / step, ADR 0034 §6 and §9 note
/// 2026-11-07); a fixture device may carry one in `capability_ranges`. Coded as `{ "min", "max", "step" }`, each key
/// only when known.
public struct CapabilityRange: Sendable, Hashable, Codable {
    public var min: Double?
    public var max: Double?
    public var step: Double?

    public init(min: Double? = nil, max: Double? = nil, step: Double? = nil) {
        self.min = min
        self.max = max
        self.step = step
    }

    /// Nothing is known.
    public var isEmpty: Bool {
        min == nil && max == nil && step == nil
    }

    /// The step, when it is a usable positive number.
    public var usableStep: Double? {
        guard let step, step > 0, step.isFinite else { return nil }
        return step
    }

    /// `number` as the device would take it: snapped to the nearest `step` counted from `min` (else 0), a value
    /// within half a step of `max` taken as `max` (a 33.3 step reaches 100, not 99.9), then clamped to the bounds.
    /// The same rule as the HomeKit write (`HomeKitMapping.snap`, ADR 0034 §6), so a control and the device agree.
    public func snapped(_ number: Double) -> Double {
        let low = min ?? -.infinity
        let high = max ?? .infinity
        var result = number
        if let step = usableStep {
            let base = low.isFinite ? low : 0
            // Rounded to 1e-9 so a 0.1 step gives 21.3, not 21.300000000000001.
            result = ((base + ((number - base) / step).rounded() * step) * 1e9).rounded() / 1e9
            if high.isFinite, high - result < step / 2 {
                result = high
            }
        }
        return Swift.min(Swift.max(result, low), high)
    }
}
