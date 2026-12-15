import Foundation
#if canImport(Android)
// Foundation brings in the C library on the Mac and Linux, not on Android.
import Android
#endif
import FinanceCore

/// The connection between an AI app's connector (financy-mcp) and the app, and the inbox older connectors used.
struct RelayChecks {
    func object(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:] }

    /// The app hands out its own tool list, with a fingerprint that stays put until the list changes.
    func toolList() {
        let a = AssistantTools.fingerprint
        expect(a == AssistantTools.fingerprint && !a.isEmpty, "fingerprint is stable")
        var tools = AssistantTools.list
        tools.removeLast()
        expect(AssistantTools.fingerprint(tools: tools, instructions: AssistantTools.instructions) != a, "a tool less changes it")
        expect(AssistantTools.fingerprint(tools: AssistantTools.list, instructions: AssistantTools.instructions + " ") != a, "new instructions change it")

        guard case let .list(relay, nobody)? = AssistantRelay.parse(AssistantRelay.listRequest()) else { return expect(false, "list request") }
        expect(relay == AssistantRelay.version && nobody == nil)
        guard case let .list(_, somebody)? = AssistantRelay.parse(AssistantRelay.listRequest(client: "claude-ai")) else { return expect(false, "named list request") }
        expect(somebody == "claude-ai", "the list request says who's asking")
        let answer = AssistantRelay.listAnswer()
        guard let c = AssistantRelay.Catalogue(answer: answer) else { return expect(false, "list answer reads") }
        let names = c.tools.compactMap { $0["name"] as? String }
        expect(names == AssistantTools.list.compactMap { $0["name"] as? String }, "\(names)")
        expect(c.fingerprint == a && c.instructions == AssistantTools.instructions)
        // An app from before relay 2 refuses the list request; the connector then uses its own list.
        expect(AssistantRelay.Catalogue(answer: Data(#"{"ok":false,"text":"The request couldn't be read."}"#.utf8)) == nil)
    }

    /// The ready-made prompts come from the app with the tool list, name only tools that are there, and are
    /// given to an AI app the way MCP asks for them.
    func prompts() {
        let all = AssistantTools.prompts
        let tools = Set(AssistantTools.list.compactMap { $0["name"] as? String })
        expect(all.count >= 4 && Set(all.map(\.name)).count == all.count && Set(all.map(\.title)).count == all.count)
        for prompt in all {
            expect(prompt.name.allSatisfy { $0.isLowercase || $0 == "_" } && !prompt.title.isEmpty && !prompt.description.isEmpty, prompt.name)
            // Anything written like a tool's name is one.
            let named = prompt.text.split(whereSeparator: { !($0.isLetter || $0 == "_") }).map(String.init).filter { $0.contains("_") }
            expect(!named.isEmpty && named.allSatisfy(tools.contains), "\(prompt.name) names \(named.filter { !tools.contains($0) })")
        }
        expect(all.first?.name == "set_up_financy" && all.first?.text.contains("get_setup_status") == true && all.first?.text.contains("schedule_regular_items") == true)

        // They're part of what the fingerprint stands for.
        let a = AssistantTools.fingerprint
        expect(AssistantTools.fingerprint(tools: AssistantTools.list, instructions: AssistantTools.instructions, prompts: AssistantTools.promptList) == a)
        expect(AssistantTools.fingerprint(tools: AssistantTools.list, instructions: AssistantTools.instructions, prompts: Array(AssistantTools.promptList.dropLast())) != a, "a prompt less changes it")
        expect(AssistantTools.fingerprint(tools: AssistantTools.list, instructions: AssistantTools.instructions) != a, "none at all changes it")

        guard let c = AssistantRelay.Catalogue(answer: AssistantRelay.listAnswer()) else { return expect(false, "list answer reads") }
        expect(c.prompts.count == all.count && AssistantRelay.Catalogue.builtIn.prompts.count == all.count)
        // prompts/list: what each is, not what it says.
        let listed = c.promptsListResult["prompts"] as? [[String: Any]] ?? []
        expect(listed.compactMap { $0["name"] as? String } == all.map(\.name) && listed.compactMap { $0["title"] as? String } == all.map(\.title), "\(listed.count) listed")
        expect(listed.allSatisfy { $0["description"] is String && $0["text"] == nil && $0["arguments"] == nil })
        // prompts/get: its text, as the person's own message.
        let got = c.promptResult(named: "whats_left")
        let messages = got?["messages"] as? [[String: Any]] ?? []
        let content = messages.first?["content"] as? [String: Any]
        expect(messages.count == 1 && messages.first?["role"] as? String == "user" && content?["type"] as? String == "text"
               && (content?["text"] as? String)?.contains("get_setup_status") == true && got?["description"] is String, "\(got ?? [:])")
        expect(c.promptResult(named: "no_such_prompt") == nil && c.promptResult(named: "") == nil)

        // An app from before there were prompts sends none with its list: the connector gives its own.
        let before = Data(#"{"ok":true,"relay":2,"tools":[],"instructions":"x","fingerprint":"abc"}"#.utf8)
        expect(AssistantRelay.Catalogue(answer: before)?.prompts.count == all.count)
        let none = Data(#"{"ok":true,"relay":2,"tools":[],"instructions":"x","prompts":[],"fingerprint":"abc"}"#.utf8)
        expect(AssistantRelay.Catalogue(answer: none)?.prompts.isEmpty == true && (AssistantRelay.Catalogue(answer: none)?.promptsListResult["prompts"] as? [Any])?.isEmpty == true)
    }

    /// A tool call from today's connector runs plainly; one from a connector started before relay 2 runs with a
    /// note to restart the AI app; one older than the app serves is refused.
    func versions() throws {
        let call = try AssistantRelay.toolRequest("list_receipts", ["x": 1])
        guard case let .tool(name, args, relay, client)? = AssistantRelay.parse(call) else { return expect(false, "tool request") }
        expect(name == "list_receipts" && args["x"] as? Int == 1 && relay == AssistantRelay.version && client == nil)
        let plain = object(AssistantRelay.answer(true, "Done.", relay: relay))
        expect(plain["text"] as? String == "Done." && plain["ok"] as? Bool == true)
        expect(plain["fingerprint"] as? String == AssistantTools.fingerprint, "answers carry the fingerprint")

        let legacy = Data(#"{"tool":"list_receipts","arguments":{}}"#.utf8)
        guard case let .tool(_, _, old, _)? = AssistantRelay.parse(legacy) else { return expect(false, "legacy request") }
        expect(old == 1)
        let noted = object(AssistantRelay.answer(true, "Done.", relay: old))["text"] as? String ?? ""
        expect(noted.hasPrefix("Done.") && noted.contains("out of date") && noted.contains("reopen the AI app") && !noted.contains("Claude"), noted)

        guard case .outdated? = AssistantRelay.parse(call, oldest: AssistantRelay.version + 1) else { return expect(false, "outdated") }
        let refused = object(AssistantRelay.outdatedAnswer())
        expect(refused["ok"] as? Bool == false && (refused["text"] as? String ?? "").contains("Nothing was changed"))
        expect(AssistantRelay.parse(Data("nonsense".utf8)) == nil && AssistantRelay.parse(Data(#"{"relay":2}"#.utf8)) == nil)
    }

    /// Over a real socket: the list, then a call.
    func socketRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relay-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = AssistantSocket.path(dataFile: dir.appendingPathComponent("finances.json"))
        let fd = try AssistantSocket.listen(path) { line in
            switch AssistantRelay.parse(line) {
            case .list?: return AssistantRelay.listAnswer()
            case let .tool(name, _, relay, client)?:
                return AssistantRelay.answer(true, "ran \(name) for \(AssistantClient.subject(AssistantClient.name(client)))", relay: relay)
            default: return AssistantRelay.answer(false, "?")
            }
        }
        defer { AssistantSocket.stop(fd, path: path) }
        guard let c = AssistantSocket.connect(path) else { return expect(false, "connects") }
        defer { close(c) }
        let list = AssistantRelay.Catalogue(answer: try AssistantSocket.request(c, AssistantRelay.listRequest()))
        expect(list?.tools.count == AssistantTools.list.count)
        let answer = object(try AssistantSocket.request(c, try AssistantRelay.toolRequest("add_bill", [:])))
        expect(answer["text"] as? String == "ran add_bill for An assistant", "\(answer)")
        let named = object(try AssistantSocket.request(c, try AssistantRelay.toolRequest("add_bill", [:], client: "claude-ai")))
        expect(named["text"] as? String == "ran add_bill for Claude", "\(named)")
    }

    /// The app says an assistant is connected while its connector keeps checking in, and stops saying so once
    /// it has gone quiet.
    func presence() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var p = AssistantPresence()
        expect(!p.isConnected(at: start) && p.line(at: start) == nil && p.last == nil, "nobody yet")
        // A connector from before names came with the list.
        p.hear(nil, at: start)
        expect(p.connected(at: start).count == 1 && p.line(at: start) == "An assistant is connected.", p.line(at: start) ?? "")
        // Its tool call gives the name; the two are one app.
        p.hear("Claude", at: start + 10)
        expect(p.connected(at: start + 10) == ["Claude"] && p.line(at: start + 10) == "Claude is connected.", "\(p.connected(at: start + 10))")
        // It checks in every 30 seconds, so two checks missed is gone.
        expect(p.isConnected(at: start + 10 + AssistantPresence.window))
        let later = start + 11 + AssistantPresence.window
        expect(!p.isConnected(at: later) && p.line(at: later) == nil)
        expect(p.last?.who == "Claude" && p.last?.date == start + 10, "who was last there is still known")
        // Back again, with another beside it.
        p.hear("Claude", at: later)
        p.hear("Cursor", at: later + 5)
        expect(p.line(at: later + 6) == "Claude and Cursor are connected.", p.line(at: later + 6) ?? "")
        p.hear("Zed", at: later + 6)
        expect(p.line(at: later + 6) == "Claude, Cursor and Zed are connected.", p.line(at: later + 6) ?? "")
        expect(p.line(at: later + 2 + AssistantPresence.window) == "Cursor and Zed are connected.")
    }

    /// Whichever AI app connects is named in the banner by the name it gave, tidied; nothing the app says to an
    /// assistant, or about one, assumes it's Claude.
    func client() throws {
        expect(AssistantClient.given(["name": "claude-ai", "version": "1.0"]) == "claude-ai")
        expect(AssistantClient.given(["name": "some-client", "title": "Some App"]) == "Some App", "the display title wins")
        expect(AssistantClient.given(["name": " ", "title": ""]) == nil && AssistantClient.given(nil) == nil && AssistantClient.given(["name": 7]) == nil)
        for (raw, shown) in [("claude-ai", "Claude"), ("claude-code", "Claude Code"), ("cursor-vscode", "Cursor"), ("Visual Studio Code", "Visual Studio Code"),
                             ("codex-mcp-client", "Codex"), ("goose", "Goose"), ("gemini-cli-mcp-client", "Gemini Cli"), ("LM Studio", "LM Studio"),
                             ("Zed", "Zed"), ("mcp", "Mcp"), ("  Some   App\n", "Some App")] {
            expect(AssistantClient.name(raw) == shown, "\(raw) → \(AssistantClient.name(raw) ?? "nil")")
        }
        expect(AssistantClient.name(nil) == nil && AssistantClient.name("") == nil && AssistantClient.name("\n\t") == nil && AssistantClient.name("[]()") == nil)
        // One plain line: no line breaks, links or markup, and not long.
        let odd = AssistantClient.name("Evil\nUndo [click](http://x.example) <b>*now*</b> " + String(repeating: "x", count: 80)) ?? ""
        expect(odd.count <= 40 && odd.hasPrefix("Evil Undo click http") && !odd.contains(where: { "\n[]()<>*:/".contains($0) }), odd)

        expect(AssistantClient.subject(nil) == "An assistant" && AssistantClient.inSentence(nil) == "an assistant" && AssistantClient.subject("Goose") == "Goose")
        let r = AssistantResult(text: "Marked.", banner: "marked Telus as paid.")
        expect(r.banner(by: "Claude") == "Claude marked Telus as paid." && r.banner(by: nil) == "An assistant marked Telus as paid.")
        expect(AssistantResult(text: "Nothing changed.").banner(by: "Claude") == nil)

        let call = try AssistantRelay.toolRequest("add_receipt", [:], client: "Some App")
        guard case let .tool(_, _, _, name)? = AssistantRelay.parse(call) else { return expect(false, "tool request") }
        expect(name == "Some App")

        // A receipt is labelled with who added it.
        let today = Day(2026, 12, 5)
        let receipt: [String: Any] = ["store": "Corner Store", "date": "2026-12-04", "total": 4.2,
                                      "lines": [["text": "MILK 2L", "name": "Milk", "amount": 4.2]]]
        for (who, label) in [("Goose" as String?, "From Goose"), (nil, "From an assistant")] {
            var d = Demo.make(today: today)
            let added = try d.runAssistantTool("add_receipt", receipt, today: today, documents: nil, client: who)
            expect(added.banner?.hasPrefix("added a receipt from Corner Store") == true, added.banner ?? "")
            let names = (d.receipts ?? []).map(\.fileName)
            expect(names.contains(label), "\(names.suffix(2))")
        }

        // What every assistant is told: the tools, their descriptions, the instructions and the refusals.
        let told = (String(data: AssistantRelay.listAnswer(), encoding: .utf8) ?? "") + AssistantTools.readingSwitch + AssistantTools.actingSwitch
            + AssistantRelay.restartAdvice + (String(data: AssistantRelay.outdatedAnswer(), encoding: .utf8) ?? "")
        expect(!told.contains("Claude") && told.contains("Settings → \(AssistantTools.settingsSection)"), "neutral wording")
    }

    /// Files in the inbox are picked up oldest first (JSON and CSV only, not one still being written) and moved to
    /// Done or Failed with a note.
    func inbox() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString.prefix(8))")
        defer { try? fm.removeItem(at: dir) }
        let inbox = Inbox(dataFile: dir.appendingPathComponent("finances.json"))
        expect(inbox.pending().isEmpty, "no folder, nothing waiting")
        try fm.createDirectory(at: inbox.url, withIntermediateDirectories: true)
        let now = Date()
        for (i, name) in ["b.json", "a.csv", "notes.txt", ".c.tmp"].enumerated() {
            let u = inbox.url.appendingPathComponent(name)
            try Data("{}".utf8).write(to: u)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(Double(i))], ofItemAtPath: u.path)
        }
        expect(inbox.pending().map(\.lastPathComponent) == ["b.json", "a.csv"], "\(inbox.pending().map(\.lastPathComponent))")
        let b = inbox.url.appendingPathComponent("b.json"), a = inbox.url.appendingPathComponent("a.csv")
        expect(inbox.finish(b, ok: true, note: "imported"))
        expect(inbox.finish(a, ok: false, note: "unreadable"))
        expect(inbox.pending().isEmpty)
        expect((try? String(contentsOf: inbox.done.appendingPathComponent("b.json.txt"), encoding: .utf8)) == "imported")
        expect(fm.fileExists(atPath: inbox.failed.appendingPathComponent("a.csv").path))
        // The same name again doesn't overwrite the first.
        try Data("{}".utf8).write(to: b)
        expect(inbox.finish(b, ok: true, note: "again"))
        expect((try fm.contentsOfDirectory(atPath: inbox.done.path)).filter { $0.hasSuffix(".json") }.count == 2)
        expect(!inbox.finish(b, ok: true, note: "gone"), "a file that isn't there can't be moved")
    }
}

extension RelayChecks: CheckList {
    static var checks: [Check] {
        [
            ("toolList", { RelayChecks().toolList() }),
            ("prompts", { RelayChecks().prompts() }),
            ("versions", { try RelayChecks().versions() }),
            ("socketRoundTrip", { try RelayChecks().socketRoundTrip() }),
            ("inbox", { try RelayChecks().inbox() }),
            ("client", { try RelayChecks().client() }),
            ("presence", { RelayChecks().presence() }),
        ]
    }
}
