// TeamsBotFramework — the two Bot Framework services the Teams channel talks to (ADR 0040 §2, §4(d)): the signing keys
// that verify inbound activities (OpenID metadata → `jwks_uri` → keys, cached, refreshed every 24 hours and on an
// unknown `kid` at most once an hour) and the outbound access token (`client_credentials` with the app id and password,
// scope `https://api.botframework.com/.default`, cached until shortly before it expires). Both go through the injected
// `HTTPTransport`; nothing here logs a token, a secret or a response body.

import CryptoKit
import FlowEngine
import Foundation

/// The Bot Framework's published signing keys, cached (ADR 0040 §4(d)).
public actor TeamsSigningKeys {
    /// "https://login.botframework.com/v1/.well-known/openidconfiguration".
    public static let openIDConfigurationURL =
        URL(string: "https://login.botframework.com/v1/.well-known/openidconfiguration")!
    /// Keys older than this are fetched again before use (Microsoft: "at least once every 24 hours").
    public static let maxAge: TimeInterval = 24 * 3600
    /// An unknown `kid` refetches the set at most this often, so a stream of forged `kid`s cannot make Sereno hammer
    /// Microsoft.
    public static let unknownKeyRefetchInterval: TimeInterval = 3600
    /// After a failed fetch nothing is fetched again for this long, so an outage does not turn every request into
    /// two more calls to Microsoft.
    public static let failureBackoff: TimeInterval = 60

    private let transport: any HTTPTransport
    private let clock: any SchedulerClock
    private let configurationURL: URL
    private var keys: [String: TeamsJWK] = [:]
    private var fetchedAt: Date?
    private var inFlight: Task<[String: TeamsJWK]?, Never>?
    private var failedAt: Date?

    public init(
        transport: any HTTPTransport,
        clock: any SchedulerClock,
        configurationURL: URL = TeamsSigningKeys.openIDConfigurationURL
    ) {
        self.transport = transport
        self.clock = clock
        self.configurationURL = configurationURL
    }

    /// The key named `kid`. Fetches the set when none is cached or it is older than a day, and again on an unknown
    /// `kid` when the last fetch is at least an hour old. A failed refresh keeps using the cached keys.
    public func key(id kid: String) async -> Result<TeamsJWK, TeamsJWTFailure> {
        let now = await clock.now
        let stale = fetchedAt.map { now.timeIntervalSince($0) >= Self.maxAge } ?? true
        if stale {
            await refresh(at: now)
        }
        if let key = keys[kid] {
            return .success(key)
        }
        guard let fetchedAt else { return .failure(.keysUnavailable) }
        if !stale, now.timeIntervalSince(fetchedAt) >= Self.unknownKeyRefetchInterval {
            await refresh(at: now)
        }
        return keys[kid].map { .success($0) } ?? .failure(.unknownKey)
    }

    /// Fetches the set (one fetch at a time; concurrent callers share it).
    private func refresh(at now: Date) async {
        if let failedAt, now.timeIntervalSince(failedAt) < Self.failureBackoff {
            return
        }
        let task = inFlight ?? Task { [transport, configurationURL] in
            await Self.fetch(transport: transport, configurationURL: configurationURL)
        }
        inFlight = task
        let fetched = await task.value
        inFlight = nil
        if let fetched {
            keys = fetched
            fetchedAt = now
            failedAt = nil
            return
        }
        failedAt = now
        if fetchedAt == nil, !keys.isEmpty {
            fetchedAt = now
        }
    }

    private static func fetch(transport: any HTTPTransport, configurationURL: URL) async -> [String: TeamsJWK]? {
        guard let metadata = await getJSON(configurationURL, transport: transport),
              let jwks = metadata["jwks_uri"]?.stringValue.flatMap(URL.init(string:)),
              jwks.scheme?.lowercased() == "https"
        else { return nil }
        guard let document = await getJSON(jwks, transport: transport) else { return nil }
        let set = TeamsJWK.keySet(document)
        guard !set.isEmpty else { return nil }
        return Dictionary(set.map { ($0.keyID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func getJSON(_ url: URL, transport: any HTTPTransport) async -> JSONValue? {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let response = try? await transport.perform(
            request, options: HTTPTransportOptions(timeout: 10, followRedirects: false, maxResponseBytes: 1 << 20)
        ), (200 ..< 300).contains(response.status) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: response.body)
    }
}

/// The bot's outbound access token (ADR 0040 §4(d)): `POST https://login.microsoftonline.com/<tenant or
/// botframework.com>/oauth2/v2.0/token` with `client_credentials`. Cached per app id, tenant and password until five
/// minutes before it expires.
public actor TeamsTokenService {
    /// The scope every Bot Connector call needs.
    public static let scope = "https://api.botframework.com/.default"
    /// The tenant a multi-tenant bot asks (`login.microsoftonline.com/botframework.com`).
    public static let multiTenantAuthority = "botframework.com"
    /// A token is renewed this long before Microsoft says it expires.
    public static let renewBefore: TimeInterval = 300

    private struct Cached {
        var token: String
        var expiresAt: Date
    }

    private let transport: any HTTPTransport
    private let clock: any SchedulerClock
    private var cache: [String: Cached] = [:]

    public init(transport: any HTTPTransport, clock: any SchedulerClock) {
        self.transport = transport
        self.clock = clock
    }

    /// The token endpoint for `tenantID` (single-tenant bot) or the Bot Framework's tenant when it is blank.
    public static func tokenURL(tenantID: String?) -> URL? {
        let tenant = tenantID?.trimmingCharacters(in: .whitespaces) ?? ""
        let authority = tenant.isEmpty ? multiTenantAuthority : tenant
        guard authority.utf8.allSatisfy({ byte in
            (0x41 ... 0x5A).contains(byte) || (0x61 ... 0x7A).contains(byte) || (0x30 ... 0x39).contains(byte) ||
                byte == 0x2D || byte == 0x2E
        }) else { return nil }
        return URL(string: "https://login.microsoftonline.com/\(authority)/oauth2/v2.0/token")
    }

    /// A valid access token for the bot.
    /// - Throws: ``ApprovalChannelError`` (never with the password or a response body).
    public func token(appID: String, password: String, tenantID: String?) async throws -> String {
        let now = await clock.now
        let key = Self.cacheKey(appID: appID, password: password, tenantID: tenantID)
        if let cached = cache[key], cached.expiresAt > now {
            return cached.token
        }
        guard let url = Self.tokenURL(tenantID: tenantID) else {
            throw ApprovalChannelError("The Teams tenant ID is not valid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(Self.form([
            ("grant_type", "client_credentials"),
            ("client_id", appID),
            ("client_secret", password),
            ("scope", Self.scope),
        ]).utf8)
        let response: HTTPTransportResponse
        do {
            response = try await transport.perform(
                request, options: HTTPTransportOptions(timeout: 15, followRedirects: false, maxResponseBytes: 1 << 20)
            )
        } catch {
            throw ApprovalChannelError("Microsoft's sign-in service could not be reached.")
        }
        guard (200 ..< 300).contains(response.status),
              let body = try? JSONDecoder().decode(JSONValue.self, from: response.body),
              let token = body["access_token"]?.stringValue, !token.isEmpty
        else {
            throw ApprovalChannelError("Microsoft refused the Teams app ID or password (HTTP \(response.status)).")
        }
        let lifetime = body["expires_in"]?.doubleValue ?? body["expires_in"]?.stringValue.flatMap(Double.init) ?? 3600
        cache[key] = Cached(token: token, expiresAt: now.addingTimeInterval(max(0, lifetime - Self.renewBefore)))
        return token
    }

    /// Forgets the cached token (after the Bot Connector answered `401`).
    public func invalidate(appID: String, password: String, tenantID: String?) {
        cache[Self.cacheKey(appID: appID, password: password, tenantID: tenantID)] = nil
    }

    /// The password enters the key only as a hash, so a changed password asks again.
    private static func cacheKey(appID: String, password: String, tenantID: String?) -> String {
        let digest = SHA256.hash(data: Data(password.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(tenantID ?? "")|\(appID)|\(digest)"
    }

    static func form(_ fields: [(String, String)]) -> String {
        fields.map { name, value in "\(name)=\(percentEncoded(value))" }.joined(separator: "&")
    }

    /// RFC 3986 unreserved characters stay; every other byte is `%XX` (also used for URL path segments).
    static func percentEncoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )
}
