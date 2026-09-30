// HTTPParserTests — the Webhook listener's HTTP/1.1 parser, response writer and event helpers (PRD §7.1 T3,
// ADR 0020, ADR 0026 §3).

import FlowEngine
@testable import FlowServices
import Foundation
import Testing

@Suite("Webhook HTTP parsing (ADR 0026 §3)")
struct HTTPParserTests {
    private static func parse(_ text: String, maxHeader: Int = 16 << 10, maxBody: Int = 1 << 20)
        -> HTTPRequestParser.Progress
    {
        var parser = HTTPRequestParser(maxHeaderBytes: maxHeader, maxBodyBytes: maxBody)
        return parser.append(Data(text.utf8))
    }

    private static func request(_ progress: HTTPRequestParser.Progress) -> HTTPRequest? {
        if case let .complete(request) = progress {
            return request
        }
        return nil
    }

    @Test("A POST with headers and a Content-Length body parses; names are lower-cased, lookup is case-insensitive")
    func validPost() throws {
        let progress = Self.parse(
            "POST /hooks/a?x=1 HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\n"
                + "X-Tag: one\r\nx-tag:  two \r\nContent-Length: 7\r\n\r\n{\"a\":1}"
        )
        let request = try #require(Self.request(progress))
        #expect(request.method == "POST")
        #expect(request.target == "/hooks/a?x=1")
        #expect(request.path == "/hooks/a")
        #expect(request.rawQuery == "x=1")
        #expect(request.header("CONTENT-TYPE") == "application/json")
        #expect(request.header("X-Tag") == "one, two")
        #expect(request.headers.first?.name == "host")
        #expect(String(bytes: request.body, encoding: .utf8) == "{\"a\":1}")
        #expect(request.header("missing") == nil)
    }

    @Test("A request split into one-byte packets completes only at its last byte")
    func splitAcrossChunks() throws {
        let text = "PUT /hooks/b HTTP/1.0\r\nContent-Length: 3\r\n\r\nabc"
        var parser = HTTPRequestParser(maxHeaderBytes: 1024, maxBodyBytes: 1024)
        #expect(!parser.hasReceivedBytes)
        var last: HTTPRequestParser.Progress = .needMore
        for (index, byte) in Array(text.utf8).enumerated() {
            last = parser.append(Data([byte]))
            if index < text.utf8.count - 1 {
                #expect(last == .needMore)
            }
        }
        let request = try #require(Self.request(last))
        #expect(request.body == Data("abc".utf8))
        #expect(request.rawQuery == nil)
        #expect(parser.append(Data("more".utf8)) == last)
    }

    @Test("Pipelined bytes after the first request are ignored")
    func pipelinedLeftovers() throws {
        let progress = Self.parse(
            "POST /hooks/a HTTP/1.1\r\nContent-Length: 2\r\n\r\nokGET /hooks/b HTTP/1.1\r\n\r\n"
        )
        let request = try #require(Self.request(progress))
        #expect(request.body == Data("ok".utf8))
        #expect(request.target == "/hooks/a")
    }

    @Test("Without Content-Length the body is empty and trailing bytes are ignored")
    func missingContentLength() throws {
        let request = try #require(Self.request(Self.parse("POST /hooks/a HTTP/1.1\r\nHost: x\r\n\r\nstray body")))
        #expect(request.body.isEmpty)
    }

    @Test(
        "Malformed requests are 400, Transfer-Encoding is 501",
        arguments: [
            ("GARBAGE\r\n\r\n", 400),
            ("\r\n\r\n", 400),
            ("GET /x\r\n\r\n", 400),
            ("GET x HTTP/1.1\r\n\r\n", 400),
            ("GET /x HTTP/2.0\r\n\r\n", 400),
            ("GET  /x HTTP/1.1\r\n\r\n", 400),
            ("G(T /x HTTP/1.1\r\n\r\n", 400),
            ("GET /x HTTP/1.1\r\nNoColon\r\n\r\n", 400),
            ("GET /x HTTP/1.1\r\nBad Name: v\r\n\r\n", 400),
            ("GET /x HTTP/1.1\r\n folded\r\n\r\n", 400),
            ("POST /x HTTP/1.1\r\nContent-Length: abc\r\n\r\n", 400),
            ("POST /x HTTP/1.1\r\nContent-Length: -1\r\n\r\n", 400),
            ("POST /x HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n", 400),
            ("POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n", 501),
        ]
    )
    func rejected(text: String, code: Int) {
        guard case let .failed(status) = Self.parse(text) else {
            Issue.record("expected \(code) for \(text.debugDescription)")
            return
        }
        #expect(status.code == code)
    }

    @Test("Repeated equal Content-Length values are accepted")
    func repeatedContentLength() throws {
        let text = "POST /x HTTP/1.1\r\nContent-Length: 1, 1\r\nContent-Length: 1\r\n\r\nz"
        #expect(try #require(Self.request(Self.parse(text))).body == Data("z".utf8))
    }

