import Foundation

// One payment of a scheduled item moved to another day, just that once (Cash flow's "Move this one…"). The payment
// keeps its scheduled date as its identity: what it's matched to, and a skip, still go by that date.

public extension ScheduleMove {
    /// How far a move off a weekend or holiday can take a payment from its scheduled date, at most.
    static let shiftReach = 7
}

public extension RecurringRule {
    /// The schedule's payments whose day falls in `from...through`, each on the day you moved it to, if you did.
    /// `orPlanned` also keeps a moved one whose planned day falls there, so a bank row can match either day.
    func occurrences(from: Day, through: Day, calendar cal: BusinessCalendar, orPlanned: Bool = false) -> [Occurrence] {
        let moves = moved ?? []
        guard !moves.isEmpty else { return schedule.occurrences(from: from, through: through, calendar: cal) }
        // A payment planned outside the range can be moved into it: its scheduled date and the day off a weekend or
        // holiday it would have gone on are both in reach, however long the days off.
        let into = moves.filter { $0.to >= from && $0.to <= through }
            .flatMap { [$0.from, cal.adjust($0.from, schedule.shift, schedule.calendar)] }
        let lo = into.min().map { min(from, $0) } ?? from
        let hi = into.max().map { max(through, $0) } ?? through
        func inRange(_ d: Day) -> Bool { d >= from && d <= through }
        return Self.applying(moves, to: schedule.occurrences(from: lo, through: hi, calendar: cal))
            .filter { inRange($0.actual) || (orPlanned && $0.planned.map(inRange) == true) }
    }

    /// The payment scheduled for `nominal`, on the day you moved it to if you did, with the day it was planned for.
    /// Looked for between its date and the day off a weekend or holiday it would go on, however long the days off.
    func occurrence(due nominal: Day, calendar cal: BusinessCalendar) -> Occurrence? {
        let planned = cal.adjust(nominal, schedule.shift, schedule.calendar)
        return occurrences(from: min(nominal, planned), through: max(nominal, planned), calendar: cal, orPlanned: true)
            .first { $0.nominal == nominal }
    }

    /// Puts each moved payment on its day, in date order. A move on a date with two payments of the item (twice a month
    /// on the 30th and the last day, in a month of 30 days) is left out: it can't say which of them it is.
    static func applying(_ moves: [ScheduleMove], to os: [Occurrence]) -> [Occurrence] {
        var tos: [Day: Day] = [:]
        for m in moves { tos[m.from] = m.to }
        let count = Dictionary(os.map { ($0.nominal, 1) }, uniquingKeysWith: +)
        return os.map { o in
            guard let to = tos[o.nominal], count[o.nominal] == 1, to != o.actual else { return o }
            var m = o
            m.planned = o.actual
            m.actual = to
            m.movedReason = "You moved this from \(o.actual.short)"
            return m
        }.sorted { ($0.actual, $0.nominal, $0.turn) < ($1.actual, $1.nominal, $1.turn) }
    }

}

public extension Occurrence {
    /// Days between `day` and the nearer of the day it's due and the day it was planned for.
    func daysAway(from day: Day) -> Int {
        let due = abs(actual.days(until: day))
        return planned.map { min(due, abs($0.days(until: day))) } ?? due
    }
}

/// Why a payment can't go on the day asked for. Nothing is changed.
public enum MoveRefusal: Error, Hashable, Sendable {
    /// A pay, a transfer worked out on its day, or a spending estimate; or no such item.
    case notMovable
    /// No payment of the item is scheduled for that date.
    case noPayment
    /// It's already recorded, or skipped.
    case recorded, skipped
    /// Its date has two payments of the item, so which one is meant can't be told.
    case sharedDate
    /// Before today.
    case past
    /// On or before the item's previous payment, or on or after its next one.
    case notAfter(Day), notBefore(Day)
    /// A card payment before the charge it covers is on the card, or before its statement closes.
    case beforeCharge(Day), beforeStatement(Day)
    /// A card's statement paid after its due date, or a late one on or after the next statement closes.
    case pastDue(Day), beforeNextStatement(Day)

