import Foundation

// Changes to the mortgage after it's set up: a balance from a renewal or a statement, a new regular payment from a
// day on, and extra payment schedules. The Mortgage screen and update_mortgage both change it through these.

extension ExtraPaymentPlan {
    /// How a new schedule's payments read on a bank statement, until the person says otherwise.
    public static let usualMatchText = ["phone req", "mortgage", "mtg", "princ"]
    /// The day of the month a new schedule is paid on, until the person says otherwise.
    public static let usualDay = 15
    /// How many days a payment can move earlier for a weekend and a holiday run together.
    static let moveDays = 7
}

extension MortgageConfig {
    /// About what one regular payment's interest comes to at the balance and rate; nil when it isn't paid a set
    /// number of times a year.
    public var interestPerPayment: Cents? {
        paymentSchedule.recurrence.perYear.map { Int((Double(balance) * dailyRate * 365 / Double($0)).rounded()) }
    }

    /// How far ahead the next regular payment is looked for: a yearly one, moved for a holiday.
    static let nextPaymentMonths = 13
}

/// A mortgage's balance before the Mortgage screen's Balance and As of change it, a keystroke and a field at a time: the
/// interest owed on the new balance's day comes from the forecast it gives, not from a half-typed one.
public struct MortgageBalanceStart: Hashable, Sendable {
    var balance: Cents
    var balanceDate: Day
    var balanceKnown: Day?
    var balanceInterest: BalanceInterest?

    public init(_ m: MortgageConfig) {
        balance = m.balance; balanceDate = m.balanceDate; balanceKnown = m.balanceKnown; balanceInterest = m.balanceInterest
    }

    func applied(to m: MortgageConfig) -> MortgageConfig {
        var m = m
        m.balance = balance; m.balanceDate = balanceDate; m.balanceKnown = balanceKnown; m.balanceInterest = balanceInterest
        return m
    }
}

extension AppData {
    /// The day a mortgage's balance known on `known` is held as of: the last payment day up to it, regular or one of
    /// the extra payments turned on, since interest is counted from a payment, and the forecast pays only those after.
    func mortgageHeldDay(_ schedule: Schedule, known: Day, extras: [ExtraPaymentPlan] = []) -> Day {
        let first = ([schedule] + extras.map(\.schedule)).map(\.start.year).min() ?? schedule.start.year
        let years = (min(first, known.year) - 1)...(max(first, known.year) + 1)
        let calendar = BusinessCalendar(years: years, settings: settings)
        // From the calendar's first day, not each start: a first payment moved to the day before is still one.
        let earliest = Day(years.lowerBound, 1, 1)
        let days = ([schedule] + extras.filter(\.enabled).map(\.schedule)).compactMap {
            $0.occurrences(from: earliest, through: known, calendar: calendar).last?.actual
        }
        return days.max() ?? known
    }

    /// The day the mortgage's balance was known: `balanceKnown` while that day is still held as of `balanceDate`, and
    /// `balanceDate` once something else has dated the balance (an import, a balance set by hand, an older app).
    public func mortgageBalanceKnown(_ m: MortgageConfig) -> Day {
        guard let known = m.balanceKnown, mortgageHeldDay(m.paymentSchedule, known: known, extras: m.extras) == m.balanceDate
        else { return m.balanceDate }
        return known
    }

    /// The regular payments still to be made after the balance's day, as the payment days go by them through the last
    /// change. The one already counted in the balance, and a change no payment day uses, aren't among them.
    func mortgagePaymentsAhead(_ m: MortgageConfig) -> [PaymentChange] {
        let day = m.balanceDate, last = max(m.payments.map(\.from).max() ?? day, day).adding(months: MortgageConfig.nextPaymentMonths)
        let calendar = BusinessCalendar(years: (day.year - 1)...(last.year + 1), settings: settings)
        var out: [PaymentChange] = []
        for o in m.paymentSchedule.occurrences(from: day, through: last, calendar: calendar) where o.actual > day {
            if let p = m.payment(on: o.actual), !out.contains(p) { out.append(p) }
        }
        return out
    }

    /// Said under the Mortgage screen's As of when a balance is held as of an earlier payment day than the one picked.
    public static func mortgageHeldNote(_ held: Day) -> String {
        "Dated \(held.medium), your last payment day. Your balance hasn't changed since then."
    }

    /// Sets what's owed on the mortgage as known on `known`, and its account to match, as a balance set by hand does.
    /// `since`: the balance before a run of edits, whose forecast the interest owed is taken from. Returns the held day.
    @discardableResult
    public mutating func setMortgageBalance(_ owed: Cents, known: Day, since: MortgageBalanceStart? = nil, now: Date = Date()) -> Day? {
        guard var m = mortgage else { return nil }
        let was = since?.applied(to: m) ?? m
        let asOf = mortgageHeldDay(m.paymentSchedule, known: known, extras: m.extras)
        m.balance = owed
        m.balanceDate = asOf
        m.balanceKnown = known
        // One already kept for this balance and day stays: a rate changed since doesn't change that day's interest.
        if m.balanceInterest.map({ $0.balance != owed || $0.day != asOf }) ?? true {
            m.balanceInterest = mortgageBalanceInterest(was: was, now: m)
        }
        mortgage = m
        // An account that already shows it keeps the time it was set, which decides what backdated entries count.
        if let i = accounts.firstIndex(where: { $0.id == m.accountID }),
           accounts[i].balance != -owed || accounts[i].balanceDate != asOf || accounts[i].waitingForBalance != nil {
            accounts[i].balance = -owed
            accounts[i].balanceDate = asOf
            accounts[i].balanceSetAt = now
            accounts[i].waitingForBalance = nil
        }
        return asOf
    }

    /// The interest owed on `now`'s balance day, kept when the forecast before the change came to the same balance that
    /// day, so it knows which extra payments settled the interest, and the balance alone would give another figure.
    func mortgageBalanceInterest(was: MortgageConfig, now: MortgageConfig) -> BalanceInterest? {
        let day = now.balanceDate
        guard day >= was.balanceDate else { return nil }
        let calendar = BusinessCalendar(years: (was.balanceDate.year - 1)...(day.year + 1), settings: settings)
        let before = MortgageEngine.owed(was, on: day, calendar: calendar)
        var guessed = now
        guessed.balanceInterest = nil
        guard before.balance == now.balance,
              abs(before.interest - guessed.interestOwedAtBalance(calendar: calendar)) > BalanceInterest.sameAsGuess else { return nil }
        return BalanceInterest(owed: before.interest, balance: now.balance, day: day)
    }

    /// Sets the regular payment from `from` on. One that starts that same day is corrected in place: the last of them,
    /// the one `payment(on:)` goes by.
    public mutating func setMortgagePayment(_ amount: Cents, taxPortion: Cents, from: Day) {
        guard mortgage != nil else { return }
        if let i = mortgage!.payments.lastIndex(where: { $0.from == from }) {
            mortgage!.payments[i].amount = amount
            mortgage!.payments[i].taxPortion = taxPortion
        } else {
            mortgage!.payments.append(PaymentChange(from: from, amount: amount, taxPortion: taxPortion))
        }
    }

    /// Adds an extra payment schedule, or puts back the one with its id.
    public mutating func saveMortgageExtra(_ plan: ExtraPaymentPlan) {
        guard mortgage != nil else { return }
        if let i = mortgage!.extras.firstIndex(where: { $0.id == plan.id }) { mortgage!.extras[i] = plan } else { mortgage!.extras.append(plan) }
    }
}
