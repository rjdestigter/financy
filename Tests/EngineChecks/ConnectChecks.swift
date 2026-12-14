import Foundation
import FinanceCore

/// Connecting an AI app (`AssistantConnect`): one entry goes into its settings file, in the file's own layout,
/// and nothing else in the file changes. The settings files here are made up.
struct ConnectChecks {
    let connector = "/Applications/Financy.app/Contents/MacOS/financy-mcp"

    func change(_ text: String?) throws -> AssistantConnect.Change {
        try AssistantConnect.change(text.map { Data($0.utf8) }, connector: connector)
    }
    func standing(_ text: String?) -> AssistantConnect.Standing {
        AssistantConnect.standing(of: text.map { Data($0.utf8) }, connector: connector)
    }
    func text(_ c: AssistantConnect.Change) -> String { String(decoding: c.text, as: UTF8.self) }
    func parsed(_ s: String) -> NSDictionary? { (try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]).map { NSDictionary(dictionary: $0) } }

    /// The file as it reads, less the one entry: what has to be the same before and after.
    func rest(_ s: String, without name: String) -> NSDictionary? {
        guard var all = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return nil }
        var servers = all["mcpServers"] as? [String: Any] ?? [:]
        servers[name] = nil
        all["mcpServers"] = servers
        return NSDictionary(dictionary: all)
    }

    let pretty = """
    {
      "mcpServers": {
        "weather": {
          "command": "/usr/local/bin/weather-mcp",
          "args": ["--metric"]
        }
      },
      "preferences": {
        "theme": "dark",
        "note": "a \\"quoted\\" word, a { and a } and a , in text"
      }
    }

    """

    /// No file yet: one is made that holds the entry and nothing else.
    func makesTheFile() throws {
        for blank in [nil, "", "  \n"] as [String?] {
            expect(standing(blank) == .noFile)
            let c = try change(blank)
            expect(text(c) == "{\n  \"mcpServers\": {\n    \"financy\": {\n      \"command\": \"\(connector)\"\n    }\n  }\n}\n", text(c))
            expect(c.name == "financy" && c.replaces == nil && standing(text(c)) == .connected(name: "financy"))
        }
    }

    /// A file with other servers and settings gets the entry at the head of its list, laid out as the file is,
    /// and every other character stays where it was.
    func addsToTheList() throws {
        expect(standing(pretty) == .absent)
        let c = try change(pretty)
        let added = "\n    \"financy\": {\n      \"command\": \"\(connector)\"\n    },"
        expect(text(c) == pretty.replacingOccurrences(of: "\"mcpServers\": {", with: "\"mcpServers\": {" + added), text(c))
        expect(standing(text(c)) == .connected(name: "financy"))
        expect(rest(text(c), without: "financy") == rest(pretty, without: "financy"), "the rest reads the same")
        // And again there's nothing to do.
        do { _ = try change(text(c)); expect(false, "added twice") }
        catch { expect(error.localizedDescription.contains("already there, as “financy”"), error.localizedDescription) }
    }

    /// Files laid out other ways: no list yet, an empty list, tabs, Windows line ends, all on one line.
    func keepsTheLayout() throws {
        let noList = "{\n    \"preferences\": {\n        \"theme\": \"dark\"\n    }\n}\n"
        var c = try change(noList)
        expect(text(c) == "{\n    \"mcpServers\": {\n        \"financy\": {\n            \"command\": \"\(connector)\"\n        }\n    },\n    \"preferences\": {\n        \"theme\": \"dark\"\n    }\n}\n", text(c))

        let emptyList = "{\n\t\"mcpServers\": {},\n\t\"scale\": 1.5\n}"
        c = try change(emptyList)
        expect(text(c) == "{\n\t\"mcpServers\": {\n\t\t\"financy\": {\n\t\t\t\"command\": \"\(connector)\"\n\t\t}\n\t},\n\t\"scale\": 1.5\n}", text(c))

        let windows = "{\r\n  \"mcpServers\": {\r\n    \"weather\": { \"command\": \"w\" }\r\n  }\r\n}\r\n"
        c = try change(windows)
        expect(text(c) == "{\r\n  \"mcpServers\": {\r\n    \"financy\": {\r\n      \"command\": \"\(connector)\"\r\n    },\r\n    \"weather\": { \"command\": \"w\" }\r\n  }\r\n}\r\n", text(c))

        let oneLine = "{\"mcpServers\":{\"weather\":{\"command\":\"w\"}},\"on\":true,\"list\":[1,[2,3],{\"a\":null}]}"
        c = try change(oneLine)
        expect(text(c) == "{\"mcpServers\":{\"financy\":{\"command\":\"\(connector)\"},\"weather\":{\"command\":\"w\"}},\"on\":true,\"list\":[1,[2,3],{\"a\":null}]}", text(c))
        c = try change("{\"on\":true}")
        expect(text(c) == "{\"mcpServers\":{\"financy\":{\"command\":\"\(connector)\"}},\"on\":true}", text(c))
        c = try change("{}")
        expect(parsed(text(c)) == parsed("{\"mcpServers\":{\"financy\":{\"command\":\"\(connector)\"}}}"), text(c))

        for sample in [noList, emptyList, windows, oneLine] {
            let after = text(try change(sample))
            expect(rest(after, without: "financy") == rest(sample, without: "financy") && standing(after) == .connected(name: "financy"))
        }
    }

    /// An entry that starts another copy (an older one, or the app under its old name) is pointed here: its
    /// command changes and its name and everything else it carries stay.
    func pointsAnOlderEntryHere() throws {
        let old = "/Applications/Finances.app/Contents/MacOS/finances-mcp"
        let file = "{\n  \"mcpServers\": {\n    \"finances\": {\n      \"command\": \"\(old)\",\n      \"env\": { \"FINANCES_TODAY\": \"2026-12-07\" }\n    }\n  },\n  \"preferences\": {}\n}\n"
        expect(standing(file) == .elsewhere(name: "finances", command: old))
        let c = try change(file)
        expect(c.name == "finances" && c.replaces == old && text(c) == file.replacingOccurrences(of: old, with: connector), text(c))
        expect(standing(text(c)) == .connected(name: "finances"))
        // A copy of Financy somewhere else counts as elsewhere too; a server that only shares the name doesn't.
        expect(standing("{\"mcpServers\":{\"x\":{\"command\":\"/Users/sam/Downloads/Financy.app/Contents/MacOS/financy-mcp\"}}}")
               == .elsewhere(name: "x", command: "/Users/sam/Downloads/Financy.app/Contents/MacOS/financy-mcp"))
        let namesake = "{\"mcpServers\":{\"financy\":{\"command\":\"/usr/local/bin/something-else\"}}}"
        expect(standing(namesake) == .absent)
        let d = try change(namesake)
        expect(d.name == "financy-2" && parsed(text(d)) == parsed("{\"mcpServers\":{\"financy-2\":{\"command\":\"\(connector)\"},\"financy\":{\"command\":\"/usr/local/bin/something-else\"}}}"), text(d))
    }

    /// A file that isn't sound JSON, or whose list isn't a list, is left alone.
    func leavesWhatItCantRead() {
        for (bad, words) in [("{\n  \"mcpServers\": {},\n}", "stray comma"), ("{ // mine\n \"a\": 1 }", "stray comma or a comment"), ("[1, 2]", "isn't written the way a settings file is"),
                             ("{\"mcpServers\": []}", "list of servers"), ("{\"mcpServers\": null}", "list of servers"), ("{\"a\": ", "settings file")] {
            guard case let .unreadable(why) = standing(bad) else { expect(false, "read: \(bad)"); continue }
            expect(why.contains(words), "\(bad): \(why)")
            do { _ = try change(bad); expect(false, "changed: \(bad)") } catch { expect(error.localizedDescription == why) }
        }
    }

    /// What's shown and what's copied carry the path as it has to be written.
    func writtenOut() throws {
        expect(AssistantConnect.snippet(command: connector) == "\"mcpServers\": {\n  \"financy\": {\n    \"command\": \"\(connector)\"\n  }\n}")
        expect(AssistantConnect.claudeCodeCommand(connector: connector) == "claude mcp add financy --scope user -- \(connector)")
        let odd = "/Users/sam/My Apps/Sam's \"copy\"/Financy.app/Contents/MacOS/financy-mcp"
        expect(AssistantConnect.claudeCodeCommand(connector: odd) == "claude mcp add financy --scope user -- '/Users/sam/My Apps/Sam'\\''s \"copy\"/Financy.app/Contents/MacOS/financy-mcp'")
        let c = try AssistantConnect.change(nil, connector: odd)
        expect(AssistantConnect.standing(of: c.text, connector: odd) == .connected(name: "financy"), "a path with spaces and quotes reads back")
        expect(AssistantConnect.staysPut(connector: connector) && AssistantConnect.staysPut(connector: "/Users/sam/Applications/Financy.app/Contents/MacOS/financy-mcp"))
        expect(!AssistantConnect.staysPut(connector: "/Volumes/Financy/Financy.app/Contents/MacOS/financy-mcp"))
        expect(!AssistantConnect.staysPut(connector: "/private/var/folders/ab/T/AppTranslocation/1234/d/Financy.app/Contents/MacOS/financy-mcp"))
    }

    /// On disk: nothing is made where the AI app isn't, a copy of the file as it was is kept beside it, and the
    /// first copy of the day is the one that's kept.
    func onDisk() throws {
        let files = FileManager.default, today = Day(2026, 12, 7)
        let root = files.temporaryDirectory.appendingPathComponent("financy-connect-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let missing = root.appendingPathComponent("NotInstalled/config.json")
        expect(AssistantConnect.standing(at: missing, connector: connector) == .noApp)
        do { _ = try AssistantConnect.connect(at: missing, connector: connector, today: today); expect(false, "connected an app that isn't there") } catch {}
        expect(!files.fileExists(atPath: missing.deletingLastPathComponent().path), "its folder isn't made")

        let folder = root.appendingPathComponent("Assistant")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = folder.appendingPathComponent("config.json"), copy = AssistantConnect.backup(of: config, on: today)
        expect(copy.lastPathComponent == "config.before-financy-2026-12-07.json", copy.lastPathComponent)
        expect(AssistantConnect.standing(at: config, connector: connector) == .noFile)
        try AssistantConnect.connect(at: config, connector: connector, today: today)
        expect(AssistantConnect.standing(at: config, connector: connector) == .connected(name: "financy") && !files.fileExists(atPath: copy.path), "a new file has nothing to keep a copy of")

        try Data(pretty.utf8).write(to: config)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
        let c = try AssistantConnect.connect(at: config, connector: connector, today: today)
        expect(try Data(contentsOf: config) == c.text && AssistantConnect.standing(at: config, connector: connector) == .connected(name: "financy"))
        expect(try String(contentsOf: copy, encoding: .utf8) == pretty, "the copy is the file as it was")
        func mode(_ url: URL) -> Int? { (try? files.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue }
        expect(mode(config) == 0o600, "who can read it stays as it was")
        expect(mode(copy) == 0o600, "and the copy, which holds the same keys, can be read by no one else: \(String(mode(copy) ?? 0, radix: 8))")
        expect(try files.contentsOfDirectory(atPath: folder.path).sorted() == ["config.before-financy-2026-12-07.json", "config.json"], "nothing else is left in the folder")
        do { _ = try AssistantConnect.connect(at: config, connector: connector, today: today); expect(false, "connected twice") } catch {}
        // Changed again the same day, the copy is still the first one.
        try Data("{\"mcpServers\":{}}".utf8).write(to: config)
        try AssistantConnect.connect(at: config, connector: connector, today: today)
        expect(try String(contentsOf: copy, encoding: .utf8) == pretty)
        // A file that can't be read is left byte for byte.
        try Data("{ oops".utf8).write(to: config)
        do { _ = try AssistantConnect.connect(at: config, connector: connector, today: today); expect(false, "changed a file it couldn't read") } catch {}
        expect(try String(contentsOf: config, encoding: .utf8) == "{ oops")
    }

    /// The settings file is someone else's, and they can save it at any moment: between what was shown and the
    /// click, or while the change is being written. Their save is never lost, and only the change that was shown
    /// is made.
    func changedUnderneath() throws {
        let files = FileManager.default, today = Day(2026, 12, 7)
        let folder = files.temporaryDirectory.appendingPathComponent("financy-connect-\(UUID().uuidString)")
        defer { try? files.removeItem(at: folder) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = folder.appendingPathComponent("config.json")
        func write(_ s: String) throws { try Data(s.utf8).write(to: config) }
        func read() -> String { (try? String(contentsOf: config, encoding: .utf8)) ?? "" }
        func listing() -> [String] { ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
        let namesake = "{\n  \"mcpServers\": {\n    \"financy\": { \"command\": \"/usr/local/bin/something-else\" }\n  }\n}\n"

        // What's shown carries the name the entry will really have.
        try write(namesake)
        expect(AssistantConnect.plan(at: config, connector: connector)?.name == "financy-2")
        try write(pretty)
        guard let shown = AssistantConnect.plan(at: config, connector: connector) else { return expect(false, "nothing to show") }
        expect(shown.name == "financy" && shown.replaces == nil)

        // Saved by someone else after it was shown, so that the change would be another one: refused, untouched.
        try write(namesake)
        do { _ = try AssistantConnect.connect(at: config, connector: connector, today: today, expecting: shown); expect(false, "made a change that wasn't the one shown") }
        catch { expect(error.localizedDescription.contains("has changed since this was shown"), error.localizedDescription) }
        expect(read() == namesake && listing() == ["config.json"], "nothing written, nothing left behind")

        // Saved with something that doesn't bear on the change: it goes ahead, and their save is in the result.
        let edited = pretty.replacingOccurrences(of: "\"dark\"", with: "\"light\"")
        try write(edited)
        try AssistantConnect.connect(at: config, connector: connector, today: today, expecting: shown)
        expect(read().contains("\"theme\": \"light\"") && AssistantConnect.standing(at: config, connector: connector) == .connected(name: "financy"))
        expect(try String(contentsOf: AssistantConnect.backup(of: config, on: today), encoding: .utf8) == edited, "the copy is what was there at the click")

        // Saved at the last moment, while the new file was being written: worked out again from their save.
        try files.removeItem(at: AssistantConnect.backup(of: config, on: today))
        try write(pretty)
        let theirs = pretty.replacingOccurrences(of: "\"weather\"", with: "\"tides\"")
        var saves = 0
        try AssistantConnect.connect(at: config, connector: connector, today: today, expecting: shown) {
            saves += 1
            if saves == 1 { try? write(theirs) }
        }
        expect(saves == 2 && read().contains("\"tides\"") && !read().contains("\"weather\""), "their save isn't overwritten")
        expect(AssistantConnect.standing(at: config, connector: connector) == .connected(name: "financy"))
        expect(try String(contentsOf: AssistantConnect.backup(of: config, on: today), encoding: .utf8) == theirs)

        // And when it never holds still, nothing is changed.
        try write(pretty)
        saves = 0
        do {
            _ = try AssistantConnect.connect(at: config, connector: connector, today: today) { saves += 1; try? write(pretty + String(repeating: "\n", count: saves)) }
            expect(false, "changed a file that kept changing")
        } catch { expect(error.localizedDescription.contains("kept changing"), error.localizedDescription) }
        expect(saves == 3 && read() == pretty + "\n\n\n" && listing() == ["config.before-financy-2026-12-07.json", "config.json"], "theirs stands, and no half-written file is left: \(listing())")
    }
}

extension ConnectChecks: CheckList {
    static var checks: [Check] {
        [
            ("makesTheFile", { try ConnectChecks().makesTheFile() }),
            ("addsToTheList", { try ConnectChecks().addsToTheList() }),
            ("keepsTheLayout", { try ConnectChecks().keepsTheLayout() }),
            ("pointsAnOlderEntryHere", { try ConnectChecks().pointsAnOlderEntryHere() }),
            ("leavesWhatItCantRead", { ConnectChecks().leavesWhatItCantRead() }),
            ("writtenOut", { try ConnectChecks().writtenOut() }),
            ("onDisk", { try ConnectChecks().onDisk() }),
            ("changedUnderneath", { try ConnectChecks().changedUnderneath() }),
        ]
    }
}
