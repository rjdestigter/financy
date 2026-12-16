import Foundation

/// How up to date an account's statements are: the last day they cover, and whether that's older than the account
/// usually gets. Worked out from what's already in the file, so nothing new is saved.
public struct AccountFreshness: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable {
        /// Imported statements, up to `through`.
        case statements
        /// Statements could be imported but none have been.
        case noStatements
        /// Kept up to date by a download from Wealthsimple, last on `through`.
        case downloaded
    }

    public var accountID: UUID
    public var id: UUID { accountID }
    public var state: State
    /// The last day the account is known up to; nil when it has no statements yet.
    public var through: Day?
    /// Days between downloads this account usually gets.
    public var cycleDays: Int
    /// Days from `through` to today; nil without a date.
    public var age: Int?
    /// Older than its usual cycle plus some leeway: time for a new statement. Never a quiet card.
    public var isLate: Bool
    /// Statements older than usual, on a card with nothing owing and nothing scheduled on it (`AppData.isQuiet`):
    /// not late, since an older statement can't change the forecast.
    public var isQuiet: Bool = false

    /// Kinds that get statements from a bank. Cash, the mortgage and accounts valued by hand don't.
    public static let statementKinds: [AccountKind] = [.chequing, .savings, .creditCard, .loan]
    /// The usual cycle until there's enough history to tell: about a statement month.
    public static let defaultCycleDays = 31
    /// The shortest and longest a usual cycle can be worked out to.
    public static let cycleDayRange = 7...35
    /// Gaps between downloads needed before the account's own history sets its cycle.
    public static let gapsForOwnCycle = 3
    /// Leeway past the cycle before an account counts as late: a quarter of the cycle, at least this many days.
    public static let minimumGraceDays = 3
    public static let graceShare = 4

    public static func grace(_ cycleDays: Int) -> Int { max(minimumGraceDays, cycleDays / graceShare) }

    /// How far past today, or past an item's latest set date, its next payment is looked for: a year and a week
    /// reaches a yearly one moved off a weekend.
    public static let paymentLookAheadDays = 373

    /// "Dec 4", with the year when it isn't this year's: "Dec 4, 2025".
    public func day(today: Day) -> String? {
        through.map { "\(Day.monthNames[$0.month - 1]) \($0.day)" + ($0.year == today.year ? "" : ", \($0.year)") }
    }

    /// Why a quiet card isn't out of date, however old its statements are.
    public static let quietReason = "Nothing is owing on this card and nothing is scheduled on it, so an older statement doesn't change "
        + "your forecast."

    /// "through Dec 4", "updated Dec 7", or "no statements yet".
    public func phrase(today: Day) -> String {
        guard let day = day(today: today) else { return "no statements yet" }
        return state == .downloaded ? "updated \(day)" : "through \(day)"
    }
}

public extension AppData {
    /// Every account that gets statements, oldest first; those without any come last.
    func freshness(today: Day, calendar: Calendar = .current) -> [AccountFreshness] {
        var newestRow: [UUID: Day] = [:]
        for t in transactions where t.importHash != nil && t.date <= today {
            if let d = newestRow[t.accountID], d >= t.date { continue }
            newestRow[t.accountID] = t.date
        }
        let out = accounts.filter { AccountFreshness.statementKinds.contains($0.kind) }.map { a -> AccountFreshness in
            let cycle = usualCycle(a, calendar: calendar)
            func make(_ state: AccountFreshness.State, _ through: Day?) -> AccountFreshness {
                let age = through.map { $0.days(until: today) }
                let overdue = state == .statements && (age ?? 0) > cycle + AccountFreshness.grace(cycle)
                let quiet = overdue && isQuiet(a, today: today)
                return AccountFreshness(accountID: a.id, state: state, through: through, cycleDays: cycle, age: age,
                                        isLate: overdue && !quiet, isQuiet: quiet)
            }
            if a.wealthsimpleID != nil { return make(.downloaded, min(a.balanceDate, today)) }
            guard let row = newestRow[a.id] else { return make(.noStatements, nil) }
            // A statement's balance can be as of a later day than its last row. One still waiting for its first
            // balance has only a placeholder date, so its rows alone count.
            return make(.statements, a.waitingForBalance == true ? row : max(row, min(a.balanceDate, today)))
        }
        // Same day, or no day: in the order the accounts are listed.
        return out.enumerated().sorted { l, r in
            switch (l.element.through, r.element.through) {
            case let (a?, b?) where a != b: a < b
            case (_?, nil): true
            case (nil, _?): false
            default: l.offset < r.offset
            }
        }.map(\.element)
    }

