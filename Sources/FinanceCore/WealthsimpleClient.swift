import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

// Talks to Wealthsimple the way its own web app does, ported from ws-api (github.com/gboudreau/ws-api-python).
// Read-only: the session is asked for the "invest.read trade.read tax.read" scope, and only two read queries are sent.
// Your password goes to Wealthsimple when you sign in and is never kept; the session's tokens are kept in the Keychain.

/// A signed-in session: what's kept in the Keychain.
public struct WealthsimpleSession: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var clientID: String
    public var deviceID: String
    public var sessionID: String
    public var identityID: String?
    public var email: String
}

public enum WealthsimpleError: LocalizedError, Equatable {
    case needsCode
    case signInFailed(String)
    case approvalTimedOut
    case notSignedIn
    case sessionExpired
    case unexpected(String)

    public var errorDescription: String? {
        switch self {
        case .needsCode: "Enter the code from your authenticator app or text message."
        case .signInFailed(let m): "Wealthsimple didn't sign you in: \(m)"
        case .approvalTimedOut: "The sign-in wasn't approved in the Wealthsimple app within two minutes."
        case .notSignedIn: "Not signed in to Wealthsimple."
        case .sessionExpired: "The Wealthsimple session has ended. Sign in again."
        case .unexpected(let m): "Wealthsimple sent something unexpected: \(m)"
        }
    }
}

/// The Keychain item holding the session. Off the Mac (the engine's checks on Linux), where there's no Keychain, it's
/// kept in memory instead and gone when the program ends.
public enum WealthsimpleKeychain {
#if canImport(Security)
    static let service = "local.finances.app.wealthsimple"

    /// One item per profile (`ProfileStore.keychainAccount`), so a demo never sees your sign-in.
    static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public static func load(account: String) -> WealthsimpleSession? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(WealthsimpleSession.self, from: data)
    }

    @discardableResult
    public static func save(_ s: WealthsimpleSession, account: String) -> Bool {
        guard let data = try? JSONEncoder().encode(s) else { return false }
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query(account) as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        var add = query(account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecAttrLabel as String] = "Financy – Wealthsimple session"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    public static func delete(account: String) { SecItemDelete(query(account) as CFDictionary) }
#else
    private static let memory = Memory()

    private final class Memory: @unchecked Sendable {
        let lock = NSLock()
        var sessions: [String: Data] = [:]
    }

    public static func load(account: String) -> WealthsimpleSession? {
        let data = memory.lock.withLock { memory.sessions[account] }
        return data.flatMap { try? JSONDecoder().decode(WealthsimpleSession.self, from: $0) }
    }

    @discardableResult
    public static func save(_ s: WealthsimpleSession, account: String) -> Bool {
        guard let data = try? JSONEncoder().encode(s) else { return false }
        memory.lock.withLock { memory.sessions[account] = data }
        return true
    }

    public static func delete(account: String) { _ = memory.lock.withLock { memory.sessions.removeValue(forKey: account) } }
#endif
}

/// Raw JSON from the API.
public typealias WSJSON = [String: Any]

/// Wealthsimple's own hosts: the only ones the client ever calls, redirects and the login page's script included.
public enum WealthsimpleHosts {
    public static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "wealthsimple.com" || host.hasSuffix(".wealthsimple.com")
    }

    /// The web app's `app-<hex>.js` script the login page names, resolved against the page; nil when it's off Wealthsimple.
    public static func appScript(inLoginPage html: String, page: URL) -> URL? {
        guard let src = WealthsimpleClient.firstMatch(#"<script[^>]*src="([^"]+/app-[a-f0-9]+\.js)""#, in: html),
              let url = URL(string: src, relativeTo: page)?.absoluteURL, allows(url) else { return nil }
        return url
    }
}

/// Follows a redirect only to another Wealthsimple host; any other is refused and its 3xx answer comes back instead.
public final class WealthsimpleRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(WealthsimpleHosts.allows(request.url) ? request : nil)
    }
}