    @Test("An oversized header block is 431, with or without its terminator")
    func oversizedHeader() {
        let long = "GET /x HTTP/1.1\r\nX-Pad: " + String(repeating: "a", count: 100)
        #expect(Self.parse(long, maxHeader: 64) == .failed(.headerFieldsTooLarge))
        #expect(Self.parse(long + "\r\n\r\n", maxHeader: 64) == .failed(.headerFieldsTooLarge))
        #expect(Self.parse("GET /x HTTP/1.1\r\nX-Pad: a", maxHeader: 64) == .needMore)
    }

    @Test("A declared body over the cap is 413 before the body arrives")
    func oversizedBody() {
        #expect(Self.parse("POST /x HTTP/1.1\r\nContent-Length: 17\r\n\r\n", maxBody: 16) == .failed(.contentTooLarge))
        #expect(
            Self.parse("POST /x HTTP/1.1\r\nContent-Length: 99999999999999999999999\r\n\r\n")
                == .failed(.contentTooLarge)
        )
        #expect(Self.parse("POST /x HTTP/1.1\r\nContent-Length: 16\r\n\r\nshort", maxBody: 16) == .needMore)
    }

    @Test("The writer emits status line, Content-Type, Content-Length, Connection: close and extra fields")
    func writer() {
        let response = HTTPResponse(
            status: .methodNotAllowed,
            json: ["error": "no"],
            headers: [HTTPHeaderField(name: "Allow", value: "GET, POST")]
        )
        let text = String(bytes: HTTPResponseWriter.bytes(for: response), encoding: .utf8)
        #expect(text == "HTTP/1.1 405 Method Not Allowed\r\nContent-Type: application/json; charset=utf-8\r\n"
            + "Content-Length: 14\r\nConnection: close\r\nAllow: GET, POST\r\n\r\n{\"error\":\"no\"}")
        let head = String(bytes: HTTPResponseWriter.bytes(for: response, omitBody: true), encoding: .utf8)
        #expect(head?.hasSuffix("GET, POST\r\n\r\n") == true)
        let empty = String(bytes: HTTPResponseWriter.bytes(for: HTTPResponse(status: .unauthorized)), encoding: .utf8)
        #expect(empty == "HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        #expect(HTTPResponseWriter.encode(.number(.nan)) == Data("{}".utf8))
        #expect(HTTPStatus.ok.description == "200")
    }

    @Test("Outcomes map to 202 run_id, 200 value or {}, and 500 error")
    func outcomes() {
        #expect(WebhookServer.response(for: .accepted(runID: "r1")) == HTTPResponse(status: .accepted, json: [
            "run_id": "r1",
        ]))
        #expect(WebhookServer.response(for: .result(nil)).body == Data("{}".utf8))
        #expect(WebhookServer.response(for: .result([1, "a"])).body == Data("[1,\"a\"]".utf8))
        #expect(WebhookServer.response(for: .failed("x")).status == .internalServerError)
    }

    @Test("Query parsing: percent-decoding, + as space, repeated keys keep the last value, bare keys are empty")
    func query() {
        #expect(WebhookEvent.query(nil) == [:])
        #expect(WebhookEvent.query("") == [:])
        #expect(WebhookEvent.query("a=1&a=2&b=x+y%21&flag&=skip&&c=%zz") == [
            "a": "2", "b": "x y!", "flag": "", "c": "%zz",
        ])
    }

    @Test("Body: JSON for application/json (with parameters), text otherwise, empty for non-UTF-8")
    func body() throws {
        func request(_ type: String?, _ body: Data) -> HTTPRequest {
            HTTPRequest(
                method: "POST",
                target: "/",
                headers: type.map { [HTTPHeaderField(name: "content-type", value: $0)] } ?? [],
                body: body
            )
        }
        #expect(try WebhookEvent.body(of: request("Application/JSON; charset=utf-8", Data("{\"a\":[1]}".utf8)))
            == ["a": [1]])
        #expect(try WebhookEvent.body(of: request("text/plain", Data("{\"a\":1}".utf8))) == "{\"a\":1}")
        #expect(try WebhookEvent.body(of: request(nil, Data([0xFF, 0xFE]))) == "")
        #expect(try WebhookEvent.body(of: request("application/json", Data())) == "")
        #expect(throws: WebhookEvent.InvalidJSON.self) {
            try WebhookEvent.body(of: request("application/json", Data("{".utf8)))
        }
    }

    @Test("constantTimeEquals matches only identical byte strings")
    func constantTime() {
        #expect(WebhookEvent.constantTimeEquals(Array("secret".utf8), Array("secret".utf8)))
        #expect(!WebhookEvent.constantTimeEquals(Array("secreT".utf8), Array("secret".utf8)))
        #expect(!WebhookEvent.constantTimeEquals(Array("secret1".utf8), Array("secret".utf8)))
        #expect(!WebhookEvent.constantTimeEquals(Array("secre".utf8), Array("secret".utf8)))
        #expect(!WebhookEvent.constantTimeEquals([], Array("s".utf8)))
        #expect(WebhookEvent.constantTimeEquals([], []))
    }

    @Test("Generated secrets are 43 base64url characters and differ")
    func generatedSecret() {
        let first = WebhookEvent.generateSecret()
        #expect(first.count == 43)
        #expect(first.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(first != WebhookEvent.generateSecret())
        #expect(WebhookEvent.credentialName(flowSlug: "garage", slug: "hook") == "webhook.garage.hook")
    }
}
