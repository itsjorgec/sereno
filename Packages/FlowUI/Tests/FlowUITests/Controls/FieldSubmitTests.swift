@testable import FlowUI
import SwiftUI
import Testing

@MainActor
struct FieldSubmitTests {
    @Test("no submit action is set by default; .submitAction sets one")
    func environmentDefault() {
        #expect(EnvironmentValues().submitAction == nil)
        var values = EnvironmentValues()
        var ran = false
        values.submitAction = { ran = true }
        values.submitAction?()
        #expect(ran)
    }

    @Test("↩ runs the field's own action over the container's")
    func ownWins() {
        var ran: [String] = []
        let action = FieldSubmit.resolve(own: { ran.append("own") }, container: { ran.append("sheet") })
        action?()
        #expect(ran == ["own"])
    }

    @Test("↩ falls back to the container's action, and does nothing without either")
    func fallsBack() {
        var ran: [String] = []
        FieldSubmit.resolve(own: nil, container: { ran.append("sheet") })?()
        #expect(ran == ["sheet"])
        #expect(FieldSubmit.resolve(own: nil, container: nil) == nil)
    }
}
