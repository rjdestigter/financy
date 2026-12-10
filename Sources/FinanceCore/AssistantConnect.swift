import Foundation

// Connecting an AI app to this copy of Financy. An app that runs local MCP servers keeps a list of them in a
// settings file (Claude's desktop app: claude_desktop_config.json, under "mcpServers"). Connecting adds one entry
// there, the command that starts financy-mcp. The file is someone else's, so the change is made in its text, where
// it belongs and in the file's own layout, and is checked before it's written: read back, the file must hold
// exactly what it held before plus that entry.

public enum AssistantConnect {
    /// What a new entry is called.
    public static let name = "financy"
    /// The connector's file name, now and when the app was called Finances.
    static let connectors = ["financy-mcp", "finances-mcp"]

    /// Where a settings file stands.
    public enum Standing: Equatable, Sendable {
        /// The AI app's own folder isn't on this Mac: it doesn't look installed.
        case noApp
        /// The folder is there and the file isn't, or it's empty. Connecting makes it.
        case noFile
        /// It lists no Financy connector.
        case absent
        /// An entry already starts this copy's connector.
        case connected(name: String)
        /// An entry starts a Financy connector somewhere else: an older copy, or the app under its old name.
        case elsewhere(name: String, command: String)
        /// It can't be changed safely, and why.
        case unreadable(String)
    }

    /// A settings file with this copy's connector in it.
    public struct Change: Equatable, Sendable {
        /// The entry's name: a new one's, or the one whose command is changed.
        public var name: String
        public var command: String
        /// The command the entry had, when one is pointed at this copy rather than added.
        public var replaces: String?
        /// The whole file as it will be.
        public var text: Data
    }

    public struct Refused: LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    // MARK: Reading

    /// Where a settings file's text stands. Nil or blank is a file that isn't there yet.
    public static func standing(of config: Data?, connector: String) -> Standing {
        do {
            guard let doc = try Document(config) else { return .noFile }
            let entries = try doc.entries()
            let here = URL(fileURLWithPath: connector).standardizedFileURL.path
            if let e = entries.first(where: { URL(fileURLWithPath: $0.command).standardizedFileURL.path == here }) { return .connected(name: e.name) }
            if let e = entries.first(where: { connectors.contains(URL(fileURLWithPath: $0.command).lastPathComponent) }) {
                return .elsewhere(name: e.name, command: e.command)
            }
            return .absent
        } catch let r as Refused {
            return .unreadable(r.message)
        } catch {
            return .unreadable("It couldn't be read.")
        }
    }

    /// The file with this copy's connector in it: an entry added, or the one that starts another copy pointed
    /// here. Everything else in the file is left exactly as it is. Refused when there's nothing to do, or when
    /// the file can't be changed safely.
    public static func change(_ config: Data?, connector: String) throws -> Change {
        let quoted = try literal(connector)
        switch standing(of: config, connector: connector) {
        case .noApp: throw Refused(message: "The app's folder isn't there.")
        case let .unreadable(why): throw Refused(message: why)
        case let .connected(name): throw Refused(message: "It's already there, as “\(name)”.")
        case .noFile:
            let text = "{\n  \"mcpServers\": {\n    \"\(name)\": {\n      \"command\": \(quoted)\n    }\n  }\n}\n"
            return try checked(Change(name: name, command: connector, replaces: nil, text: Data(text.utf8)), from: nil)
        case .absent:
            guard let doc = try Document(config) else { throw Refused(message: "It couldn't be read.") }
            let free = try doc.freeName(name)
            return try checked(Change(name: free, command: connector, replaces: nil, text: try doc.adding(free, command: quoted)), from: config)
        case let .elsewhere(name, old):
            guard let doc = try Document(config) else { throw Refused(message: "It couldn't be read.") }
            return try checked(Change(name: name, command: connector, replaces: old, text: try doc.pointing(name, at: quoted)), from: config)
        }
    }

