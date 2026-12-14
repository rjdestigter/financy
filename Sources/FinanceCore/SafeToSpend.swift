import Foundation

/// What the menu bar shows: Budget's "Until payday" figure, or the month's when no pay comes before it ends, with the
/// next pay, the main account's lowest point, how up to date each account is and what waits to be reviewed.
public struct SafeToSpend: Sendable {
    public enum Figure: Sendable {
        case untilPayday(UntilPayday)
        /// No pay before the month ends: what's left of it (negative when over).
        case month(left: Cents)
    }

    public var today: Day
    public var month: Day
    public var figure: Figure
    /// The month's day-to-day money left; negative when it's over.
    public var monthLeft: Cents
    /// The next pay from the schedule, this month or later.
    public var nextPay: (day: Day, amount: Cents)?
    public var mainAccount: Account?
    public var lowest: LowPoint?
    /// The first day the main account goes below $0 within the look-ahead window.
    public var belowZero: Day?
    public var statements: [AccountFreshness]
    public var toReview: Int

    /// Worked out from the forecast and nothing else, so it always says what Budget says.
    public static func now(_ data: AppData, projection p: Projection, freshness: [AccountFreshness], today: Day) -> SafeToSpend {
        let m = today.firstOfMonth
        let b = BudgetEngine.month(data, projection: p, month: m)
        let figure: Figure = BudgetEngine.untilPayday(data, projection: p, in: b, today: today).map { .untilPayday($0) }
            ?? .month(left: b.left)
        let main = data.accounts.first { $0.kind == .chequing }
        let window = data.settings.lookAheadDays
        let low = main.flatMap { p.lowPoint($0.id, within: window, alert: $0.lowBalanceAlert) }
        let below = main.flatMap { a in p.firstDay(a.id, below: 0).map(\.day).flatMap { today.days(until: $0) <= window ? $0 : nil } }
        return SafeToSpend(today: today, month: m, figure: figure, monthLeft: b.left,
                           nextPay: BudgetEngine.nextPay(data, projection: p, month: m, beyondMonth: true),
                           mainAccount: main, lowest: low, belowZero: below,
                           statements: freshness.compactMap { f in data.account(f.accountID).map { _ in f } },
                           toReview: data.toReviewCount)
    }

    /// The figure itself: Budget's "Until payday" amount, or what's left of the month.
    public var amount: Cents {
        switch figure {
        case .untilPayday(let u): u.toSpend
        case .month(let left): left
        }
    }

    /// The month's money is spent and scheduled past its plan.
    public var isOver: Bool { monthLeft < 0 }

    // MARK: Words

    /// The menu bar's own text: "$412", or "$80 over" when there's no payday figure and the month is over.
    public var title: String {
        switch figure {
        case .untilPayday(let u): Money.format(u.toSpend, decimals: false)
        case .month(let left): left >= 0 ? Money.format(left, decimals: false) : "\(Money.format(-left, decimals: false)) over"
        }
    }

    /// What the figure is, for VoiceOver and the top of the menu.
    public var heading: String {
        switch figure {
        case .untilPayday(let u): "Yours to spend until payday, \(u.payday.short)"
        case .month: "Yours to spend in \(month.monthName)"
        }
    }

    public var accessibilityLabel: String { "\(heading): \(title)" }

    /// "$412 for 8 days, about $51 a day", or why it's $0 or the month's figure.
    public var figureLine: String {
        let over = Money.format(-monthLeft, decimals: false)
        switch figure {
        case .untilPayday(let u):
            let days = "\(u.days) \(u.days == 1 ? "day" : "days")"
            if isOver { return "\(Money.format(u.toSpend, decimals: false)) for \(days). \(month.monthName) is over by \(over)." }
            return "\(Money.format(u.toSpend, decimals: false)) for \(days), about \(Money.format(u.perDay, decimals: false)) a day"
        case .month(let left):
            let end = "No pay before \(month.lastOfMonth.short)."
            return left >= 0 ? "\(Money.format(left, decimals: false)) left. \(end)" : "\(over) over for \(month.monthName). \(end)"
        }
    }

    public var nextPayLine: String {
        guard let pay = nextPay else { return "Next pay: none scheduled" }
        return "Next pay: \(Money.format(pay.amount, decimals: false)) on \(pay.day.short)"
    }

    /// "Lowest in Chequing: $310 on Tue Dec 12", or the day it goes below $0. Nil without a chequing account.
    public var lowestLine: String? {
        guard let a = mainAccount, let low = lowest else { return nil }
        if let below = belowZero { return "\(a.name) goes below $0 \(SafeToSpend.on(below, today: today))" }
        return "Lowest in \(a.name): \(Money.format(low.balance, decimals: false)) \(SafeToSpend.on(low.day, today: today))"
    }

    /// The low point is below the account's alert, or below $0.
    public var lowestIsWarning: Bool { belowZero != nil || lowest?.isBelowAlert == true }

    /// "Visa: through Tue Dec 4", with a nudge when it's late.
    public func statementLine(_ f: AccountFreshness, accountName: String) -> String {
        let line = "\(accountName): \(f.phrase(today: today))"
        return f.isLate ? "\(line). Time for a new statement." : line
    }

    /// "15 to review", as Overview's card says it; nil when nothing waits.
    public var reviewLine: String? { toReview > 0 ? "\(toReview) to review" : nil }

    static func on(_ d: Day, today: Day) -> String {
        switch today.days(until: d) {
        case 0: "today"
        case 1: "tomorrow"
        default: "on \(d.short)"
        }
    }
}
