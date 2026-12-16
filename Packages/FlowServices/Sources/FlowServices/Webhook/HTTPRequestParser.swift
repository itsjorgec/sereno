// HTTPRequestParser — the incremental HTTP/1.1 request parser behind the Webhook listener (PRD §7.1 T3,
// ADR 0020, ADR 0026 §3).

import Foundation

/// One header field, its name lower-cased (field names are case-insensitive, RFC 9110 §5.1).
struct HTTPHeaderField: Sendable, Hashable {
    var name: String
    var value: String
}

/// One parsed HTTP/1.1 request: the request line, the header fields and the `Content-Length` body
/// (ADR 0026 §3).
struct HTTPRequest: Sendable, Hashable {
    /// The method token exactly as sent (`POST`); methods are case-sensitive (RFC 9110 §9.1).
    var method: String
    /// The request target as sent (`/hooks/deploy?x=1`).
    var target: String
    /// The header fields in arrival order, names lower-cased.
    var headers: [HTTPHeaderField]
    /// The body: exactly `Content-Length` bytes, or empty when the header is absent.
    var body: Data

    /// The target up to the first `?`.
    var path: String {
        String(target.prefix { $0 != "?" })
    }

    /// The raw text after the first `?`, or `nil` when the target has no query.
    var rawQuery: String? {
        guard let mark = target.firstIndex(of: "?") else { return nil }
        return String(target[target.index(after: mark)...])
    }

    /// The value of the header `name` (case-insensitive); repeated fields are joined with `", "`
    /// (RFC 9110 §5.3).
    func header(_ name: String) -> String? {
        let lowered = name.lowercased()
        let values = headers.filter { $0.name == lowered }.map(\.value)
        return values.isEmpty ? nil : values.joined(separator: ", ")
    }
}

/// What could be read of a request the parser refused: the request line and the header fields that parse, for
/// the test listener (ADR 0046 §1). Never routed, never answered from.
struct HTTPRequestHead: Sendable, Hashable {
    var method: String
    var target: String
    var headers: [HTTPHeaderField]
    /// The declared `Content-Length`, when one parsed; the body itself is never read.
    var declaredBodyBytes: Int?

    var path: String {
        String(target.prefix { $0 != "?" })
    }

    var rawQuery: String? {
        guard let mark = target.firstIndex(of: "?") else { return nil }
        return String(target[target.index(after: mark)...])
    }
}

/// An incremental HTTP/1.1 request parser over raw bytes (ADR 0026 §3).
///
/// Feed it whatever the socket delivers with ``append(_:)``; it answers ``Progress/needMore`` until one whole
/// request has arrived. Only `Content-Length` bodies are understood: any `Transfer-Encoding` is `501`, a header
/// block over `maxHeaderBytes` or with more than `maxHeaderCount` fields is `431`, a declared body over
/// `maxBodyBytes` is `413` (answered before the body is read, so an oversized body is never buffered), anything
/// malformed is `400`. The server handles one request per connection, so bytes after the first request (a
/// pipelined second request) are ignored.
struct HTTPRequestParser: Sendable {
    /// What the parser knows after the bytes so far.
    enum Progress: Sendable, Hashable {
        case needMore
        case complete(HTTPRequest)
        case failed(HTTPStatus)
    }

    private struct Head {
        var method: String
        var target: String
        var headers: [HTTPHeaderField]
        var contentLength: Int
    }

    let maxHeaderBytes: Int
    let maxBodyBytes: Int
    let maxHeaderCount: Int
    private var buffer = Data()
    private var head: Head?
    private var bodyStart = 0
    private var result: Progress = .needMore

    init(maxHeaderBytes: Int, maxBodyBytes: Int, maxHeaderCount: Int = 100) {
        self.maxHeaderBytes = maxHeaderBytes
        self.maxBodyBytes = maxBodyBytes
        self.maxHeaderCount = maxHeaderCount
    }

    /// Whether any byte has been received yet.
    var hasReceivedBytes: Bool {
        !buffer.isEmpty || head != nil
    }

    /// Appends `bytes` and reports the progress; once complete or failed, further bytes change nothing.
    mutating func append(_ bytes: Data) -> Progress {
        guard case .needMore = result else { return result }
        buffer.append(bytes)
        result = advance()
        return result
    }

