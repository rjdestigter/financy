import Foundation

// set_up_mortgage: an assistant reads a mortgage statement and hands over its terms: what's owed and as of when,
// the rate, the regular payment and when it's made. The app makes the mortgage the Mortgage screen shows from
// them, with its account. What was read off a page is held to one thing a real mortgage always does: the payment
// covers its own interest.
//
// The app holds one mortgage. A car loan or line of credit is an account with a scheduled payment.

/// A mortgage as an assistant read it off its statement.
public struct ReadMortgage: Sendable, Equatable {
    /// The yearly rates, in percent, a mortgage's can be: outside them, a figure was misread.
    public static let ratePercents: ClosedRange<Double> = 0.25...25

    public enum Frequency: String, CaseIterable, Sendable {
        case monthly, twiceMonthly, everyTwoWeeks, weekly

        public var perYear: Int {
            switch self {
            case .monthly: 12
            case .twiceMonthly: 24
            case .everyTwoWeeks: 26
            case .weekly: 52
            }
        }
    }

    /// The mortgage account's name in the app, or what to call a new one.
    public var name: String?
    /// The bank account the payment comes out of, by name.
    public var payFrom: String?
    /// What's owed, positive.
    public var balance: Cents
    public var asOf: Day
    /// 0.0429 for 4.29%.
    public var annualRate: Double
    public var variable: Bool
    /// The whole amount leaving the bank account, property tax included.
    public var payment: Cents
    public var taxPortion: Cents
    public var frequency: Frequency
    /// A day a regular payment was or will be made.
    public var paymentDate: Day
    /// For twice a month: the other day of the month.
    public var secondDay: Int?
    /// How the payment reads on the bank account's statement.
    public var paymentText: String?
    public var originalAmount: Cents?
    public var termName: String?
    public var termStart: Day?
    public var renewalDate: Day?

    /// When payments are made, counted from a year before the balance (or the term's start, when that's earlier),
    /// so payments already in the statements have a date to answer.
    public var schedule: Schedule {
        let start = min(termStart ?? asOf, asOf.adding(months: -12))
        switch frequency {
        case .monthly:
            return Schedule(.monthly(.day(paymentDate.day)), start: start)
        case .twiceMonthly:
            let days = [paymentDate.day, secondDay ?? paymentDate.day].sorted()
            return Schedule(.twiceMonthly(.day(days[0]), .day(days[1])), start: start)
        case .everyTwoWeeks, .weekly:
            // Weeks are counted forward from the anchor, so it goes back to before the start.
            let step = frequency == .weekly ? 7 : 14
            var anchor = paymentDate
            if anchor > start { anchor = anchor.adding(days: -((start.days(until: anchor) + step - 1) / step) * step) }
            return Schedule(.weekly(weeks: step / 7, anchor: anchor), start: start)
        }
    }

    public var compounding: Compounding { variable ? .monthly : .semiAnnual }

    /// "monthly on the 1st", "every two weeks on Fridays": when it's paid, inside a sentence.
    public var howOften: String {
        let weekday = ["Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays", "Sundays"][paymentDate.weekday - 1]
        switch frequency {
        case .monthly: return "monthly on the \(Ordinal.of(paymentDate.day))"
        case .twiceMonthly:
            let days = [paymentDate.day, secondDay ?? paymentDate.day].sorted()
            return "twice a month, on the \(Ordinal.of(days[0])) and the \(Ordinal.of(days[1]))"
        case .everyTwoWeeks: return "every two weeks on \(weekday)"
        case .weekly: return "weekly on \(weekday)"
        }
    }

    /// About what one payment's interest comes to at this balance and rate.
    public var interestPerPayment: Cents {
        let probe = MortgageConfig(accountID: UUID(), payFromAccountID: UUID(), balance: balance, balanceDate: asOf, annualRate: annualRate,
                                   compounding: compounding, payments: [], paymentSchedule: schedule, originalAmount: balance,
                                   termName: "", termStart: nil, renewalDate: nil)
        return probe.interestPerPayment ?? 0
    }
}

/// What setting a mortgage up did.
public struct MortgageSetUp: Sendable {
    public var account: Account
    /// The mortgage's account wasn't there, and was made.
    public var madeAccount: Bool
    public var payFrom: Account
    public var config: MortgageConfig
    /// Scheduled items that were this payment, and were replaced by the mortgage's own.
    public var replaced: [String]
    /// Payments already in the statements, now tied to the mortgage.
    public var tied: Int
    /// The account already showed a newer balance than the statement's, which was kept.
    public var keptNewerBalance: Bool
}

