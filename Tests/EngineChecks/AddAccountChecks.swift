import Foundation
import FinanceCore

/// An account an assistant makes with no statement (`add_account`): empty, never twice, never with a whole card
/// number, and found by the statements and downloads that come later.
struct AddAccountChecks {
    let today = Day(2026, 12, 7)

    /// A new household with its chequing account.
    func household() -> AppData {
        var d = Seed.blank(today: today)
        d.accounts[0].balance = 100_000
        d.accounts[0].balanceDate = Day(2026, 10, 31)
        return d
    }

    func encoded(_ d: AppData) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(d)) ?? Data()
    }

    func make(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("add_account", args, today: today, documents: nil, client: "Claude")
    }

    /// What a call is refused with, or nil when it isn't.
    func refused(_ d: AppData, _ args: [String: Any], tool: String = "add_account") -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool(tool, args, today: today, documents: nil, client: "Claude"); return nil }
        catch { return error.localizedDescription }
    }

    func row(_ date: String, _ description: String, _ amount: Double) -> [String: Any] { ["date": date, "description": description, "amount": amount] }

    /// A card statement read off a PDF, made up: 500.00 owed going in, 450.50 coming out, ending before today.
    var statement: [String: Any] {
        ["account": ["name": "Rewards Visa", "kind": "creditCard", "lastDigits": "4321"], "from": "2026-10-21", "to": "2026-11-20",
         "openingBalance": 500.00, "closingBalance": 450.50,
         "rows": [row("2026-10-19", "HARDWARE STORE", -120.00), row("2026-11-02", "PAYMENT - THANK YOU", 200.00), row("2026-11-12", "BOOKSHOP", -30.50)]]
    }

    var card: [String: Any] { ["name": "Visa ••4321", "kind": "creditCard", "lastDigits": "4321"] }

    /// With neither switch on: one account, no transactions, and with no balance given it shows zero and waits for
    /// one. The app offers Undo from its banner, which puts back the data from before, without the account.
    func makesAnEmptyAccount() throws {
        var d = household()
        expect(d.settings.claudeReads == nil && d.settings.claudeActs == nil, "neither switch is needed")
        let before = d
        let r = try make(&d, card)
        guard d.accounts.count == 2, let made = d.accounts.last else { return expect(false, "an account is made") }
        expect(made.name == "Visa ••4321" && made.kind == .creditCard && made.importKey == "4321", "\(made.name) \(made.importKey ?? "-")")
        expect(made.balance == 0 && made.balanceDate == today && made.balanceSetAt == nil && made.waitingForBalance == true, "zero, waiting for a balance")
        expect(d.transactions.count == before.transactions.count, "no transactions")
        expect(ProjectionEngine.currentBalance(made, d.transactions, today: today) == 0)
        expect(r.text.contains("Made the account Visa ••4321 (credit card), with no balance yet: it shows $0.00") && r.text.contains("last four digits"), r.text)
        expect(r.banner(by: "Claude") == "Claude made the account Visa ••4321 (credit card).", r.banner ?? "no banner")
        expect(!AssistantTools.readOnly.contains("add_account"), "a change, so the app keeps the data from before for Undo")
        expect(!before.accounts.contains { $0.id == made.id } && before.accounts.count == 1, "undoing it leaves no account")

        // With a balance, it's the account's own, as of the day given: like Update balance, no transaction.
        var e = household()
        let loan = try make(&e, ["name": "Line of credit", "kind": "loan", "balance": 2500, "balanceDate": "2026-12-01"])
        let l = e.accounts[1]
        expect(l.balance == -250_000 && l.balanceDate == Day(2026, 12, 1) && l.balanceSetAt != nil && l.waitingForBalance == nil && l.importKey == nil)
        expect(e.transactions.isEmpty && ProjectionEngine.currentBalance(l, e.transactions, today: today) == -250_000)
        expect(loan.text.contains("Made the account Line of credit (loan), $2,500.00 owed as of Dec 1, 2026."), loan.text)
        // Zero, said outright, is a balance; a savings account's is what's in it.
        var z = household()
        let zero = try make(&z, ["name": "Store card", "kind": "creditCard", "balance": 0])
        expect(zero.text.contains("Made the account Store card (credit card), $0.00 owed as of Dec 7, 2026."), zero.text)
        expect(z.accounts[1].balanceSetAt != nil && z.accounts[1].waitingForBalance == nil)
        let saved = try make(&z, ["name": "Holiday savings", "kind": "savings", "balance": 1000])
        expect(saved.text.contains("(savings), $1,000.00 as of Dec 7, 2026.") && z.accounts[2].balance == 100_000, saved.text)
        // A number written with its start starred out still ends in its last four.
        var s = household()
        _ = try make(&s, ["name": "Visa", "kind": "creditCard", "lastDigits": "••••4321"])
        expect(s.accounts[1].importKey == "4321")
    }

    /// An account that's there already, by its name or by its kind and the end of its number, is named back, and
    /// nothing changes. A name an account of another kind has is refused.
    func notTwice() throws {
        var d = household()
        _ = try make(&d, ["name": "Visa ••4321", "kind": "creditCard", "lastDigits": "4321", "balance": 610.25])
        let once = encoded(d)
        let again = try make(&d, ["name": "visa ••4321", "kind": "creditCard", "balance": 300])
        expect(encoded(d) == once && again.banner == nil, "nothing changed")
        expect(again.text.contains("There's already a credit card account called Visa ••4321") && again.text.contains("Nothing was changed")
               && again.text.contains("set_balance"), again.text)
        expect(!again.text.contains("$"), "nothing said about what it holds: \(again.text)")
        let other = try make(&d, ["name": "Rewards card", "kind": "creditCard", "lastDigits": "4321"])
        expect(encoded(d) == once && other.banner == nil && other.text.contains("ending in 4321") && other.text.contains("Visa ••4321 (credit card)"), other.text)
        let m = refused(d, ["name": "Chequing", "kind": "savings"]) ?? ""
        expect(m.contains("Chequing is chequing in the app, not savings") && m.contains("Nothing was added"), m)
    }

    /// Only the last four digits: a whole number is refused without being said back, and so is anything else
    /// that can't be an account here.
    func refusals() {
        let d = household()
        for number in ["4520 1234 5678 4321", "4520123456784321", "4520-1234-5678-4321"] {
            let m = refused(d, ["name": "Visa", "kind": "creditCard", "lastDigits": number]) ?? "answered"
            expect(m.contains("only the last four digits") && m.contains("Nothing was added") && !m.contains("4520") && !m.contains("5678"), m)
        }
        expect(refused(d, ["name": "Visa", "kind": "creditCard", "lastDigits": "321"])?.contains("should be the last four digits") == true)
        expect(refused(d, ["name": "Home", "kind": "mortgage"])?.contains("set_up_mortgage") == true)
        expect(refused(d, ["name": "Wallet", "kind": "cash"])?.contains("should be one of") == true)
        expect(refused(d, ["kind": "creditCard"])?.contains("needs the account's name") == true)
        expect(refused(d, ["name": "Visa", "kind": "creditCard", "balance": 10, "balanceDate": "2026-12-08"])?.contains("hasn't come yet") == true)
        expect(refused(d, ["name": "Visa", "kind": "creditCard", "balanceDate": "2026-12-01"])?.contains("goes with `balance`") == true)
        expect(refused(d, ["name": "Visa", "kind": "creditCard", "balance": "lots"])?.contains("in dollars") == true)
    }

    /// A statement read later, under another name and ending before the account was made, goes into it by the end
    /// of its number, and gives it its balance. With a newer balance there already, the rows go in behind it.
    func laterStatementLandsInIt() throws {
        var d = household()
        _ = try make(&d, card)
        let id = d.accounts[1].id
        let r = try d.runAssistantTool("add_statement", statement, today: today, documents: nil, client: "Claude")
        expect(d.accounts.count == 2 && d.transactions.filter { $0.accountID == id }.count == 3, "\(d.accounts.count) accounts")
        guard let a = d.account(id) else { return expect(false, "still there") }
        expect(a.balance == -45_050 && a.balanceDate == Day(2026, 11, 20) && a.waitingForBalance == nil, "\(a.balance) as of \(a.balanceDate)")
        expect(ProjectionEngine.currentBalance(a, d.transactions, today: today) == -45_050)
        expect(r.text.contains("Visa ••4321 now shows the statement's closing balance, as of Nov 20, 2026"), r.text)

        // Waiting for a balance holds even once something else refers to it: its payment, scheduled.
        var w = household()
        _ = try make(&w, card)
        w.rules.append(RecurringRule(name: "Visa payment", direction: .transfer, amount: .fixed(20_000),
                                     schedule: Schedule(.monthly(.day(1)), start: Day(2026, 1, 1)), accountID: w.accounts[0].id, toAccountID: w.accounts[1].id))
        _ = try w.runAssistantTool("add_statement", statement, today: today, documents: nil, client: "Claude")
        expect(w.accounts[1].balance == -45_050 && w.accounts[1].balanceDate == Day(2026, 11, 20), "\(w.accounts[1].balance)")

        var e = household()
        _ = try make(&e, ["name": "Visa ••4321", "kind": "creditCard", "lastDigits": "4321", "balance": 610.25, "balanceDate": "2026-12-05"])
        _ = try e.runAssistantTool("add_statement", statement, today: today, documents: nil, client: "Claude")
        let b = e.accounts[1]
        expect(b.balance == -61_025 && b.balanceDate == Day(2026, 12, 5) && e.transactions.filter { $0.accountID == b.id }.count == 3,
               "the rows go in, and the newer balance stays: \(b.balance)")
    }

    /// A download dropped on the app finds it by the end of its number, and its balance is the account's first,
    /// however old. Once it has one, an older file's doesn't move it.
    func droppedFileLandsInIt() throws {
        var d = household()
        _ = try make(&d, card)
        let id = d.accounts[1].id
        let rows = [ParsedRow(accountText: "VISA 4520********4321", date: Day(2026, 11, 12), description: "BOOKSHOP", amount: -3_050, index: 1),
                    ParsedRow(accountText: "VISA 4520********4321", date: Day(2026, 11, 25), description: "CAFE", amount: -650, balance: -48_000, index: 0)]
        let outcome = Importer.apply(rows, fileName: "visa.csv", to: &d, today: today)
        expect(outcome.record.added == 2 && outcome.unknownAccounts.isEmpty && d.transactions.allSatisfy { $0.accountID == id }, "\(outcome.record.added) added")
        expect(d.account(id)?.balance == -48_000 && d.account(id)?.balanceDate == Day(2026, 11, 25) && d.account(id)?.waitingForBalance == nil)
        let older = [ParsedRow(accountText: "VISA 4520********4321", date: Day(2026, 10, 30), description: "GARAGE", amount: -9_000, balance: -40_000, index: 0)]
        _ = Importer.apply(older, fileName: "visa-october.csv", to: &d, today: today)
        expect(d.account(id)?.balance == -48_000 && d.account(id)?.balanceDate == Day(2026, 11, 25), "the newer balance stays")
    }

    /// A balance set later, with set_balance or by hand, ends the wait: a download from before it doesn't replace
    /// it, and zero, said outright, is recorded rather than taken for the zero it showed.
    func setLaterStays() throws {
        let older = [ParsedRow(accountText: "VISA 4520********4321", date: Day(2026, 11, 25), description: "CAFE", amount: -650, balance: -48_000, index: 0)]
        var d = household()
        d.settings.claudeActs = true
        _ = try make(&d, card)
        let id = d.accounts[1].id
        let r = try d.runAssistantTool("set_balance", ["account": "Visa ••4321", "balance": 0], today: today, documents: nil, client: "Claude")
        expect(r.banner != nil && d.account(id)?.waitingForBalance == nil && d.account(id)?.balanceSetAt != nil, r.text)
        _ = Importer.apply(older, fileName: "visa.csv", to: &d, today: today)
        expect(d.account(id)?.balance == 0 && d.account(id)?.balanceDate == today, "the balance set stays: \(d.account(id)?.balance ?? 0)")

        var h = household()
        _ = try make(&h, card)
        Manual.setBalance(h.accounts[1].id, to: -12_000, today: today, in: &h)
        expect(h.accounts[1].waitingForBalance == nil)
        _ = Importer.apply(older, fileName: "visa.csv", to: &h, today: today)
        expect(h.accounts[1].balance == -12_000 && h.accounts[1].balanceDate == today, "\(h.accounts[1].balance)")
    }

    /// The setup's starting account is the empty one a new profile starts with, not one made empty on purpose, so
    /// finishing a setup that was reopened doesn't take an assistant's account for it and drop it.
    func notTheStarter() throws {
        var d = Seed.blank(today: today)
        d.settings.setupPending = true
        _ = try make(&d, card)
        _ = try make(&d, ["name": "Store card", "kind": "creditCard", "balance": 0])
        expect(d.isUnusedStarter(d.accounts[0].id), "the one a new profile starts with")
        expect(!d.isUnusedStarter(d.accounts[1].id) && !d.isUnusedStarter(d.accounts[2].id), "neither made on purpose")
    }

    /// A statement with no rows says what to use instead: add_account when the account isn't there yet, and
    /// set_balance when it is.
    func noRows() {
        let d = household()
        let missing: [String: Any] = ["account": ["name": "Visa ••4321", "kind": "creditCard", "lastDigits": "4321"], "to": "2026-11-20",
                                      "openingBalance": 0, "closingBalance": 0, "rows": [[String: Any]]()]
        let m = refused(d, missing, tool: "add_statement") ?? ""
        expect(m.contains("no transactions") && m.contains("add_account") && !m.contains("set_balance") && m.contains("Nothing was added"), m)
        var there = missing
        there["account"] = ["name": "Chequing", "kind": "chequing"]
        let n = refused(d, there, tool: "add_statement") ?? ""
        expect(n.contains("no transactions") && n.contains("set_balance") && n.contains("Chequing") && !n.contains("add_account"), n)
    }

    /// During the first-run setup an empty account made on purpose counts as theirs, unlike the one a new profile
    /// starts with, and the setup status points to add_account while there are none.
    func inTheSetupStatus() throws {
        var d = Seed.blank(today: today)
        d.settings.setupPending = true
        func accounts(_ d: inout AppData) throws -> [String: Any] {
            let text = try d.runAssistantTool("get_setup_status", [:], today: today, documents: nil).text
            let status = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
            return (status["parts"] as? [[String: Any]])?.first { $0["part"] as? String == "accounts" } ?? [:]
        }
        let before = try accounts(&d)
        expect(before["state"] as? String == "not yet" && (before["how"] as? String)?.contains("add_account") == true, "\(before)")
        _ = try make(&d, card)
        let after = try accounts(&d)
        expect(after["state"] as? String == "set up" && (after["summary"] as? String)?.contains("Visa ••4321 (credit card)") == true, "\(after)")
        expect(!((after["summary"] as? String) ?? "").contains("Chequing"), "the empty one a new profile starts with still isn't counted")
    }

    func listed() {
        guard let tool = AssistantTools.list.first(where: { $0["name"] as? String == "add_account" }),
              let schema = tool["inputSchema"] as? [String: Any] else { return expect(false, "add_account is listed") }
        expect(schema["required"] as? [String] == ["name", "kind"])
        expect(!AssistantTools.reading.contains("add_account") && !AssistantTools.actions.contains("add_account"), "behind neither switch, like add_statement")
    }
}

extension AddAccountChecks: CheckList {
    static var checks: [Check] {
        [
            ("makesAnEmptyAccount", { try AddAccountChecks().makesAnEmptyAccount() }),
            ("notTwice", { try AddAccountChecks().notTwice() }),
            ("refusals", { AddAccountChecks().refusals() }),
            ("laterStatementLandsInIt", { try AddAccountChecks().laterStatementLandsInIt() }),
            ("droppedFileLandsInIt", { try AddAccountChecks().droppedFileLandsInIt() }),
            ("setLaterStays", { try AddAccountChecks().setLaterStays() }),
            ("notTheStarter", { try AddAccountChecks().notTheStarter() }),
            ("noRows", { AddAccountChecks().noRows() }),
            ("inTheSetupStatus", { try AddAccountChecks().inTheSetupStatus() }),
            ("listed", { AddAccountChecks().listed() }),
        ]
    }
}