    /// The late accounts the forecast for `accountID` rests on: the account itself and the cards it pays, as the
    /// forecast pays them (a card with no payment habit isn't).
    func lateBehind(_ accountID: UUID, in freshness: [AccountFreshness]) -> [AccountFreshness] {
        let feeding = Set(accounts.filter { a in
            a.id == accountID || (a.kind == .creditCard && a.paidFrom == accountID && a.cardHabit != nil)
        }.map(\.id))
        return freshness.filter { $0.isLate && feeding.contains($0.accountID) }
    }

    /// A credit card at exactly $0 today, with no payment still to come on or onto it, that the budget's spending
    /// doesn't go on: the forecast moves no money through it, so a missing statement can't change it.
    func isQuiet(_ account: Account, today: Day) -> Bool {
        guard account.kind == .creditCard, account.waitingForBalance != true, settings.budgetAccountID != account.id,
              ProjectionEngine.currentBalance(account, transactions, today: today) == 0 else { return false }
        let onIt = rules.filter { $0.isActive && ($0.accountID == account.id || $0.toAccountID == account.id) }
        guard !onIt.isEmpty else { return true }
        let settled = settlements
        return !onIt.contains { $0.hasPaymentToCome(today: today, settings: settings, settled: settled) }
    }

    /// The median gap between the days this account was in an import, within `cycleDayRange`, once there are
    /// enough of them; otherwise the default.
    private func usualCycle(_ account: Account, calendar: Calendar) -> Int {
        let days = Set(imports.filter { $0.problem == nil && $0.covers(account) }
            .map { Day.today($0.date, calendar: calendar) }).sorted()
        let gaps = zip(days, days.dropFirst()).map { $0.days(until: $1) }
        guard gaps.count >= AccountFreshness.gapsForOwnCycle, let middle = gaps.median else { return AccountFreshness.defaultCycleDays }
        let range = AccountFreshness.cycleDayRange
        return Swift.min(Swift.max(middle, range.lowerBound), range.upperBound)
    }
}

extension RecurringRule {
    /// A payment the forecast still shows: to come, on the day it's moved to if it was, or late since the match window
    /// opened (not an estimate), and neither skipped nor `settled`. A whole-balance or as-needed transfer counts too.
    func hasPaymentToCome(today: Day, settings: Settings, settled: Settlements) -> Bool {
        let from = today.adding(days: -ProjectionEngine.matchWindowDays)
        let through = latestSetDay(after: today).adding(days: AccountFreshness.paymentLookAheadDays)
        let cal = BusinessCalendar(years: (from.year - 1)...(through.year + 1), settings: settings)
        return occurrences(from: from, through: through, calendar: cal).contains { o in
            !settled.isMatched(id, o) && !settled.isSkipped(id, o) && !(isEstimate && o.actual < today)
        }
    }

    /// The latest of `day`, the start, a date the item is set for and a day a payment is moved to.
    func latestSetDay(after day: Day) -> Day {
        var days = [day, schedule.start] + (moved ?? []).map(\.to)
        switch schedule.recurrence {
        case .once(let d): days.append(d)
        case .dates(let ds): days += ds
        default: break
        }
        return days.max() ?? day
    }
}
