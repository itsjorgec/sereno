@testable import FlowUI
import Testing

struct RenameSessionTests {
    @Test("↩ commits the draft")
    func submitCommits() {
        var session = RenameSession()
        #expect(session.end(.submit, draft: "Porch lights") == .commit("Porch lights"))
    }

    @Test("leaving the field commits the draft")
    func blurCommits() {
        var session = RenameSession()
        #expect(session.end(.blur, draft: "Porch lights") == .commit("Porch lights"))
    }

    @Test("⎋ cancels, and the blur that follows it does not commit")
    func escapeCancelsAndSwallowsBlur() {
        var session = RenameSession()
        #expect(session.end(.escape, draft: "Half-typed") == .cancel)
        #expect(session.end(.blur, draft: "Half-typed") == nil)
        #expect(session.isFinished)
    }

    @Test("↩ then the blur commits once")
    func submitThenBlurCommitsOnce() {
        var session = RenameSession()
        #expect(session.end(.submit, draft: "New") == .commit("New"))
        #expect(session.end(.blur, draft: "New") == nil)
    }

    @Test("a new session starts open")
    func freshSession() {
        #expect(!RenameSession().isFinished)
    }
}
