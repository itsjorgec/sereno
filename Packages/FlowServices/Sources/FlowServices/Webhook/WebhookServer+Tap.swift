// WebhookServer+Tap — the test listener's view into the server: test routes, watched paths and one observation per
// request to a watched path (ADR 0046 §1, §2, §4). Requests to unwatched paths cost one set lookup.

import FlowEngine
import Foundation

/// A listening session's route for a Flow that is off or unsaved (ADR 0046 §2): checked like a real trigger, but a
/// request that passes is answered `200 {"captured": true}` and starts nothing.
struct WebhookTestRoute: Sendable, Hashable {
    var flowID: FlowID
    var actionID: ActionID
    var path: String
    var methods: [HTTPMethod]
    var credentialName: String
}

/// What owns a path: a real registration, else a test route.
enum WebhookRouteMatch: Sendable, Hashable {
    case live(WebhookRegistration)
    case test(WebhookTestRoute)

    var credentialName: String {
        switch self {
        case let .live(route): route.credentialName
        case let .test(route): route.credentialName
        }
    }

    var methods: [HTTPMethod] {
        switch self {
        case let .live(route): route.methods
        case let .test(route): route.methods
        }
    }
}

/// The tap's state (behind `WebhookServer.tapLock`).
struct WebhookTap: Sendable {
    /// The route keys (path after `/hooks/`) of the listening sessions.
    var watched: Set<String> = []
    var sink: (@Sendable (WebhookObservation) async -> Void)?

    /// Whether any session listens (requests to unowned paths are then counted).
    var isListening: Bool {
        !watched.isEmpty && sink != nil
    }
}

/// One request the server handed the listener: unmasked, and never logged; the listener masks it before it leaves.
struct WebhookObservation: Sendable {
    enum Kind: Sendable, Hashable {
        /// A request to a watched path (`route` is the path after `/hooks/`).
        case watched(route: String)
        /// A request to a path that no trigger owns.
        case otherPath
    }

    var kind: Kind
    var captureID: UUID
    var receivedAt: Date
    var method: String
    var path: String
    var rawQuery: String?
    var headers: [HTTPHeaderField]
    /// Empty when the body was never read.
    var body: Data
    var bodySize: Int
    var remoteAddress: String
    var isLoopback: Bool
    var status: Int
    var verdict: WebhookCaptureVerdict
    /// The unmasked T3 event when the request reached that stage.
    var event: JSONValue?
}

extension WebhookServer {
    /// Replaces the watched route keys (the listener calls this whenever its sessions change).
    nonisolated func setWatchedPaths(_ paths: Set<String>) {
        tapLock.withLock { $0.watched = paths }
    }

    /// Where observations go; `nil` detaches the listener.
    nonisolated func setTapSink(_ sink: (@Sendable (WebhookObservation) async -> Void)?) {
        tapLock.withLock { $0.sink = sink }
    }

    /// The route key of `path` when it is under `/hooks/`.
    static func routeKey(of path: String) -> String? {
        path.hasPrefix(hooksPrefix) ? String(path.dropFirst(hooksPrefix.count)) : nil
    }

    /// The sink, when a request to `path` (owned or not, as `owned` says) should be observed.
    nonisolated func tapSink(
        for path: String,
        owned: Bool
    ) -> (WebhookObservation.Kind, @Sendable (WebhookObservation) async -> Void)? {
        let tap = tapLock.withLock { $0 }
        guard tap.isListening, let sink = tap.sink else { return nil }
        if let key = Self.routeKey(of: path), tap.watched.contains(key) {
            return (.watched(route: key), sink)
        }
        return owned ? nil : (.otherPath, sink)
    }

    /// The verdict of a request the parser refused.
    static func parserVerdict(_ status: HTTPStatus) -> WebhookCaptureVerdict {
        switch status.code {
        case 413: .tooLarge
        case 431: .headersTooLarge
        default: .malformed
        }
    }
}
