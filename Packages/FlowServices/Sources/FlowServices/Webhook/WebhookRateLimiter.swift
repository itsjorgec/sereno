// WebhookRateLimiter — the per-address request limit of a LAN-bound Webhook listener (ADR 0020, ADR 0026
// "Hardening (2026-11-15)").

import Foundation
import Network

/// A sliding-window limit of `limit` requests per `window` seconds for each remote address.
///
/// Each address keeps at most `limit` timestamps, so memory is bounded by `limit × maxAddresses`. When more than
/// `maxAddresses` addresses are tracked, the ones with no request inside the window are dropped first, then the
/// one whose latest request is oldest. A refused request is not counted, so a caller that backs off for one
/// window is admitted again.
struct WebhookRateLimiter: Sendable {
    let limit: Int
    let window: TimeInterval
    let maxAddresses: Int
    private var requests: [String: [Date]] = [:]

    init(limit: Int, window: TimeInterval = 60, maxAddresses: Int = 1024) {
        self.limit = max(1, limit)
        self.window = window
        self.maxAddresses = max(1, maxAddresses)
    }

    /// The number of addresses currently tracked.
    var trackedAddresses: Int {
        requests.count
    }

    /// Records a request from `address` at `now` and answers whether it is within the limit.
    mutating func admit(_ address: String, at now: Date) -> Bool {
        let horizon = now.addingTimeInterval(-window)
        var recent = (requests[address] ?? []).filter { $0 > horizon }
        guard recent.count < limit else {
            requests[address] = recent
            return false
        }
        recent.append(now)
        requests[address] = recent
        if requests.count > maxAddresses {
            evict(before: horizon, keeping: address)
        }
        return true
    }

    /// Whole seconds, at least 1, until `address` is admitted again: when the oldest request it has inside the
    /// window leaves it (a refused request is never counted, so that is when the next one is admitted). The
    /// `Retry-After` of a `429` (response standard of 2026-12-15).
    func retryAfter(_ address: String, at now: Date) -> Int {
        let horizon = now.addingTimeInterval(-window)
        guard let oldest = (requests[address] ?? []).first(where: { $0 > horizon }) else { return 1 }
        let wait = oldest.addingTimeInterval(window).timeIntervalSince(now)
        return max(1, Int(wait.rounded(.up)))
    }

    private mutating func evict(before horizon: Date, keeping address: String) {
        requests = requests.filter { $0.key == address || ($0.value.last ?? .distantPast) > horizon }
        while requests.count > maxAddresses,
              let oldest = requests.filter({ $0.key != address })
              .min(by: { ($0.value.last ?? .distantPast) < ($1.value.last ?? .distantPast) })?.key
        {
            requests[oldest] = nil
        }
    }

    /// The key a connection from `endpoint` is limited under, or `nil` when it is not limited: the listener is
    /// loopback-only (`bindLAN` false), or the caller is on loopback (`127.0.0.0/8`, `::1`, `::ffff:127.x`).
    /// `includingLoopback` (tests only) limits loopback callers as well.
    static func key(for endpoint: NWEndpoint, bindLAN: Bool, includingLoopback: Bool = false) -> String? {
        guard bindLAN || includingLoopback, case let .hostPort(host, _) = endpoint else { return nil }
        guard includingLoopback || !isLoopback(host) else { return nil }
        return switch host {
        case let .ipv4(address): "\(address)"
        case let .ipv6(address): "\(address)"
        case let .name(name, _): name
        @unknown default: "\(host)"
        }
    }

    /// Whether `endpoint` is a loopback caller (for the request log line).
    static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return false }
        return isLoopback(host)
    }

    private static func isLoopback(_ host: NWEndpoint.Host) -> Bool {
        switch host {
        case let .ipv4(address): isLoopback(address)
        case let .ipv6(address): address.isLoopback || address.asIPv4.map(isLoopback) == true
        case let .name(name, _): name == "localhost"
        @unknown default: false
        }
    }

    /// The whole `127.0.0.0/8` block (`IPv4Address.isLoopback` covers only `127.0.0.1`).
    private static func isLoopback(_ address: IPv4Address) -> Bool {
        address.rawValue.first == 127
    }
}
