import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Android)
import Android
#endif

// The local connection between financy-mcp and the running app: a Unix domain socket beside the data file
// (finances.sock), readable only by you. One JSON request per line, one JSON answer per line (`AssistantRelay`):
//   → {"relay": 2, "tool": "add_receipt", "arguments": {…}, "client": "claude-ai"}
//   ← {"ok": true, "text": "…", "fingerprint": "…"}
//   → {"relay": 2, "list": true}
//   ← {"ok": true, "relay": 2, "tools": […], "instructions": "…", "prompts": […], "fingerprint": "…"}

/// The requests and answers that go over the socket. The app owns the tool list: the connector asks it for the
/// list, so a connector an AI app started before an app update still offers the new tools, and every answer
/// carries the list's fingerprint so the connector can tell that app when it changed.
public enum AssistantRelay {
    /// The shape of requests and answers. Bump it only for a change an older connector can't handle, and raise
    /// `oldest` to it if older connectors must stop: they're then told to restart their AI app instead of being served.
    public static let version = 2
    /// The oldest connector still served. Connectors from before `relay` was sent count as 1.
    public static let oldest = 1

    public static let restartAdvice = "Quit and reopen the AI app you're using (or turn the Financy connector off and on in its settings) to load the current one."

    // MARK: Connector side

    /// `client` is the name the AI app gave when it connected (`AssistantClient.given`), for the app's banner.
    public static func toolRequest(_ name: String, _ arguments: [String: Any], client: String? = nil) throws -> Data {
        var obj: [String: Any] = ["relay": version, "tool": name, "arguments": arguments]
        if let client { obj["client"] = client }
        return try JSONSerialization.data(withJSONObject: obj)
    }

    /// Asked when the AI app starts the connector and now and then after, so it also tells the app who's there.
    public static func listRequest(client: String? = nil) -> Data {
        var obj: [String: Any] = ["relay": version, "list": true]
        if let client { obj["client"] = client }
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    }

    /// The app's tool list, from its answer to `listRequest`; nil for an app from before relay 2, which doesn't
    /// know the request.
    public struct Catalogue: @unchecked Sendable {
        public var tools: [[String: Any]]
        public var instructions: String
        /// The ready-made prompts (`AssistantTools.promptList`): each a name, title, description and text.
        public var prompts: [[String: Any]]
        public var fingerprint: String

        public init(tools: [[String: Any]], instructions: String, prompts: [[String: Any]] = [], fingerprint: String) {
            self.tools = tools; self.instructions = instructions; self.prompts = prompts; self.fingerprint = fingerprint
        }

        /// The one built into this binary, used when the app isn't running.
        public static var builtIn: Catalogue {
            Catalogue(tools: AssistantTools.list, instructions: AssistantTools.instructions, prompts: AssistantTools.promptList,
                      fingerprint: AssistantTools.fingerprint)
        }

        public init?(answer raw: Data) {
            guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any], obj["ok"] as? Bool == true,
                  let tools = obj["tools"] as? [[String: Any]], let fp = obj["fingerprint"] as? String else { return nil }
            // An app from before there were prompts sends none: it has the tools they name, so this binary's are given.
            self.init(tools: tools, instructions: obj["instructions"] as? String ?? AssistantTools.instructions,
                      prompts: obj["prompts"] as? [[String: Any]] ?? AssistantTools.promptList, fingerprint: fp)
        }
    }

    // MARK: App side

    /// A request from a connector: a tool call, or a request for the tool list.
    public enum Request {
        /// `client` is the AI app's name as its connector gave it; nil from a connector that doesn't send one.
        case tool(String, [String: Any], relay: Int, client: String?)
        case list(relay: Int, client: String?)
        /// From a connector older than `oldest`.
        case outdated
    }

    public static func parse(_ line: Data, oldest: Int = AssistantRelay.oldest) -> Request? {
        guard let req = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        let relay = req["relay"] as? Int ?? 1
        if relay < oldest { return .outdated }
        if req["list"] as? Bool == true { return .list(relay: relay, client: req["client"] as? String) }
        guard let tool = req["tool"] as? String else { return nil }
        return .tool(tool, req["arguments"] as? [String: Any] ?? [:], relay: relay, client: req["client"] as? String)
    }

    /// A tool's answer. One for an older connector says it's out of date: it still works, but the AI app won't
    /// see tools added since it started.
    public static func answer(_ ok: Bool, _ text: String, relay: Int = AssistantRelay.version) -> Data {
        var text = text
        if relay < version {
            text += "\n\n(Note for the user: the Financy connector this assistant is running is out of date, so newer tools may be missing. \(restartAdvice))"
        }
        let obj: [String: Any] = ["ok": ok, "text": text, "fingerprint": AssistantTools.fingerprint]
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
    }

    public static func outdatedAnswer() -> Data {
        answer(false, "The Financy app was updated and this connector is too old to work with it. Nothing was changed. \(restartAdvice)")
    }

    public static func listAnswer() -> Data {
        let obj: [String: Any] = ["ok": true, "relay": version, "tools": AssistantTools.list,
                                  "instructions": AssistantTools.instructions, "prompts": AssistantTools.promptList,
                                  "fingerprint": AssistantTools.fingerprint]
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
    }
}

