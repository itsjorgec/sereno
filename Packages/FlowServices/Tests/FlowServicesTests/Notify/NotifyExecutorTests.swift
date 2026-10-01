import FlowEngine
import FlowServices
import Foundation
import Testing

/// A channel that cannot deliver: what `MacNotificationChannel` does when the user denied notifications.
private struct DeniedChannel: NotificationChannel {
    let id = "macos"

    func send(_: NotificationContent) async throws -> NotificationReceipt {
        throw NotificationChannelError.denied
    }
}

@Suite("NotifyExecutor (ADR 0026 §4)")
struct NotifyExecutorTests {
    private static let context: [String: JSONValue] = [
        "trigger": ["room": "Hall", "count": 3, "ratio": 0.5, "note": .null, "open": true],
        "credentials": ["token": CredentialPlaceholder.placeholder(for: "token")],
    ]

    private func input(_ config: [String: JSONValue]) -> ExecutionInput {
        let action = Action(slug: "tell_me", type: .notify, name: "Tell me", config: config)
        let flow = Flow(slug: "unit", name: "Unit", actions: [action])
        let run = Run(flowID: flow.id, flowVersion: 1, startedAt: Date(timeIntervalSince1970: 0))
        return ExecutionInput(flow: flow, action: action, event: .null, context: Self.context, run: run, attempt: 1)
    }

    private func code(of config: [String: JSONValue], channels: [any NotificationChannel]) async -> String? {
        do {
            _ = try await NotifyExecutor(channels: channels).execute(input(config))
            return nil
        } catch let error as ActionError {
            return error.code
        } catch {
            return "other"
        }
    }

    @Test("renders title and body from the context, stringifies typed values and emits the receipt")
    func rendersAndEmits() async throws {
        let channel = RecordingNotificationChannel()
        let result = try await NotifyExecutor(channels: [channel]).execute(input([
            "title": "Motion in {{ trigger.room }}",
            "body": "{{ trigger.count }} events, {{ trigger.ratio }}, open={{ trigger.open }}",
        ]))
        #expect(result.output == [
            "channel": "macos",
            "delivered": true,
            "notification_id": "recording-1",
        ])
        #expect(result.port == .default)
        #expect(await channel.sent == [
            NotificationContent(
                title: "Motion in Hall",
                body: "3 events, 0.5, open=true",
                sound: "default",
                threadIdentifier: "unit.tell_me"
            ),
        ])
    }

    @Test("each notification carries its own thread identifier, flow slug dot action slug")
    func threadIdentifier() async throws {
        let channel = RecordingNotificationChannel()
        _ = try await NotifyExecutor(channels: [channel]).execute(input(["title": "a"]))
        #expect(await channel.sent.first?.threadIdentifier == "unit.tell_me")
        #expect(NotificationContent(title: "x", body: "").threadIdentifier == nil)
    }

    @Test("a single expression yields its typed value as text; null renders empty")
    func typedValues() async throws {
        let channel = RecordingNotificationChannel()
        _ = try await NotifyExecutor(channels: [channel]).execute(input([
            "title": "{{ trigger.count }}",
            "body": "{{ trigger.note }}",
        ]))
        #expect(await channel.sent == [NotificationContent(
            title: "3",
            body: "",
            sound: "default",
            threadIdentifier: "unit.tell_me"
        )])
    }

    @Test("sound passes through: default, none and a named sound")
    func sound() async throws {
        let channel = RecordingNotificationChannel()
        let executor = NotifyExecutor(channels: [channel])
        for sound: JSONValue in ["none", "Glass", ""] {
            _ = try await executor.execute(input(["title": "T", "sound": sound]))
        }
        _ = try await executor.execute(input(["title": "T"]))
        #expect(await channel.sent.map(\.sound) == ["none", "Glass", "default", "default"])
    }

    @Test("a credential placeholder in the title or the body is credential_misuse, naming the field only")
    func credentialMisuse() async throws {
        let channel = RecordingNotificationChannel()
        let executor = NotifyExecutor(channels: [channel])
        for (field, config) in [
            ("title", ["title": "key {{ credentials.token }}", "body": "ok"]),
            ("body", ["title": "ok", "body": "$credential:token"]),
        ] as [(String, [String: JSONValue])] {
            do {
                _ = try await executor.execute(input(config))
                Issue.record("expected credential_misuse for \(field)")
            } catch let error as ActionError {
                #expect(error.code == "credential_misuse")
                #expect(error.message.hasPrefix(field))
                #expect(!error.message.contains("token"))
            }
        }
        #expect(await channel.sent.isEmpty)
    }

    @Test("a channel the executor does not have is unknown_channel")
    func unknownChannel() async {
        #expect(await code(of: ["title": "T"], channels: []) == "unknown_channel")
        #expect(await code(of: ["title": "T"], channels: [RecordingNotificationChannel(id: "push")]) ==
            "unknown_channel")
    }

    @Test("a notification with no text is invalid_config, before and after rendering")
    func blankNotification() async {
        let channel = RecordingNotificationChannel()
        #expect(await code(of: ["title": "  "], channels: [channel]) == "invalid_config")
        #expect(await code(of: [:], channels: [channel]) == "invalid_config")
        #expect(await code(of: ["title": "{{ trigger.note }}"], channels: [channel]) == "invalid_config")
        #expect(await code(of: ["title": "T", "channel": "pager"], channels: [channel]) == "invalid_config")
        #expect(await channel.sent.isEmpty)
    }

    @Test("a denied channel maps to notifications_denied")
    func denied() async {
        #expect(await code(of: ["title": "T"], channels: [DeniedChannel()]) == "notifications_denied")
    }
}