public actor WealthsimpleClient {
    static let tokenURL = URL(string: "https://api.production.wealthsimple.com/v1/oauth/v2/token")!
    static let tokenInfoURL = URL(string: "https://api.production.wealthsimple.com/v1/oauth/v2/token/info")!
    static let passkeyOptionsURL = URL(string: "https://api.production.wealthsimple.com/v1/webauthn/authentication/options")!
    static let challengeURL = URL(string: "https://api.production.wealthsimple.com/v1/login_challenge")!
    static let graphqlURL = URL(string: "https://my.wealthsimple.com/graphql")!
    static let loginPage = URL(string: "https://my.wealthsimple.com/app/login")!
    static let scope = "invest.read trade.read tax.read"
    static let fallbackClientID = "4da53ac2b03225bed1550eba8e4611e086c7b905a3855e6ed12ea08c246758fa"
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    public private(set) var session: WealthsimpleSession?
    /// The sign-in in progress: kept between the password and the code.
    var attempt: (device: String, client: String, session: String)?
    var askedForCode = false
    var passkeyAttempt: (device: String, client: String, session: String, key: String)?
    /// Headers of the last response.
    var lastHeaders: [String: String] = [:]
    let http: URLSession
    let cookies: HTTPCookieStorage
    /// Called whenever the tokens change, so they can be saved.
    let onSessionChange: @Sendable (WealthsimpleSession?) -> Void

    public init(session: WealthsimpleSession?, onSessionChange: @escaping @Sendable (WealthsimpleSession?) -> Void) {
        self.session = session
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept-Language": "en-CA,en;q=0.9"]
        config.timeoutIntervalForRequest = 30
        #if canImport(Darwin)
        cookies = config.httpCookieStorage ?? HTTPCookieStorage()
        #else
        // swift-corelibs-foundation has no public initialiser; it gives an ephemeral configuration its own cookie
        // storage in memory, so the fallback isn't reached.
        cookies = config.httpCookieStorage ?? .shared
        #endif
        http = URLSession(configuration: config, delegate: WealthsimpleRedirects(), delegateQueue: nil)
        self.onSessionChange = onSessionChange
    }

    // MARK: Sign in

    /// The device id cookie and the web app's client id, read from the login page.
    func bootstrap() async -> (deviceID: String, clientID: String) {
        var device = UUID().uuidString.lowercased(), client = Self.fallbackClientID
        guard let (data, resp) = try? await http.data(from: Self.loginPage), WealthsimpleHosts.allows(resp.url),
              let html = String(data: data, encoding: .utf8) else {
            return (device, client)
        }
        if let c = cookies.cookies(for: Self.loginPage)?.first(where: { $0.name == "wssdi" }) { device = c.value }
        if let url = WealthsimpleHosts.appScript(inLoginPage: html, page: Self.loginPage),
           let (js, jsResp) = try? await http.data(from: url), WealthsimpleHosts.allows(jsResp.url),
           let text = String(data: js, encoding: .utf8),
           let id = Self.firstMatch(#""production"[^}]*clientId:"([a-f0-9]+)""#, in: text) {
            client = id
        }
        WealthsimpleLog.write("bootstrap: device id \(device == "" ? "missing" : "from cookie or new"), client id \(client == Self.fallbackClientID ? "ws-api's (matches the site's today)" : "from the site, new")")
        return (device, client)
    }

    static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    /// Signs in. Throws `.needsCode` when Wealthsimple wants a two-step code: call again with `code`.
    /// When it asks for approval in the Wealthsimple app instead, this waits up to two minutes for it.
    /// `password` is sent to Wealthsimple only, and not kept.
    public func signIn(email: String, password: String, code: String?) async throws -> WealthsimpleSession {
        // The code goes in with the same device and session as the attempt that asked for it, as Wealthsimple's site does.
        let hasCode = !(code ?? "").isEmpty
        let ids: (device: String, client: String, session: String)
        if hasCode, let a = attempt { ids = a } else {
            let (d, c) = await bootstrap()
            ids = (d, c, UUID().uuidString.lowercased())
            attempt = ids
            askedForCode = false
        }
        let (device, client, sessionID) = ids
        var base = ["x-ws-session-id": sessionID, "x-ws-device-id": device]

        let (cc, _) = try await post(Self.tokenURL, ["grant_type": "client_credentials", "scope": "read", "client_id": client], headers: base)
        guard let clientToken = cc["access_token"] as? String else { throw WealthsimpleError.unexpected("no client token") }

        let body: WSJSON = ["grant_type": "password", "username": email, "password": password, "skip_provision": "true",
                            "scope": Self.scope, "client_id": client, "otp_claim": NSNull()]
        base["x-wealthsimple-client"] = "@wealthsimple/wealthsimple"
        base["x-ws-profile"] = "undefined"
        base["Authorization"] = "Bearer \(clientToken)"
        var headers = base
        if let code, !code.isEmpty { headers["x-wealthsimple-otp"] = "\(code.filter(\.isNumber));remember=true" }
        var (r, _) = try await post(Self.tokenURL, body, headers: headers)

        if r["error"] as? String == "login_challenge_required", let challenge = r["login_challenge_id"] as? String {
            try await waitForApproval(challenge, clientToken: clientToken, base: base)
            var h = base
            h["x-wealthsimple-login-challenge-id"] = challenge
            (r, _) = try await post(Self.tokenURL, body, headers: h)
        }
        if let err = r["error"] as? String {
            // Wealthsimple answers "invalid_grant" both for a wrong password and when it wants a code; a header naming
            // the code tells them apart.
            let otpHeader = lastHeaders.first { $0.key.lowercased().contains("otp") }
            if err == "invalid_grant" && !hasCode {
                askedForCode = otpHeader != nil
                throw WealthsimpleError.needsCode
            }
            if err == "invalid_grant" && hasCode {
                attempt = nil
                throw WealthsimpleError.signInFailed("the email, password or code wasn't accepted. If your account signs in with a passkey, use Sign in with a passkey instead.")
            }
            attempt = nil
            throw WealthsimpleError.signInFailed((r["error_description"] as? String) ?? err)
        }
        attempt = nil
        guard let access = r["access_token"] as? String, let refresh = r["refresh_token"] as? String else {
            throw WealthsimpleError.unexpected("no access token")
        }
        var s = WealthsimpleSession(accessToken: access, refreshToken: refresh, clientID: client, deviceID: device,
                                    sessionID: sessionID, identityID: nil, email: email)
        session = s
        s.identityID = try await identityID()
        session = s
        onSessionChange(s)
        return s
    }

    // MARK: Passkey

    /// Starts a passkey sign-in: Wealthsimple's challenge, as WebAuthn request options (JSON) for a browser on
    /// my.wealthsimple.com to sign with your passkey.
    public func passkeyOptions() async throws -> String {
        let (device, client) = await bootstrap()
        let sessionID = UUID().uuidString.lowercased()
        let base = ["x-ws-session-id": sessionID, "x-ws-device-id": device]
        let (cc, _) = try await post(Self.tokenURL, ["grant_type": "client_credentials", "scope": "read", "client_id": client], headers: base)
        guard let appToken = cc["access_token"] as? String else { throw WealthsimpleError.unexpected("no app token") }
        let (r, status) = try await send(Self.passkeyOptionsURL, method: "POST", body: nil,
                                         headers: base.merging(["x-wealthsimple-client": "@wealthsimple/wealthsimple",
                                                                "Authorization": "Bearer \(appToken)"]) { $1 })
        guard status < 300, let options = r["options"] as? WSJSON, let challenge = options["challenge"] as? String, !challenge.isEmpty,
              let key = r["challenge_key"] as? String, !key.isEmpty else {
            throw WealthsimpleError.unexpected(Self.errorText(r) ?? "no passkey challenge (HTTP \(status))")
        }
        passkeyAttempt = (device, client, sessionID, key)
        let data = try JSONSerialization.data(withJSONObject: options)
        return String(decoding: data, as: UTF8.self)
    }

    /// Finishes a passkey sign-in with the browser's assertion (the JSON the snippet copied).
    public func signIn(passkeyAssertion text: String, email: String) async throws -> WealthsimpleSession {
        guard let a = passkeyAttempt else { throw WealthsimpleError.signInFailed("start again: the passkey challenge is gone.") }
        guard let assertion = try? JSONSerialization.jsonObject(with: Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)) as? WSJSON,
              assertion["type"] as? String == "public-key", assertion["id"] != nil, assertion["rawId"] != nil,
              let resp = assertion["response"] as? WSJSON,
              ["authenticatorData", "clientDataJSON", "signature"].allSatisfy({ resp[$0] != nil }) else {
            throw WealthsimpleError.signInFailed("what was pasted isn't a passkey assertion. Run the snippet again and paste what it copies.")
        }
        passkeyAttempt = nil
        let body: WSJSON = ["grant_type": "webauthn", "challenge_key": a.key, "webauthn_credential": assertion, "skip_provision": true,
                            "redirect_uri": "https://my.wealthsimple.com/app/login", "scope": Self.scope, "client_id": a.client]
        let (r, status) = try await post(Self.tokenURL, body, headers: ["x-ws-session-id": a.session, "x-ws-device-id": a.device,
                                                                         "x-wealthsimple-client": "@wealthsimple/wealthsimple",
                                                                         "x-ws-profile": "undefined"])
        if r["error"] as? String == "login_challenge_required" {
            throw WealthsimpleError.signInFailed("Wealthsimple wants extra approval for this sign-in; use email and password instead.")
        }
        guard status < 300, r["error"] == nil, let access = r["access_token"] as? String, let refresh = r["refresh_token"] as? String else {
            throw WealthsimpleError.signInFailed((r["error_description"] as? String) ?? (r["error"] as? String) ?? "the passkey wasn't accepted (HTTP \(status)). Start again for a fresh challenge.")
        }
        // Never more than read-only.
        if let granted = r["scope"] as? String, !Set(granted.split(separator: " ")).isSubset(of: Set(Self.scope.split(separator: " "))) {
            throw WealthsimpleError.signInFailed("Wealthsimple granted more than read-only access (\(granted)), so the session wasn't kept.")
        }
        var s = WealthsimpleSession(accessToken: access, refreshToken: refresh, clientID: a.client, deviceID: a.device,
                                    sessionID: a.session, identityID: nil, email: email)
        session = s
        s.identityID = try await identityID()
        session = s
        onSessionChange(s)
        return s
    }

    func waitForApproval(_ challenge: String, clientToken: String, base: [String: String]) async throws {
        var h = base
        h["Authorization"] = "Bearer \(clientToken)"
        h["x-wealthsimple-login-challenge-id"] = challenge
        let start = Date()
        while Date().timeIntervalSince(start) < 120 {
            let (r, _) = try await send(Self.challengeURL, method: "GET", body: nil, headers: h)
            let status = ((r["status"] as? String) ?? (r["data"] as? WSJSON)?["status"] as? String ?? "").lowercased()
            if status == "approved" { return }
            if status != "pending" && !status.isEmpty { throw WealthsimpleError.signInFailed("the sign-in was \(status)") }
            try await Task.sleep(for: .seconds(5))
        }
        throw WealthsimpleError.approvalTimedOut
    }

    public func signOut() {
        session = nil
        onSessionChange(nil)
    }

    func refresh() async throws {
        guard var s = session else { throw WealthsimpleError.notSignedIn }
        let (r, status) = try await post(Self.tokenURL, ["grant_type": "refresh_token", "refresh_token": s.refreshToken, "client_id": s.clientID],
                                         headers: ["x-wealthsimple-client": "@wealthsimple/wealthsimple", "x-ws-profile": "invest",
                                                   "x-ws-session-id": s.sessionID, "x-ws-device-id": s.deviceID])
        guard status < 400, let access = r["access_token"] as? String, let refresh = r["refresh_token"] as? String else {
            session = nil
            onSessionChange(nil)
            throw WealthsimpleError.sessionExpired
        }
        s.accessToken = access; s.refreshToken = refresh
        session = s
        onSessionChange(s)
    }

    func identityID() async throws -> String {
        guard let s = session else { throw WealthsimpleError.notSignedIn }
        let (r, _) = try await send(Self.tokenInfoURL, method: "GET", body: nil,
                                    headers: authHeaders(s).merging(["x-wealthsimple-client": "@wealthsimple/wealthsimple"]) { $1 })
        guard let id = r["identity_canonical_id"] as? String else { throw WealthsimpleError.unexpected("no identity") }
        return id
    }

    // MARK: Reading

    /// Every account, open or not, with its value.
    public func accounts() async throws -> [WSAccount] {
        guard let id = session?.identityID else { throw WealthsimpleError.notSignedIn }
        return try await query("FetchAllAccountFinancials", WealthsimpleQueries.fetchAllAccountFinancials,
                               ["identityId": id, "pageSize": 25], path: ["identity", "accounts"]).compactMap { WSAccount(json: $0) }
    }

    /// Activity in these accounts between two days, newest first.
    public func activities(in accounts: [WSAccount], from: Day, through: Day) async throws -> [WSActivity] {
        guard !accounts.isEmpty else { return [] }
        return try await query("FetchActivityFeedItems", WealthsimpleQueries.fetchActivityFeedItems,
                               ["orderBy": "OCCURRED_AT_DESC", "first": 50,
                                "condition": ["startDate": from.description, "endDate": through.description, "accountIds": accounts.map(\.id)] as WSJSON],
                               path: ["activityFeedItems"]).compactMap { WSActivity(json: $0, accounts: accounts) }
    }

    /// An account's value and what's been put in, week by week, from `from` (or its start).
    public func history(of accountID: String, from: Day?) async throws -> [WSHistoryPoint] {
        var vars: WSJSON = ["id": accountID, "currency": "CAD", "resolution": "WEEKLY", "first": 200]
        if let from { vars["startDate"] = from.description }
        return try await query("FetchAccountHistoricalFinancials", WealthsimpleQueries.fetchAccountHistoricalFinancials, vars,
                               path: ["account", "financials", "historicalDaily"]).compactMap { WSHistoryPoint(json: $0) }
    }

    /// What an account holds now.
    public func holdings(in account: WSAccount) async throws -> [WSHolding] {
        guard let id = session?.identityID else { throw WealthsimpleError.notSignedIn }
        return try await query("FetchIdentityPositions", WealthsimpleQueries.fetchIdentityPositions,
                               ["identityId": id, "currency": "CAD", "first": 100, "accountIds": [account.id], "includeSecurity": true],
                               path: ["identity", "financials", "current", "positions"])
            .compactMap { WSHolding(json: $0, account: account) }
    }

    /// Runs a query, following pages, and returns the nodes. Refreshes the session once if it has expired.
    func query(_ name: String, _ text: String, _ variables: WSJSON, path: [String]) async throws -> [WSJSON] {
        var vars = variables, out: [WSJSON] = [], refreshed = false
        while true {
            guard let s = session else { throw WealthsimpleError.notSignedIn }
            let headers = authHeaders(s).merging(["x-ws-profile": "trade", "x-ws-api-version": "12", "x-ws-locale": "en-CA",
                                                  "x-platform-os": "web"]) { $1 }
            let (r, status) = try await post(Self.graphqlURL, ["operationName": name, "query": text, "variables": vars], headers: headers)
            if Self.isUnauthorized(r, status: status) {
                guard !refreshed else { throw WealthsimpleError.sessionExpired }
                refreshed = true
                try await refresh()
                continue
            }
            guard var node = r["data"] as? WSJSON else {
                throw WealthsimpleError.unexpected(Self.errorText(r) ?? "\(name) returned no data")
            }
            for (i, key) in path.enumerated() {
                guard let next = node[key] as? WSJSON else {
                    throw WealthsimpleError.unexpected("\(name) has no \(path[...i].joined(separator: "."))")
                }
                node = next
            }
            let edges = node["edges"] as? [WSJSON] ?? []
            out += edges.compactMap { $0["node"] as? WSJSON }
            let page = node["pageInfo"] as? WSJSON
            guard page?["hasNextPage"] as? Bool == true, let cursor = page?["endCursor"] as? String, !edges.isEmpty else { return out }
            vars["cursor"] = cursor
        }
    }

    static func isUnauthorized(_ r: WSJSON, status: Int) -> Bool {
        if status == 401 { return true }
        let errors = r["errors"] as? [WSJSON] ?? []
        let messages = errors.compactMap { $0["message"] as? String } + [r["message"] as? String].compactMap { $0 }
        let codes = errors.compactMap { ($0["extensions"] as? WSJSON)?["code"] as? String }
        return codes.contains("UNAUTHENTICATED") || messages.contains { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) == "Not Authorized" }
    }

    static func errorText(_ r: WSJSON) -> String? {
        ((r["errors"] as? [WSJSON])?.compactMap { $0["message"] as? String }.first) ?? (r["message"] as? String)
    }

    func authHeaders(_ s: WealthsimpleSession) -> [String: String] {
        ["Authorization": "Bearer \(s.accessToken)", "x-ws-session-id": s.sessionID, "x-ws-device-id": s.deviceID]
    }

    // MARK: HTTP

    func post(_ url: URL, _ body: WSJSON, headers: [String: String]) async throws -> (WSJSON, Int) {
        try await send(url, method: "POST", body: JSONSerialization.data(withJSONObject: body), headers: headers)
    }

    func send(_ url: URL, method: String, body: Data?, headers: [String: String]) async throws -> (WSJSON, Int) {
        guard WealthsimpleHosts.allows(url) else {
            throw WealthsimpleError.unexpected("refused to call \(url.host ?? "?")")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        if body != nil || method == "POST" { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await http.data(for: req) }
        catch { WealthsimpleLog.write("\(method) \(url.path) failed: \(error.localizedDescription)"); throw error }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        lastHeaders = ((resp as? HTTPURLResponse)?.allHeaderFields ?? [:]).reduce(into: [:]) { out, kv in
            if let k = kv.key as? String { out[k] = "\(kv.value)" }
        }
        let obj = data.isEmpty ? [:] : try? JSONSerialization.jsonObject(with: data) as? WSJSON
        WealthsimpleLog.response(method: method, url: url, status: status, body: obj, headers: lastHeaders,
                                 grant: body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? WSJSON }?["grant_type"] as? String)
        guard let obj else {
            if status == 403 { throw WealthsimpleError.unexpected("access was blocked (HTTP 403); try again in a little while") }
            throw WealthsimpleError.unexpected("HTTP \(status)")
        }
        return (obj, status)
    }
}