/// What to call the AI app on the other end, from the name it gave when it connected (MCP `clientInfo`). It's a
/// label for the app's banners and nothing more: the app can't check it, so nothing is allowed or refused by it.
public enum AssistantClient {
    /// Names apps give that aren't what you'd call them.
    static let known = ["claude-ai": "Claude", "claude-code": "Claude Code", "cursor-vscode": "Cursor"]

    /// The name to pass on from an MCP `clientInfo`: its display title if it has one, else its name.
    public static func given(_ info: [String: Any]?) -> String? {
        for key in ["title", "name"] {
            if let s = info?[key] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty { return s }
        }
        return nil
    }

    /// A name fit to show, or nil when none was given: one line of letters, digits and a little punctuation, at
    /// most 40 characters. An identifier such as "codex-mcp-client" becomes "Codex".
    public static func name(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " .-_+&'"))
        var s = String(String.UnicodeScalarView(raw.unicodeScalars.map { allowed.contains($0) ? $0 : " " }))
        s = s.split(separator: " ").joined(separator: " ")
        if let k = known[s.lowercased()] { return k }
        if s == s.lowercased() {
            var words = s.split(whereSeparator: { "-_ ".contains($0) }).map(String.init)
            while words.count > 1, let last = words.last, ["mcp", "client"].contains(last) { words.removeLast() }
            s = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        s = String(s.prefix(40)).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }

    /// For the start of a sentence: "Claude", or "An assistant" when no name was given.
    public static func subject(_ name: String?) -> String { name ?? "An assistant" }
    /// For the middle of one: "Claude", or "an assistant".
    public static func inSentence(_ name: String?) -> String { name ?? "an assistant" }
}

/// Which AI apps have a connector running that has reached the app lately. A connector asks for the tool list
/// when its AI app starts it and every 30 seconds after (`FINANCES_MCP_WATCH`), so one that hasn't been heard from
/// for a while has gone: its AI app was quit, or the connector was turned off there. Like the name, it's what the
/// connector says and nothing more.
public struct AssistantPresence: Sendable, Equatable {
    /// How long after its last word a connector still counts as there: two of its checks and a little.
    public static let window: TimeInterval = 75

    /// When each was last heard from, by the name it gave ("" for one that gave none).
    private var heard: [String: Date] = [:]

    public init() {}

    public mutating func hear(_ name: String?, at date: Date) { heard[name ?? ""] = date }

    /// Those connected now, by name; nil stands for one that gave no name. It's left out when a named one is
    /// there, since a connector from before names were sent with the list gives none between its tool calls.
    public func connected(at now: Date) -> [String?] {
        let live = heard.filter { now.timeIntervalSince($0.value) <= Self.window }.keys
        let named = live.filter { !$0.isEmpty }.sorted()
        return named.isEmpty ? (live.isEmpty ? [] : [nil]) : named
    }

    public func isConnected(at now: Date) -> Bool { !connected(at: now).isEmpty }

    /// The one heard from last, connected or not.
    public var last: (who: String?, date: Date)? {
        heard.max { $0.value < $1.value }.map { ($0.key.isEmpty ? nil : $0.key, $0.value) }
    }

    /// "Claude is connected.", "Claude and Cursor are connected.", "An assistant is connected."; nil when none is.
    public func line(at now: Date) -> String? {
        let who = connected(at: now)
        guard let first = who.first else { return nil }
        guard who.count > 1 else { return "\(AssistantClient.subject(first)) is connected." }
        let names = who.compactMap { $0 }
        return "\(names.dropLast().joined(separator: ", ")) and \(names.last ?? "") are connected."
    }
}

