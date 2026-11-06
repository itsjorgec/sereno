// DeviceReadingSort — how the Controls and Readings columns sort (D-80, D-86). A column sorts by its leading
// reading: first by capability (so every "On / off" groups together, in `Capability.standard` order), then by the
// value (numbers by size, booleans off before on, text in Finder order). While a Capability filter names one
// capability (D-104), the column holding it sorts by its value alone, as its cells lead with it; the filter never
// picks the sorted column (the header click does, D-102). Rows with nothing to compare sort last.

import DeviceKit
import FlowEngine
import Foundation

enum DeviceReadingSort {
    /// A value as the sort sees it.
    enum Value: Hashable {
        case number(Double)
        case text(String)
        case missing

        init(_ value: JSONValue?, text: String) {
            switch value {
            case let .bool(flag)?: self = .number(flag ? 1 : 0)
            case let .number(number)?: self = .number(number)
            case let .string(string)?: self = .text(string)
            case nil, .null?: self = .missing
            default: self = .text(text)
            }
        }
    }

    /// The sort key of `device` in `column` (`.controls` or `.readings`).
    static func key(
        _ device: Device, column: DeviceSortColumn, lead: Capability? = nil
    ) -> (rank: Int, value: Value) {
        let cell = column == .controls
            ? DeviceReadings.controls(of: device, lead: lead)
            : DeviceReadings.readings(of: device, lead: lead)
        if let lead, holds(column, lead) {
            guard let reading = cell.readings.first(where: { $0.capability == lead }) else { return (.max, .missing) }
            return (0, Value(reading.value, text: reading.text))
        }
        guard let lead = cell.readings.first else { return (.max, .missing) }
        let rank = Capability.standard.firstIndex(of: lead.capability) ?? Capability.standard.count
        return (rank, Value(lead.value, text: lead.text))
    }

    /// Whether `column` holds `capability`: Controls the writable ones (D-31), Readings the rest and every other
    /// characteristic.
    static func holds(_ column: DeviceSortColumn, _ capability: Capability) -> Bool {
        column == (capability.isWritable ? .controls : .readings)
    }

    static func compare(
        _ lhs: Device, _ rhs: Device, column: DeviceSortColumn, lead: Capability? = nil
    ) -> ComparisonResult {
        let left = key(lhs, column: column, lead: lead)
        let right = key(rhs, column: column, lead: lead)
        if left.rank != right.rank {
            return left.rank < right.rank ? .orderedAscending : .orderedDescending
        }
        return compare(left.value, right.value)
    }

    static func compare(_ lhs: Value, _ rhs: Value) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (.number(left), .number(right)):
            left < right ? .orderedAscending : (left > right ? .orderedDescending : .orderedSame)
        case let (.text(left), .text(right)):
            left.localizedStandardCompare(right)
        case (.missing, .missing):
            .orderedSame
        case (.number, _), (.text, .missing):
            .orderedAscending
        case (.text, .number), (.missing, _):
            .orderedDescending
        }
    }
}
