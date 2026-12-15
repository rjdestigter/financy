import Foundation
import FinanceCore

// financy-mcp: the MCP server (stdio, JSON-RPC 2.0, one message per line) that lets an AI assistant work in the
// Financy app: Claude, or any other app that speaks MCP. It only relays (`AssistantRelay`): the tool list, the
// instructions and the ready-made prompts come from the running app, and each tool
// call goes to the app over its local socket (AssistantSocket), whose answer comes back. If the app isn't running,
// the list built into this binary is offered, and a tool call opens the app in the background first.
//
// An AI app keeps a server running across Financy updates, so nothing here should go stale: when the app's tool
// list changes (it's updated, or opened after the list was given), the AI app is told with
// notifications/tools/list_changed. The name that app gives when it connects is passed along with each tool call,
// so the Financy banner can say who made a change.
//
// It talks to the profile the app has open (Profile menu). FINANCES_DATA points it at another data file, the same as the app (a test copy); that copy of the app is opened
// with the same setting, and FINANCES_TODAY is passed along too.

let env = ProcessInfo.processInfo.environment
/// Looked up on each call, so switching profiles in the app while this server runs follows the open one.
nonisolated var dataURL: URL { env["FINANCES_DATA"].map { URL(fileURLWithPath: $0) } ?? ProfileStore.standard.dataURL(ProfileStore.standard.current.id) }
/// The socket is beside where the file would be on this Mac, also when the file is kept in a folder the person picked.
nonisolated var socketPath: String {
    let profiles = ProfileStore.standard
    let home = env["FINANCES_DATA"].map { URL(fileURLWithPath: $0) } ?? profiles.localDataURL(profiles.current.id)
    return AssistantSocket.path(dataFile: home)
}
/// Seconds between checks of the app's tool list while the AI app is idle (FINANCES_MCP_WATCH; 0 turns it off).
let watchInterval = env["FINANCES_MCP_WATCH"].flatMap(Double.init) ?? 30

func log(_ s: String) { FileHandle.standardError.write(Data("financy-mcp: \(s)\n".utf8)) }

/// The app this server came in, or the installed one.
func appBundle() -> URL {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let bundle = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return bundle.pathExtension == "app" ? bundle : URL(fileURLWithPath: "/Applications/Financy.app")
}

/// Opens the app in the background, without taking focus.
func launchApp() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    var args = ["-g"]
    if env["FINANCES_DATA"] != nil {
        // A test copy: a separate instance with the same data file and date.
        args += ["-n", appBundle().path, "--env", "FINANCES_DATA=\(dataURL.path)"]
        if let t = env["FINANCES_TODAY"] { args += ["--env", "FINANCES_TODAY=\(t)"] }
    } else {
        args += [appBundle().path]
    }
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run(); p.waitUntilExit() } catch { log("couldn't open the app: \(error)") }
}

/// A connection to the app, opening it if needed (waiting up to 20 seconds).
func connection() throws -> Int32 {
    if let fd = AssistantSocket.connect(socketPath) { return fd }
    log("opening \(appBundle().path)")
    launchApp()
    for _ in 0..<80 {
        Thread.sleep(forTimeInterval: 0.25)
        if let fd = AssistantSocket.connect(socketPath) { return fd }
    }
    throw AssistantError("The Financy app didn't start. Open it, then try again.")
}

// MARK: - The tool list

/// What was last given to the AI app, the last change it was told about, and the name it gave. Read and written
/// on two threads.
final class ListState: @unchecked Sendable {
    private let lock = NSLock()
    private var served: String?
    private var announced: String?
    private var name: String?

    /// The AI app's name, from `initialize`.
    var client: String? {
        get { lock.withLock { name } }
        set { lock.withLock { name = newValue } }
    }

    func serve(_ fingerprint: String) { lock.withLock { served = fingerprint; announced = nil } }

    /// Whether the AI app should be told the list changed: it differs from what was given, and hasn't been announced.
    func shouldAnnounce(_ fingerprint: String) -> Bool {
        lock.withLock {
            guard let served, fingerprint != served, fingerprint != announced else { return false }
            announced = fingerprint
            return true
        }
    }
}
let listState = ListState()