    /// The entry as it reads in a settings file, for showing before it's added.
    public static func snippet(name: String = name, command: String) -> String {
        "\"mcpServers\": {\n  \"\(name)\": {\n    \"command\": \((try? literal(command)) ?? "\"\(command)\"")\n  }\n}"
    }

    /// The line that connects Claude Code, for a terminal.
    public static func claudeCodeCommand(connector: String) -> String {
        let safe = connector.allSatisfy { $0.isLetter || $0.isNumber || "/._-".contains($0) }
        return "claude mcp add \(name) --scope user -- \(safe ? connector : "'" + connector.replacingOccurrences(of: "'", with: "'\\''") + "'")"
    }

    /// Whether the connector will still be where it is tomorrow. An app opened straight from its disk image, or
    /// from where macOS runs a download it hasn't cleared, is somewhere that goes away.
    public static func staysPut(connector: String) -> Bool {
        !connector.hasPrefix("/Volumes/") && !connector.contains("/AppTranslocation/") && !connector.hasPrefix("/private/var/folders/")
    }

    // MARK: Files

    /// Where the settings file at `url` stands.
    public static func standing(at url: URL, connector: String) -> Standing {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: url.deletingLastPathComponent().path, isDirectory: &isFolder), isFolder.boolValue else { return .noApp }
        guard files.fileExists(atPath: url.path) else { return .noFile }
        guard let data = try? Data(contentsOf: url) else { return .unreadable("It couldn't be opened.") }
        return standing(of: data, connector: connector)
    }

    /// The copy of the settings file kept beside it before it's changed.
    public static func backup(of url: URL, on day: Day) -> URL {
        url.deletingLastPathComponent()
            .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).before-financy-\(day).\(url.pathExtension.isEmpty ? "json" : url.pathExtension)")
    }

    /// The change a click would make in the file at `url`, for showing first. Nil when there's none to make.
    public static func plan(at url: URL, connector: String) -> Change? {
        switch standing(at: url, connector: connector) {
        case .noApp, .connected, .unreadable: return nil
        case .noFile, .absent, .elsewhere: return try? change(try? Data(contentsOf: url), connector: connector)
        }
    }

    /// Makes the change in the file at `url`, keeping a copy of the file as it was beside it. The folder has to
    /// be there already: Financy doesn't make another app's folder.
    ///
    /// The file is someone else's, and they may save it at any moment. So the new file is written beside the old
    /// one and only takes its place if the old one still reads as it did when the change was worked out; if it
    /// doesn't, the change is worked out again from what's there now. Both the new file and the copy can be read
    /// only by whoever could read the old one, from the moment they exist: a settings file can hold other
    /// servers' keys.
    /// - Parameters:
    ///   - shown: the change the person was shown and agreed to. If the file has changed so that the change
    ///     would now be a different one (another name, another entry), it's refused instead of made.
    ///   - beforeReplacing: for checks, to stand in for someone else saving the file at the last moment.
    @discardableResult
    public static func connect(at url: URL, connector: String, today: Day, expecting shown: Change? = nil,
                               beforeReplacing: (() -> Void)? = nil) throws -> Change {
        let files = FileManager.default
        if case .noApp = standing(at: url, connector: connector) { throw Refused(message: "The app's folder isn't there.") }
        func contents() throws -> Data? { files.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil }
        for _ in 0..<3 {
            let before = try contents()
            let change = try change(before, connector: connector)
            if let shown, shown.name != change.name || shown.replaces != change.replaces || shown.command != change.command {
                throw Refused(message: "The settings file has changed since this was shown, so the change would be a different one. Look at what it would be now.")
            }
            // A new file is the person's alone. One that was there keeps who could read it.
            let permissions = (before == nil ? nil : (try? files.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber) ?? 0o600
            func write(_ data: Data, to place: URL) throws {
                // Made with nobody else able to read it, then opened up as far as the old file was.
                guard files.createFile(atPath: place.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                    throw Refused(message: "\(place.lastPathComponent) couldn't be written.")
                }
                try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: place.path)
            }
            let fresh = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).financy-\(UUID().uuidString)")
            try write(change.text, to: fresh)
            beforeReplacing?()
            do {
                // Saved by someone else meanwhile: start again from what they saved.
                guard try contents() == before else { try? files.removeItem(at: fresh); continue }
                // The first copy of the day is the one from before Financy touched it.
                let copy = backup(of: url, on: today)
                if let before, !files.fileExists(atPath: copy.path) { try write(before, to: copy) }
                guard rename(fresh.path, url.path) == 0 else { throw Refused(message: "\(url.lastPathComponent) couldn't be replaced.") }
            } catch {
                try? files.removeItem(at: fresh)
                throw error
            }
            return change
        }
        throw Refused(message: "The settings file kept changing while Financy was reading it. Quit the app it belongs to and try again.")
    }

    // MARK: The text

    /// A string as JSON writes it.
    static func literal(_ s: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// The change is only good when the file, read back, holds what it held plus the one entry.
    static func checked(_ change: Change, from before: Data?) throws -> Change {
        var expected: [String: Any] = [:]
        if let before, let was = try? JSONSerialization.jsonObject(with: before) as? [String: Any] { expected = was }
        var servers = expected["mcpServers"] as? [String: Any] ?? [:]
        var entry = servers[change.name] as? [String: Any] ?? [:]
        entry["command"] = change.command
        servers[change.name] = entry
        expected["mcpServers"] = servers
        guard let now = try? JSONSerialization.jsonObject(with: change.text) as? [String: Any], sameJSON(now, expected) else {
            throw Refused(message: "The change couldn't be made without disturbing the rest of the file.")
        }
        return change
    }

    /// Whether two values read from JSON hold the same: each written out again with its keys in order. Both sides
    /// come from the same text, so their numbers are written alike. (NSDictionary's isEqual would do on the Mac,
    /// but Linux's Foundation doesn't count a dictionary it read equal to one made in Swift.)
    static func sameJSON(_ a: Any, _ b: Any) -> Bool {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .fragmentsAllowed]
        guard let x = try? JSONSerialization.data(withJSONObject: a, options: options),
              let y = try? JSONSerialization.data(withJSONObject: b, options: options) else { return false }
        return x == y
    }

    /// A value in a settings file's text, with where it is.
    struct Span {
        enum Kind { case object([Member]), string(String), other }
        struct Member { var key: String; var keyStart: Int; var value: Span }
        var kind: Kind
        var range: Range<Int>

        var members: [Member]? { if case let .object(m) = kind { return m } else { return nil } }
        func member(_ key: String) -> Member? { members?.first { $0.key == key } }
    }

    /// A settings file's text and the places in it.
    struct Document {
        var bytes: [UInt8]
        var top: Span

        /// Nil for a file that's blank. Refused when it isn't a JSON object.
        init?(_ data: Data?) throws {
            guard let data, data.contains(where: { !Self.blank.contains($0) }) else { return nil }
            // Foundation says whether it's JSON at all; the places are found after. It lets through some things
            // strict JSON doesn't (a comma before a closing brace), and those are refused here too.
            let unsound = Refused(message: "It isn't written the way a settings file is (it may have a stray comma or a comment in it), so Financy won't change it.")
            guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw unsound }
            bytes = [UInt8](data)
            var scan = Scanner(bytes: bytes)
            // A file can start with a byte-order mark.
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { scan.at = 3 }
            guard let found = try? scan.value(), found.members != nil else { throw unsound }
            // Nothing but space may follow.
            scan.space()
            guard scan.at == bytes.count else { throw unsound }
            top = found
        }

        static let blank: [UInt8] = [0x20, 0x09, 0x0A, 0x0D]
        var newline: String { bytes.contains(0x0D) ? "\r\n" : "\n" }

        /// The servers listed, in the file's order: each one's name and the command that starts it.
        func entries() throws -> [(name: String, command: String, span: Span)] {
            guard let servers = top.member("mcpServers") else { return [] }
            guard let listed = servers.value.members else {
                throw Refused(message: "Its list of servers isn't written the way one is, so Financy won't change it.")
            }
            return listed.compactMap { m in
                guard case let .string(command)? = m.value.member("command")?.value.kind else { return nil }
                return (m.key, command, m.value)
            }
        }

        /// A name no server in the list has.
        func freeName(_ wanted: String) throws -> String {
            let taken = Set(top.member("mcpServers")?.value.members?.map(\.key) ?? [])
            return ([wanted] + (2...9).map { "\(wanted)-\($0)" }).first { !taken.contains($0) } ?? "\(wanted)-app"
        }

        /// The spaces or tabs a line starts with, when `place` is the first thing on its line.
        func indent(before place: Int) -> String? {
            var i = place
            while i > 0, bytes[i - 1] == 0x20 || bytes[i - 1] == 0x09 { i -= 1 }
            guard i == 0 || bytes[i - 1] == 0x0A || bytes[i - 1] == 0x0D else { return nil }
            return String(decoding: bytes[i..<place], as: UTF8.self)
        }

        func replacing(_ range: Range<Int>, with text: String) -> Data {
            Data(bytes[..<range.lowerBound] + Array(text.utf8) + bytes[range.upperBound...])
        }

        /// The file with a server added at the head of its list, laid out the way the file is.
        func adding(_ name: String, command quoted: String) throws -> Data {
            let n = newline, key = try literal(name)
            guard let servers = top.member("mcpServers") else {
                // No list yet: one is made at the head of the file.
                guard let first = top.members?.first else {
                    return replacing(top.range, with: "{\(n)  \"mcpServers\": {\(n)    \(key): {\(n)      \"command\": \(quoted)\(n)    }\(n)  }\(n)}")
                }
                guard let ind = indent(before: first.keyStart) else {
                    return replacing(top.range.lowerBound + 1..<top.range.lowerBound + 1, with: "\"mcpServers\":{\(key):{\"command\":\(quoted)}},")
                }
                let u = ind.isEmpty ? "  " : ind
                return replacing(top.range.lowerBound + 1..<top.range.lowerBound + 1,
                                 with: "\(n)\(ind)\"mcpServers\": {\(n)\(ind)\(u)\(key): {\(n)\(ind)\(u)\(u)\"command\": \(quoted)\(n)\(ind)\(u)}\(n)\(ind)},")
            }
            let list = servers.value, own = indent(before: servers.keyStart)
            guard let first = list.members?.first else {
                // An empty list is filled in.
                guard let own else { return replacing(list.range, with: "{\(key):{\"command\":\(quoted)}}") }
                let u = own.isEmpty ? "  " : own
                return replacing(list.range, with: "{\(n)\(own)\(u)\(key): {\(n)\(own)\(u)\(u)\"command\": \(quoted)\(n)\(own)\(u)}\(n)\(own)}")
            }
            guard let ind = indent(before: first.keyStart) else {
                return replacing(list.range.lowerBound + 1..<list.range.lowerBound + 1, with: "\(key):{\"command\":\(quoted)},")
            }
            let u = own.flatMap { ind.hasPrefix($0) && ind.count > $0.count ? String(ind.dropFirst($0.count)) : nil } ?? "  "
            return replacing(list.range.lowerBound + 1..<list.range.lowerBound + 1,
                             with: "\(n)\(ind)\(key): {\(n)\(ind)\(u)\"command\": \(quoted)\(n)\(ind)},")
        }

        /// The file with one server's command changed and nothing else.
        func pointing(_ name: String, at quoted: String) throws -> Data {
            guard let command = top.member("mcpServers")?.value.member(name)?.value.member("command")?.value else {
                throw Refused(message: "It couldn't be read.")
            }
            return replacing(command.range, with: quoted)
        }
    }

    /// Finds the places in JSON that Foundation has already said is sound.
    struct Scanner {
        var bytes: [UInt8]
        var at = 0
        struct Lost: Error {}

        func peek() throws -> UInt8 { guard at < bytes.count else { throw Lost() }; return bytes[at] }
        mutating func space() { while at < bytes.count, Document.blank.contains(bytes[at]) { at += 1 } }

        mutating func value() throws -> Span {
            space()
            let start = at
            switch try peek() {
            case UInt8(ascii: "{"):
                at += 1
                var members: [Span.Member] = []
                space()
                if try peek() == UInt8(ascii: "}") { at += 1; return Span(kind: .object([]), range: start..<at) }
                while true {
                    space()
                    let keyStart = at
                    let key = try string()
                    space()
                    guard try peek() == UInt8(ascii: ":") else { throw Lost() }
                    at += 1
                    members.append(.init(key: key, keyStart: keyStart, value: try value()))
                    space()
                    let next = try peek()
                    at += 1
                    if next == UInt8(ascii: "}") { return Span(kind: .object(members), range: start..<at) }
                    guard next == UInt8(ascii: ",") else { throw Lost() }
                }
            case UInt8(ascii: "["):
                at += 1
                space()
                if try peek() == UInt8(ascii: "]") { at += 1; return Span(kind: .other, range: start..<at) }
                while true {
                    _ = try value()
                    space()
                    let next = try peek()
                    at += 1
                    if next == UInt8(ascii: "]") { return Span(kind: .other, range: start..<at) }
                    guard next == UInt8(ascii: ",") else { throw Lost() }
                }
            case UInt8(ascii: "\""):
                return Span(kind: .string(try string()), range: start..<at)
            default:
                // A number, true, false or null runs to whatever ends it.
                let ends: [UInt8] = Document.blank + [UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]")]
                while at < bytes.count, !ends.contains(bytes[at]) { at += 1 }
                guard at > start else { throw Lost() }
                return Span(kind: .other, range: start..<at)
            }
        }

        mutating func string() throws -> String {
            guard try peek() == UInt8(ascii: "\"") else { throw Lost() }
            let start = at
            at += 1
            while try peek() != UInt8(ascii: "\"") { at += bytes[at] == UInt8(ascii: "\\") ? 2 : 1 }
            at += 1
            guard let s = try? JSONSerialization.jsonObject(with: Data(bytes[start..<at]), options: .fragmentsAllowed) as? String else { throw Lost() }
            return s
        }
    }
}
