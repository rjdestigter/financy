import Foundation

/// A payment already dealt with that kept up with its item's new dates: recorded (or skipped) for `from`, it now
/// stands for `to`, the new date in the same month (#144).
public struct SettledMove: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case recorded, skipped }
    public var kind: Kind
    public var from: Day
    public var to: Day
    public init(kind: Kind, from: Day, to: Day) { self.kind = kind; self.from = from; self.to = to }
}

public extension AppData {
    /// Gives an item new dates. A transaction or a skip says which payment it stands for by its scheduled date, so a
    /// payment already dealt with for a date the new schedule doesn't have moves to the new schedule's date in the
    /// same period: this month's rent, paid on the 1st, is still this month's rent once it's due on the 5th. Without
    /// that, the forecast would expect it again and an item that records itself would record it twice.
    ///
    /// Only recent payments move: those the forecast could still expect again (from the period before its week of
    /// late payments on). What happened on each payment's own date stays as it was. The editor calls this for every
    /// change it makes, and says what moved, with Undo.
    /// - Returns: what moved, for the message.
    @discardableResult
    mutating func changeSchedule(of id: UUID, to schedule: Schedule, today: Day) -> [SettledMove] {
        guard let i = rules.firstIndex(where: { $0.id == id }), rules[i].schedule != schedule else { return [] }
        let old = rules[i].schedule
        rules[i].schedule = schedule
        return keepSettled(rule: i, from: old, to: schedule, today: today)
    }
}

extension AppData {
    /// Moves the item's recent matches, skips and dates recorded by the app from the dates `old` had to `new`'s date in
    /// the same period, where `new` no longer has them and nothing stands for that date yet.
    mutating func keepSettled(rule i: Int, from old: Schedule, to new: Schedule, today: Day) -> [SettledMove] {
        let r = rules[i]
        let gap = max(old.periodDays, new.periodDays)
        let from = today.adding(days: -(ProjectionEngine.matchWindowDays + gap))
        let matched = transactions.filter { $0.ruleID == r.id }.compactMap(\.fulfills)
        let skipped = r.skipped ?? []
        let dealt = Set(matched + skipped + (r.autoRecorded ?? [])).filter { $0 >= from }
        guard let first = dealt.min(), let last = dealt.max() else { return [] }
        let through = last.adding(days: gap + 7)
        let cal = BusinessCalendar(years: (min(first, from).year - 1)...(through.year + 1), settings: settings)
        let oldDates = old.nominalDates(through: through, calendar: cal)
        let newDates = new.nominalDates(through: through, calendar: cal).filter { $0 >= from.adding(days: -gap) }
        let newSet = Set(newDates)
        // A date someone already stands for keeps its own: nothing doubles up on it.
        var taken = Set(matched + skipped)
        var moves: [Day: Day] = [:]
        for d in dealt.sorted() where !newSet.contains(d) {
            guard let n = Self.counterpart(of: d, old: old, oldDates: oldDates, new: new, newDates: newDates, gap: gap),
                  !taken.contains(n) else { continue }
            moves[d] = n
            taken.insert(n)
        }
        guard !moves.isEmpty else { return [] }
        for k in transactions.indices where transactions[k].ruleID == r.id {
            if let f = transactions[k].fulfills, let n = moves[f] { transactions[k].fulfills = n }
        }
        rules[i].skipped = r.skipped.map { $0.map { moves[$0] ?? $0 }.sorted() }
        rules[i].autoRecorded = r.autoRecorded.map { Array(Set($0.map { moves[$0] ?? $0 })).sorted() }
        return moves.sorted { $0.key < $1.key }.compactMap { d, n in
            matched.contains(d) ? SettledMove(kind: .recorded, from: d, to: n)
                : skipped.contains(d) ? SettledMove(kind: .skipped, from: d, to: n) : nil
        }
    }

    /// The new schedule's date in the same period as `d`. Monthly and twice a month: the same month, and the first or
    /// second payment as `d` was. Yearly: the same year. Otherwise the nearest, less than half a period away.
    static func counterpart(of d: Day, old: Schedule, oldDates: [Day], new: Schedule, newDates: [Day], gap: Int) -> Day? {
        func sameMonth(_ x: Day) -> Bool { x.year == d.year && x.month == d.month }
        if old.isByMonth && new.isByMonth {
            let was = oldDates.filter(sameMonth), now = newDates.filter(sameMonth)
            let rank = was.firstIndex(of: d) ?? 0
            return rank < now.count ? now[rank] : nil
        }
        if case .yearly = old.recurrence, case .yearly = new.recurrence {
            return newDates.first { $0.year == d.year }
        }
        let near = newDates.filter { abs(d.days(until: $0)) * 2 < gap }
        return near.min { abs(d.days(until: $0)) < abs(d.days(until: $1)) }
    }
}

extension Schedule {
    /// About how many days apart its payments are, at most.
    var periodDays: Int {
        switch recurrence {
        case .monthly: 31
        case .twiceMonthly: 16
        case .weekly(let w, _): max(1, w) * 7
        case .yearly, .once, .dates: 366
        }
    }

    /// Paid by the month: monthly or twice a month.
    var isByMonth: Bool {
        switch recurrence {
        case .monthly, .twiceMonthly: true
        default: false
        }
    }
}

public extension SettledMove {
    /// What the editor says: "December's payment stays paid: it now counts for Dec 5, 2026."
    func text(for r: RecurringRule) -> String {
        let month = "\(from.monthName)'s"
        switch kind {
        case .recorded:
            let verb = r.direction == .income ? "received" : r.direction == .transfer ? "done" : "paid"
            return "\(month) payment stays \(verb): the one recorded for \(from.medium) now counts for \(to.medium)."
        case .skipped:
            return "\(month) payment stays skipped: the skip on \(from.medium) moved to \(to.medium)."
        }
    }
}