    /// What the app and the assistant say.
    public var text: String {
        switch self {
        case .notMovable: "Only a bill, payment or set transfer can be moved: a pay, a transfer worked out on its day and a spending estimate can't."
        case .noPayment: "There's no payment of it due that day."
        case .recorded: "That payment is already recorded."
        case .skipped: "That payment is skipped. Put it back first."
        case .sharedDate: "That date has two payments of it, so neither can be moved."
        case .past: "A payment can't be moved to a day that's already gone."
        case .notAfter(let d): "It has to stay after the payment before it, on \(d.medium)."
        case .notBefore(let d): "It has to stay before the next payment, on \(d.medium)."
        case .beforeCharge(let d): "It can't be paid before the charge it covers, on \(d.medium)."
        case .beforeStatement(let d): "It can't be paid before the statement closes, on \(d.medium)."
        case .pastDue(let d): "The statement is due \(d.medium): paying it later would be late."
        case .beforeNextStatement(let d): "It has to be paid before the next statement closes, on \(d.medium)."
        }
    }
}

/// The days one payment can be moved to, and where it is now.
public struct MoveRange: Hashable, Sendable {
    /// Its scheduled date, which stays its identity.
    public var nominal: Day
    /// The day it was due before any move (after a weekend shift), and the day it's on now.
    public var planned: Day
    public var current: Day
    /// The days the item's payments before and after it are on, if it has them.
    public var previous: Day?
    public var next: Day?
    /// How far it can go with no payment after it, or before it: one period from its planned day.
    var lastWithoutNext: Day
    var firstWithoutPrevious: Day
    /// Whether moving it into another month moves it into that month's budget: not a card payment's, which pays charges
    /// already counted.
    public var countsInBudget = true
    /// Whether its planned day is still free to go back to: a card payment's neighbour may have been moved past it.
    public var canPutBack = true

    public var isMoved: Bool { current != planned }
    /// From the later of today and the day after the payment before it.
    public func earliest(today: Day) -> Day { max(today, previous?.adding(days: 1) ?? firstWithoutPrevious) }
    /// To the day before the next payment.
    public var latest: Day { next?.adding(days: -1) ?? lastWithoutNext }
    /// Whether there's any day it can go on now, other than its planned day: none when the next payment is today.
    public func hasRoom(today: Day) -> Bool { earliest(today: today) <= latest }
    /// Whether `day` falls between the payments before and after it.
    func fits(_ day: Day) -> Bool { day > (previous ?? firstWithoutPrevious.adding(days: -1)) && day <= latest }
}

/// A payment moved, for the banner: from and to, and whether that takes it into another month's budget.
public struct PaymentMoved: Hashable, Sendable {
    public var name: String
    public var planned: Day
    public var was: Day
    public var now: Day
    /// Whether it counts in the month's budget it's paid in: not a card payment.
    public var countsInBudget = true
    public var newMonth: Bool { countsInBudget && was.firstOfMonth != now.firstOfMonth }

    public var text: String {
        let what = now == planned ? "Put \(name) back on \(now.medium)." : "Moved \(name) to \(now.medium), from \(planned.medium)."
        return newMonth ? "\(what) It now counts in \(now.monthName)'s budget." : what
    }
}

public extension AppData {
    /// Whether the item's payments can be moved one at a time. A pay's date comes from the job, a transfer worked out on
    /// its day moves what's there then, and a spending estimate is an allowance, not a payment on a day.
    func canMovePayments(_ r: RecurringRule) -> Bool {
        r.isActive && r.asNeeded != true && r.wholeBalance != true && !r.isEstimate && job(forRule: r.id) == nil
    }

    /// The days the item's payment due on `nominal` can go on, or why it can't move. A late one can go on today or later.
    func moveRange(rule id: UUID, nominal: Day) -> Result<MoveRange, MoveRefusal> {
        guard let r = rule(id), canMovePayments(r) else { return .failure(.notMovable) }
        let cal = BusinessCalendar(years: (nominal.year - 2)...(nominal.year + 2), settings: settings)
        let reach = 2 * r.schedule.periodDays + ScheduleMove.shiftReach
        let all = r.occurrences(from: nominal.adding(days: -reach), through: nominal.adding(days: reach), calendar: cal)
            .sorted { ($0.nominal, $0.turn) < ($1.nominal, $1.turn) }
        guard let k = all.firstIndex(where: { $0.nominal == nominal }) else { return .failure(.noPayment) }
        if all.lastIndex(where: { $0.nominal == nominal }) != k { return .failure(.sharedDate) }
        let o = all[k], s = settlements
        if s.isMatched(r.id, o) { return .failure(.recorded) }
        if s.isSkipped(r.id, o) { return .failure(.skipped) }
        let planned = o.planned ?? o.actual
        return .success(MoveRange(nominal: nominal, planned: planned, current: o.actual,
                                  previous: k > all.startIndex ? all[k - 1].actual : nil,
                                  next: k + 1 < all.endIndex ? all[k + 1].actual : nil,
                                  lastWithoutNext: planned.adding(days: r.schedule.periodDays),
                                  firstWithoutPrevious: planned.adding(days: -r.schedule.periodDays)))
    }

