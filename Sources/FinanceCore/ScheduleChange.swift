import Foundation

/// A payment already dealt with that kept up with its item's new dates: recorded (or skipped) for `from`, it now
/// stands for `to`, the new date in the same period (#144).
public struct SettledMove: Hashable, Sendable {
    /// `notRecorded`: one the app recorded and that was deleted since. Its note moves, so the app doesn't record it again.
    /// `moved`: a payment you moved to another day, still going out that day. `unmoved`: one moved to `to` that's back on
    /// its date, since the new dates have no room for it.
    public enum Kind: Hashable, Sendable { case recorded, skipped, notRecorded, moved, unmoved }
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
    /// `nearest`: each moves to the nearest free payment less than half a period away, whatever its month or year,
    /// for a term's date moved by a renewal (`RecurringRule.termSchedule`): a payment for 31 Dec stays that term's
    /// when the term now starts on 5 Jan.
    @discardableResult
    mutating func changeSchedule(of id: UUID, to schedule: Schedule, today: Day, nearest: Bool = false) -> [SettledMove] {
        guard let i = rules.firstIndex(where: { $0.id == id }), rules[i].schedule != schedule else { return [] }
        let old = rules[i].schedule
        rules[i].schedule = schedule
        return keepSettled(rule: i, from: old, to: schedule, today: today, nearest: nearest)
    }

    /// Changes the days off: the province, which holidays banks close or payroll takes off for, or the extra days off.
    /// An item paid on the last business day gets its date from them, so this month's pay, recorded for the 31st, would
    /// stand for a date the item no longer has once the 31st is a day off, and the forecast would expect it again
    /// (#147). Each item's recent matches, skips and dates recorded by the app move to its new date in the same period,
    /// as `changeSchedule` does for an item's own dates. Every place that changes the days off calls this, and says
    /// what moved, with Undo.
    /// - Returns: what moved, item by item, for the message.
    @discardableResult
    mutating func changeDaysOff(today: Day, _ change: (inout Settings) -> Void) -> [DaysOffMove] {
        let was = settings
        change(&settings)
        guard settings.holidayOverrides != was.holidayOverrides || settings.extraDaysOff != was.extraDaysOff
              || settings.home != was.home else { return [] }
        return rules.indices.filter { rules[$0].schedule.followsDaysOff }.flatMap { i in
            let s = rules[i].schedule
            return keepSettled(rule: i, from: s, to: s, today: today, wasSettings: was).map { DaysOffMove(rule: rules[i].id, move: $0) }
        }
    }
}

/// An item's payment that kept up with new days off (#147).
public struct DaysOffMove: Hashable, Sendable {
    public var rule: UUID
    public var move: SettledMove
    public init(rule: UUID, move: SettledMove) { self.rule = rule; self.move = move }
}