extension AppData {
    /// A yearly rate in percent an assistant gives, as a number or text like "4.29%"; nil when it's absent. JSON's true
    /// and false aren't one.
    static func assistantPercent(_ value: Any?, _ field: String) throws -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        if let n = value as? NSNumber, String(cString: n.objCType) != "c" { return n.doubleValue }
        if let s = value as? String, let d = Double(s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) { return d }
        throw AssistantError("`\(field)` should be the yearly rate in percent: 4.29 for 4.29%.")
    }

    /// Reads set_up_mortgage's arguments, and holds them to each other.
    public static func readMortgage(_ args: [String: Any], today: Day) throws -> ReadMortgage {
        let nothing = " Nothing was set up."
        func text(_ key: String) -> String? {
            let s = (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return s.isEmpty ? nil : s
        }
        guard let balance = cents(args["balance"]), balance > 0 else {
            throw AssistantError("It needs what's owed, in `balance`: dollars, more than zero.\(nothing)")
        }
        guard let asOf = try assistantDay(args["balanceDate"], "balanceDate") else {
            throw AssistantError("It needs the day the balance is as of, in `balanceDate`.\(nothing)")
        }
        guard asOf <= today else {
            throw AssistantError("The balance is as of \(asOf.medium), which hasn't come yet (today is \(today.medium)). Check the year.\(nothing)")
        }
        guard let percent = (try? assistantPercent(args["interestRate"], "interestRate")) ?? nil else {
            throw AssistantError("It needs the yearly rate in percent, in `interestRate`: 4.29 for 4.29%.\(nothing)")
        }
        guard ReadMortgage.ratePercents.contains(percent) else {
            throw AssistantError("A rate of \(percent)% doesn't look like a mortgage's. Give it in percent as printed: 4.29 for 4.29%.\(nothing)")
        }
        var variable = false
        if let type = text("rateType") {
            guard ["fixed", "variable"].contains(type.lowercased()) else { throw AssistantError("`rateType` should be fixed or variable.\(nothing)") }
            variable = type.lowercased() == "variable"
        }
        guard let payment = cents(args["payment"]), payment > 0 else {
            throw AssistantError("It needs the regular payment, in `payment`: the whole amount that leaves the bank account each time.\(nothing)")
        }
        var tax = 0
        if let given = args["propertyTax"], !(given is NSNull) {
            guard let t = cents(given), t >= 0, t < payment else {
                throw AssistantError("`propertyTax` is the part of each payment that goes to property tax: zero or more, and less than the payment.\(nothing)")
            }
            tax = t
        }
        let kinds = ReadMortgage.Frequency.allCases.map(\.rawValue).joined(separator: ", ")
        guard let frequency = text("frequency").flatMap(ReadMortgage.Frequency.init(rawValue:)) else {
            throw AssistantError("`frequency` should be one of \(kinds).\(nothing)")
        }
        guard let paid = try assistantDay(args["paymentDate"], "paymentDate") else {
            throw AssistantError("It needs the date of a regular payment, in `paymentDate`: the last one made or the next one due.\(nothing)")
        }
        guard abs(asOf.days(until: paid)) <= 366 else {
            throw AssistantError("`paymentDate` (\(paid)) is more than a year from the balance's date (\(asOf)). Check the year.\(nothing)")
        }
        var second: Int?
        if frequency == .twiceMonthly {
            guard let day = (args["secondDayOfMonth"] as? NSNumber)?.intValue, (1...31).contains(day), day != paid.day else {
                throw AssistantError("A payment made twice a month needs the other day of the month it's made on, in `secondDayOfMonth` (1 to 31): `paymentDate` gives the first.\(nothing)")
            }
            second = day
        }
        var original: Cents?
        if let given = args["originalAmount"], !(given is NSNull) {
            guard let o = cents(given), o >= balance else {
                throw AssistantError("`originalAmount` is what was first borrowed, so it can't be less than what's owed now. Check which figure is which, or leave it out.\(nothing)")
            }
            original = o
        }
        let termStart = try assistantDay(args["termStart"], "termStart"), renewal = try assistantDay(args["renewalDate"], "renewalDate")
        if let termStart, termStart > asOf {
            throw AssistantError("`termStart` (\(termStart)) is after the balance's date (\(asOf)). Check the year, or leave it out.\(nothing)")
        }
        if let renewal, renewal <= (termStart ?? asOf) {
            throw AssistantError("`renewalDate` (\(renewal)) is the day the term ends, so it comes after \(termStart == nil ? "the balance's date" : "the term's start"). Check the year, or leave it out.\(nothing)")
        }
        let m = ReadMortgage(name: text("name"), payFrom: text("payFrom"), balance: balance, asOf: asOf, annualRate: percent / 100,
                             variable: variable, payment: payment, taxPortion: tax, frequency: frequency, paymentDate: paid,
                             secondDay: second, paymentText: text("paymentDescription"), originalAmount: original,
                             termName: text("term"), termStart: termStart, renewalDate: renewal)
        // A payment that doesn't cover its interest never pays anything off: a rate, balance or payment was misread,
        // or the payment is made more often than was said.
        let interest = m.interestPerPayment
        guard payment - tax > interest else {
            throw AssistantError("It doesn't work out: at \(percent)% on \(Money.format(balance)) owed, each payment has about \(Money.format(interest)) of interest in it, and the payment of \(Money.format(payment))\(tax > 0 ? ", less \(Money.format(tax)) of property tax," : "") doesn't cover that, so nothing would ever be paid off. Check the rate, the balance, the payment and how often it's made.\(nothing)")
        }
        return m
    }

    /// The bank account a mortgage's payment comes out of: the one named, or the only chequing account. One of the
    /// person's own: not the empty account a new profile starts with, which the first-run setup replaces.
    func mortgagePayFrom(_ name: String?) throws -> Account {
        let nothing = " Nothing was set up."
        let banks = accountsInUse.filter { $0.kind == .chequing || $0.kind == .savings }
        guard !banks.isEmpty else {
            throw AssistantError("The app has no bank account for the payment to come out of yet. Add that account's statement first (add_statement, or the person drops the bank's file on the app), then set the mortgage up.\(nothing)")
        }
        let names = banks.map(\.name).joined(separator: ", ")
        guard let name else {
            let chequing = banks.filter { $0.kind == .chequing }
            if chequing.count == 1 { return chequing[0] }
            if banks.count == 1 { return banks[0] }
            throw AssistantError("Say which account the payment comes out of, in `payFrom`: \(names).\(nothing)")
        }
        let key = Catalog.key(name)
        var fit = banks.filter { Catalog.key($0.name) == key }
        if fit.isEmpty { fit = banks.filter { $0.name.lowercased().contains(name.lowercased()) } }
        guard fit.count == 1 else {
            throw AssistantError("\(fit.isEmpty ? "No bank account is" : "More than one bank account is") called “\(name)”. The payment can come out of: \(names).\(nothing)")
        }
        return fit[0]
    }

    /// The account in the app a mortgage is held on: the mortgage account with its name, or the only one when no
    /// name is given. Nil when one is to be made.
    func mortgageAccount(_ name: String?) throws -> Account? {
        let nothing = " Nothing was set up."
        let held = accounts.filter { $0.kind == .mortgage }
        guard let name else {
            guard held.count <= 1 else {
                throw AssistantError("The app has \(held.count) mortgage accounts: \(held.map(\.name).joined(separator: ", ")). Say which this is, in `name`.\(nothing)")
            }
            return held.first
        }
        let key = Catalog.key(name)
        let fit = held.filter { Catalog.key($0.name) == key }
        if fit.count == 1 { return fit[0] }
        if fit.count > 1 { throw AssistantError("\(fit.count) mortgage accounts are called \(fit[0].name) in the app. The person can rename one.\(nothing)") }
        if let other = accounts.first(where: { Catalog.key($0.name) == key }) {
            throw AssistantError("\(other.name) is \(other.kind.label.lowercased()) in the app, not a mortgage. Give the mortgage another name.\(nothing)")
        }
        return nil
    }

    /// Scheduled items that are a payment of this amount, this often, from this account: the mortgage's own
    /// payment, found in the statements and scheduled before the mortgage was set up. When both say how the
    /// payment reads on the statement, they have to agree: rent of the same amount is something else.
    func samePayment(as m: ReadMortgage, from account: UUID, today: Day) -> [RecurringRule] {
        let said = m.paymentText?.lowercased()
        return rules.filter { rule in
            guard rule.isActive, rule.direction != .income, rule.accountID == account, !rule.hasBill,
                  rule.schedule.recurrence.perYear == m.schedule.recurrence.perYear, rule.amount.amount(on: today) == m.payment else { return false }
            let texts = rule.matchText.filter { !$0.isEmpty }.map { $0.lowercased() }
            guard let said, !texts.isEmpty else { return true }
            return texts.contains { $0.contains(said) || said.contains($0) }
        }
    }

    /// Ties payments already in the statements to the mortgage: one in the account it's paid from, for exactly
    /// the payment's amount, near a day one was due. Returns how many.
    @discardableResult
    mutating func tieMortgagePayments() -> Int {
        guard let m = mortgage else { return 0 }
        let texts = m.paymentMatchText.filter { !$0.isEmpty }.map { $0.lowercased() }
        let open = transactions.indices.filter { i in
            let t = transactions[i]
            guard t.accountID == m.payFromAccountID, t.ruleID == nil, t.amount < 0, -t.amount == m.payment(on: t.date)?.amount else { return false }
            let said = t.payee.lowercased() + " " + t.memo.lowercased()
            return texts.isEmpty || texts.contains { said.contains($0) }
        }.sorted { (transactions[$0].date, transactions[$0].id.uuidString) < (transactions[$1].date, transactions[$1].id.uuidString) }
        guard let first = open.first.map({ transactions[$0].date }), let last = open.last.map({ transactions[$0].date }) else { return 0 }
        // Without its wording to go by, only a payment within a few days of its date is taken, as in an import.
        let window = texts.isEmpty ? 3 : ProjectionEngine.matchWindowDays
        let calendar = BusinessCalendar(years: (first.year - 1)...(last.year + 1), settings: settings)
        let due = m.paymentSchedule.occurrences(from: first.adding(days: -window), through: last.adding(days: window), calendar: calendar)
        var taken = TakenOccurrences(transactions)
        var tied = 0
        for i in open {
            let day = transactions[i].date
            let near = due.filter { !taken.contains(m.paymentRuleID, $0) && abs($0.actual.days(until: day)) <= window }
                .min { abs($0.actual.days(until: day)) < abs($1.actual.days(until: day)) }
            guard let near else { continue }
            taken.take(m.paymentRuleID, near.nominal)
            transactions[i].ruleID = m.paymentRuleID
            transactions[i].fulfills = near.nominal
            tied += 1
        }
        return tied
    }

    /// Sets the mortgage up from what an assistant read: its account (made if it isn't there), its terms, and its
    /// payment in place of a scheduled item that was the same payment. Payments already in the statements are tied
    /// to it and split into interest, principal and property tax.
    @discardableResult
    public mutating func setUpMortgage(_ r: ReadMortgage, today: Day) throws -> MortgageSetUp {
        if let m = mortgage {
            throw AssistantError("A mortgage is already set up in the app\(account(m.accountID).map { " (\($0.name))" } ?? ""), and it holds one. The person changes its balance, rate and payment on the app's Mortgage screen. Nothing was changed.")
        }
        let payFrom = try mortgagePayFrom(r.payFrom)
        let existing = try mortgageAccount(r.name)
        let schedule = r.schedule

        // A newer balance on its account, from the bank's own file or the person, is what's owed now. It's held to
        // the same thing the statement's was, before anything is changed: the payment has to cover its interest.
        var owed = r.balance, known = r.asOf
        var keptNewer = false
        if let found = existing, found.balanceDate > r.asOf, found.balance < 0, !isUntouched(found.id) {
            owed = -found.balance
            known = found.balanceDate
            keptNewer = true
            var kept = r
            kept.balance = owed
            guard r.payment - r.taxPortion > kept.interestPerPayment else {
                throw AssistantError("\(found.name) already shows a newer balance than the statement's, as of \(found.balanceDate.medium), and that's what the app would go by. At that balance the payment doesn't cover its interest, so nothing would ever be paid off. The person checks that account's balance in the app, or hands over a newer statement. Nothing was set up.")
            }
        }
        // Interest is counted from a payment day: the balance is held as of the last one up to the day it's known for.
        let asOf = mortgageHeldDay(schedule, known: known)

        // Its account. One that keeps its newer balance keeps the day it was given for, too.
        let held: Account
        if var found = existing {
            if !keptNewer {
                found.balance = -owed
                found.balanceDate = asOf
                found.balanceSetAt = Date()
                if let i = accounts.firstIndex(where: { $0.id == found.id }) { accounts[i] = found }
            }
            held = found
        } else {
            held = Account(name: r.name ?? "Mortgage", kind: .mortgage, balance: -owed, balanceDate: asOf)
            accounts.append(held)
        }

        // A scheduled item that was this payment gives way to the mortgage's own, with what was tied to it.
        let same = samePayment(as: r, from: payFrom.id, today: today)
        let gone = Set(same.map(\.id))
        deleteRules(gone)
        var texts = r.paymentText.map { [$0.lowercased()] } ?? []
        if texts.isEmpty { texts = same.flatMap(\.matchText).filter { !$0.isEmpty } }

        // The categories a payment is split into.
        addMortgageParts()
        let config = MortgageConfig(accountID: held.id, payFromAccountID: payFrom.id, balance: owed, balanceDate: asOf,
                                    annualRate: r.annualRate, compounding: r.compounding,
                                    payments: [PaymentChange(from: schedule.start, amount: r.payment, taxPortion: r.taxPortion, note: "From your statement")],
                                    paymentSchedule: schedule, originalAmount: r.originalAmount ?? owed, termName: r.termName ?? "",
                                    termStart: r.termStart, renewalDate: r.renewalDate, paymentMatchText: texts)
        mortgage = config
        let tied = tieMortgagePayments()
        splitMortgagePayments()
        return MortgageSetUp(account: held, madeAccount: existing == nil, payFrom: payFrom, config: config,
                             replaced: same.map(\.name), tied: tied, keptNewerBalance: keptNewer)
    }

    mutating func assistantSetUpMortgage(_ args: [String: Any], today: Day) throws -> AssistantResult {
        let r = try AppData.readMortgage(args, today: today)
        // On a copy, so one that's refused part-way leaves nothing behind.
        var trial = self
        let s = try trial.setUpMortgage(r, today: today)
        self = trial
        let m = s.config

        // A balance the app already had isn't the assistant's to see unless reading is on, and nor is what's worked
        // out from it. One the assistant sent is its own.
        let shown = !s.keptNewerBalance || settings.claudeReads == true
        let percent = String(format: "%g", (r.annualRate * 10_000).rounded() / 100)
        var text = "Set up the mortgage: \(shown ? "\(Money.format(m.balance)) owed as of \(m.balanceDate.medium), " : "")at \(percent)% \(r.variable ? "variable (compounded monthly)" : "fixed (compounded twice a year)"), with a payment of \(Money.format(r.payment))\(r.taxPortion > 0 ? " (\(Money.format(r.taxPortion)) of it property tax)" : ""), \(r.howOften), from \(s.payFrom.name)."
        if s.keptNewerBalance {
            text += " \(s.account.name) already showed a newer balance than the statement's, as of \(s.account.balanceDate.medium), and that one was kept: what's owed isn't the statement's figure."
        } else if m.balanceDate != r.asOf {
            text += " The balance is held as of the last payment before the statement's date, since interest is counted from a payment day."
        }

        // What the app makes of it, to hold against the statement.
        let through = max(today, m.balanceDate)
        let calendar = BusinessCalendar(years: (m.balanceDate.year - 1)...(through.year + 31), settings: settings)
        let plan = MortgageEngine.project(m, calendar: calendar)
        if !shown {
            text += "\nWhat's owed, the month it's paid off and how a payment splits aren't given here: reading is turned off (\"\(AssistantTools.readingSwitch)\", \(AssistantTools.whereSwitches(settings))). The person sees them on the Mortgage screen."
        } else if let end = plan.payoffDate {
            text += "\nAt that payment and rate it's paid off in \(Day.monthNames[end.month - 1]) \(end.year). Hold that against the time left on the statement, if it shows one."
        } else {
            text += "\nAt that payment and rate it isn't paid off within 30 years. If the statement says otherwise, check the payment, the rate and how often it's paid."
        }
        if shown, let next = plan.rows.first(where: { $0.kind == .regular && $0.date >= today }) ?? plan.rows.first(where: { $0.kind == .regular }) {
            text += " The payment on \(next.date.medium) works out to \(Money.format(next.interest)) interest and \(Money.format(next.principal)) principal\(next.tax > 0 ? ", with \(Money.format(next.tax)) property tax" : "")."
        }

        text += s.madeAccount ? "\nMade the account \(s.account.name) for it." : "\nIt's on the account \(s.account.name), which was already there."
        if !s.replaced.isEmpty {
            let names = s.replaced.joined(separator: ", ")
            text += " \(names), scheduled for the same amount from \(s.payFrom.name), \(s.replaced.count == 1 ? "was this payment: it's" : "were this payment: they're") replaced by the mortgage's own, so it isn't counted twice."
        }
        if s.tied > 0 {
            text += " \(s.tied) payment\(s.tied == 1 ? "" : "s") already in the statements \(s.tied == 1 ? "is" : "are") tied to it and split into interest, principal and property tax."
        }
        var missing: [String] = []
        if r.originalAmount == nil { missing.append("the original amount (what's owed now stands in for it)") }
        if r.renewalDate == nil { missing.append("the renewal date") }
        if r.paymentText == nil, m.paymentMatchText.isEmpty { missing.append("how the payment reads on the bank statement") }
        text += "\nThe person can change any of it on the app's Mortgage screen, and plan extra payments there."
        if !missing.isEmpty { text += " Not given, and theirs to fill in there: \(missing.joined(separator: "; "))." }

        // The banner is the app's own line, on the person's screen: it isn't part of the answer.
        var banner = "set up your mortgage from its statement: \(Money.format(m.balance)) owed, \(Money.format(r.payment)) \(r.howOften) from \(s.payFrom.name)"
        if !s.replaced.isEmpty { banner += ", in place of the scheduled \(s.replaced.joined(separator: ", "))" }
        return AssistantResult(text: text, banner: banner + ".")
    }
}

