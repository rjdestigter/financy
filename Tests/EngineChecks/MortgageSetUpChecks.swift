import Foundation
import FinanceCore

/// set_up_mortgage: a mortgage from its statement, through an assistant. The lender, payees and every figure are
/// made up.
struct MortgageSetUpChecks {
    let today = Day(2026, 12, 7)

    /// Six months of a made-up household's chequing statements: pay, the mortgage payment on the 1st, and condo fees.
    func household() -> RegularItemChecks.Book {
        var book = RegularItemChecks.Book()
        book.monthly(book.chequing, "PAYROLL HARBOUR DESIGN", 3_400.00, day: 15, months: 6...11)
        book.monthly(book.chequing, "MORTGAGE PAYMENT NORTHSTAR TRUST", -1_650.00, day: 1, months: 6...12)
        book.monthly(book.chequing, "CONDO FEES GLENVIEW", -410.00, day: 5, months: 6...12)
        return book
    }

    /// The statement, as an assistant would hand it over: $240,000 owed at the end of November at 4.5%, paid
    /// $1,650 on the 1st of each month, $200 of it property tax.
    var statement: [String: Any] {
        ["balance": 240_000.00, "balanceDate": "2026-11-30", "interestRate": 4.5, "payment": 1_650.00, "propertyTax": 200.00,
         "frequency": "monthly", "paymentDate": "2027-01-01", "paymentDescription": "MORTGAGE PAYMENT",
         "originalAmount": 300_000.00, "term": "5-year fixed", "termStart": "2024-06-01", "renewalDate": "2029-06-01"]
    }