public enum AssistantSocket {
    public static func path(dataFile: URL) -> String {
        dataFile.deletingLastPathComponent().appendingPathComponent("finances.sock").path
    }

    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        return addr
    }

    /// A stream socket.
    static func makeSocket() -> Int32 {
        #if canImport(Darwin)
        socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        socket(AF_UNIX, socketType(SOCK_STREAM), 0)
        #endif
    }

    #if !canImport(Darwin)
    /// Glibc spells SOCK_STREAM as an enum and Android's Bionic as a number: either way, the number `socket` takes.
    static func socketType(_ type: Int32) -> Int32 { type }
    static func socketType<T: RawRepresentable>(_ type: T) -> Int32 where T.RawValue: BinaryInteger { Int32(type.rawValue) }
    #endif

    /// The user on the other end of a connection; nil when it can't be told.
    static func peerUser(_ fd: Int32) -> uid_t? {
        #if canImport(Darwin)
        var peer: uid_t = 0, group: gid_t = 0
        return getpeereid(fd, &peer, &group) == 0 ? peer : nil
        #else
        // Linux has no getpeereid: SO_PEERCRED gives a struct ucred, which is pid, uid and gid, 32 bits each.
        var cred: (pid: Int32, uid: uid_t, gid: gid_t) = (0, 0, 0)
        var size = socklen_t(MemoryLayout.size(ofValue: cred))
        guard getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &size) == 0, Int(size) == MemoryLayout.size(ofValue: cred) else { return nil }
        return cred.uid
        #endif
    }

    // MARK: Client (financy-mcp)

    /// Connects to the app; nil when it isn't listening.
    public static func connect(_ path: String) -> Int32? {
        guard var addr = address(path) else { return nil }
        let fd = makeSocket()
        guard fd >= 0 else { return nil }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { p in
                #if canImport(Darwin)
                Darwin.connect(fd, p, socklen_t(MemoryLayout<sockaddr_un>.size))
                #elseif canImport(Glibc)
                Glibc.connect(fd, p, socklen_t(MemoryLayout<sockaddr_un>.size))
                #else
                Android.connect(fd, p, socklen_t(MemoryLayout<sockaddr_un>.size))
                #endif
            }
        }
        if ok != 0 { close(fd); return nil }
        return fd
    }

    /// Sends one request and waits for its answer.
    public static func request(_ fd: Int32, _ body: Data) throws -> Data {
        var out = body
        out.append(0x0A)
        try writeAll(fd, out)
        guard let line = readLine(fd) else { throw AssistantError("The Financy app closed the connection without answering.") }
        return line
    }

    // MARK: Shared

    public static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var off = 0
            while off < buf.count {
                let n = write(fd, buf.baseAddress! + off, buf.count - off)
                if n < 0 { if errno == EINTR { continue }; throw AssistantError("Couldn't write to the Financy app (\(errno)).") }
                off += n
            }
        }
    }

    /// Reads up to the next newline; nil at end of stream.
    public static func readLine(_ fd: Int32, buffer: inout Data) -> Data? {
        while true {
            if let i = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<i]
                buffer.removeSubrange(buffer.startIndex...i)
                return Data(line)
            }
            var chunk = [UInt8](repeating: 0, count: 65_536)
            let n = read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return nil }
            buffer.append(contentsOf: chunk[0..<n])
            if buffer.count > 20_000_000 { return nil }
        }
    }

    static func readLine(_ fd: Int32) -> Data? {
        var buf = Data()
        return readLine(fd, buffer: &buf)
    }

    // MARK: Server (the app)

    /// Listens on `path` and calls `handle` with each request line, on a background thread per connection;
    /// its answer goes back on the same connection. Returns the listening descriptor.
    public static func listen(_ path: String, handle: @escaping @Sendable (Data) -> Data) throws -> Int32 {
        guard var addr = address(path) else { throw AssistantError("The socket path is too long: \(path)") }
        unlink(path)
        let fd = makeSocket()
        guard fd >= 0 else { throw AssistantError("Couldn't make a socket (\(errno)).") }
        let old = umask(0o077)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0 else { close(fd); throw AssistantError("Couldn't open \(path) (\(errno)).") }
        chmod(path, 0o600)
        #if canImport(Darwin)
        let listening = Darwin.listen(fd, 8)
        #elseif canImport(Glibc)
        let listening = Glibc.listen(fd, 8)
        #else
        let listening = Android.listen(fd, 8)
        #endif
        guard listening == 0 else { close(fd); throw AssistantError("Couldn't listen on \(path) (\(errno)).") }
        let uid = getuid()
        Thread.detachNewThread {
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { if errno == EINTR { continue }; return }
                // Only this user's processes.
                if peerUser(c) != uid { close(c); continue }
                Thread.detachNewThread {
                    var buf = Data()
                    while let line = readLine(c, buffer: &buf) {
                        var answer = handle(line)
                        answer.append(0x0A)
                        if (try? writeAll(c, answer)) == nil { break }
                    }
                    close(c)
                }
            }
        }
        return fd
    }

    public static func stop(_ fd: Int32, path: String) {
        close(fd)
        unlink(path)
    }
}
