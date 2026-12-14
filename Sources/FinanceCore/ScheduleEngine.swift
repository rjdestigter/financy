import Foundation

/// One date a schedule produces.
public struct Occurrence: Hashable, Sendable {
    /// The date the rule asks for (e.g. the 15th).
    public var nominal: Day
    /// The date after moving off weekends and holidays.
    public var actual: Day
    /// "Sun Jan 31" style reason when moved, else nil.
    public var movedReason: String?
    /// 1, or 2 for the second payment a schedule puts on the same date: "twice a month" on the 30th and the last day,
    /// in a month of 30 days.
    public var turn = 1

    public var isMoved: Bool { nominal != actual }
    /// Tells it apart from the schedule's others: its date, and which one it is when there's more than one.
    public var key: String { Self.key(nominal, turn) }
    static func key(_ nominal: Day, _ turn: Int) -> String { turn == 1 ? "\(nominal)" : "\(nominal)|\(turn)" }
}

/// Which occurrences are taken: recorded, or skipped. What's saved is an item and a date. Payments due on one date are
/// alike, so each time a date comes up it takes the next of that date's payments.
struct TakenOccurrences {
    private var counts: [String: Int] = [:]
    private var keys = Set<String>()

    /// The ones these transactions stand for.
    init(_ transactions: [Transaction]) {
        for t in transactions { if let r = t.ruleID, let due = t.fulfills { take(r, due) } }
    }

    /// Takes the next one on `nominal`, and gives its key.
    @discardableResult
    mutating func take(_ item: UUID, _ nominal: Day) -> String {
        let date = "\(item)|\(nominal)"
        let turn = counts[date, default: 0] + 1
        counts[date] = turn
        let key = "\(item)|\(Occurrence.key(nominal, turn))"
        keys.insert(key)
        return key
    }

    func contains(_ key: String) -> Bool { keys.contains(key) }
    func contains(_ item: UUID, _ o: Occurrence) -> Bool { keys.contains("\(item)|\(o.key)") }
}

public extension Schedule {
    /// Nominal dates (before any weekend/holiday shift) from `start`, in order, up to `through`.
    func nominalDates(through: Day, calendar cal: BusinessCalendar) -> [Day] {
        var out: [Day] = []
        func monthDay(_ md: MonthDay, _ y: Int, _ m: Int) -> Day {
            switch md {
            case .day(let d): return Day.clamped(year: y, month: m, day: d)
            case .last: return Day(y, m, Day.daysIn(y, m))
            case .lastBusinessDay: return cal.lastBusinessDay(y, m, calendar)
            }
        }
        func eachMonth(_ body: (Int, Int) -> Void) {
            var y = start.year, m = start.month
            while Day(y, m, 1) <= through {
                body(y, m)
                m += 1; if m > 12 { m = 1; y += 1 }
            }
        }
        switch recurrence {
        case .once(let d):
            out = [d]
        case .dates(let ds):
            out = ds.sorted()
        case .monthly(let md):
            eachMonth { y, m in out.append(monthDay(md, y, m)) }
        case .twiceMonthly(let a, let b):
            eachMonth { y, m in out.append(contentsOf: [monthDay(a, y, m), monthDay(b, y, m)].sorted()) }
        case .weekly(let weeks, let anchor):
            let step = max(1, weeks) * 7
            var d = anchor
            if d < start {
                let k = (anchor.days(until: start) + step - 1) / step
                d = anchor.adding(days: k * step)
            }
            while d <= through { out.append(d); d = d.adding(days: step) }
        case .yearly(let month, let md):
            for y in start.year...max(start.year, through.year) { out.append(monthDay(md, y, month)) }
        case .everyMonths(let months, let anchor):
            let step = max(1, months)
            // Counted from the anchor each time, so a 31st stays the 31st after a shorter month; before the anchor too,
            // back to the start, as yearly is, so moving the anchor to a renewal keeps the payments before it.
            let gap = (start.year - anchor.year) * 12 + start.month - anchor.month
            var k = Int((Double(gap) / Double(step)).rounded(.down)) - 1
            while true {
                let d = anchor.adding(months: k * step)
                if d > through { break }
                out.append(d)
                k += 1
            }
        }
        out = out.filter { $0 >= start && $0 <= through }
        switch end {
        case .never: break
        case .on(let e): out = out.filter { $0 <= e }
        case .after(let n): out = Array(out.prefix(n))
        }
        return out
    }

    /// Occurrences whose actual (shifted) date falls in `from...through`.
    func occurrences(from: Day, through: Day, calendar cal: BusinessCalendar) -> [Occurrence] {
        // Look a little past `through` so a date shifted back into range is caught.
        var turns: [Day: Int] = [:]
        return nominalDates(through: through.adding(days: 7), calendar: cal).compactMap { n in
            let turn = turns[n, default: 0] + 1
            turns[n] = turn
            let a = cal.adjust(n, shift, calendar)
            guard a >= from && a <= through else { return nil }
            return Occurrence(nominal: n, actual: a, movedReason: a == n ? nil : "Moved from \(n.short), \(cal.reason(n))", turn: turn)
        }
    }

    /// How many payments it puts on this scheduled date: none, one, or two for "twice a month" in a short month.
    func payments(on nominal: Day, calendar cal: BusinessCalendar) -> Int {
        nominalDates(through: nominal, calendar: cal).filter { $0 == nominal }.count
    }

    var label: String {
        var s = recurrence.label
        switch shift {
        case .keep: break
        case .before: s += " · business day before if needed"
        case .after: s += " · business day after if needed"
        }
        return s
    }
}

public extension RecurringRule {
    var scheduleLabel: String { schedule.label }
}