    func setUp(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("set_up_mortgage", args, today: today, documents: nil, client: "Claude")
    }
    func refused(_ d: AppData, _ args: [String: Any]) -> String {
        var copy = d
        do { _ = try setUp(&copy, args); return "" } catch {
            expect(encoded(copy) == encoded(d), "a refusal changes nothing")
            return error.localizedDescription
        }
    }
    func encoded(_ d: AppData) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(d)) ?? Data()
    }
    func found(_ d: AppData, _ name: String) -> Bool {
        RegularItems.find(in: d).contains { $0.name.lowercased().hasPrefix(name) }
    }
    /// What the forecast still expects to leave chequing as the mortgage payment, by day.
    func planned(_ d: AppData) -> [Day] {
        ProjectionEngine.project(d, today: today, months: 3).items.filter { $0.name == "Mortgage payment" }.map(\.date)
    }

    /// The statement's terms become the app's mortgage, with its account, with neither switch on. Payments already
    /// in the bank statements are tied to it and split, so it isn't offered as something that repeats, and the
    /// forecast expects the next one once.
    func fromItsStatement() throws {
        var d = household().data
        expect(d.mortgage == nil && found(d, "mortgage") && d.setupStatus(today: today).part("mortgage")?.how?.contains("set_up_mortgage") == true)
        expect(d.settings.claudeReads != true && d.settings.claudeActs != true)
        let r = try setUp(&d, statement)

        guard let m = d.mortgage, let account = d.account(m.accountID) else { return expect(false, "no mortgage was made") }
        expect(account.name == "Mortgage" && account.kind == .mortgage && account.balance == -24_000_000, "\(account.name) \(account.balance)")
        expect(d.account(m.payFromAccountID)?.name == "Everyday Chequing", "the only chequing account pays it")
        // Interest is counted from a payment day: the balance at the end of November is the one after the 1st's payment.
        expect(m.balance == 24_000_000 && m.balanceDate == Day(2026, 11, 1) && account.balanceDate == m.balanceDate, "\(m.balanceDate)")
        expect(m.balanceKnown == Day(2026, 11, 30), "the statement's day is kept: \(String(describing: m.balanceKnown))")
        expect(m.annualRate == 0.045 && m.compounding == .semiAnnual && m.paymentSchedule.recurrence == .monthly(.day(1)))
        expect(m.currentPayment?.amount == 165_000 && m.currentPayment?.taxPortion == 20_000 && m.payments.count == 1)
        expect(m.originalAmount == 30_000_000 && m.termName == "5-year fixed" && m.termStart == Day(2024, 6, 1) && m.renewalDate == Day(2029, 6, 1))
        expect(m.paymentMatchText == ["mortgage payment"])

        // The seven payments in the statements are the mortgage's, each split to the cent.
        let paid = d.transactions.filter { $0.ruleID == m.paymentRuleID }
        expect(paid.count == 7 && Set(paid.compactMap(\.fulfills)).count == 7, "\(paid.count) tied")
        expect(paid.allSatisfy { t in (t.lines ?? []).reduce(0) { $0 + $1.amount } == 165_000 && (t.lines ?? []).contains { $0.name == "Property tax" && $0.amount == 20_000 } }, "each is split")
        expect(!found(d, "mortgage") && found(d, "condo"), "and it's no longer something to tick")
        let next = planned(d)
        expect(next == [Day(2027, 1, 1), Day(2027, 2, 1), Day(2027, 3, 1)], "\(next)")

        // What the app makes of it is said, to hold against the statement. About $890 of the first payment is interest.
        let row = MortgageEngine.project(m, calendar: BusinessCalendar(years: 2026...2060, settings: d.settings)).rows.first { $0.kind == .regular && $0.date >= today }
        expect(row?.date == Day(2027, 1, 1) && (85_000...95_000).contains(row?.interest ?? 0) && (row?.principal ?? 0) + (row?.interest ?? 0) == 145_000, "\(String(describing: row))")
        expect(r.text.contains("$240,000.00 owed as of Nov 1, 2026") && r.text.contains("4.5% fixed") && r.text.contains("monthly on the 1st, from Everyday Chequing"), r.text)
        expect(r.text.contains("paid off in") && r.text.contains("Made the account Mortgage") && r.text.contains("7 payments already in the statements"), r.text)
        expect(r.text.contains("last payment before the statement's date") && !r.text.contains("Not given"), r.text)
        expect(r.banner?.contains("set up your mortgage") == true && r.banner(by: "Claude")?.hasPrefix("Claude set up") == true)

        // Where it stands, for the person and for an assistant.
        expect(d.setupStatus(today: today).part("mortgage")?.state == .done)
        let row2 = d.setupChecklist(today: today, found: 0).row("mortgage")
        expect(row2?.mark == .done && row2?.detail.contains("paid from Everyday Chequing") == true, row2?.detail ?? "")
        expect(AssistantTools.list.contains { $0["name"] as? String == "set_up_mortgage" } && !AssistantTools.actions.contains("set_up_mortgage")
               && !AssistantTools.readOnly.contains("set_up_mortgage") && AssistantTools.instructions.contains("set_up_mortgage"))
        expect(AssistantTools.prompts.first { $0.name == "set_up_financy" }?.text.contains("set_up_mortgage") == true)

        // The app holds one: a second is refused.
        let again = refused(d, statement)
        expect(again.contains("already set up") && again.contains("Mortgage screen"), again)
    }

    /// A payment found in the statements and scheduled before the mortgage was set up gives way to the mortgage's
    /// own, so the forecast doesn't count it twice. Other scheduled items stay.
    func replacesItsScheduledPayment() throws {
        var d = household().data
        _ = try d.runAssistantTool("schedule_regular_items", ["items": ["mortgage payment northstar trust", "condo fees glenview"]], today: today, documents: nil, client: "Claude")
        guard let was = d.rules.first(where: { $0.name.lowercased().hasPrefix("mortgage") }) else { return expect(false, "\(d.rules.map(\.name))") }
        expect(d.rules.count == 2 && d.transactions.filter { $0.ruleID == was.id }.count == 7)

        var args = statement
        args["paymentDescription"] = nil
        let r = try setUp(&d, args)
        guard let m = d.mortgage else { return expect(false, "no mortgage") }
        expect(d.rules.map(\.name.localizedLowercase).filter { $0.hasPrefix("mortgage") }.isEmpty && d.rules.count == 1, "\(d.rules.map(\.name))")
        expect(!d.transactions.contains { $0.ruleID == was.id } && d.transactions.filter { $0.ruleID == m.paymentRuleID }.count == 7, "its payments moved over")
        expect(m.paymentMatchText == was.matchText && !was.matchText.isEmpty, "\(m.paymentMatchText)")
        expect(r.text.contains("replaced by the mortgage's own") && r.banner?.contains("in place of the scheduled") == true, r.text)
        // Once in January, not twice: one mortgage payment, and nothing else leaving for that amount.
        let january = ProjectionEngine.project(d, today: today, months: 2).items.filter { $0.date == Day(2027, 1, 1) && $0.amount == -165_000 }
        expect(january.count == 1 && january.first?.name == "Mortgage payment", "\(january.map(\.name))")
        expect(!found(d, "mortgage"))

        // Something else scheduled for the same amount, as often, isn't the mortgage when their wording differs.
        var both = household()
        both.monthly(both.chequing, "STORAGE LEASE DOCKSIDE", -1_650.00, day: 1, months: 6...12)
        var g = both.data
        _ = try g.runAssistantTool("schedule_regular_items", ["items": ["storage lease dockside"]], today: today, documents: nil, client: "Claude")
        let apart = try setUp(&g, statement)
        expect(g.rules.map(\.name.localizedLowercase) == ["storage lease dockside"] && !apart.text.contains("replaced"), "\(g.rules.map(\.name))")
        let mine = g.transactions.filter { $0.ruleID == g.mortgage?.paymentRuleID }
        expect(mine.count == 7 && mine.allSatisfy { $0.payee.hasPrefix("MORTGAGE") }, "\(mine.map(\.payee))")

        // With nothing saying how it reads, a payment of the same amount a week off its date isn't taken for it.
        var loose = household()
        loose.add(loose.chequing, Day(2026, 10, 9), "TRANSFER TO A FRIEND", -1_650.00)
        var e = loose.data
        _ = try setUp(&e, args)
        let tied = e.transactions.filter { $0.ruleID == e.mortgage?.paymentRuleID }
        expect(tied.count == 7 && !tied.contains { $0.payee.contains("FRIEND") }, "\(tied.map(\.payee))")
    }

    /// Every two weeks, twice a month, a variable rate, and an account that's already there.
    func otherShapes() throws {
        var d = household().data
        // Paid every second Friday, the next one due on the 11th. A mortgage account made by hand is the one used.
        d.accounts.append(Account(name: "Home Loan", kind: .mortgage, balance: 0, balanceDate: Day(2026, 1, 1)))
        let r = try setUp(&d, ["balance": 240_000, "balanceDate": "2026-11-30", "interestRate": "4.5%", "rateType": "variable", "payment": 800,
                               "frequency": "everyTwoWeeks", "paymentDate": "2026-12-11"])
        guard let m = d.mortgage else { return expect(false, "no mortgage") }
        expect(d.account(m.accountID)?.name == "Home Loan" && d.accounts.filter { $0.kind == .mortgage }.count == 1 && d.account(m.accountID)?.balance == -24_000_000)
        expect(m.compounding == .monthly && m.balanceDate == Day(2026, 11, 27), "the last second Friday up to the statement: \(m.balanceDate)")
        let calendar = BusinessCalendar(years: 2025...2028, settings: d.settings)
        let days = m.paymentSchedule.occurrences(from: Day(2026, 11, 1), through: Day(2026, 12, 31), calendar: calendar).map(\.actual)
        expect(days == [Day(2026, 11, 13), Day(2026, 11, 27), Day(2026, 12, 11), Day(2026, 12, 25)], "\(days)")
        expect(m.paymentSchedule.start <= Day(2025, 11, 30) && m.originalAmount == 24_000_000 && m.termName.isEmpty && m.renewalDate == nil)
        expect(r.text.contains("every two weeks on Fridays, from Everyday Chequing") && r.text.contains("variable (compounded monthly)") && r.text.contains("which was already there"), r.text)
        expect(r.text.contains("Not given") && r.text.contains("the original amount") && r.text.contains("the renewal date") && r.text.contains("how the payment reads"), r.text)
        expect(planned(d).first == Day(2026, 12, 11), "\(planned(d))")

        // Twice a month, on the 1st and the 15th.
        var e = household().data
        _ = try setUp(&e, ["balance": 240_000, "balanceDate": "2026-12-03", "interestRate": 4.5, "payment": 825, "frequency": "twiceMonthly",
                           "paymentDate": "2026-12-15", "secondDayOfMonth": 1, "name": "Northstar mortgage"])
        expect(e.mortgage?.paymentSchedule.recurrence == .twiceMonthly(.day(1), .day(15)) && e.mortgage?.balanceDate == Day(2026, 12, 1), "\(String(describing: e.mortgage?.balanceDate))")
        expect(e.accounts.contains { $0.name == "Northstar mortgage" && $0.kind == .mortgage })
        var weekly = statement
        weekly["frequency"] = "weekly"; weekly["payment"] = 420
        let read = try AppData.readMortgage(weekly, today: today)
        expect(read.howOften == "weekly on Fridays" && read.schedule.recurrence.perYear == 52, read.howOften)

    }

    /// The mortgage's account already shows a newer balance than the statement's: that one is what's owed. It's
    /// dated from a payment day like any other, held to the same guard, and not shown to an assistant that
    /// can't read balances.
    func keepsANewerBalance() throws {
        var base = household().data
        var held = Account(name: "Mortgage", kind: .mortgage, balance: -23_950_000, balanceDate: Day(2026, 12, 5))
        held.balanceSetAt = Date()
        base.accounts.append(held)

        var f = base
        let kept = try setUp(&f, statement)
        guard let m = f.mortgage else { return expect(false, "no mortgage") }
        expect(m.balance == 23_950_000 && f.account(held.id)?.balance == -23_950_000 && f.account(held.id)?.balanceDate == Day(2026, 12, 5), "the account keeps its balance and its day")
        // Interest runs from the 1st's payment, not from the 5th: January's has a full month in it.
        expect(m.balanceDate == Day(2026, 12, 1) && m.balanceKnown == Day(2026, 12, 5), "\(m.balanceDate)")
        let january = MortgageEngine.project(m, calendar: BusinessCalendar(years: 2026...2060, settings: f.settings)).rows.first { $0.kind == .regular }
        expect(january?.date == Day(2027, 1, 1) && (85_000...95_000).contains(january?.interest ?? 0), "\(String(describing: january))")

        // Reading is off: the balance the app had, and what's worked out from it, stay out of the answer.
        expect(kept.text.contains("already showed a newer balance than the statement's, as of Dec 5, 2026") && kept.text.contains(AssistantTools.readingSwitch), kept.text)
        expect(!kept.text.contains("239,500") && !kept.text.contains("owed as of") && !kept.text.contains("paid off in") && !kept.text.contains("interest and"), kept.text)
        expect(kept.text.contains("4.5% fixed") && kept.text.contains("$1,650.00"), "what the assistant sent is still said back")
        expect(kept.banner?.contains("$239,500.00 owed") == true, "the app's own banner, on the person's screen, says it")
        // With reading on, it's shown like any other.
        var g = base
        g.settings.claudeReads = true
        let read = try setUp(&g, statement)
        expect(read.text.contains("$239,500.00 owed as of Dec 1, 2026") && read.text.contains("paid off in") && read.text.contains("interest and"), read.text)

        // A newer balance the payment wouldn't cover the interest on is refused, without saying what it is.
        var big = household().data
        big.accounts.append(Account(name: "Mortgage", kind: .mortgage, balance: -40_000_000, balanceDate: Day(2026, 12, 5)))
        let no = refused(big, statement)
        expect(no.contains("already shows a newer balance") && no.contains("doesn't cover its interest") && no.contains("Nothing was set up") && !no.contains("400,000"), no)
        expect(big.mortgage == nil && big.rules.isEmpty)
    }

    /// What was misread is refused and changes nothing, and so is a mortgage with no account to be paid from.
    func refusals() throws {
        let d = household().data
        func with(_ key: String, _ value: Any?) -> [String: Any] { var a = statement; a[key] = value; return a }

        // The guard: a payment that doesn't cover its interest.
        let short = refused(d, with("payment", 1_050.00))
        expect(short.contains("doesn't work out") && short.contains("Nothing was set up") && short.contains("less $200.00 of property tax"), short)
        // The same payment said to be weekly would be fine; said to be monthly at ten times the rate, not.
        expect(refused(d, with("interestRate", 45)).contains("doesn't look like a mortgage's"))
        expect(refused(d, with("interestRate", 0.045)).contains("4.29 for 4.29%"))
        expect(refused(d, with("interestRate", 9.5)).contains("doesn't work out"))

        expect(refused(d, with("balance", 0)).contains("`balance`"))
        expect(refused(d, with("balanceDate", "2027-11-30")).contains("hasn't come yet"))
        expect(refused(d, with("balanceDate", "30/11/2026")).contains("a date like"))
        expect(refused(d, with("frequency", "fortnightly")).contains("monthly, twiceMonthly, everyTwoWeeks, weekly"))
        expect(refused(d, with("frequency", "twiceMonthly")).contains("`secondDayOfMonth`"))
        expect(refused(d, with("paymentDate", "2029-01-01")).contains("more than a year"))
        expect(refused(d, with("propertyTax", 1_650.00)).contains("less than the payment"))
        expect(refused(d, with("originalAmount", 200_000.00)).contains("can't be less than what's owed"))
        expect(refused(d, with("renewalDate", "2024-06-01")).contains("after the term's start"))
        expect(refused(d, with("termStart", "2027-01-01")).contains("after the balance's date"))
        expect(refused(d, with("rateType", "open")).contains("fixed or variable"))

        // Which account pays it: asked when there are two, and never the name of something that isn't a bank account.
        var two = household().data
        two.accounts.append(Account(name: "Joint Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 1)))
        let which = refused(two, statement)
        expect(which.contains("`payFrom`") && which.contains("Everyday Chequing") && which.contains("Joint Chequing"), which)
        expect(refused(two, with("payFrom", "Rewards Visa")).contains("No bank account is called"))
        var a = two
        _ = try setUp(&a, with("payFrom", "joint chequing"))
        expect(a.account(a.mortgage?.payFromAccountID ?? UUID())?.name == "Joint Chequing" && a.transactions.filter { $0.ruleID == a.mortgage?.paymentRuleID }.isEmpty, "nothing in that account is its payment")
        expect(refused(d, with("name", "Rainy Day Savings")).contains("not a mortgage"))

        // A new profile, still in its setup: the empty account it starts with isn't one to pay a mortgage from.
        var new = Seed.blank(today: today)
        new.awaitSetup(timeZone: "America/Edmonton")
        let none = refused(new, statement)
        expect(none.contains("no bank account") && none.contains("add_statement"), none)
        let status = new.setupStatus(today: today).part("mortgage")
        expect(status?.state == .notYet && status?.how?.contains("set_up_mortgage") == true)
        let row = new.setupChecklist(today: today, found: nil).row("mortgage")
        expect(row?.mark == .notYet && row?.detail.contains("mortgage statement") == true, row?.detail ?? "")
    }
}

extension MortgageSetUpChecks: CheckList {
    static var checks: [Check] {
        [
            ("fromItsStatement", { try MortgageSetUpChecks().fromItsStatement() }),
            ("replacesItsScheduledPayment", { try MortgageSetUpChecks().replacesItsScheduledPayment() }),
            ("otherShapes", { try MortgageSetUpChecks().otherShapes() }),
            ("keepsANewerBalance", { try MortgageSetUpChecks().keepsANewerBalance() }),
            ("refusals", { try MortgageSetUpChecks().refusals() }),
        ]
    }
}