/// The running app's tool list, without opening it; nil when it isn't running or is from before relay 2.
func appCatalogue() -> AssistantRelay.Catalogue? {
    guard let fd = AssistantSocket.connect(socketPath) else { return nil }
    defer { close(fd) }
    guard let raw = try? AssistantSocket.request(fd, AssistantRelay.listRequest(client: listState.client)) else { return nil }
    return AssistantRelay.Catalogue(answer: raw)
}

/// The app's list when it's running, otherwise the one built in.
func catalogue() -> AssistantRelay.Catalogue { appCatalogue() ?? .builtIn }

func noticed(_ fingerprint: String?) {
    guard let fingerprint, listState.shouldAnnounce(fingerprint) else { return }
    log("the app's tools changed; telling \(listState.client ?? "the AI app")")
    send(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"])
    // The prompts are in the same fingerprint, so they may be what changed.
    send(["jsonrpc": "2.0", "method": "notifications/prompts/list_changed"])
}

/// Checks the app's list now and then while the AI app is idle, so a change is announced before it next uses it.
/// Each check sets up the next one. It used to be an endless loop on its own thread, which the optimiser in
/// Swift 6.3 (Xcode 26) never finished compiling in a release build.
func watch() {
    guard watchInterval > 0 else { return }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + watchInterval) {
        if let c = appCatalogue() { noticed(c.fingerprint) }
        watch()
    }
}

// MARK: - Tool calls

func call(_ name: String, _ args: [String: Any]) -> [String: Any] {
    func result(_ text: String, error: Bool) -> [String: Any] { ["content": [["type": "text", "text": text]], "isError": error] }
    do {
        let fd = try connection()
        defer { close(fd) }
        let raw = try AssistantSocket.request(fd, try AssistantRelay.toolRequest(name, args, client: listState.client))
        guard let answer = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            throw AssistantError("The Financy app's answer couldn't be read.")
        }
        noticed(answer["fingerprint"] as? String)
        return result(answer["text"] as? String ?? "", error: answer["ok"] as? Bool != true)
    } catch {
        return result(error.localizedDescription, error: true)
    }
}

// MARK: - JSON-RPC over stdio

let output = NSLock()

func send(_ obj: [String: Any]) {
    guard var d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    d.append(0x0A)
    output.withLock { FileHandle.standardOutput.write(d) }
}

func handle(_ msg: [String: Any]) {
    guard let method = msg["method"] as? String else { return }  // a response to us; we send no requests
    let params = msg["params"] as? [String: Any] ?? [:]
    guard let id = msg["id"], !(id is NSNull) else { return }  // a notification
    var result: [String: Any]?
    var error: [String: Any]?
    switch method {
    case "initialize":
        listState.client = AssistantClient.given(params["clientInfo"] as? [String: Any])
        if let c = listState.client { log("connected to \(c)") }
        result = ["protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                  "capabilities": ["tools": ["listChanged": true], "prompts": ["listChanged": true]],
                  "serverInfo": ["name": "financy", "version": "relay-\(AssistantRelay.version)"],
                  "instructions": catalogue().instructions]
    case "ping": result = [:]
    case "tools/list":
        let c = catalogue()
        listState.serve(c.fingerprint)
        result = ["tools": c.tools]
    case "tools/call":
        if let name = params["name"] as? String {
            result = call(name, params["arguments"] as? [String: Any] ?? [:])
        } else {
            error = ["code": -32602, "message": "tools/call needs a name"]
        }
    case "prompts/list":
        result = catalogue().promptsListResult
    case "prompts/get":
        if let name = params["name"] as? String, let prompt = catalogue().promptResult(named: name) {
            result = prompt
        } else {
            error = ["code": -32602, "message": "No prompt called \(params["name"] as? String ?? "that")"]
        }
    default: error = ["code": -32601, "message": "Unknown method \(method)"]
    }
    var out: [String: Any] = ["jsonrpc": "2.0", "id": id]
    if let error { out["error"] = error } else { out["result"] = result ?? [:] }
    send(out)
}

log("relaying to \(socketPath)")
watch()
while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    guard let data = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) else {
        send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        continue
    }
    if let batch = obj as? [[String: Any]] { batch.forEach(handle) } else if let msg = obj as? [String: Any] { handle(msg) }
}
