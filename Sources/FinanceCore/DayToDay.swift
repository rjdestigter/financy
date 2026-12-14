import Foundation

extension RecurringRule {
    /// Still running on `day`: started by then and not ended before it. One that ends after a number of payments
    /// runs through the day its last payment is made, after any move off a weekend or a day off in `settings`.
    public func runs(on day: Day, settings: Settings = Settings()) -> Bool {
        guard isActive, schedule.start <= day else { return false }
        switch schedule.end {
        case .never: return true
        case .on(let e): return e >= day
        case .after(let n):
            let cal = BusinessCalendar(years: (schedule.start.year - 1)...(day.year + 1), settings: settings)
            // Payments already made before `day`, by the date each is actually made; a move can take one back a few days.
            let made = schedule.occurrences(from: schedule.start.adding(days: -14), through: day.adding(days: -1), calendar: cal)
            return made.count < n
        }
    }

    /// About how much a month this comes to on `day`, at that day's amount; nil when it doesn't repeat.
    public func perMonth(on day: Day) -> Cents? {
        guard let n = schedule.recurrence.perYear else { return nil }
        let each: Cents
        if amountFromBills { each = typicalPayment(from: day) }
        else if case .seasonal = amount { each = amount.typical }
        else { each = amount.amount(on: day) }
        return each * Cents(n) / 12
    }
}

extension AppData {
    /// Your estimate of day-to-day spending, a month: the repeating spending estimates in effect `today`. Leaves out
    /// transfers and income, one-off estimates, and ones that start later (the retirement plan's extra spending, say).
    public func dayToDayPerMonth(today: Day) -> Cents {
        rules.filter { $0.isEstimate && $0.direction == .expense && $0.runs(on: today, settings: settings) }
            .reduce(0) { $0 + ($1.perMonth(on: today) ?? 0) }
    }

    /// About how much comes in and goes out a month by scheduled items, for Scheduled's "In each month" and "Out
    /// each month" (without the mortgage): items that are on and haven't ended by `today`. Pay worked out on Pay
    /// counts the deposit the forecast in `projection` has next.
    public func scheduledPerMonth(_ projection: Projection, today: Day) -> (income: Cents, out: Cents) {
        func perMonth(_ r: RecurringRule) -> Cents {
            let from: Day = projection.next(ofRule: r.id)?.nominal ?? today
            let a: Cents = netPay(ofRule: r, from: from) ?? r.typicalPayment(from: today)
            switch r.schedule.recurrence {
            case .weekly(let w, _): return a * 52 / max(w, 1) / 12
            case .monthly: return a
            case .twiceMonthly: return a * 2
            case .yearly: return a / 12
            case .everyMonths: return a * Cents(r.schedule.recurrence.perYear ?? 0) / 12
            default: return 0
            }
        }
        // Items still running, or yet to start; not ones that have ended, whose last payment is behind us.
        let counted = rules.filter { $0.runs(on: max(today, $0.schedule.start), settings: settings) }
        let income: Cents = counted.filter { $0.direction == .income }.reduce(0) { $0 + perMonth($1) }
        let out: Cents = counted.filter { $0.direction != .income }.reduce(0) { $0 + perMonth($1) }
        return (income, out)
    }
}
