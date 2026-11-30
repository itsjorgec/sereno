// ReachabilityCheck — "Check reachability" (ADR 0040 §6, D-146): one GET to <public_url>/approvals/health?check=<nonce>
// on the user's click, passing only when this process's own listener received that nonce. Never automatic.

import FlowEngine
import Foundation

/// The outcome line under the button (D-146).
public enum ReachabilityResult: Sendable, Hashable {
    /// The nonce came back through the tunnel.
    case reachable(host: String, at: Date)
    /// The request did not complete, or completed without reaching Sereno.
    case notReachable(host: String, cause: Cause)
    /// No public URL is stored.
    case noPublicURL
    /// The listener is off: no Slack, Discord or Teams channel is on (or it failed to bind).
    case listenerOff

    public enum Cause: String, Sendable, Hashable {
        /// The name was not found.
        case dns
        /// The secure connection failed.
        case tls
        /// No answer within 10 seconds.
        case timeout
        /// Something answered, but the nonce never arrived at this listener.
        case notForwarded = "not_forwarded"
        /// The connection failed some other way (refused, reset, offline): no tunnel answered.
        case unreachable
    }

    /// D-146's sentence, with the time in `wording`'s zone and `port` the listener's.
    public func sentence(wording: ApprovalWording = ApprovalWording(), port: UInt16) -> String {
        switch self {
        case let .reachable(host, at):
            "Reachable through \(host). Checked at \(wording.time(at))."
        case .noPublicURL:
            "Set a public URL first."
        case .listenerOff:
            "Turn on a Slack, Discord or Teams channel first."
        case let .notReachable(host, cause):
            switch cause {
            case .dns:
                "Not reachable: \(host) was not found. Check the spelling, or that the tunnel is running."
            case .tls:
                "Not reachable: the secure connection to \(host) failed."
            case .timeout:
                "Not reachable: no answer within 10 seconds. Is the tunnel running on this Mac?"
            case .unreachable:
                "Not reachable: \(host) could not be reached. Is the tunnel running on this Mac?"
            case .notForwarded:
                "Not reachable: \(host) answered, but the request never arrived at Sereno. Check that the "
                    + "tunnel forwards /approvals/ to 127.0.0.1:\(port)."
            }
        }
    }
}

/// Runs one check: mints a 128-bit nonce, registers it with the listener, sends one GET through the transport
/// (10 s, no redirects, the HTTP Request executor's transport) and asks the listener whether the nonce arrived.
/// A `204` from anything else proves nothing and is ignored.
struct ReachabilityCheck {
    static let timeout: TimeInterval = 10

    let transport: any HTTPTransport
    let server: ApprovalServer
    let clock: any SchedulerClock

    func run(publicURL: String) async -> ReachabilityResult {
        guard let url = URL(string: publicURL), let host = url.host() else { return .noPublicURL }
        let nonce = Self.makeNonce()
        guard let target = URL(string: publicURL + ApprovalServer.healthPath + "?check=" + nonce) else {
            return .noPublicURL
        }
        await server.expect(nonce: nonce)
        var request = URLRequest(url: target)
        request.httpMethod = "GET"
        request.timeoutInterval = Self.timeout
        var failure: ReachabilityResult.Cause?
        do {
            _ = try await transport.perform(
                request, options: HTTPTransportOptions(timeout: Self.timeout, followRedirects: false)
            )
        } catch let error as HTTPTransportError {
            failure = Self.cause(of: error)
        } catch {
            failure = .timeout
        }
        if await server.consume(nonce: nonce) {
            return await .reachable(host: host, at: clock.now)
        }
        return .notReachable(host: host, cause: failure ?? .notForwarded)
    }

    /// 32 lower-case hex digits.
    static func makeNonce() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0 ..< 16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
            .reduce(into: "") { text, byte in
                text += byte < 16 ? "0" + String(byte, radix: 16) : String(byte, radix: 16)
            }
    }

    /// DNS failures arrive as `connection` errors carrying the URLError code (`-1003` cannot find host, `-1006` DNS
    /// lookup failed); the transport keeps its error enum, so the code is read from the detail.
    static func cause(of error: HTTPTransportError) -> ReachabilityResult.Cause {
        switch error {
        case .timeout: .timeout
        case .tls: .tls
        case let .connection(detail):
            detail.contains("URLError -1003)") || detail.contains("URLError -1006)") ? .dns : .unreachable
        case .responseTooLarge: .notForwarded
        }
    }
}
