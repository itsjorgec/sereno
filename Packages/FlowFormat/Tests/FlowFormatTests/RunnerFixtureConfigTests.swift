// RunnerFixtureConfigTests — every runner fixture's action configs pass typed validation
// (PRD §7, §10; FlowEngine `ActionConfigs`, task 3.1).

import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("Runner fixtures: typed configs")
struct RunnerFixtureConfigTests {
    /// The repo's `Fixtures/runner/`: this file sits four levels below the repo root.
    static let runnerDirectory: URL = {
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0 ..< 4 {
            url.deleteLastPathComponent()
        }
        return url.appendingPathComponent("Fixtures/runner")
    }()

    /// The `.flow.json` files in `runnerDirectory`, sorted.
    static let runnerFixtures: [String] = {
        let names = try? FileManager.default.contentsOfDirectory(
            at: runnerDirectory, includingPropertiesForKeys: nil
        ).map(\.lastPathComponent).filter { $0.hasSuffix(".flow.json") }.sorted()
        return names ?? []
    }()

    @Test("All ten runner fixtures are found")
    func fixturesPresent() {
        #expect(Self.runnerFixtures.count == 10)
    }

    @Test("No invalid_config findings", arguments: runnerFixtures)
    func noInvalidConfig(name: String) throws {
        let document = try FlowFormat.decode(Fixtures.repoData("runner/" + name))
        let findings = FlowValidator.validate(document).filter { $0.code == .invalidConfig }
        #expect(findings.isEmpty, "\(findings.map(\.message))")
    }
}
