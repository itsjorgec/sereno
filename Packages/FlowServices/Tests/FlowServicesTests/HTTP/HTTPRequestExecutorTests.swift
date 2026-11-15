// HTTPRequestExecutorTests — rendering, send-time credentials, encoding and the emitted event of A1 HTTP Request
// on `ScriptedTransport` (PRD §7.2 A1, ADR 0026 §2, ADR 0019).

import FlowEngine
import FlowServices
import Foundation
import Testing

@Suite("HTTP Request executor (PRD §7.2 A1, ADR 0026 §2)")
struct HTTPRequestExecutorTests {
    private let context: [String: JSONValue] = [
        "trigger": ["city": "Chicago IL", "id": 7, "tags": ["a", "b"]],
        "credentials": HTTPFixture.credentials,
    ]

    @Test("URL, header values, query values and a JSON body render from the context")
    func rendersEverything() async throws {
        let url = "https://api.example.test/items/7?fixed=1&city=Chicago%20IL&n=7&on=true"
        let (executor, transport) = HTTPFixture.executor("POST", url)
        let result = try await executor.execute(HTTPFixture.input([
            "method": "POST",
            "url": "https://api.example.test/items/{{ trigger.id }}?fixed=1",
            "headers": ["X-City": "{{ trigger.city }}", "X-Static": "plain"],
            "query": ["city": "{{ trigger.city }}", "n": 7, "on": true],
            "body": ["name": "{{ trigger.city }}", "tags": "{{ trigger.tags }}", "n": 1],
        ], context: context))
        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-City") == "Chicago IL")
        #expect(request.value(forHTTPHeaderField: "X-Static") == "plain")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.bodyText == #"{"n":1,"name":"Chicago IL","tags":["a","b"]}"#)
        #expect(result.output["status"] == 200)
        #expect(result.port == .default)
    }

    @Test("A templated body that renders to a whole document is sent as that document")
    func wholeDocumentBody() async throws {
        let (executor, transport) = HTTPFixture.executor("PUT", "https://h.test/x")
        _ = try await executor.execute(HTTPFixture.input(
            ["method": "PUT", "url": "https://h.test/x", "body": "{{ trigger }}"],
            context: context
        ))
        #expect(try #require(await transport.requests.first)
            .bodyText == #"{"city":"Chicago IL","id":7,"tags":["a","b"]}"#)
    }

