import Foundation
import FinanceCore

/// What's set up and what isn't, as the app works it out and as an assistant is told (`get_setup_status`).
struct SetupStatusChecks {
    let today = Day(2026, 12, 7)

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }
    func encoded(_ d: AppData) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(d)) ?? Data()
    }

    /// A profile that's just been made: nothing is there, and the four a forecast is made from come first.
    func newProfile() {
        var d = Seed.blank(today: today)
        d.awaitSetup(timeZone: "Nowhere/Unknown")
        let s = d.setupStatus(today: today)
        expect(s.setupOpen && !s.isUsable)
        expect(s.part("province")?.state == .partly && s.part("province")?.summary.contains("guess") == true,
               "not confirmed while the setup is open: \(s.part("province")?.summary ?? "")")
        for id in ["accounts", "statements", "regularItems"] {
            expect(s.part(id)?.state == .notYet && s.part(id)?.needed == true && s.part(id)?.how != nil, id)
        }
        // The chequing account a new profile starts with isn't theirs until something uses it.
        expect(s.part("accounts")?.summary.contains("None yet") == true, s.part("accounts")?.summary ?? "")
        expect(s.remaining.prefix(4).map(\.id) == ["province", "accounts", "statements", "regularItems"], "\(s.remaining.map(\.id))")
        expect(s.remaining.count == s.parts.count && s.parts.filter(\.needed).count == 4)

        d.awaitSetup(timeZone: "America/Toronto")
        expect(d.setupStatus(today: today).part("province")?.summary.hasPrefix("Ontario,") == true, "the time zone's guess")
        d.settings.setupPending = nil
        let picked = d.setupStatus(today: today).part("province")
        expect(picked?.state == .done && picked?.summary.hasPrefix("Ontario.") == true && picked?.how == nil, picked?.summary ?? "")
        // Ontario's own tax rules aren't built, and it says so.
        expect(picked?.summary.contains("Alberta") == true, picked?.summary ?? "")
    }

    /// Someone who typed everything in has a forecast too, with statements still to come.
    func typedInByHand() {
        var d = Seed.blank(today: today)
        d.settings.home = .manitoba
        d.accounts[0].balance = 120_000
        expect(d.setupStatus(today: today).part("accounts")?.state == .done, "an account with a balance is theirs")
        expect(!d.setupStatus(today: today).isUsable, "nothing repeats yet")
        let account = d.accounts[0].id
        d.rules.append(RecurringRule(name: "Pay", direction: .income, amount: .fixed(200_000),
                                     schedule: Schedule(.monthly(.day(15)), start: today), accountID: account))
        var s = d.setupStatus(today: today)
        expect(s.isUsable && s.part("regularItems")?.state == .partly, s.part("regularItems")?.summary ?? "")
        expect(s.part("regularItems")?.summary.contains("No bill or payment") == true)
        d.rules.append(RecurringRule(name: "Rent", direction: .expense, amount: .fixed(150_000),
                                     schedule: Schedule(.monthly(.day(1)), start: today), accountID: account))
        s = d.setupStatus(today: today)
        expect(s.part("regularItems")?.state == .done && s.part("regularItems")?.how == nil)
        expect(s.part("statements")?.state == .notYet && s.isUsable)
        expect(s.remaining.first?.id == "statements", "\(s.remaining.map(\.id))")
        // One that's switched off doesn't count.
        d.rules[1].isActive = false
        expect(d.setupStatus(today: today).part("regularItems")?.state == .partly)
    }

    /// The made-up household has all of it.
    func wholeHousehold() {
        let d = Demo.make(today: today)
        let s = d.setupStatus(today: today)
        expect(s.isUsable && !s.setupOpen)
        for p in s.parts { expect(p.state == .done && p.how == nil, "\(p.id): \(p.summary)") }
        expect(s.remaining.isEmpty)
    }

    /// Statements that have gone stale, or an account that has none, are said so.
    func statementsBehind() {
        var d = Demo.make(today: today)
        let later = today.adding(months: 3)
        let behind = d.setupStatus(today: later).part("statements")
        expect(behind?.state == .partly && behind?.summary.contains("six weeks") == true && behind?.how != nil, behind?.summary ?? "")
        d.accounts.append(Account(name: "Second chequing", kind: .chequing, balance: 5_000, balanceDate: today))
        let missing = d.setupStatus(today: today).part("statements")
        expect(missing?.state == .partly && missing?.summary.contains("No statement yet for: Second chequing") == true, missing?.summary ?? "")
    }

    /// What an assistant gets: names, counts and dates, never a figure, with reading off, and nothing changes.
    func noAmounts() throws {
        var d = Demo.make(today: today)
        expect(d.settings.claudeReads == nil, "reading is off")
        let before = encoded(d)
        let r = try d.runAssistantTool("get_setup_status", [:], today: today, documents: nil)
        expect(encoded(d) == before && r.banner == nil && r.looked == nil, "it changes nothing and isn't a look at their money")
        expect(!r.text.contains("$"), "no dollar figure")
        let o = object(r.text)
        expect(o["enoughForAForecast"] as? Bool == true && o["firstRunSetupOpen"] as? Bool == false && o["province"] as? String == "Alberta")
        expect((o["parts"] as? [[String: Any]])?.count == d.setupStatus(today: today).parts.count)
        let may = o["assistantsMay"] as? [String: Any]
        expect(may?["seeMoney"] as? Bool == false && may?["makeChanges"] as? Bool == false)

        // Every number in it is a count of transactions.
        var numbers: [(String, NSNumber)] = []
        func walk(_ v: Any, _ key: String) {
            if let dict = v as? [String: Any] { for (k, x) in dict { walk(x, k) } }
            else if let list = v as? [Any] { for x in list { walk(x, key) } }
            else if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { numbers.append((key, n)) }
        }
        walk(o, "")
        expect(!numbers.isEmpty && numbers.allSatisfy { $0.0 == "transactions" }, "\(numbers.map(\.0))")
        let listed = o["accounts"] as? [[String: Any]] ?? []
        expect(listed.count == d.accounts.count)
        for a in d.accounts {
            let row = listed.first { $0["name"] as? String == a.name }
            expect(row?["transactions"] as? Int == d.transactions.filter { $0.accountID == a.id }.count, a.name)
            // Neither its balance nor any amount, in dollars or cents, however it's written.
            for figure in [Money.format(a.balance), "\(a.balance)", String(format: "%.2f", Double(a.balance) / 100)] where abs(a.balance) >= 1_000 {
                expect(!r.text.contains(figure), "\(a.name)'s balance is in it: \(figure)")
            }
        }
        for rule in d.rules { if case .fixed(let c) = rule.amount, abs(c) >= 10_000 {
            expect(!r.text.contains(String(format: "%.2f", Double(abs(c)) / 100)), "\(rule.name)'s amount is in it")
        } }
        let regular = o["regularItems"] as? [String: [String]] ?? [:]
        expect(Set(regular.values.flatMap { $0 }) == Set(d.rules.filter(\.isActive).map(\.name)), "regular items by name")

        // During the first-run setup it says what isn't in it yet.
        var fresh = Seed.blank(today: today)
        fresh.awaitSetup(timeZone: "America/Edmonton")
        let start = object(try fresh.runAssistantTool("get_setup_status", [:], today: today, documents: nil).text)
        expect(start["firstRunSetupOpen"] as? Bool == true && start["enoughForAForecast"] as? Bool == false)
        expect((start["notes"] as? [String])?.contains { $0.contains("Open Financy") } == true)
        expect((start["accounts"] as? [Any])?.isEmpty == true, "the empty starting account isn't listed")
        let next = start["next"] as? [String] ?? []
        expect(next.first?.hasPrefix("Province:") == true && next.dropFirst().first?.hasPrefix("Accounts:") == true && next.count == 10,
               "\(next.map { $0.prefix(20) })")
    }

    /// It's on the list, as a tool that changes nothing, and the instructions point to it.
    func listed() {
        let names = AssistantTools.list.compactMap { $0["name"] as? String }
        expect(names.contains("get_setup_status") && AssistantTools.readOnly.contains("get_setup_status"))
        expect(!AssistantTools.reading.contains("get_setup_status"), "it isn't behind the reading switch")
        expect(AssistantTools.instructions.contains("get_setup_status"))
    }
}