extension AssistantTools {
    nonisolated(unsafe) static let mortgageTool: [String: Any] = [
        "name": "set_up_mortgage",
        "description": "Sets up the person's mortgage from its statement (the lender's yearly statement, a renewal letter, or the mortgage's page from their bank's website): what's owed, the rate, the regular payment and when it's made. The app then works out each payment's interest and principal, puts the payments in the forecast, and shows when it's paid off. A scheduled item that was the same payment (found in the bank statements before) is replaced by the mortgage's own, so it isn't counted twice. Refused, changing nothing, when the payment wouldn't cover its own interest at that rate and balance: something was misread. The answer gives the month it's paid off and the next payment's interest and principal, to hold against the statement. The app holds one mortgage: when it has one already it says so and changes nothing. A car loan or line of credit isn't set up this way: add its statement with add_statement, and its payment is found with find_regular_items like any other.",
        "inputSchema": [
            "type": "object",
            "required": ["balance", "balanceDate", "interestRate", "payment", "frequency", "paymentDate"],
            "properties": [
                "balance": ["type": "number", "description": "What's owed, in dollars, as printed: the principal balance, positive."],
                "balanceDate": ["type": "string", "description": "yyyy-mm-dd: the day that balance is as of."],
                "interestRate": ["type": "number", "description": "The yearly rate in percent, as printed: 4.29 for 4.29%."],
                "rateType": ["type": "string", "enum": ["fixed", "variable"], "description": "Fixed when the statement doesn't say. It decides how interest compounds: twice a year on a fixed rate, monthly on a variable one."],
                "payment": ["type": "number", "description": "The regular payment, in dollars: the whole amount that leaves the bank account each time, with property tax when the lender collects it."],
                "propertyTax": ["type": "number", "description": "The part of each payment the lender collects for property tax, when the statement shows one. Leave it out when there's none."],
                "frequency": ["type": "string", "enum": ReadMortgage.Frequency.allCases.map(\.rawValue), "description": "How often the regular payment is made. everyTwoWeeks is biweekly, accelerated or not; weekly likewise."],
                "paymentDate": ["type": "string", "description": "yyyy-mm-dd: the date of a regular payment, the last one made or the next one due. It gives the day of the month, or the weekday and which weeks."],
                "secondDayOfMonth": ["type": "integer", "description": "For twiceMonthly: the other day of the month a payment is made on. paymentDate gives the first."],
                "payFrom": ["type": "string", "description": "The bank account the payment comes out of, by its name in the app (get_setup_status lists the accounts). Needed when there's more than one chequing account."],
                "paymentDescription": ["type": "string", "description": "How the payment reads on that bank account's statement, as printed (e.g. “MORTGAGE PAYMENT”), when you've seen it there. Later statements are matched to the mortgage by it."],
                "name": ["type": "string", "description": "What to call the mortgage's account, or its name when the app has one already. “Mortgage” when left out."],
                "originalAmount": ["type": "number", "description": "What was first borrowed, in dollars, when the statement shows it."],
                "term": ["type": "string", "description": "The term as printed, e.g. “5-year fixed closed”."],
                "termStart": ["type": "string", "description": "yyyy-mm-dd: the day the current term began."],
                "renewalDate": ["type": "string", "description": "yyyy-mm-dd: the day the term ends (the maturity or renewal date)."]
            ] as [String: Any]
        ] as [String: Any]
    ]
}
