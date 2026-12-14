import Foundation
import FinanceCore

/// A bank or card statement an assistant read (`add_statement`): it has to add up, it goes in like a dropped
/// file, and nothing is added twice whichever way it arrives.
struct ReadStatementChecks {
    let today = Day(2026, 12, 7)

    func encoded(_ d: AppData) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(d)) ?? Data()
    }

    /// A new household with its chequing account, and rent scheduled.
    func household() -> AppData {
        var d = Seed.blank(today: today)
        d.accounts[0].balance = 100_000
        d.accounts[0].balanceDate = Day(2026, 10, 31)
        d.rules.append(RecurringRule(name: "Rent", direction: .expense, amount: .fixed(150_000),
                                     schedule: Schedule(.monthly(.day(5)), start: Day(2026, 1, 1)), accountID: d.accounts[0].id, matchText: ["rent"]))
        return d
    }

    func row(_ date: String, _ description: String, _ amount: Double) -> [String: Any] { ["date": date, "description": description, "amount": amount] }

    /// November's chequing statement, made up: 1,200.00 in, 1,681.38 out the other end, two rows alike on one day.
    var chequing: [String: Any] {
        ["account": ["name": "Chequing", "kind": "chequing"], "from": "2026-11-01", "to": "2026-11-30",
         "openingBalance": 1200.00, "closingBalance": 1681.38, "source": "november.pdf",
         "rows": [row("2026-11-03", "PAYROLL DEPOSIT HARBOUR DESIGN", 2100.00), row("2026-11-05", "RENT PAYMENT", -1500.00),
                  row("2026-11-10", "GROCERY MART", -84.31), row("2026-11-10", "GROCERY MART", -84.31), row("2026-11-20", "E-TRANSFER RECEIVED", 50.00)]]
    }

    /// A card's, with what's owed the right way up: 500.00 owed going in, 450.50 coming out.
    var card: [String: Any] {
        ["account": ["name": "Visa ••1234", "kind": "creditCard", "lastDigits": "4520 1234 5678 1234"], "from": "2026-10-21", "to": "2026-11-20",
         "openingBalance": 500.00, "closingBalance": 450.50,
         "rows": [row("2026-10-19", "HARDWARE STORE", -120.00), row("2026-11-02", "PAYMENT - THANK YOU", 200.00), row("2026-11-12", "BOOKSHOP", -30.50)]]
    }

    func add(_ d: inout AppData, _ args: [String: Any], client: String? = "Claude") throws -> AssistantResult {
        try d.runAssistantTool("add_statement", args, today: today, documents: nil, client: client)
    }

    /// One that adds up goes in whole, with the switches off: filed, matched to what's scheduled, the balance set.
    func addsUp() throws {
        var d = household()
        expect(d.settings.claudeReads == nil && d.settings.claudeActs == nil, "neither switch is needed")
        let account = d.accounts[0].id
        let r = try add(&d, chequing)
        let mine = d.transactions.filter { $0.accountID == account }
        expect(mine.count == 5 && mine.allSatisfy { !$0.isManual } && d.accounts.count == 1, "\(mine.count) transactions, in the account that was there")
        expect(mine.filter { $0.date == Day(2026, 11, 10) && $0.amount == -8_431 }.count == 2, "two alike on a day are two")
        expect(d.accounts[0].balance == 168_138 && d.accounts[0].balanceDate == Day(2026, 11, 30), "the closing balance, as of the last day")
        expect(mine.first { $0.payee == "RENT PAYMENT" }?.ruleID == d.rules[0].id, "matched to the scheduled rent")
        expect(r.text.contains("5 transactions added") && r.text.contains("1 matched to scheduled items") && r.text.contains("added up"), r.text)
        expect(r.text.contains("Chequing now shows the statement's closing balance, as of Nov 30, 2026"), r.text)
        expect(r.banner(by: "Claude")?.hasPrefix("Claude added a statement for Chequing, Nov 1, 2026 to Nov 30, 2026: 5 transactions") == true, r.banner ?? "")
        expect(d.imports.first?.fileName == "november.pdf, read by Claude" && d.imports.first?.added == 5, d.imports.first?.fileName ?? "")
        expect(!AssistantTools.readOnly.contains("add_statement") && !AssistantTools.actions.contains("add_statement"))
        expect(AssistantTools.list.contains { $0["name"] as? String == "add_statement" })
    }

    /// One that doesn't is refused whole, saying by how much: a row missed, a sign the wrong way.
    func refusedWhenItDoesntAddUp() throws {
        var d = household()
        let before = encoded(d)
        var missed = chequing
        missed["rows"] = Array((chequing["rows"] as? [[String: Any]] ?? []).dropLast(2))
        do { _ = try add(&d, missed); expect(false, "a statement with a row missing went in") }
        catch {
            let m = error.localizedDescription
            expect(m.contains("doesn't add up") && m.contains("$34.31") && m.contains("$1,715.69") && m.contains("Nothing was added"), m)
        }
        // A card with its purchases the wrong way round.
        var flipped = card
        flipped["rows"] = (card["rows"] as? [[String: Any]] ?? []).map { r -> [String: Any] in
            var r = r
            r["amount"] = -(r["amount"] as? Double ?? 0)
            return r
        }
        do { _ = try add(&d, flipped); expect(false, "a card with its signs flipped went in") }
        catch { expect(error.localizedDescription.contains("a purchase, fee or interest is negative") && error.localizedDescription.contains("owed"), error.localizedDescription) }
        expect(encoded(d) == before, "nothing is left behind")

        func refused(_ change: (inout [String: Any]) -> Void, _ words: String) {
            var args = chequing
            change(&args)
            do { _ = try add(&d, args); expect(false, "taken: \(words)") }
            catch { expect(error.localizedDescription.contains(words) && error.localizedDescription.contains("Nothing was added"), "\(words): \(error.localizedDescription)") }
        }
        refused({ $0["to"] = "2027-11-30" }, "hasn't come yet")
        refused({ $0["rows"] = [[String: Any]]() }, "no transactions")
        refused({ $0["account"] = ["name": "Chequing", "kind": "mortgage"] }, "should be one of chequing, savings, creditCard, loan")
        refused({ $0["account"] = ["name": "Chequing", "kind": "savings"] }, "Chequing is chequing in the app, not savings")
        refused({ $0["rows"] = [self.row("2026-12-02", "LATE", 481.38)] }, "after the statement ends")
        refused({ $0["rows"] = [self.row("2025-11-03", "WRONG YEAR", 481.38)] }, "Check the year")
        refused({ $0["rows"] = [self.row("2026-11-03", "", 481.38)] }, "needs its description")
        refused({ $0["closingBalance"] = nil }, "opening and closing balance")
        expect(encoded(d) == before)
    }

    /// An account the app doesn't have is made, with only the end of its number kept. A download for it later
    /// finds it by those digits and adds only what's new.
    func makesTheAccount() throws {
        var d = household()
        let r = try add(&d, card)
        guard d.accounts.count == 2, let visa = d.accounts.last else { return expect(false, "an account is made") }
        expect(visa.name == "Visa ••1234" && visa.kind == .creditCard && visa.importKey == "1234", "\(visa.name) \(visa.importKey ?? "-")")
        expect(visa.balance == -45_050 && visa.balanceDate == Day(2026, 11, 20), "what's owed is below zero: \(visa.balance)")
        // The ids the app makes up and the times it stamps are different every run and can hold any digits, so
        // they're taken out first: what's left is what was written down.
        let text = String(decoding: encoded(d), as: UTF8.self)
            .replacingOccurrences(of: "[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[0-9]+\\.[0-9]+", with: "", options: .regularExpression)
        expect(text.contains("1234") && !text.contains("4520") && !text.contains("5678"), "the rest of the number is nowhere in the file")
        expect(r.text.contains("Made the account Visa ••1234 (credit card)") && r.text.contains("last four digits"), r.text)
        expect(r.banner?.contains("and made the account") == true)
        // A purchase dated before the statement began is still on it.
        expect(d.transactions.contains { $0.accountID == visa.id && $0.date == Day(2026, 10, 19) && $0.amount == -12_000 })

        // The bank's own file for the same card: the same three in other words, and one more.
        var rows = [ParsedRow(accountText: "Visa 4520********1234", date: Day(2026, 10, 19), description: "HARDWARE STORE #204 CALGARY", amount: -12_000, index: 3),
                    ParsedRow(accountText: "Visa 4520********1234", date: Day(2026, 11, 2), description: "PAYMENT RECEIVED", amount: 20_000, index: 2),
                    ParsedRow(accountText: "Visa 4520********1234", date: Day(2026, 11, 12), description: "BOOKSHOP ON 17TH", amount: -3_050, index: 1),
                    ParsedRow(accountText: "Visa 4520********1234", date: Day(2026, 11, 25), description: "CAFE", amount: -650, index: 0)]
        var outcome = Importer.apply(rows, fileName: "visa.csv", to: &d, today: today)
        expect(outcome.record.added == 1 && outcome.record.duplicates == 3 && outcome.unknownAccounts.isEmpty, "\(outcome.record.added) added, \(outcome.record.duplicates) already there")
        expect(d.transactions.filter { $0.accountID == visa.id }.count == 4)
        // A second purchase for the same amount on a day the statement had one is a new one.
        rows = [ParsedRow(accountText: "Visa 4520********1234", date: Day(2026, 11, 12), description: "BOOKSHOP ON 17TH", amount: -3_050, index: 1),
                ParsedRow(accountText: "Visa 4520********1234", date: Day(2026, 11, 12), description: "BOOKSHOP ONLINE", amount: -3_050, index: 0)]
        outcome = Importer.apply(rows, fileName: "visa-2.csv", to: &d, today: today)
        expect(outcome.record.added == 1 && outcome.record.duplicates == 1, "\(outcome.record.added) added")
    }

    /// The same statement again adds nothing, an overlapping one adds what's new, and one read over a download
    /// leaves the download's rows as they are.
    func notTwice() throws {
        var d = household()
        _ = try add(&d, chequing)
        let once = encoded(d)
        let again = try add(&d, chequing)
        expect(encoded(d) == once, "nothing changes the second time")
        expect(again.text.hasPrefix("Nothing new on the statement for Chequing") && again.text.contains("0 transactions added, 5 already in the app") && again.banner == nil, again.text)
        expect(again.text.contains("Chequing already shows the statement's closing balance"), again.text)

        // A printout from mid-November into December: two rows from before, two new.
        let overlap: [String: Any] = ["account": ["name": "Chequing", "kind": "chequing"], "from": "2026-11-10", "to": "2026-12-04",
                                      "openingBalance": 1800.00, "closingBalance": 1131.38,
                                      "rows": [row("2026-11-10", "GROCERY MART", -84.31), row("2026-11-10", "GROCERY MART", -84.31),
                                               row("2026-11-20", "E-TRANSFER RECEIVED", 50.00), row("2026-12-01", "INSURANCE", -450.00), row("2026-12-03", "CHEQUE 104", -100.00)]]
        let r = try add(&d, overlap)
        expect(r.text.contains("2 transactions added, 3 already in the app"), r.text)
        expect(d.transactions.count == 7 && d.accounts[0].balance == 113_138 && d.accounts[0].balanceDate == Day(2026, 12, 4))

        // Read over a download: the bank's file came first.
        var e = household()
        let rows = [ParsedRow(accountText: "x", date: Day(2026, 11, 3), description: "PAYROLL HARBOUR DESIGN INC", amount: 210_000, index: 1),
                    ParsedRow(accountText: "x", date: Day(2026, 11, 10), description: "GROCERY MART 0042", amount: -8_431, index: 0)].map { r -> ParsedRow in
            var r = r
            r.accountID = e.accounts[0].id
            return r
        }
        _ = Importer.apply(rows, fileName: "bank.csv", to: &e, today: today)
        let s = try add(&e, chequing)
        expect(s.text.contains("3 transactions added, 2 already in the app"), s.text)
        expect(e.transactions.count == 5 && e.transactions.contains { $0.payee == "GROCERY MART 0042" } && e.transactions.contains { $0.payee == "GROCERY MART" },
               "one of the two alike was the download's, the other is new")
    }

    /// Which account it's for: the one with that name, else the only one of its kind ending in those digits.
    func findsTheAccount() throws {
        var d = household()
        d.accounts.append(Account(name: "Everyday", kind: .chequing, balance: 0, balanceDate: Day(2026, 10, 31), importKey: "cheq 4567"))
        var args = chequing
        args["account"] = ["name": "Chequing account", "kind": "chequing", "lastDigits": "4567"]
        let r = try add(&d, args)
        expect(d.accounts.count == 2 && d.transactions.allSatisfy { $0.accountID == d.accounts[1].id }, "into Everyday, by its digits")
        expect(r.text.contains("statement for Everyday") && !r.text.contains("Made the account"), r.text)

        // Two that end alike: it has to be said which.
        d.accounts.append(Account(name: "Joint ••4567", kind: .chequing, balance: 0, balanceDate: Day(2026, 10, 31)))
        do { _ = try add(&d, args); expect(false, "taken with two accounts ending alike") }
        catch { expect(error.localizedDescription.contains("More than one chequing account ends in 4567: Everyday, Joint ••4567"), error.localizedDescription) }
        // With no digits and a name the app doesn't have, it's a new account, and the answer says how to take that back.
        args["account"] = ["name": "Holiday fund", "kind": "chequing"]
        let made = try add(&d, args)
        expect(d.accounts.count == 4 && d.accounts.last?.importKey == nil && made.text.contains("If it's really one that was already there (Chequing, Everyday, Joint ••4567)"), made.text)
    }

    /// A balance the app has from later on stays: the statement's rows still go in behind it.
    func newerBalanceStays() throws {
        var d = household()
        d.accounts[0].balance = 90_000
        d.accounts[0].balanceDate = Day(2026, 12, 5)
        let r = try add(&d, chequing)
        expect(d.accounts[0].balance == 90_000 && d.accounts[0].balanceDate == Day(2026, 12, 5) && d.transactions.count == 5)
        expect(r.text.contains("balance was left as it is: the app has a newer one, as of Dec 5, 2026"), r.text)
        expect(ProjectionEngine.currentBalance(d.accounts[0], d.transactions, today: today) == 90_000, "rows from before the balance don't move it")

        // The account a new profile starts with holds nothing, as of the day it was made. That isn't a newer
        // balance: the first statement for it gives it one.
        var new = Seed.blank(today: today)
        expect(new.accounts.count == 1 && new.accounts[0].balance == 0 && new.accounts[0].balanceDate > Day(2026, 11, 30))
        let first = try add(&new, chequing)
        expect(new.accounts.count == 1 && new.accounts[0].balance == 168_138 && new.accounts[0].balanceDate == Day(2026, 11, 30), "\(new.accounts[0].balance) as of \(new.accounts[0].balanceDate)")
        expect(first.text.contains("Chequing now shows the statement's closing balance, as of Nov 30, 2026"), first.text)
        expect(ProjectionEngine.currentBalance(new.accounts[0], new.transactions, today: today) == 168_138)
        // Once it has one, an older statement goes in behind it like any other.
        let older: [String: Any] = ["account": ["name": "Chequing", "kind": "chequing"], "from": "2026-10-01", "to": "2026-10-31",
                                    "openingBalance": 1250.00, "closingBalance": 1200.00, "rows": [row("2026-10-09", "PHARMACY", -50.00)]]
        _ = try add(&new, older)
        expect(new.accounts[0].balance == 168_138 && new.accounts[0].balanceDate == Day(2026, 11, 30) && new.transactions.count == 6)
    }

    /// The end of a number is its end, not four digits somewhere inside a longer one. And a name two accounts
    /// share has to be settled by the number, never by making a third.
    func whichAccountExactly() throws {
        var d = household()
        d.accounts.append(Account(name: "Old chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 10, 31), importKey: "45671234"))
        var args = chequing
        args["account"] = ["name": "Everyday ••4567", "kind": "chequing", "lastDigits": "4567"]
        _ = try add(&d, args)
        expect(d.accounts.count == 3 && d.accounts[1].balance == 0 && d.transactions.allSatisfy { $0.accountID == d.accounts[2].id },
               "45671234 doesn't end in 4567: a new account, and the other untouched")

        // A key the bank masks still ends in its last four.
        var e = household()
        e.accounts.append(Account(name: "Card", kind: .creditCard, balance: 0, balanceDate: Day(2026, 10, 1), importKey: "4520********1234"))
        _ = try add(&e, card)
        expect(e.accounts.count == 2 && e.transactions.allSatisfy { $0.accountID == e.accounts[1].id }, "into Card, by the end of its key")

        // Two called Chequing.
        var f = household()
        f.accounts.append(Account(name: "Chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 10, 31), importKey: "cheq 8842"))
        let before = encoded(f)
        do { _ = try add(&f, chequing); expect(false, "taken with two accounts of that name and no digits") }
        catch { expect(error.localizedDescription.contains("2 accounts are called Chequing in the app") && error.localizedDescription.contains("`account.lastDigits`"), error.localizedDescription) }
        args["account"] = ["name": "Chequing", "kind": "chequing", "lastDigits": "9999"]
        do { _ = try add(&f, args); expect(false, "taken with digits neither has") }
        catch { expect(error.localizedDescription.contains("doesn't pick out one of them") && error.localizedDescription.contains("Nothing was added"), error.localizedDescription) }
        expect(encoded(f) == before, "and no third account is made")
        args["account"] = ["name": "Chequing", "kind": "chequing", "lastDigits": "8842"]
        _ = try add(&f, args)
        expect(f.accounts.count == 2 && f.transactions.count == 5 && f.transactions.allSatisfy { $0.accountID == f.accounts[1].id }, "the one ending in 8842")
    }

    /// An entry typed in after the balance was set counts on top of it. Once a statement that has it closes at
    /// that same balance, it's inside the balance; one the statement doesn't mention still counts.
    func typedInEntryIsInTheBalance() throws {
        var d = household()
        let a = d.accounts[0].id
        d.accounts[0].balance = 90_000
        d.accounts[0].balanceDate = Day(2026, 11, 30)
        d.accounts[0].balanceSetAt = Date(timeIntervalSinceNow: -3_600)
        var onIt = Transaction(accountID: a, date: Day(2026, 11, 29), payee: "Hardware", amount: -10_000)
        onIt.recordedAt = Date(timeIntervalSinceNow: -60)
        var notOnIt = Transaction(accountID: a, date: Day(2026, 11, 28), payee: "Cheque to a neighbour", amount: -2_000)
        notOnIt.recordedAt = Date(timeIntervalSinceNow: -60)
        d.transactions = [onIt, notOnIt]
        func now() -> Cents { ProjectionEngine.currentBalance(d.accounts[0], d.transactions, today: today) }
        expect(now() == 78_000, "both count before the statement: \(now())")
        let args: [String: Any] = ["account": ["name": "Chequing", "kind": "chequing"], "from": "2026-11-01", "to": "2026-11-30",
                                   "openingBalance": 1000.00, "closingBalance": 900.00, "rows": [row("2026-11-29", "HARDWARE STORE", -100.00)]]
        _ = try add(&d, args)
        expect(d.transactions.count == 2 && d.transactions.filter(\.isManual).map(\.payee) == ["Cheque to a neighbour"], "the statement's copy stands for the typed-in one")
        expect(now() == 88_000, "the statement's row is inside its closing balance; the cheque isn't: \(now())")
        let once = encoded(d)
        _ = try add(&d, args)
        expect(encoded(d) == once && now() == 88_000, "and again changes nothing")
    }

    /// One of two alike that was deleted comes back when the statement is sent again, whichever it was.
    func deletedOneComesBack() throws {
        for which in ["|0", "|1"] {
            var d = household()
            _ = try add(&d, chequing)
            guard let gone = d.transactions.first(where: { $0.amount == -8_431 && ($0.importHash ?? "").hasSuffix(which) }) else { return expect(false, "no row \(which)") }
            d.transactions.removeAll { $0.id == gone.id }
            let r = try add(&d, chequing)
            expect(d.transactions.filter { $0.amount == -8_431 }.count == 2 && r.text.contains("1 transaction added, 4 already in the app"), "\(which): \(r.text)")
            expect(Set(d.transactions.compactMap(\.importHash)).count == 5, "each has its own id")
            let again = try add(&d, chequing)
            expect(d.transactions.count == 5 && again.banner == nil)
        }
    }

    /// The bank's file for days an assistant already read adds no rows, and still brings its newer balance.
    func fileStillBringsItsBalance() throws {
        var d = household()
        _ = try add(&d, chequing)
        let a = d.accounts[0].id
        var rows = [ParsedRow(accountText: "x", date: Day(2026, 11, 3), description: "PAYROLL", amount: 210_000, index: 4),
                    ParsedRow(accountText: "x", date: Day(2026, 11, 5), description: "RENT", amount: -150_000, index: 3),
                    ParsedRow(accountText: "x", date: Day(2026, 11, 10), description: "GROCERY MART 0042", amount: -8_431, index: 2),
                    ParsedRow(accountText: "x", date: Day(2026, 11, 10), description: "GROCERY MART 0042", amount: -8_431, index: 1),
                    ParsedRow(accountText: "x", date: Day(2026, 11, 20), description: "E-TRF", amount: 5_000, balance: 168_138, index: 0)]
        for i in rows.indices { rows[i].accountID = a }
        // The file's ledger balance is as of the day it was downloaded.
        rows[4].balanceDate = Day(2026, 12, 3)
        let outcome = Importer.apply(rows, fileName: "bank.qfx", to: &d, today: today)
        expect(outcome.record.added == 0 && outcome.record.duplicates == 5 && d.transactions.count == 5, "\(outcome.record.added) added")
        expect(d.accounts[0].balance == 168_138 && d.accounts[0].balanceDate == Day(2026, 12, 3), "as of \(d.accounts[0].balanceDate)")
    }
}

extension ReadStatementChecks: CheckList {
    static var checks: [Check] {
        [
            ("addsUp", { try ReadStatementChecks().addsUp() }),
            ("refusedWhenItDoesntAddUp", { try ReadStatementChecks().refusedWhenItDoesntAddUp() }),
            ("makesTheAccount", { try ReadStatementChecks().makesTheAccount() }),
            ("notTwice", { try ReadStatementChecks().notTwice() }),
            ("findsTheAccount", { try ReadStatementChecks().findsTheAccount() }),
            ("newerBalanceStays", { try ReadStatementChecks().newerBalanceStays() }),
            ("whichAccountExactly", { try ReadStatementChecks().whichAccountExactly() }),
            ("typedInEntryIsInTheBalance", { try ReadStatementChecks().typedInEntryIsInTheBalance() }),
            ("deletedOneComesBack", { try ReadStatementChecks().deletedOneComesBack() }),
            ("fileStillBringsItsBalance", { try ReadStatementChecks().fileStillBringsItsBalance() }),
        ]
    }
}
