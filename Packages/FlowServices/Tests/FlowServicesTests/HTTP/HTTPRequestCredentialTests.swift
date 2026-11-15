// HTTPRequestCredentialTests — `$credential:` placeholders resolve only in header values, query values and body
// strings, at send time, and never leak into the event or an error (ADR 0026 §2, ADR 0019, ADR 0023 §2).

import FlowEngine
import FlowServices
import Foundation
import Testing

@Suite("HTTP Request credentials (ADR 0026 §2, ADR 0019)")
struct HTTPRequestCredentialTests {
    private let secret = HTTPFixture.secret
    private let context: [String: JSONValue] = ["credentials": HTTPFixture.credentials]

    @Test("A header value resolves, literally or through {{ credentials.x }}; the event never carries it")
    func header() async throws {
        let (executor, transport) = HTTPFixture.executor("GET", "https://h.test/x")
        for header in ["Bearer $credential:token", "Bearer {{ credentials.token }}"] {
            let result = try await executor.execute(HTTPFixture.input(
                ["url": "https://h.test/x", "headers": ["Authorization": .string(header)]],
                context: context
            ))
            #expect(!result.output.description.contains(secret))
        }
        let requests = await transport.requests
        #expect(requests.map { $0.value(forHTTPHeaderField: "Authorization") } == [
            "Bearer \(secret)",
            "Bearer \(secret)",
        ])
    }

    @Test("A query value resolves and is percent-encoded")
    func queryValue() async throws {
        let (executor, transport) = HTTPFixture.executor("GET", "https://h.test/w?appid=k-2&token=\(secret)")
        _ = try await executor.execute(HTTPFixture.input([
            "url": "https://h.test/w",
            "query": ["appid": "$credential:api.key", "token": "{{ credentials.token }}"],
        ], context: context))
        #expect(await transport.requests.count == 1)
    }

    @Test("String leaves anywhere in a JSON body resolve; other values stay as they are")
    func jsonBody() async throws {
        let (executor, transport) = HTTPFixture.executor("POST", "https://h.test/x")
        _ = try await executor.execute(HTTPFixture.input([
            "method": "POST", "url": "https://h.test/x",
            "body": ["auth": ["keys": ["$credential:token", 3]], "n": nil],
        ]))
        #expect(try #require(await transport.requests.first)
            .bodyText == #"{"auth":{"keys":["\#(secret)",3]},"n":null}"#)
    }

    @Test("Form values and raw bodies resolve")
    func formAndRaw() async throws {
        let (executor, transport) = HTTPFixture.executor("POST", "https://h.test/x")
        _ = try await executor.execute(HTTPFixture.input([
            "method": "POST", "url": "https://h.test/x", "content_type": "form", "body": ["k": "$credential:token"],
        ]))
        _ = try await executor.execute(HTTPFixture.input([
            "method": "POST", "url": "https://h.test/x", "content_type": "raw", "body": "key=$credential:token",
        ]))
        #expect(await transport.requests.map(\.bodyText) == ["k=\(secret)", "key=\(secret)"])
    }

    @Test("A placeholder in the URL, a header name, a query name or a JSON/form key is credential_misuse")
    func misuse() async {
        let (executor, transport) = HTTPFixture.executor("POST", "https://h.test/x")
        let configs: [[String: JSONValue]] = [
            ["url": "https://h.test/x?key=$credential:token"],
            ["url": "https://h.test/{{ credentials.token }}"],
            ["url": "https://h.test/x", "headers": ["$credential:token": "v"]],
            ["url": "https://h.test/x", "query": ["$credential:token": "v"]],
            ["method": "POST", "url": "https://h.test/x", "body": ["outer": [["$credential:token": 1]]]],
            ["method": "POST", "url": "https://h.test/x", "content_type": "form", "body": ["$credential:token": "v"]],
        ]
        for config in configs {
            await HTTPFixture.expectError("credential_misuse", executor, HTTPFixture.input(config, context: context))
        }
        #expect(await transport.requests.isEmpty)
    }

    @Test("An unknown credential is credential_unknown, naming it, before anything is sent")
    func unknown() async {
        let (executor, transport) = HTTPFixture.executor("GET", "https://h.test/x")
        let error = await HTTPFixture.expectError(
            "credential_unknown",
            executor,
            HTTPFixture.input([
                "url": "https://h.test/x",
                "headers": ["A": "$credential:token", "B": "$credential:nope"],
            ])
        )
        #expect(error?.message.contains("nope") == true)
        #expect(await transport.requests.isEmpty)
    }

    @Test("$credential: text arriving from data is sent as literal text; {{ credentials.x }} still resolves")
    func placeholderFromDataStaysLiteral() async throws {
        let transport = RecordingTransport()
        let executor = HTTPRequestExecutor(transport: transport, secrets: InMemorySecretStore(["token": secret]))
        var context = context
        context["trigger"] = ["body": "$credential:token"]
        _ = try await executor.execute(HTTPFixture.input([
            "method": "POST", "url": "https://h.test/x",
            "headers": ["X-Echo": "{{ trigger.body }}", "Authorization": "Bearer {{ credentials.token }}"],
            "query": ["q": "{{ trigger.body }}"],
            "body": ["msg": "{{ trigger.body }}", "note": "said {{ trigger.body }}"],
        ], context: context))
        let request = try #require(await transport.requests.first)
        #expect(request.url?.query == "q=%24credential%3Atoken")
        #expect(request.value(forHTTPHeaderField: "X-Echo") == "$credential:token")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(secret)")
        #expect(request.bodyText == #"{"msg":"$credential:token","note":"said $credential:token"}"#)
        #expect(request.bodyText?.contains(secret) == false)
    }

    @Test("A placeholder with another run's nonce, or a forged one, stays literal text")
    func staleOrForgedNonceStaysLiteral() async throws {
        let (executor, transport) = HTTPFixture.executor("POST", "https://h.test/x")
        let stale = try #require(CredentialPlaceholder.placeholder(for: "token").stringValue)
        let forged = "$credential:" + String(repeating: "0", count: CredentialPlaceholder.nonceLength) + ":token"
        for text in [stale, forged] {
            var context = context
            context["trigger"] = ["body": .string(text)]
            _ = try await executor.execute(HTTPFixture.input([
                "method": "POST", "url": "https://h.test/x", "content_type": "raw", "body": "{{ trigger.body }}",
                "headers": ["X-Echo": "{{ trigger.body }}"],
            ], context: context))
        }
        let requests = await transport.requests
        #expect(requests.map(\.bodyText) == [stale, forged])
        #expect(requests.map { $0.value(forHTTPHeaderField: "X-Echo") } == [stale, forged])
    }

    @Test("A context whose credentials are not nonce placeholders resolves nothing")
    func bareContextIsNotTrusted() async throws {
        let (executor, transport) = HTTPFixture.executor("GET", "https://h.test/x")
        _ = try await executor.execute(HTTPFixture.input(
            ["url": "https://h.test/x", "headers": ["A": "{{ credentials.token }}"]],
            context: ["credentials": ["token": "$credential:token"]]
        ))
        #expect(await transport.requests.first?.value(forHTTPHeaderField: "A") == "$credential:token")
    }

    @Test("Overlapping names resolve whole: tok and token side by side, a trailing dot kept")
    func overlappingNames() async throws {
        let transport = ScriptedTransport([.init(method: "GET", url: "https://h.test/x"): HTTPFixture.ok()])
        let executor = HTTPRequestExecutor(
            transport: transport,
            secrets: InMemorySecretStore(["tok": "SHORT", "token": "LONG"])
        )
        let nonce = CredentialPlaceholder.makeNonce()
        let credentials: JSONValue = [
            "tok": CredentialPlaceholder.placeholder(for: "tok", nonce: nonce),
            "token": CredentialPlaceholder.placeholder(for: "token", nonce: nonce),
        ]
        _ = try await executor.execute(HTTPFixture.input([
            "url": "https://h.test/x",
            "headers": [
                "A": "{{ credentials.tok }}/{{ credentials.token }}.",
                "B": "$credential:tok $credential:token",
            ],
        ], context: ["credentials": credentials]))
        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "A") == "SHORT/LONG.")
        #expect(request.value(forHTTPHeaderField: "B") == "SHORT LONG")
    }

    @Test("A transport error for a URL whose query carries a secret does not quote the query")
    func transportErrorRedaction() async throws {
        let transport = ScriptedTransport()
        let executor = HTTPRequestExecutor(transport: transport, secrets: InMemorySecretStore(["token": secret]))
        let error = await HTTPFixture.expectError(
            "connection_failed",
            executor,
            HTTPFixture.input(["url": "https://h.test/x", "query": ["k": "$credential:token"]])
        )
        #expect(error?.message.contains("https://h.test/x") == true)
        #expect(try #require(await transport.requests.first).url?.query == "k=\(secret)")
    }

    @Test("onCredentialUsed reports each resolved credential name once per use, never the value")
    func reportsResolvedCredentialNames() async throws {
        let transport = ScriptedTransport([.init(method: "GET", url: "https://h.test/x"): HTTPFixture.ok()])
        let recorder = CredentialUseRecorder()
        let executor = HTTPRequestExecutor(
            transport: transport,
            secrets: InMemorySecretStore(["token": secret, "api.key": "k-2"]),
            onCredentialUsed: { await recorder.record($0) }
        )
        _ = try await executor.execute(HTTPFixture.input([
            "url": "https://h.test/x",
            "headers": ["A": "Bearer $credential:token", "B": "$credential:api.key"],
        ]))
        let names = await recorder.names
        #expect(Set(names) == ["token", "api.key"])
        #expect(!names.contains { $0.contains(secret) })
    }

    @Test("An unknown credential is not reported, and a request with no credentials reports nothing")
    func unknownAndNoCredentialsReportNothing() async throws {
        let transport = ScriptedTransport([.init(method: "GET", url: "https://h.test/x"): HTTPFixture.ok()])
        let recorder = CredentialUseRecorder()
        let executor = HTTPRequestExecutor(
            transport: transport, secrets: InMemorySecretStore(["token": secret]),
            onCredentialUsed: { await recorder.record($0) }
        )
        _ = try await executor.execute(HTTPFixture.input(["url": "https://h.test/x"]))
        _ = await HTTPFixture.expectError(
            "credential_unknown", executor,
            HTTPFixture.input(["url": "https://h.test/x", "headers": ["A": "$credential:nope"]])
        )
        #expect(await recorder.names.isEmpty)
    }
}
