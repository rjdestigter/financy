import Foundation

// What the Pay screen lists for a job, worked out once for the screen and for get_pay: the coming pays with their
// notes, the columns of a pay row, the lines a statement opens to, and the day a job starts.

extension PayrollProfile {
    /// How far ahead the Pay screen looks for coming pays, in months; the list then runs to that year's end.
    public static let comingMonths = 14
    /// How many coming pays the Pay screen lists before "Show the rest".
    public static let comingShown = 10
}

/// A pay still to come, as a row of the Pay screen's "Coming pays".
public struct ComingPay: Sendable {
    /// The day it's scheduled for, which tells two pays moved onto the same business day apart.
    public var day: Day
    public var pay: PayStatement
    /// What changes from the pay before it ("EI maxed out"), or nil.
    public var note: String?
}

extension PayStatement {
    /// CPP (QPP in Quebec) and CPP2 together: the pension column.
    public var pension: Cents { total(.cpp) + total(.cpp2) }
    /// EI and Quebec's parental insurance together: the EI column.
    public var insurance: Cents { total(.ei) + total(.qpip) }
    /// Everything else taken off: RRSP, benefit premiums, dues.
    public var otherDeductions: Cents { deductions - statutory }
    /// The lines a statement opens to: those with an amount this pay or a year-to-date figure.
    public var shownItems: [PayItem] { items.filter { $0.amount != 0 || $0.yearToDate != nil } }
}

extension AppData {
    /// The day a job starts, when that's after today and it has no statements yet: its deposit item's first date.
    public func jobStarts(_ p: PayrollProfile, today: Day) -> Day? {
        rule(p.ruleID).map(\.schedule.start).flatMap { $0 > today && p.statements.isEmpty ? $0 : nil }
    }

    /// A job's pay scheduled before the one scheduled for `day`, from a statement or worked out: what that pay
    /// changes from. Today's own statement counts, though it isn't a coming pay.
    public func payBefore(_ p: PayrollProfile, scheduled day: Day) -> PayStatement? {
        pays(of: p, through: day).filter { $0.key < day }.max { $0.key < $1.key }?.value.pay
    }

    /// A job's pays from today on, as the Pay screen lists them: through the end of the year `comingMonths` ahead,
    /// and at least through next year. The first one's note is against this year's newest statement.
    public func comingPays(of p: PayrollProfile, today: Day) -> [ComingPay] {
        let ahead = max(today, rule(p.ruleID)?.schedule.start ?? today).adding(months: PayrollProfile.comingMonths)
        let through = max(Day(ahead.year, 12, 31), Day(today.year + 1, 12, 31))
        let scheduled = pays(of: p, through: through)
            .filter { !$0.value.isStatement && $0.value.pay.payDate >= today }.map { (day: $0.key, pay: $0.value.pay) }
            .sorted { ($0.pay.payDate, $0.day) < ($1.pay.payDate, $1.day) }
        let pension = p.employment(settings.home).pension
        var before = p.statements.filter { $0.payDate.year == today.year }.max { $0.payDate < $1.payDate }
        return scheduled.map { row in
            defer { before = row.pay }
            return ComingPay(day: row.day, pay: row.pay, note: PayrollEngine.comingNote(from: before, to: row.pay, pension: pension))
        }
    }
}
