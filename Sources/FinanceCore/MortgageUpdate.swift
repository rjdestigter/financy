import Foundation

// Changes to the mortgage after it's set up: a balance from a renewal or a statement, a new regular payment from a
// day on, and extra payment schedules. The Mortgage screen and update_mortgage both change it through these.

extension ExtraPaymentPlan {
    /// How a new schedule's payments read on a bank statement, until the person says otherwise.
    public static let usualMatchText = ["phone req", "mortgage", "mtg", "princ"]
    /// The day of the month a new schedule is paid on, until the person says otherwise.
    public static let usualDay = 15
}

extension MortgageConfig {
    /// About what one regular payment's interest comes to at the balance and rate; nil when it isn't paid a set
    /// number of times a year.
    public var interestPerPayment: Cents? {
        paymentSchedule.recurrence.perYear.map { Int((Double(balance) * dailyRate * 365 / Double($0)).rounded()) }
    }

    /// The payments in force from the balance's day on: the one then, and every one that starts after it.
    public var paymentsInForce: [PaymentChange] {
        payments.filter { $0.from > balanceDate } + [payment(on: balanceDate)].compactMap { $0 }
    }
}

extension AppData {
    /// The day a mortgage's balance known on `known` is held as of: the last payment day up to it, since interest is
    /// counted from a payment day.
    func mortgageHeldDay(_ schedule: Schedule, known: Day) -> Day {
        let years = (min(schedule.start.year, known.year) - 1)...(max(schedule.start.year, known.year) + 1)
        let calendar = BusinessCalendar(years: years, settings: settings)
        return schedule.occurrences(from: schedule.start, through: known, calendar: calendar).last?.actual ?? known
    }

    /// Sets what's owed on the mortgage as known on `known`, and its account to match, as a balance set by hand does.
    /// Returns the day it's held as of, or nil without a mortgage.
    @discardableResult
    public mutating func setMortgageBalance(_ owed: Cents, known: Day, now: Date = Date()) -> Day? {
        guard var m = mortgage else { return nil }
        let asOf = mortgageHeldDay(m.paymentSchedule, known: known)
        m.balance = owed
        m.balanceDate = asOf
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

    /// Sets the regular payment from `from` on. One that starts that same day is corrected in place.
    public mutating func setMortgagePayment(_ amount: Cents, taxPortion: Cents, from: Day) {
        guard mortgage != nil else { return }
        if let i = mortgage!.payments.firstIndex(where: { $0.from == from }) {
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
