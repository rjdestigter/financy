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
        // Ontario's own rules are built, for pay and for the retirement plan: nothing to warn about.
        expect(picked?.summary.contains("Alberta") == false, picked?.summary ?? "")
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

    /// Only the account a new profile starts with is left out, and only while the setup is open. An empty account
    /// someone added and named is theirs.
    func emptyAccountsOfTheirOwn() throws {
        var d = Seed.blank(today: today)
        d.awaitSetup(timeZone: "America/Edmonton")
        expect(d.setupStatus(today: today).part("accounts")?.state == .notYet, "the starting account, during setup")
        // Setup finished with nothing added: the chequing account is what they have.
        d.settings.setupPending = nil
        var s = d.setupStatus(today: today)
        expect(s.part("accounts")?.state == .done && s.part("accounts")?.summary.hasPrefix("1 account: Chequing") == true, s.part("accounts")?.summary ?? "")
        expect(s.part("investments")?.state == .notYet)
        d.accounts.append(Account(name: "TFSA", kind: .investment, balance: 0, balanceDate: today))
        s = d.setupStatus(today: today)
        expect(s.part("investments")?.state == .done && s.part("investments")?.summary.contains("TFSA") == true, s.part("investments")?.summary ?? "")
        expect(s.part("accounts")?.summary.hasPrefix("2 accounts") == true)
        let listed = object(try d.runAssistantTool("get_setup_status", [:], today: today, documents: nil).text)["accounts"] as? [[String: Any]] ?? []
        expect(listed.compactMap { $0["name"] as? String } == ["Chequing", "TFSA"], "\(listed)")
    }

    /// One-time items and ones past their last date put nothing regular ahead, so they don't make a forecast.
    func onlyWhatStillRepeats() throws {
        var d = Seed.blank(today: today)
        d.accounts[0].balance = 120_000
        let account = d.accounts[0].id
        let past = today.adding(months: -2)
        func rule(_ name: String, _ direction: Direction, _ schedule: Schedule) -> RecurringRule {
            RecurringRule(name: name, direction: direction, amount: .fixed(50_000), schedule: schedule, accountID: account)
        }
        d.rules = [rule("Old bonus", .income, Schedule(.once(past), start: past)),
                   rule("Old repair", .expense, Schedule(.once(past), start: past)),
                   rule("Last year's lessons", .expense, Schedule(.monthly(.day(5)), start: today.adding(months: -12), end: .on(past))),
                   rule("Three payments", .expense, Schedule(.monthly(.day(5)), start: today.adding(months: -6), end: .after(count: 3)))]
        var s = d.setupStatus(today: today)
        expect(s.part("regularItems")?.state == .notYet && !s.isUsable, s.part("regularItems")?.summary ?? "")
        expect(s.part("regularItems")?.summary.contains("Old bonus") == true && s.part("regularItems")?.how != nil, "says what wasn't counted")

        // One still to come, but once: it isn't something regular either.
        d.rules.append(rule("Roof", .expense, Schedule(.once(today.adding(months: 2)), start: today)))
        expect(d.setupStatus(today: today).part("regularItems")?.state == .notYet)

        d.rules.append(rule("Pay", .income, Schedule(.weekly(weeks: 2, anchor: today.adding(days: 3)), start: today)))
        s = d.setupStatus(today: today)
        expect(s.part("regularItems")?.state == .partly && s.isUsable, s.part("regularItems")?.summary ?? "")
        // Once a year counts, as does one that ends later on.
        d.rules.append(rule("Car insurance", .expense, Schedule(.yearly(month: 11, .day(20)), start: past)))
        d.rules.append(rule("Daycare", .expense, Schedule(.monthly(.day(1)), start: past, end: .on(today.adding(months: 8)))))
        s = d.setupStatus(today: today)
        expect(s.part("regularItems")?.state == .done && s.part("regularItems")?.summary.hasPrefix("1 income, 2 bills and payments") == true,
               s.part("regularItems")?.summary ?? "")
        let regular = object(try d.runAssistantTool("get_setup_status", [:], today: today, documents: nil).text)["regularItems"] as? [String: [String]] ?? [:]
        expect(regular["billsAndPayments"] == ["Car insurance", "Daycare"] && regular["income"] == ["Pay"], "\(regular)")
        expect(regular["oneTimeOrEnded"] == ["Last year's lessons", "Old bonus", "Old repair", "Roof", "Three payments"], "\(regular["oneTimeOrEnded"] ?? [])")
    }

    /// The made-up household has all of it.
    func wholeHousehold() {
        let d = Demo.make(today: today)
        let s = d.setupStatus(today: today)
        expect(s.isUsable && !s.setupOpen)
        for p in s.parts { expect(p.state == .done && p.how == nil, "\(p.id): \(p.summary)") }
        expect(s.remaining.isEmpty)
        // A file from before the province was a setting has none written in it, and is Alberta's.
        var old = d
        old.settings.province = nil
        let lives = old.setupStatus(today: today).part("province")
        expect(lives?.state == .done && lives?.summary.hasPrefix("Alberta.") == true && lives?.how == nil, lives?.summary ?? "")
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
        expect(missing?.summary.contains("six weeks") == false, "the others are current")

        // Each account goes by its own newest: chequing imported yesterday doesn't make a card from the summer current.
        var one = Demo.make(today: today)
        let card = Account(name: "Old Visa", kind: .creditCard, balance: -20_000, balanceDate: today)
        one.accounts.append(card)
        let last = today.adding(days: -90)
        one.transactions.append(Transaction(accountID: card.id, date: last, payee: "Hardware store", amount: -4_500, importHash: "made-up|1"))
        let part = one.setupStatus(today: today).part("statements")
        expect(part?.state == .partly && part?.how != nil, part?.summary ?? "")
        expect(part?.summary.contains("More than six weeks old: Old Visa (to \(last.medium)). A newer statement brings it up to today.") == true, part?.summary ?? "")
        expect(part?.summary.contains("Everyday Chequing") == false, "only the one that's behind is named")
        // A cash account in a drawer and an investment have no statements to be behind on.
        one.accounts.append(Account(name: "Wallet", kind: .cash, balance: 4_000, balanceDate: today))
        expect(one.setupStatus(today: today).part("statements")?.summary.contains("Wallet") == false)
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
        // JSONSerialization gives true and false as NSNumbers too, with the type of a C char or bool, which tells
        // them apart on the Mac and on Linux (CFBooleanGetTypeID is the Mac's alone).
        func isBool(_ n: NSNumber) -> Bool { ["c", "B"].contains(String(cString: n.objCType)) }
        func walk(_ v: Any, _ key: String) {
            if let dict = v as? [String: Any] { for (k, x) in dict { walk(x, k) } }
            else if let list = v as? [Any] { for x in list { walk(x, key) } }
            else if let n = v as? NSNumber, !isBool(n) { numbers.append((key, n)) }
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

extension SetupStatusChecks {
    /// Whether a budget is planned yet, with no amount: only day-to-day plans count, and Build my budget is how.
    func budgetPlanned() {
        let checks = BudgetPlanChecks()
        let today = checks.today
        var h = checks.household()
        for i in h.data.transactions.indices { h.data.transactions[i].importHash = "made-up|\(i)" }
        for i in h.data.categories.indices { h.data.categories[i].monthlyBudget = 0 }
        func set(_ id: UUID, _ amount: Cents) {
            if let i = h.data.categories.firstIndex(where: { $0.id == id }) { h.data.categories[i].monthlyBudget = amount }
        }
        // Money set aside, and a bill's category with an amount, aren't a plan for day to day.
        set(h.insurance, 10_000)
        set(h.phone, 8_000)
        var part = h.data.setupStatus(today: today).part("budget")
        expect(part?.state == .notYet && part?.summary.contains("Nothing is planned for day-to-day spending") == true
               && part?.summary.contains("1 category has money set aside") == true, part?.summary ?? "")
        expect(part?.how?.contains("Build my budget") == true && part?.how?.contains("first-run setup") == true, part?.how ?? "")
        // Before the regular items are scheduled, that comes first.
        var unscheduled = h.data
        unscheduled.rules = []
        // With no bill behind it, Phone's amount would be a plan for day to day.
        if let i = unscheduled.categories.firstIndex(where: { $0.id == h.phone }) { unscheduled.categories[i].monthlyBudget = 0 }
        expect(unscheduled.setupStatus(today: today).part("budget")?.how?.contains("Once the regular items are scheduled") == true)

        let p = ProjectionEngine.project(h.data, today: today)
        let s = BudgetEngine.suggestions(h.data, projection: p, month: today)
        BudgetEngine.apply(s.map { ($0, $0.typical) }, cushion: 15_000, from: today, to: &h.data)
        part = h.data.setupStatus(today: today).part("budget")
        expect(part?.state == .done && part?.how == nil && part?.summary.contains("planned in 2 categories") == true,
               part?.summary ?? "")
        expect(!(part?.summary ?? "$").contains("$"), "no amount")
    }
}

extension SetupStatusChecks: CheckList {
    static var checks: [Check] {
        [
            ("newProfile", { SetupStatusChecks().newProfile() }),
            ("typedInByHand", { SetupStatusChecks().typedInByHand() }),
            ("emptyAccountsOfTheirOwn", { try SetupStatusChecks().emptyAccountsOfTheirOwn() }),
            ("onlyWhatStillRepeats", { try SetupStatusChecks().onlyWhatStillRepeats() }),
            ("wholeHousehold", { SetupStatusChecks().wholeHousehold() }),
            ("statementsBehind", { SetupStatusChecks().statementsBehind() }),
            ("noAmounts", { try SetupStatusChecks().noAmounts() }),
            ("listed", { SetupStatusChecks().listed() }),
            ("budgetPlanned", { SetupStatusChecks().budgetPlanned() }),
        ]
    }
}