public extension AppData {
    /// What Settings says when new days off moved payments: one line an item, "December's Pay stays received: the one
    /// recorded for Dec 31, 2026 now counts for Dec 30, 2026." Nil when nothing moved.
    func text(for moves: [DaysOffMove]) -> String? {
        let lines = moves.compactMap { m in rule(m.rule).map { m.move.text(for: $0, named: true) } }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

extension AppData {
    /// Moves the item's recent matches, skips and dates recorded by the app off dates `new` no longer has (or has fewer
    /// payments on) to `new`'s free payment in the same period. Each payment moves on its own: two on one date (twice a month on the 30th and the
    /// last day, in a month of 30 days) are the first and the second of their month. A date takes no more than the
    /// new schedule's payments on it.
    ///
    /// Only what stood for one of `old`'s payments moves. One for a date `old` doesn't have is left where it is, and so
    /// is one more than `old` had payments on its date: a skip left behind a payment recorded for the same date stands
    /// for nothing, and moved, it would skip the period's other payment.
    ///
    /// `wasSettings` is the days off `old` was worked out with, when they've just changed; nil is today's.
    mutating func keepSettled(rule i: Int, from old: Schedule, to new: Schedule, today: Day,
                              wasSettings: Settings? = nil, nearest: Bool = false) -> [SettledMove] {
        let r = rules[i]
        let gap = max(old.periodDays, new.periodDays)
        let from = today.adding(days: -(ProjectionEngine.matchWindowDays + max(old.windowDays, new.windowDays)))
        // Each payment dealt with, in the order `Settlements` gives them turns: matches in file order, then skips.
        enum Ref { case transaction(Int), skip }
        var refs: [(ref: Ref, date: Day)] = transactions.indices.compactMap { k in
            guard transactions[k].ruleID == r.id, let f = transactions[k].fulfills, f >= from else { return nil }
            return (.transaction(k), f)
        }
        refs += (r.skipped ?? []).filter { $0 >= from }.map { (.skip, $0) }
        let autoOnly = Set((r.autoRecorded ?? []).filter { $0 >= from }).subtracting(refs.map(\.date))
        let movedFrom = (r.moved ?? []).map(\.from).filter { $0 >= from }
        let dates = refs.map(\.date) + autoOnly + movedFrom
        guard let first = dates.min(), let last = dates.max() else { return [] }
        let through = last.adding(days: max(old.windowDays, new.windowDays) + 7)
        let years = (min(first, from).year - 1)...(through.year + 1)
        let cal = BusinessCalendar(years: years, settings: settings)
        let oldDates = old.nominalDates(through: through, calendar: wasSettings.map { BusinessCalendar(years: years, settings: $0) } ?? cal)
        let newDates = new.nominalDates(through: through, calendar: cal).filter { $0 >= from.adding(days: -gap) }
        let oldCount = Dictionary(oldDates.map { ($0, 1) }, uniquingKeysWith: +)
        func movable(_ d: Day, turn: Int = 0) -> Bool { turn < oldCount[d, default: 0] }
        var room = Dictionary(newDates.map { ($0, 1) }, uniquingKeysWith: +)
        let carried = carryMoves(rule: i, from: old, to: new, oldDates: oldDates, newDates: newDates, since: from, nearest: nearest)

        // One whose date the new schedule still has stays, as many as it has payments there. The rest go to a free
        // payment in the same period. A leftover skip stays too, but holds no payment a recorded one could take.
        var turns: [Day: Int] = [:]
        var pending: [(k: Int, turn: Int)] = []
        for (k, ref) in refs.enumerated() {
            let turn = turns[ref.date, default: 0]
            turns[ref.date] = turn + 1
            let stoodFor = movable(ref.date, turn: turn)
            if case .skip = ref.ref, !stoodFor { continue }
            if room[ref.date, default: 0] > 0 { room[ref.date, default: 0] -= 1 } else if stoodFor { pending.append((k, turn)) }
        }
        var moved: [(k: Int, to: Day)] = []
        for (k, turn) in pending.sorted(by: { (refs[$0.k].date, $0.turn) < (refs[$1.k].date, $1.turn) }) {
            guard let n = Self.counterpart(of: refs[k].date, turn: turn, old: old, oldDates: oldDates, new: new,
                                           newDates: newDates, gap: gap, nearest: nearest, free: { room[$0, default: 0] > 0 }) else { continue }
            room[n, default: 0] -= 1
            moved.append((k, n))
        }
        // A date recorded by the app whose transaction is gone moves like its first payment would.
        var autoMoves: [Day: Day] = [:]
        for d in autoOnly where !newDates.contains(d) && movable(d) {
            if let n = Self.counterpart(of: d, turn: 0, old: old, oldDates: oldDates, new: new, newDates: newDates,
                                               gap: gap, nearest: nearest, free: { _ in true }) {
                autoMoves[d] = n
            }
        }
        guard !moved.isEmpty || !autoMoves.isEmpty else { return carried }

        var skips = (r.skipped ?? []).filter { $0 < from }
        let wasAuto = Set(r.autoRecorded ?? [])
        var auto = wasAuto
        var stayed = Set<Day>()
        for (k, ref) in refs.enumerated() {
            let to = moved.first { $0.k == k }?.to ?? ref.date
            switch ref.ref {
            case .transaction(let t): transactions[t].settle(.init(key: r.id, nominal: to))
            case .skip: skips.append(to)
            }
            if to == ref.date { stayed.insert(to) } else if wasAuto.contains(ref.date) { auto.insert(to) }
        }
        for (d, n) in autoMoves { auto.insert(n); auto.remove(d) }
        // Recorded by the app on a date the new schedule doesn't have, and nothing left there: it went with its payment.
        for m in moved where !newDates.contains(refs[m.k].date) && !stayed.contains(refs[m.k].date) { auto.remove(refs[m.k].date) }
        rules[i].setSkipped(r.skipped == nil ? nil : skips.sorted())
        rules[i].setRecordedByApp(r.autoRecorded == nil ? nil : auto.sorted())
        return carried + moved.map { k, to in
            let ref = refs[k]
            if case .transaction = ref.ref { return SettledMove(kind: .recorded, from: ref.date, to: to) }
            return SettledMove(kind: .skipped, from: ref.date, to: to)
        } + autoMoves.sorted { $0.key < $1.key }.map { SettledMove(kind: .notRecorded, from: $0.key, to: $0.value) }
    }

    /// A free payment of the new schedule in the same period as `d`. Monthly and twice a month: the same month,
    /// preferring the first or second payment as `d` was. Yearly: the same year. Otherwise the nearest, less than half
    /// a period away, and always so with `nearest`. `turn` counts from 0: the second payment on its date is 1.
    static func counterpart(of d: Day, turn: Int, old: Schedule, oldDates: [Day], new: Schedule, newDates: [Day], gap: Int,
                            nearest: Bool = false, free: (Day) -> Bool) -> Day? {
        func sameMonth(_ x: Day) -> Bool { x.year == d.year && x.month == d.month }
        if !nearest && old.isByMonth && new.isByMonth {
            let now = newDates.filter(sameMonth)
            let rank = (oldDates.filter(sameMonth).firstIndex(of: d) ?? 0) + turn
            if rank < now.count, free(now[rank]) { return now[rank] }
            return now.first(where: free)
        }
        if !nearest, case .yearly = old.recurrence, case .yearly = new.recurrence {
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
        case .everyMonths(let m, _): max(1, m) * 31
        case .yearly, .once, .dates: 366
        }
    }

    /// How far back a period reaches: a whole month for one paid by the month.
    var windowDays: Int { isByMonth ? 31 : periodDays }

    /// Its dates come from the days off: one of them is the last business day. A day off moves only the other
    /// schedules' payments, not the date they stand for.
    var followsDaysOff: Bool {
        func last(_ md: MonthDay) -> Bool { md == .lastBusinessDay }
        switch recurrence {
        case .monthly(let a), .yearly(_, let a): return last(a)
        case .twiceMonthly(let a, let b): return last(a) || last(b)
        case .weekly, .everyMonths, .once, .dates: return false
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
    /// What the editor says: "December's payment stays paid: the one recorded for Dec 1, 2026 now counts for Dec 5,
    /// 2026." `named` says the item's name for "payment", where the message isn't on the item's own page.
    func text(for r: RecurringRule, named: Bool = false) -> String {
        let month = "\(from.monthName)'s \(named ? r.name : "payment")"
        switch kind {
        case .recorded:
            let verb = r.direction == .income ? "received" : r.direction == .transfer ? "done" : "paid"
            return "\(month) stays \(verb): the one recorded for \(from.medium) now counts for \(to.medium)."
        case .skipped:
            return "\(month) stays skipped: the skip on \(from.medium) moved to \(to.medium)."
        case .notRecorded:
            return "\(month) isn't recorded again: the one recorded for \(from.medium) and deleted now counts for \(to.medium)."
        case .moved:
            return "\(month) stays on the day you moved it to: the one planned for \(from.medium) is now planned for \(to.medium)."
        case .unmoved:
            return "\(month) is back on its date: the new dates have no room for it on \(to.medium), where you'd moved it."
        }
    }
}

public extension RecurringRule {
    /// After a new amount: a yearly rise counts from the day it starts, since the new amount is in that day's dollars.
    mutating func restartRise(on day: Day) {
        if rises != nil { rises?.from = day }
    }

    /// A new amount each time from `day` on, as a dated step after the amounts before it; from its start on, it
    /// replaces the amount outright. Nil when the amount is set by month of the year, which has no one amount to follow.
    func amount(_ cents: Cents, from day: Day) -> AmountRule? {
        let before: [AmountStep]
        switch amount {
        case .fixed(let old): before = [AmountStep(from: schedule.start, amount: old)]
        // Steps that start after the item does: until the first, it pays the first step's amount (`amount(on:)`).
        case .steps(let ss):
            let first = AmountStep(from: schedule.start, amount: amount.amount(on: schedule.start))
            before = ss.contains { $0.from <= schedule.start } ? ss : [first] + ss
        case .seasonal: return nil
        }
        let kept = before.filter { $0.from < day }.sorted { $0.from < $1.from }
        return kept.isEmpty ? .fixed(cents) : .steps(kept + [AmountStep(from: day, amount: cents)])
    }
}