    /// After a failure (or a peer that went away mid-request), the request line and the header fields that could
    /// be read, best effort: at most `maxHeaderBytes` of the head and `maxHeaderCount` fields, malformed fields
    /// skipped; `nil` when no request line parses. The body is never read (ADR 0046 §1).
    var partialHead: HTTPRequestHead? {
        if let head {
            return HTTPRequestHead(
                method: head.method, target: head.target, headers: head.headers,
                declaredBodyBytes: head.contentLength
            )
        }
        let end = Self.headerEnd(in: buffer)?.lowerBound ?? buffer.count
        let bytes = buffer.prefix(min(end, maxHeaderBytes))
        guard let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) else {
            return nil
        }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let parts = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, Self.isToken(parts[0]), parts[1].hasPrefix("/"),
              !parts[1].contains(where: \.isWhitespace)
        else { return nil }
        // The last line may be cut short by the cap; it is dropped unless the head ended.
        if end > maxHeaderBytes || Self.headerEnd(in: buffer) == nil, !lines.isEmpty {
            lines.removeLast()
        }
        let headers = lines.prefix(maxHeaderCount).compactMap { try? Self.parseField($0) }
        let declared = headers.last { $0.name == "content-length" }.flatMap { Int($0.value) }
        return HTTPRequestHead(method: parts[0], target: parts[1], headers: headers, declaredBodyBytes: declared)
    }

    private mutating func advance() -> Progress {
        if head == nil {
            guard let end = Self.headerEnd(in: buffer) else {
                return buffer.count > maxHeaderBytes ? .failed(.headerFieldsTooLarge) : .needMore
            }
            guard end.lowerBound <= maxHeaderBytes else { return .failed(.headerFieldsTooLarge) }
            do {
                let parsed = try Self.parseHead(
                    buffer[buffer.startIndex ..< buffer.startIndex + end.lowerBound],
                    maxHeaderCount: maxHeaderCount
                )
                guard parsed.contentLength <= maxBodyBytes else {
                    head = parsed
                    return .failed(.contentTooLarge)
                }
                head = parsed
                bodyStart = end.upperBound
            } catch {
                return .failed(error.status)
            }
        }
        guard let head, buffer.count - bodyStart >= head.contentLength else { return .needMore }
        let bodyRange = (buffer.startIndex + bodyStart) ..< (buffer.startIndex + bodyStart + head.contentLength)
        let request = HTTPRequest(
            method: head.method,
            target: head.target,
            headers: head.headers,
            body: Data(buffer[bodyRange])
        )
        buffer = Data()
        return .complete(request)
    }

    /// The range of the first `CRLF CRLF`, as offsets from the buffer's start.
    private static func headerEnd(in data: Data) -> Range<Int>? {
        let terminator = Data("\r\n\r\n".utf8)
        guard let range = data.firstRange(of: terminator) else { return nil }
        let start = range.lowerBound - data.startIndex
        return start ..< (start + terminator.count)
    }

    private struct HeadError: Error {
        var status: HTTPStatus
    }

    private static func parseHead(_ bytes: Data, maxHeaderCount: Int) throws(HeadError) -> Head {
        guard let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) else {
            throw HeadError(status: .badRequest)
        }
        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst()
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, isToken(parts[0]), parts[1].hasPrefix("/"), !parts[1].contains(where: \.isWhitespace),
              parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0"
        else { throw HeadError(status: .badRequest) }
        guard lines.count <= maxHeaderCount else { throw HeadError(status: .headerFieldsTooLarge) }
        var headers: [HTTPHeaderField] = []
        for line in lines {
            try headers.append(parseField(line))
        }
        return try Head(method: parts[0], target: parts[1], headers: headers, contentLength: contentLength(headers))
    }

    private static func parseField(_ line: String) throws(HeadError) -> HTTPHeaderField {
        guard let colon = line.firstIndex(of: ":") else { throw HeadError(status: .badRequest) }
        let name = String(line[..<colon])
        guard isToken(name) else { throw HeadError(status: .badRequest) }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        return HTTPHeaderField(name: name.lowercased(), value: value)
    }

    /// The declared body length: `0` when absent; `501` for any `Transfer-Encoding`; `400` for a malformed or
    /// conflicting `Content-Length` (RFC 9112 §6.3).
    private static func contentLength(_ headers: [HTTPHeaderField]) throws(HeadError) -> Int {
        if headers.contains(where: { $0.name == "transfer-encoding" }) {
            throw HeadError(status: .notImplemented)
        }
        let values = Set(
            headers.filter { $0.name == "content-length" }
                .flatMap { $0.value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        )
        guard let only = values.first else { return 0 }
        guard values.count == 1, !only.isEmpty, only.utf8.allSatisfy({ (0x30 ... 0x39).contains($0) }) else {
            throw HeadError(status: .badRequest)
        }
        // More digits than an Int holds is certainly over any cap.
        return Int(only) ?? Int.max
    }

    /// Whether `text` is a non-empty RFC 9110 §5.6.2 token.
    private static func isToken(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "a" ... "z", "A" ... "Z", "0" ... "9": true
            case "!", "#", "$", "%", "&", "'", "*", "+", "-", ".", "^", "_", "`", "|", "~": true
            default: false
            }
        }
    }
}
