// PerfCanvasLaunch — the command-line / environment contract of the canvas perf harness (PRD §11.11).
//
//   Sereno --perf-canvas <id> --perf-fixture <path> --perf-out <path> [--perf-seconds <n>] [--perf-interactive]
//
// Pure Foundation so `swift test` covers it. Parsing never fails: unknown or missing values become `nil`
// or the defaults.

import Foundation

public struct PerfCanvasLaunch: Sendable, Equatable {
    public static let defaultSeconds: Double = 5
    public static let fixtureEnvironmentKey = "SERENO_PERF_FIXTURE"

    public var renderer: String?
    public var fixture: URL?
    public var output: URL?
    public var seconds: Double
    public var interactive: Bool

    public init(
        renderer: String? = nil,
        fixture: URL? = nil,
        output: URL? = nil,
        seconds: Double = PerfCanvasLaunch.defaultSeconds,
        interactive: Bool = false
    ) {
        self.renderer = renderer
        self.fixture = fixture
        self.output = output
        self.seconds = seconds
        self.interactive = interactive
    }

    /// True when the app should run the scripted benchmark and exit.
    public var isScripted: Bool {
        renderer != nil && !interactive
    }

    public static func parse(_ arguments: [String], environment: [String: String] = [:]) -> PerfCanvasLaunch {
        var launch = PerfCanvasLaunch()
        var index = 0
        while index < arguments.count {
            let flag = arguments[index]
            index += 1
            if flag == "--perf-interactive" {
                launch.interactive = true
                continue
            }
            guard flag.hasPrefix("--perf-"), index < arguments.count, !arguments[index].hasPrefix("--") else {
                continue
            }
            let value = arguments[index]
            if launch.apply(flag: flag, value: value) {
                index += 1
            }
        }
        if launch.fixture == nil, let path = environment[fixtureEnvironmentKey], !path.isEmpty {
            launch.fixture = URL(fileURLWithPath: path)
        }
        return launch
    }

    /// Applies a value-taking flag; returns whether the flag was recognised (and so consumed its value).
    private mutating func apply(flag: String, value: String) -> Bool {
        switch flag {
        case "--perf-canvas":
            renderer = value.isEmpty ? nil : value
        case "--perf-fixture":
            fixture = value.isEmpty ? nil : URL(fileURLWithPath: value)
        case "--perf-out":
            output = value.isEmpty ? nil : URL(fileURLWithPath: value)
        case "--perf-seconds":
            if let parsed = Double(value), parsed.isFinite, parsed > 0 {
                seconds = parsed
            }
        default:
            return false
        }
        return true
    }
}
