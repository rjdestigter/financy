import Foundation
import FinanceCore

/// The saved history of what assistants looked at and changed: what goes in, how much is kept, Clear's Undo, and that
/// it holds nothing from the money itself.
struct AssistantActivityChecks {
    let today = Day(2026, 12, 5)
    let noon = Date(timeIntervalSince1970: 1_796_000_000)

    /// Demo data with both switches on.
    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeReads = true
        d.settings.claudeActs = true
        return d
    }

    /// Runs a tool the way the app does and records it as the app does: the change, if any, and the history entry.
    func call(_ d: inout AppData, _ log: inout [AssistantActivity], _ tool: String, _ args: [String: Any], by who: String? = "Claude",
              at date: Date) throws {
        var copy = d
        let r = try copy.runAssistantTool(tool, args, today: today, documents: nil, client: who)
        log.record(tool, by: who, result: r, dataChanged: copy != d, at: date)
        d = copy
    }

    /// A look and a change are each one entry, oldest first, with who, which tool and when.
    func lookAndChangeAreRecorded() throws {
        var d = allowed(), log: [AssistantActivity] = []
        try call(&d, &log, "get_balances", [:], at: noon)
        let p = ProjectionEngine.project(d, today: today)
        guard let it = p.items.first(where: { if case .rule = $0.source { return !$0.isLate }; return false }) else {
            return expect(false, "demo data")
        }
        try call(&d, &log, "mark_paid", ["id": it.id], at: noon + 60)
        expect(log.map(\.tool) == ["get_balances", "mark_paid"] && log.map(\.changed) == [false, true], "\(log)")
        expect(log.allSatisfy { $0.assistant == "Claude" } && log.map(\.at) == [noon, noon + 60])
        expect(log[1].sentence == "Claude marked something as paid", log[1].sentence)
    }

    /// Looks by the same assistant with the same tool within five minutes are one entry that counts them; another tool,
    /// another assistant or a longer gap is a new one. Changes are never put together.
    func repeatedLooksAreOneEntry() {
        var log: [AssistantActivity] = []
        let r = AssistantResult(text: "")
        for minute in [0, 2, 4] { log.record("get_budget", by: "Claude", result: r, dataChanged: false, at: noon + Double(minute) * 60) }
        expect(log.count == 1 && log[0].count == 3 && log[0].since == noon && log[0].at == noon + 240, "\(log)")
        expect(log[0].sentence == "Claude looked at the budget, 3 times", log[0].sentence)
        log.record("get_budget", by: "Cursor", result: r, dataChanged: false, at: noon + 250)
        log.record("get_budget", by: "Claude", result: r, dataChanged: false, at: noon + 240 + AssistantActivity.mergeWindow + 1)
        expect(log.count == 3, "another assistant and a longer gap are new entries")
        log.record("set_balance", by: "Claude", result: r, dataChanged: true, at: noon + 600)
        log.record("set_balance", by: "Claude", result: r, dataChanged: true, at: noon + 601)
        expect(log.count == 5 && log.last?.count == 1, "each change is its own entry")
        // A look after a change goes on the same entry and moves it to the end.
        log.record("get_budget", by: "Claude", result: r, dataChanged: false, at: noon + 660)
        expect(log.count == 5 && log.last?.tool == "get_budget" && log.last?.count == 2, "\(log.map(\.tool))")
    }

    /// Nothing goes in for a tool that changed nothing (already so, or a delete waiting to be confirmed).
    func noChangeNoEntry() throws {
        var log: [AssistantActivity] = []
        log.record("mark_paid", by: nil, result: AssistantResult(text: ""), dataChanged: false, at: noon)
        expect(log.isEmpty, "\(log)")
        var d = allowed()
        guard let t = d.transactions.last(where: { !$0.isSplit && !$0.isTransfer }) else { return expect(false, "demo data") }
        try call(&d, &log, "delete_transaction", ["id": t.id.uuidString], at: noon)
        expect(log.isEmpty, "the delete is only asked for")
    }

    /// The latest 200 are kept, whatever's added.
    func keepsTheLatest200() {
        var log: [AssistantActivity] = []
        for i in 0..<250 { log.record("set_balance", by: "Claude", changed: true, at: noon + Double(i)) }
        expect(log.count == AssistantActivity.kept && AssistantActivity.kept == 200, "\(log.count)")
        expect(log.first?.at == noon + 50 && log.last?.at == noon + 249)
    }

    /// Clear empties the list; its Undo puts every entry back, before anything recorded since, still within 200.
    func clearAndUndo() {
        var log: [AssistantActivity] = []
        for i in 0..<3 { log.record("get_balances", by: "Claude", changed: false, at: noon + Double(i) * 600) }
        let cleared = log
        log = []
        expect(log.isEmpty)
        log.record("set_balance", by: "Claude", changed: true, at: noon + 3600)
        let back = log.restoring(cleared: cleared)
        expect(back.count == 4 && Array(back.prefix(3)) == cleared && back.last?.tool == "set_balance", "\(back.map(\.tool))")
        var full: [AssistantActivity] = []
        for i in 0..<200 { full.record("set_balance", by: nil, changed: true, at: noon + Double(i)) }
        expect(full.restoring(cleared: cleared) == full, "the newer 200 stay")
    }

    /// After every kind of change on demo data, the saved entries hold only their own keys, and no payee, account,
    /// category, item name or amount from the data.
    func holdsNoMoneyDetails() throws {
        var d = allowed(), log: [AssistantActivity] = []
        let p = ProjectionEngine.project(d, today: today)
        guard let it = p.items.first(where: { if case .rule = $0.source { return !$0.isLate }; return false }),
              let t = d.transactions.last(where: { !$0.isSplit && !$0.isTransfer && !$0.payee.isEmpty }),
              let cat = d.categories.first(where: { !$0.isArchived && !$0.isIncome }),
              let a = d.accounts.first(where: { $0.kind == .investment }) else { return expect(false, "demo data") }
        try call(&d, &log, "get_balances", [:], at: noon)
        try call(&d, &log, "get_transaction", ["id": t.id.uuidString], at: noon + 1)
        try call(&d, &log, "mark_paid", ["id": it.id], at: noon + 2)
        try call(&d, &log, "categorize_transaction", ["id": t.id.uuidString, "category": d.path(of: cat.id)], at: noon + 3)
        try call(&d, &log, "set_balance", ["account": a.name, "balance": 4_321.09], at: noon + 4)
        try call(&d, &log, "record_transaction", ["amount": 180.25, "account": "Everyday Chequing", "payee": "Plumber"], at: noon + 5)
        expect(log.count == 6, "\(log.map(\.tool))")
        d.assistantActivity = log
        let raw = try DataFile.encode(d)
        guard let object = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let entries = object["assistantActivity"] as? [[String: Any]] else { return expect(false, "not saved") }
        let allowedKeys: Set<String> = ["id", "assistant", "tool", "changed", "at", "times", "since"]
        expect(entries.allSatisfy { Set($0.keys).isSubset(of: allowedKeys) }, "\(entries.map(\.keys))")
        // Only what an entry says: its dates and count are numbers and its id a random UUID, which may hold any digits.
        let said = entries.map { $0.filter { !["id", "at", "since", "times"].contains($0.key) } }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: said), as: UTF8.self)
        let names = [t.payee, it.name, cat.name, a.name, "Plumber", "Everyday Chequing"]
        for name in names { expect(!text.contains(name), "“\(name)” is in the history") }
        for amount in ["4321", "4,321", "180.25", "$"] { expect(!text.contains(amount), "“\(amount)” is in the history") }
        for (_, words) in AssistantTools.pastWords {
            expect(!words.contains("$") && words.rangeOfCharacter(from: .decimalDigits) == nil, words)
        }
    }

    /// Every tool has its words for the history once, and a tool the app no longer has still reads.
    func everyToolHasPastWords() {
        let tools = AssistantTools.plainWords.map(\.tool), past = AssistantTools.pastWords.map(\.tool)
        expect(tools == past, "missing \(Set(tools).subtracting(past).sorted()), extra \(Set(past).subtracting(tools).sorted())")
        let gone = AssistantActivity(assistant: nil, tool: "old_tool", changed: true, at: noon)
        expect(gone.sentence == "An assistant used Financy", gone.sentence)
    }

    /// A file from before the history reads exactly as it did, and saves without it until there's something to keep.
    func oldFileReadsAsBefore() throws {
        let d = Demo.make(today: today)
        let raw = try DataFile.encode(d)
        expect(!String(decoding: raw, as: UTF8.self).contains("assistantActivity"), "nothing written while it's empty")
        let read = try DataFile.decode(raw)
        expect(read == d && read.assistantActivity == nil && read.version == AppData.currentVersion)
    }

    /// The history survives a save and a reload, merged looks included.
    func survivesSaveAndReload() throws {
        var d = Demo.make(today: today), log: [AssistantActivity] = []
        log.record("get_budget", by: "Claude", changed: false, at: noon)
        log.record("get_budget", by: "Claude", changed: false, at: noon + 60)
        log.record("mark_paid", by: nil, changed: true, at: noon + 120)
        d.assistantActivity = log
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("activity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        try file.save(d)
        let back = try DataFile(url: file.url).load()
        expect(back.assistantActivity == log && back == d, "\(back.assistantActivity ?? [])")
    }

    /// A save that adds only to the history leaves the backup as the version before the last real change.
    func aLookKeepsTheBackup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("activity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        var d = Demo.make(today: today)
        try file.save(d)
        let first = d
        d.settings.claudeReads = true
        try file.save(d)
        func backup() throws -> AppData { try DataFile.decode(Data(contentsOf: file.backupURL)) }
        expect(try backup() == first, "a real change keeps the version before it")
        var looked = d
        looked.assistantActivity = [AssistantActivity(assistant: "Claude", tool: "get_balances", changed: false, at: noon)]
        try file.save(looked, keepBackup: true)
        expect(try backup() == first && (try file.load()) == looked, "the look is saved and the backup is as it was")
        d.settings.claudeActs = true
        d.assistantActivity = looked.assistantActivity
        try file.save(d)
        expect(try backup() == looked, "the next real change moves the backup on")
    }
}

extension AssistantActivityChecks: CheckList {
    static var checks: [Check] {
        [("lookAndChangeAreRecorded", { try AssistantActivityChecks().lookAndChangeAreRecorded() }),
         ("repeatedLooksAreOneEntry", { AssistantActivityChecks().repeatedLooksAreOneEntry() }),
         ("noChangeNoEntry", { try AssistantActivityChecks().noChangeNoEntry() }),
         ("keepsTheLatest200", { AssistantActivityChecks().keepsTheLatest200() }),
         ("clearAndUndo", { AssistantActivityChecks().clearAndUndo() }),
         ("holdsNoMoneyDetails", { try AssistantActivityChecks().holdsNoMoneyDetails() }),
         ("everyToolHasPastWords", { AssistantActivityChecks().everyToolHasPastWords() }),
         ("oldFileReadsAsBefore", { try AssistantActivityChecks().oldFileReadsAsBefore() }),
         ("survivesSaveAndReload", { try AssistantActivityChecks().survivesSaveAndReload() }),
         ("aLookKeepsTheBackup", { try AssistantActivityChecks().aLookKeepsTheBackup() })]
    }
}