/// A log of sign-in and sync steps, for working out what went wrong: what was called, the HTTP status, and Wealthsimple's
/// error codes and messages. Never passwords, codes, tokens, passkey results or account data.
/// ~/Library/Application Support/Finances/wealthsimple.log
public enum WealthsimpleLog {
    public static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Finances/wealthsimple.log")
    }

    public static func write(_ line: String) {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        let text = "\(f.string(from: Date())) \(line)\n"
        guard let data = text.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    static func response(method: String, url: URL, status: Int, body: WSJSON?, headers: [String: String], grant: String?) {
        var parts = ["\(method) \(url.host ?? "")\(url.path)", grant.map { "grant=\($0)" }, "→ \(status)"].compactMap { $0 }
        if let b = body {
            // Only error fields, and which keys came back.
            for k in ["error", "error_description", "purpose", "status", "message"] { if let v = b[k] as? String { parts.append("\(k)=\(v)") } }
            if let errors = b["errors"] as? [WSJSON] {
                parts.append("errors=" + errors.compactMap { e in
                    [e["message"] as? String, (e["extensions"] as? WSJSON)?["code"] as? String].compactMap { $0 }.joined(separator: "/")
                }.joined(separator: "; "))
            }
            parts.append("keys=" + b.keys.sorted().joined(separator: ","))
        } else {
            parts.append("not JSON")
        }
        // Header names only, except for ones about two-step codes (which say how the code is sent, not the code).
        let names = headers.keys.filter { $0.lowercased().hasPrefix("x-") }.sorted()
        if !names.isEmpty { parts.append("x-headers=" + names.joined(separator: ",")) }
        for (k, v) in headers where k.lowercased().contains("otp") { parts.append("\(k): \(v)") }
        write(parts.joined(separator: " "))
    }
}
