// LocationForm — validation of the Settings › General coordinate fields (DESIGN §10, ADR 0024 "solar needs
// coordinates"). Pure Foundation so it runs under `swift test`.

import FlowEngine
import Foundation

enum CoordinateAxis: Sendable, Hashable {
    case latitude
    case longitude

    var range: ClosedRange<Double> {
        switch self {
        case .latitude: -90 ... 90
        case .longitude: -180 ... 180
        }
    }

    var label: String {
        self == .latitude ? "Latitude" : "Longitude"
    }
}

/// The two coordinate text fields and what they currently mean.
struct LocationForm: Sendable, Hashable {
    var latitudeText = ""
    var longitudeText = ""

    enum Outcome: Sendable, Hashable {
        /// Both fields blank: no location (clearing is allowed).
        case empty
        /// One field is blank.
        case incomplete
        case invalid
        case valid(latitude: Double, longitude: Double)
    }

    /// Parsing of one field: blank is `.success(nil)`, bad text or an out-of-range value is a message.
    static func parse(_ text: String, axis: CoordinateAxis) -> Result<Double?, FieldProblem> {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return .success(nil)
        }
        guard let value = Double(trimmed.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
            return .failure(FieldProblem(message: "\(axis.label) must be a number."))
        }
        guard axis.range.contains(value) else {
            let low = Int(axis.range.lowerBound), high = Int(axis.range.upperBound)
            return .failure(FieldProblem(message: "\(axis.label) must be between \(low) and \(high)."))
        }
        return .success(value)
    }

    struct FieldProblem: Error, Sendable, Hashable {
        var message: String
    }

    var latitudeMessage: String? {
        if case let .failure(problem) = Self.parse(latitudeText, axis: .latitude) {
            problem.message
        } else {
            nil
        }
    }

    var longitudeMessage: String? {
        if case let .failure(problem) = Self.parse(longitudeText, axis: .longitude) {
            problem.message
        } else {
            nil
        }
    }

    var outcome: Outcome {
        guard case let .success(latitude) = Self.parse(latitudeText, axis: .latitude),
              case let .success(longitude) = Self.parse(longitudeText, axis: .longitude)
        else { return .invalid }
        switch (latitude, longitude) {
        case (nil, nil): return .empty
        case let (latitude?, longitude?): return .valid(latitude: latitude, longitude: longitude)
        default: return .incomplete
        }
    }

    init(latitudeText: String = "", longitudeText: String = "") {
        self.latitudeText = latitudeText
        self.longitudeText = longitudeText
    }

    init(latitude: Double, longitude: Double) {
        self.init(latitudeText: Self.text(latitude), longitudeText: Self.text(longitude))
    }

    /// Four decimals (about 10 m), no trailing noise.
    static func text(_ value: Double) -> String {
        String(format: "%.4f", value)
    }
}

/// The "Today: sunrise 07:12 · sunset 19:48" line under the Location group.
enum SolarPreview {
    static let unset = "Set a location to enable sunrise/sunset schedules."

    static func line(
        latitude: Double?, longitude: Double?, now: Date = Date(), timeZone: TimeZone = .current
    ) -> String {
        guard let latitude, let longitude else { return unset }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        let calculator = SolarCalculator()
        let rise = calculator.sunrise(on: now, latitude: latitude, longitude: longitude, in: timeZone)
        let set = calculator.sunset(on: now, latitude: latitude, longitude: longitude, in: timeZone)
        switch (rise, set) {
        case let (rise?, set?):
            return "Today: sunrise \(formatter.string(from: rise)) · sunset \(formatter.string(from: set))"
        case (nil, nil):
            return "Today: the sun does not rise or set at this latitude."
        case let (rise?, nil):
            return "Today: sunrise \(formatter.string(from: rise)) · no sunset"
        case let (nil, set?):
            return "Today: no sunrise · sunset \(formatter.string(from: set))"
        }
    }
}
