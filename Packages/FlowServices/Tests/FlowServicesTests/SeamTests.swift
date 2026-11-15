// SeamTests — the FlowServices seams every executor is built on (ADR 0026 §1): secrets, notifications,
// transport.

import FlowServices
import Foundation
import Testing

@Suite("FlowServices seams (ADR 0026)")
struct SeamTests {
    @Test("InMemorySecretStore round-trips and lists names sorted")
    func secretStore() async throws {
        let store = InMemorySecretStore(["b": "2"])
        try await store.setSecret("1", named: "a")
        #expect(try await store.secret(named: "a") == "1")
        #expect(try await store.names() == ["a", "b"])
        try await store.deleteSecret(named: "b")
        #expect(try await store.secret(named: "b") == nil)
        try await store.deleteSecret(named: "b")
        #expect(try await store.names() == ["a"])
    }

    @Test("Placeholders resolve whole or embedded; unknown names fail; other text passes through")
    func resolver() async throws {
        let store = InMemorySecretStore(["openweather_key": "sk-1", "token": "t-2"])
        let trusted = ["$credential:openweather_key": "openweather_key", "$credential:token": "token"]
        #expect(try await CredentialResolver
            .resolve("$credential:openweather_key", trusted: trusted, using: store) == "sk-1")
        #expect(try await CredentialResolver
            .resolve("Bearer $credential:token", trusted: trusted, using: store) == "Bearer t-2")
        #expect(try await CredentialResolver.resolve("plain", trusted: trusted, using: store) == "plain")
        #expect(try await CredentialResolver
            .resolve("$credential:other", trusted: trusted, using: store) == "$credential:other")
        #expect(CredentialPlaceholderScanner.names(in: "$credential:a.b-c_d/$credential:a $credential:a") == [
            "a.b-c_d",
            "a",
        ])
        #expect(CredentialPlaceholderScanner.names(in: "$credential:") == [])
        #expect(CredentialPlaceholderScanner.contains("x $credential:y"))
        await #expect(throws: CredentialResolver.Failure.unknownCredential("nope")) {
            try await CredentialResolver.resolve(
                "$credential:nope",
                trusted: ["$credential:nope": "nope"],
                using: store
            )
        }
    }

    @Test("RecordingNotificationChannel records and numbers deliveries")
    func recordingChannel() async throws {
        let channel = RecordingNotificationChannel()
        let first = try await channel.send(NotificationContent(title: "A", body: "b"))
        let second = try await channel.send(NotificationContent(title: "B", body: "c", sound: "none"))
        #expect(channel.id == "macos")
        #expect(first == NotificationReceipt(delivered: true, notificationID: "recording-1"))
        #expect(second.notificationID == "recording-2")
        #expect(await channel.sent.map(\.title) == ["A", "B"])
    }

    @Test("ScriptedTransport answers by method and URL, records requests, and fails unknown ones")
    func scriptedTransport() async throws {
        let transport = ScriptedTransport([
            .init(method: "get", url: "https://example.test/x"): .response(
                HTTPTransportResponse(
                    status: 200,
                    headers: ["Content-Type": "text/plain"],
                    body: Data("ok".utf8),
                    duration: 0.01
                )
            ),
            .init(method: "POST", url: "https://example.test/fail"): .failure(.timeout),
        ])
        let options = HTTPTransportOptions(timeout: 5)
        #expect(options.maxResponseBytes == HTTPTransportOptions.defaultMaxResponseBytes)
        var request = try URLRequest(url: #require(URL(string: "https://example.test/x")))
        request.httpMethod = "GET"
        let response = try await transport.perform(request, options: options)
        #expect(response.status == 200)
        #expect(String(bytes: response.body, encoding: .utf8) == "ok")

        var failing = try URLRequest(url: #require(URL(string: "https://example.test/fail")))
        failing.httpMethod = "POST"
        await #expect(throws: HTTPTransportError.timeout) { try await transport.perform(failing, options: options) }
        await #expect(throws: HTTPTransportError.self) {
            try await transport.perform(
                URLRequest(url: #require(URL(string: "https://example.test/none"))),
                options: options
            )
        }
        #expect(await transport.requests.count == 3)
    }
}
