// DocTopicTests — every Learn more target resolves in the real `docs/guides` (ADR 0043 §6, §10): each `ActionType` has
// its page `actions/<type>` (so a fourteenth type cannot ship without one), each Settings pane and error code with a
// topic names a page and heading that exist, and Start here exists.

import DocsKit
import FlowEngine
@testable import FlowUI
import Testing

struct DocTopicTests {
    @Test("every ActionType has a page in docs/guides/actions", arguments: ActionType.allCases)
    func everyActionHasAPage(type: ActionType) throws {
        let library = try DocsTestSupport.library()
        let route = try #require(DocTopic.action(type).route)
        #expect(route.pageID == "actions/" + type.rawValue.replacingOccurrences(of: "_", with: "-"))
        let page = try #require(library.page(id: route.pageID), "no page for \(type.rawValue)")
        #expect(page.section == "Actions")
    }

    @Test("every linked DocTopic resolves to a page and, when it names one, a heading")
    func everyTopicResolves() throws {
        let library = try DocsTestSupport.library()
        for topic in DocTopic.allLinked {
            let route = try #require(topic.route, "\(topic) has no route")
            let page = try #require(library.page(id: route.pageID), "\(topic): no page \(route.pageID)")
            if let anchor = route.anchor {
                #expect(page.anchors.contains { $0.anchor == anchor }, "\(topic): no heading #\(anchor)")
            }
        }
    }

    @Test("panes without a page and unknown codes have no topic")
    func missingTopics() {
        #expect(DocTopic.settings(.general).route == nil)
        #expect(DocTopic.error(code: "no_such_code").route == nil)
        #expect(DocTopic.settings(.commands).route == DocRoute(pageID: "run-command"))
        #expect(DocTopic.error(code: "command_timeout").route?.anchor == "error-codes-in-run-history")
    }

    @Test("the inspector's Learn more says which action")
    func learnLabel() {
        #expect(ActionInspector.learnLabel(.delay) == "Learn about Delay")
    }
}
