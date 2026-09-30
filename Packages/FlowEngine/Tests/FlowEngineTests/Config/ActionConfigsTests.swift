// ActionConfigsTests — dispatch over every ActionType and the invalid_config pass of Flow.validate()
// (PRD §7.3, §8; task 3.1).

import FlowEngine
import Testing

@Suite("ActionConfigs")
struct ActionConfigsTests {
    @Test("Every ActionType maps to a config of that type with an object or open shape", arguments: ActionType.allCases)
    func exhaustive(type: ActionType) {
        #expect(type.configType.actionType == type)
        let shape = ActionConfigs.declaredOutputShape(for: type)
        #expect(shape.objectValue != nil || shape == "any")
    }

    @Test("Every sample Flow action config decodes cleanly")
    func sampleConfigsAreClean() {
        for action in SampleFlow.actions {
            #expect(ActionConfigs.issues(for: action).isEmpty, "\(action.slug)")
            #expect(action.type.configType.init(config: action.config) != nil, "\(action.slug)")
        }
    }

    @Test("Flow.validate() reports config issues as invalid_config errors with the field path")
    func flowValidation() throws {
        var broken = SampleFlow.eveningMotionLights
        let index = try #require(broken.actions.firstIndex { $0.slug == "after_sunset" })
        broken.actions[index].config["rules"] = [["left": "{{ trigger.value }}", "operator": "≈", "right": "1"]]
        let issue = try #require(broken.validate().first { $0.code == .invalidConfig })
        #expect(issue.severity == .error)
        #expect(issue.action == "after_sunset")
        #expect(issue.field == "rules[0].operator")
        #expect(issue.message.hasPrefix("Action \"after_sunset\", field rules[0].operator: must be one of"))
        #expect(broken.validate().count { $0.code == .invalidConfig } == 1)
        #expect(FlowIssue.Code.invalidConfig.rawValue == "invalid_config")
    }

    @Test("Config issues follow template issues and precede edge issues")
    func ordering() throws {
        var broken = SampleFlow.eveningMotionLights
        let index = try #require(broken.actions.firstIndex { $0.slug == "wait_10m" })
        broken.actions[index].config["duration"] = "never"
        broken.edges.append(Edge(from: "wait_10m", port: .default, to: "wait_10m"))
        let codes = broken.validate().map(\.code)
        let config = try #require(codes.firstIndex(of: .invalidConfig))
        #expect(try config > #require(codes.firstIndex(of: .offPathReference)))
        #expect(try config < #require(codes.firstIndex(of: .selfEdge)))
    }
}
