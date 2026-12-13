import Foundation

/// A payment already dealt with that kept up with its item's new dates: recorded (or skipped) for `from`, it now
/// stands for `to`, the new date in the same period (#144).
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
    /// Moves the item's recent matches, skips and dates recorded by the app off dates `new` no longer has (or has fewer
    /// payments on) to `new`'s free payment in the same period. Each payment moves on its own: two on one date (twice a month on the 30th and the
    /// last day, in a month of 30 days) are the first and the second of their month. A date takes no more than the
    /// new schedule's payments on it.
    mutating func keepSettled(rule i: Int, from old: Schedule, to new: Schedule, today: Day) -> [SettledMove] {
        let r = rules[i]
        let gap = max(old.periodDays, new.periodDays)
        let from = today.adding(days: -(ProjectionEngine.matchWindowDays + max(old.windowDays, new.windowDays)))
        // Each payment dealt with, in the order `TakenOccurrences` gives them turns: matches in file order, then skips.
        enum Ref { case transaction(Int), skip }
        var refs: [(ref: Ref, date: Day)] = transactions.indices.compactMap { k in
            guard transactions[k].ruleID == r.id, let f = transactions[k].fulfills, f >= from else { return nil }
            return (.transaction(k), f)
        }
        refs += (r.skipped ?? []).filter { $0 >= from }.map { (.skip, $0) }
        let autoOnly = Set((r.autoRecorded ?? []).filter { $0 >= from }).subtracting(refs.map(\.date))
        let dates = refs.map(\.date) + autoOnly
        guard let first = dates.min(), let last = dates.max() else { return [] }
        let through = last.adding(days: max(old.windowDays, new.windowDays) + 7)
        let cal = BusinessCalendar(years: (min(first, from).year - 1)...(through.year + 1), settings: settings)
        let oldDates = old.nominalDates(through: through, calendar: cal)
        let newDates = new.nominalDates(through: through, calendar: cal).filter { $0 >= from.adding(days: -gap) }
        var room = Dictionary(newDates.map { ($0, 1) }, uniquingKeysWith: +)

        // One whose date the new schedule still has stays, as many as it has payments there. The rest go to a free
        // payment in the same period.
        var turns: [Day: Int] = [:]
        var pending: [(k: Int, turn: Int)] = []
        for (k, ref) in refs.enumerated() {
            let turn = turns[ref.date, default: 0]
            turns[ref.date] = turn + 1
            if room[ref.date, default: 0] > 0 { room[ref.date, default: 0] -= 1 } else { pending.append((k, turn)) }
        }
        var moved: [(k: Int, to: Day)] = []
        for (k, turn) in pending.sorted(by: { (refs[$0.k].date, $0.turn) < (refs[$1.k].date, $1.turn) }) {
            guard let n = Self.counterpart(of: refs[k].date, turn: turn, old: old, oldDates: oldDates, new: new,
                                           newDates: newDates, gap: gap, free: { room[$0, default: 0] > 0 }) else { continue }
            room[n, default: 0] -= 1
            moved.append((k, n))
        }
        // A date recorded by the app whose transaction is gone moves like its first payment would.
        var autoMoves: [Day: Day] = [:]
        for d in autoOnly where !newDates.contains(d) {
            if let n = Self.counterpart(of: d, turn: 0, old: old, oldDates: oldDates, new: new, newDates: newDates,
                                               gap: gap, free: { _ in true }) {
                autoMoves[d] = n
            }
        }
        guard !moved.isEmpty || !autoMoves.isEmpty else { return [] }

        var skips = (r.skipped ?? []).filter { $0 < from }
        let wasAuto = Set(r.autoRecorded ?? [])
        var auto = wasAuto
        var stayed = Set<Day>()
        for (k, ref) in refs.enumerated() {
            let to = moved.first { $0.k == k }?.to ?? ref.date
            switch ref.ref {
            case .transaction(let t): transactions[t].fulfills = to
            case .skip: skips.append(to)
            }
            if to == ref.date { stayed.insert(to) } else if wasAuto.contains(ref.date) { auto.insert(to) }
        }
        for (d, n) in autoMoves { auto.insert(n); auto.remove(d) }
        // Recorded by the app on a date the new schedule doesn't have, and nothing left there: it went with its payment.
        for m in moved where !newDates.contains(refs[m.k].date) && !stayed.contains(refs[m.k].date) { auto.remove(refs[m.k].date) }
        rules[i].skipped = r.skipped == nil ? nil : skips.sorted()
        rules[i].autoRecorded = r.autoRecorded == nil ? nil : auto.sorted()
        return moved.map { k, to in
            let ref = refs[k]
            if case .transaction = ref.ref { return SettledMove(kind: .recorded, from: ref.date, to: to) }
            return SettledMove(kind: .skipped, from: ref.date, to: to)
        }
    }

    /// A free payment of the new schedule in the same period as `d`. Monthly and twice a month: the same month,
    /// preferring the first or second payment as `d` was. Yearly: the same year. Otherwise the nearest, less than half
    /// a period away. `turn` counts from 0: the second payment on its date is 1.
    static func counterpart(of d: Day, turn: Int, old: Schedule, oldDates: [Day], new: Schedule, newDates: [Day], gap: Int,
                            free: (Day) -> Bool) -> Day? {
        func sameMonth(_ x: Day) -> Bool { x.year == d.year && x.month == d.month }
        if old.isByMonth && new.isByMonth {
            let now = newDates.filter(sameMonth)
            let rank = (oldDates.filter(sameMonth).firstIndex(of: d) ?? 0) + turn
            if rank < now.count, free(now[rank]) { return now[rank] }
            return now.first(where: free)
        }
        if case .yearly = old.recurrence, case .yearly = new.recurrence {
            return newDates.first { $0.year == d.year && free($0) }
        }
        let near = newDates.filter { free($0) && abs(d.days(until: $0)) * 2 < gap }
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

    /// How far back a period reaches: a whole month for one paid by the month.
    var windowDays: Int { isByMonth ? 31 : periodDays }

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