    @Test("Form bodies are URL-encoded from an object, scalars as text")
    func formBody() async throws {
        let (executor, transport) = HTTPFixture.executor("POST", "https://h.test/form")
        _ = try await executor.execute(HTTPFixture.input([
            "method": "POST", "url": "https://h.test/form", "content_type": "form",
            "body": ["q": "{{ trigger.city }}&x=1", "n": 2, "b": false, "z": nil],
        ], context: context))
        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.bodyText == "b=false&n=2&q=Chicago%20IL%26x%3D1&z=")
    }

    @Test("A form body that renders to a non-object, or holds a nested value, is invalid_config")
    func formBodyShape() async {
        let (executor, _) = HTTPFixture.executor("POST", "https://h.test/form")
        let notObject = HTTPFixture.input(
            ["method": "POST", "url": "https://h.test/form", "content_type": "form", "body": "{{ trigger.id }}"],
            context: context
        )
        await HTTPFixture.expectError("invalid_config", executor, notObject)
        let nested = HTTPFixture.input(
            [
                "method": "POST",
                "url": "https://h.test/form",
                "content_type": "form",
                "body": ["t": "{{ trigger.tags }}"],
            ],
            context: context
        )
        await HTTPFixture.expectError("invalid_config", executor, nested)
    }

    @Test("Raw bodies are the rendered text as UTF-8 with a text/plain default")
    func rawBody() async throws {
        let (executor, transport) = HTTPFixture.executor("POST", "https://h.test/raw")
        _ = try await executor.execute(HTTPFixture.input([
            "method": "POST", "url": "https://h.test/raw", "content_type": "raw",
            "body": "city={{ trigger.city }} ✓",
        ], context: context))
        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "text/plain; charset=utf-8")
        #expect(request.bodyText == "city=Chicago IL ✓")
    }

    @Test("An explicit Content-Type header is preserved, whatever its case")
    func explicitContentType() async throws {
        let (executor, transport) = HTTPFixture.executor("POST", "https://h.test/x")
        _ = try await executor.execute(HTTPFixture.input([
            "method": "POST", "url": "https://h.test/x",
            "headers": ["content-type": "application/vnd.api+json"], "body": ["a": 1],
        ]))
        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/vnd.api+json")
        #expect(request.bodyText == #"{"a":1}"#)
    }

    @Test("No body means no body and no Content-Type")
    func noBody() async throws {
        let (executor, transport) = HTTPFixture.executor("GET", "https://h.test/x")
        _ = try await executor.execute(HTTPFixture.input(["url": "https://h.test/x"]))
        let request = try #require(await transport.requests.first)
        #expect(request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == nil)
        await transport.answer(.init(method: "HEAD", url: "https://h.test/y"), with: HTTPFixture.ok(body: ""))
        let head = try await executor.execute(HTTPFixture.input(["method": "HEAD", "url": "https://h.test/y"]))
        #expect(head.output["body"] == "")
    }

    @Test("Query names and values escape everything outside RFC 3986's unreserved set")
    func queryEncoding() async throws {
        let url = "https://h.test/s?a%20b=1%2B2%26c%3Dd%23e"
        let (executor, transport) = HTTPFixture.executor("GET", url)
        _ = try await executor.execute(HTTPFixture.input(["url": "https://h.test/s", "query": ["a b": "1+2&c=d#e"]]))
        #expect(try #require(await transport.requests.first).url?.absoluteString == url)
    }

    @Test("A templated URL that does not render to http(s) is invalid_url and never quotes the value")
    func invalidURL() async {
        let (executor, _) = HTTPFixture.executor("GET", "https://h.test/x")
        for url in ["{{ trigger.city }}", "ftp://{{ trigger.id }}.test/x", "https://{{ trigger.missing }}"] {
            let error = await HTTPFixture.expectError(
                "invalid_url",
                executor,
                HTTPFixture.input(["url": .string(url)], context: context)
            )
            #expect(error?.message.contains("Chicago") == false)
        }
    }

    @Test("A config that does not decode is invalid_config naming the field")
    func invalidConfig() async {
        let (executor, _) = HTTPFixture.executor("GET", "https://h.test/x")
        let error = await HTTPFixture.expectError(
            "invalid_config",
            executor,
            HTTPFixture.input(["url": "https://h.test/x", "method": "BREW"])
        )
        #expect(error?.message.contains("method") == true)
    }

    @Test("A template error propagates as TemplateError for the runner to map")
    func templateError() async {
        let (executor, _) = HTTPFixture.executor("GET", "https://h.test/x")
        await #expect(throws: TemplateError.self) {
            try await executor.execute(HTTPFixture.input(["url": "https://h.test/{{ trigger. }}"], context: context))
        }
    }

    @Test("timeout_seconds, follow_redirects and insecure_tls reach the transport options")
    func options() async throws {
        let transport = OptionsRecordingTransport()
        let executor = HTTPRequestExecutor(transport: transport, secrets: InMemorySecretStore())
        _ = try await executor.execute(HTTPFixture.input(
            ["url": "https://h.test/x", "follow_redirects": false, "insecure_tls": true],
            timeout: 7.5
        ))
        _ = try await executor.execute(HTTPFixture.input(["url": "https://h.test/x"]))
        let seen = await transport.options
        #expect(seen == [
            HTTPTransportOptions(timeout: 7.5, followRedirects: false, insecureTLS: true),
            HTTPTransportOptions(timeout: Action.defaultTimeoutSeconds, followRedirects: true, insecureTLS: false),
        ])
    }

    @Test("A header value that resolves to a line break is invalid_header")
    func headerInjection() async {
        let transport = ScriptedTransport()
        let executor = HTTPRequestExecutor(transport: transport, secrets: InMemorySecretStore(["bad": "a\r\nX: y"]))
        await HTTPFixture.expectError(
            "invalid_header",
            executor,
            HTTPFixture.input(
                ["url": "https://h.test/x", "headers": ["X-Key": "$credential:bad"]],
                context: ["credentials": ["bad": CredentialPlaceholder.placeholder(for: "bad")]]
            )
        )
        #expect(await transport.requests.isEmpty)
    }
}

/// Records the options of every request and answers `204`.
actor OptionsRecordingTransport: HTTPTransport {
    private(set) var options: [HTTPTransportOptions] = []

    func perform(_: URLRequest, options: HTTPTransportOptions) async throws -> HTTPTransportResponse {
        self.options.append(options)
        return HTTPTransportResponse(status: 204, headers: [:], body: Data(), duration: 0)
    }
}