    /// Moves the item's payment due on `nominal` to `day`, just that once; to its planned day puts it back, whenever
    /// that is. Refused, changing nothing, outside `moveRange`.
    mutating func movePayment(rule id: UUID, nominal: Day, to day: Day, today: Day) -> Result<PaymentMoved, MoveRefusal> {
        let range: MoveRange
        switch moveRange(rule: id, nominal: nominal) {
        case .failure(let e): return .failure(e)
        case .success(let r): range = r
        }
        if day != range.planned {
            if day < today { return .failure(.past) }
            if !range.fits(day), day < range.planned { return .failure(.notAfter(range.previous ?? range.firstWithoutPrevious.adding(days: -1))) }
            if day > range.latest { return .failure(.notBefore(range.latest.adding(days: 1))) }
        }
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return .failure(.notMovable) }
        var moves = rules[i].moved ?? []
        let mine = moves.firstIndex { $0.from == nominal }
        if day == range.planned {
            if let mine { moves.remove(at: mine) }
        } else if let mine {
            moves[mine].to = day
        } else {
            moves.append(ScheduleMove(from: nominal, to: day))
        }
        rules[i].setMoved(moves)
        return .success(PaymentMoved(name: rules[i].name, planned: range.planned, was: range.current, now: day))
    }

    /// Carries the item's moved payments along to `new`'s date in the same period, each still going out on the day you
    /// picked. One with no date to go to, or whose day no longer falls between its neighbours, is back on its date.
    mutating func carryMoves(rule i: Int, from old: Schedule, to new: Schedule, oldDates: [Day], newDates: [Day], since: Day,
                             nearest: Bool) -> [SettledMove] {
        guard let moves = rules[i].moved, moves.contains(where: { $0.from >= since }) else { return [] }
        let gap = max(old.periodDays, new.periodDays)
        let stays = moves.map { $0.from < since || newDates.contains($0.from) }
        var taken = Set(zip(moves, stays).filter(\.1).map(\.0.from))
        var kept: [ScheduleMove] = [], out: [SettledMove] = []
        for (m, stay) in zip(moves, stays) {
            if stay { kept.append(m); continue }
            guard let n = Self.counterpart(of: m.from, turn: 0, old: old, oldDates: oldDates, new: new, newDates: newDates, gap: gap,
                                           nearest: nearest, free: { !taken.contains($0) }) else {
                out.append(SettledMove(kind: .unmoved, from: m.from, to: m.to)); continue
            }
            taken.insert(n)
            kept.append(ScheduleMove(from: n, to: m.to))
            out.append(SettledMove(kind: .moved, from: m.from, to: n))
        }
        rules[i].setMoved(kept)
        // The new dates can bring a neighbour past the day picked.
        let id = rules[i].id
        let misfits = kept.filter { m in
            guard m.from >= since, case .success(let r) = moveRange(rule: id, nominal: m.from) else { return false }
            return r.isMoved && !r.fits(m.to)
        }
        guard !misfits.isEmpty else { return out }
        rules[i].setMoved(kept.filter { !misfits.contains($0) })
        return out.filter { o in !misfits.contains { o.kind == .moved && o.to == $0.from } }
            + misfits.map { SettledMove(kind: .unmoved, from: $0.from, to: $0.to) }
    }

    /// Takes back the move of the item's payment due on `nominal`, if there's one: a skipped payment isn't going out.
    mutating func dropMove(rule i: Int, nominal: Day) {
        guard var moves = rules[i].moved, let k = moves.lastIndex(where: { $0.from == nominal }) else { return }
        moves.remove(at: k)
        rules[i].setMoved(moves)
    }
}
