import Foundation

extension RecurringRule {
    /// Still running on `day`: started by then and not ended before it.
    public func runs(on day: Day) -> Bool {
        guard isActive, schedule.start <= day else { return false }
        switch schedule.end {
        case .never: return true
        case .on(let e): return e >= day
        case .after(let n):
            // Weekly and monthly-on-a-date schedules don't need the holiday calendar to count their dates.
            let cal = BusinessCalendar(years: schedule.start.year...day.year)
            return schedule.nominalDates(through: day.adding(days: -1), calendar: cal).count < n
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
        rules.filter { $0.isEstimate && $0.direction == .expense && $0.runs(on: today) }
            .reduce(0) { $0 + ($1.perMonth(on: today) ?? 0) }
    }
}
