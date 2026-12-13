import Foundation

// Bills paid for a term longer than a month: car or home insurance once a year, a property tax instalment each
// quarter. Such a bill covers the whole term (its `from`…`to`) and is due when the term starts; the forecast shows
// its full amount on that day, and the budget can spread it over the months of the term.

/// How often a scheduled item repeats, in the words the assistant tools take.
public enum HowOften: String, CaseIterable, Sendable {
    case weekly, biweekly, monthly, quarterly, semiannual, yearly

    /// The schedule that repeats this often, starting on `first`, on its day of the week or month.
    public func recurrence(from first: Day) -> Recurrence {
        switch self {
        case .weekly: .weekly(weeks: 1, anchor: first)
        case .biweekly: .weekly(weeks: 2, anchor: first)
        case .monthly: .monthly(.day(first.day))
        case .quarterly: .everyMonths(months: 3, anchor: first)
        case .semiannual: .everyMonths(months: 6, anchor: first)
        case .yearly: .yearly(month: first.month, .day(first.day))
        }
    }

    /// The word for a schedule, when it's one of these; nil for twice a month, every few weeks, set dates and so on.
    public init?(_ r: Recurrence) {
        switch r {
        case .weekly(1, _): self = .weekly
        case .weekly(2, _): self = .biweekly
        case .monthly: self = .monthly
        case .everyMonths(3, _): self = .quarterly
        case .everyMonths(6, _): self = .semiannual
        case .yearly: self = .yearly
        default: return nil
        }
    }

    /// "monthly, quarterly, semiannual or yearly", for a refusal.
    static func list(_ words: [HowOften]) -> String {
        let w = words.map(\.rawValue)
        return w.count < 2 ? w.joined() : w.dropLast().joined(separator: ", ") + " or " + w.last!
    }
}

extension RecurringRule {
    /// Paid once for a term of more than a month.
    public var paysForATerm: Bool { schedule.recurrence.paysForATerm }

    /// The payment date each bill is paid by. A bill is paid by the first payment on or after its statement date;
    /// one for a term, that says when the term starts, by the first payment on or after that day, give or take
    /// `termSlackDays` (a payment taken a few days before the term starts pays for it). When two bills fall on one
    /// payment, the later bill wins, unless `laterWins` is false: then every bill has its payment.
    public func billPaymentDays(calendar cal: BusinessCalendar, laterWins: Bool = true) -> [UUID: Day] {
        let bs = (bills ?? []).sorted { $0.date < $1.date }
        guard let first = bs.first, let last = bs.last else { return [:] }
        let term = paysForATerm
        let months = schedule.recurrence.monthsApart ?? 1
        // A term's payment can be a whole term from its statement date, either way.
        let reach = term ? months * 31 + 10 : 40
        let earliest = bs.map { term ? min($0.date, $0.from ?? $0.date) : $0.date }.min() ?? first.date
        let latest = bs.map { term ? max($0.date, $0.from ?? $0.date) : $0.date }.max() ?? last.date
        var s = schedule
        // A monthly item's earlier bills can come before it was set up; a term's payments are the ones it has.
        if !term { s.start = min(s.start, earliest.adding(days: -reach)) }
        s.end = .never
        let nominals = s.occurrences(from: min(s.start, earliest.adding(days: -reach)), through: latest.adding(days: max(120, reach)), calendar: cal)
            .map(\.nominal).sorted()
        var out: [UUID: Day] = [:]
        var taken: [Day: UUID] = [:]
        for b in bs {
            let n: Day?
            if term, let from = b.from {
                n = nominals.first { $0 >= from.adding(days: -Self.termSlackDays) }
            } else {
                n = nominals.first { $0 >= b.date }
            }
            guard let n else { continue }
            if laterWins, let earlier = taken[n] { out[earlier] = nil }
            out[b.id] = n
            taken[n] = b.id
        }
        return out
    }

    /// The schedule with its term's payment moved to the day a term starts, from a bill that says when that is: a
    /// renewal that starts on another day. Nil when the schedule already has a payment that day, or for an item paid
    /// monthly or more often. Every few months repeats either side of its new anchor, so the payments before it stay.
    public func termSchedule(startingOn from: Day, calendar cal: BusinessCalendar) -> Schedule? {
        guard paysForATerm else { return nil }
        var s = schedule
        s.start = min(s.start, from)
        s.end = .never
        if s.occurrences(from: from.adding(days: -7), through: from.adding(days: 7), calendar: cal).contains(where: { $0.nominal == from }) { return nil }
        var moved = schedule
        switch schedule.recurrence {
        case .yearly: moved.recurrence = .yearly(month: from.month, .day(from.day))
        case .everyMonths(let m, _): moved.recurrence = .everyMonths(months: m, anchor: from)
        default: return nil
        }
        // Back far enough that the new date's payment in the first term stays when the renewal moves it earlier (15 Sep
        // to 10 Sep keeps 10 Sep that first year), but not so far that a term before it appears.
        let halfTerm = (schedule.recurrence.monthsApart ?? 12) * 31 / 2
        moved.start = min(from, schedule.start.adding(days: -halfTerm))
        return moved
    }

    /// The day of the payment after the one a bill for a term pays: the next bill's, for its estimate. The bill pays the
    /// first payment on or after its term's start (give or take `termSlackDays`), or its date without one.
    public func nextBillDay(after date: Day, from: Day?, calendar cal: BusinessCalendar) -> Day? {
        let months = schedule.recurrence.monthsApart ?? 12
        let key = from.map { $0.adding(days: -Self.termSlackDays) } ?? date
        var s = schedule
        s.end = .never
        guard let pays = s.occurrences(from: key, through: key.adding(months: months).adding(days: 14), calendar: cal)
            .first(where: { $0.nominal >= key })?.nominal else { return nil }
        return payment(after: pays, calendar: cal)?.due
    }

    /// The payment after the one due on `nominal`, by its scheduled date: a payment moved past a weekend isn't found
    /// again the next day.
    public func payment(after nominal: Day, calendar cal: BusinessCalendar) -> (due: Day, actual: Day)? {
        let months = schedule.recurrence.monthsApart ?? 12
        return schedule.occurrences(from: nominal, through: nominal.adding(months: months).adding(days: 14), calendar: cal)
            .first { $0.nominal > nominal }.map { ($0.nominal, $0.actual) }
    }

    /// The next payment on or after `day`, nominal date and what's expected, within the next term.
    public func nextPayment(onOrAfter day: Day, calendar cal: BusinessCalendar) -> (due: Day, actual: Day, amount: Cents)? {
        let months = schedule.recurrence.monthsApart ?? 12
        // From the later of `day` and the start, so an item that starts a while from now still has its first payment.
        guard let o = schedule.occurrences(from: day, through: max(day, schedule.start).adding(months: months).adding(days: 7), calendar: cal).first else { return nil }
        let received = billsByPayment(calendar: cal)
        return (o.nominal, o.actual, expectedPayment(on: o.nominal, received: received).amount)
    }

    /// What a bill's line charged for a whole term. A bill for a term of another length (a short first term, a change
    /// part way through) is scaled to a whole one, so a part term isn't taken for the price of a full one. Only for
    /// an item paid for a term; others, and a bill that doesn't say its term, as charged.
    func wholeTerm(_ amount: Cents, on b: Bill) -> Cents {
        guard let months = schedule.recurrence.monthsApart, months > 1, let from = b.from, let to = b.to else { return amount }
        let covered = from.days(until: to), whole = from.days(until: from.adding(months: months))
        guard covered > 0, abs(covered - whole) > Self.termSlackDays else { return amount }
        return Cents((Double(amount) * Double(whole) / Double(covered)).rounded())
    }

    /// Whether a bill covers about a whole term, give or take `termSlackDays`. One that doesn't say, does.
    func coversWholeTerm(_ b: Bill) -> Bool {
        guard let months = schedule.recurrence.monthsApart, months > 1, let from = b.from, let to = b.to else { return true }
        return abs(from.days(until: to) - from.days(until: from.adding(months: months))) <= Self.termSlackDays
    }

    /// How far a bill's term may be from a whole one and still count as one: policies print the last day of the term
    /// or the first of the next, and a month or year isn't always the same number of days.
    static let termSlackDays = 7
}

/// A payment made for a term, and what setting it aside month by month comes to.
public struct TermPayment: Sendable {
    public var ruleID: UUID
    public var name: String
    public var how: HowOften?
    /// The nominal date and the day it's actually paid, after a weekend or holiday.
    public var due: Day
    public var paid: Day
    public var amount: Cents
    public var monthsInTerm: Int
    /// The amount spread evenly over the months of its term, rounded up to the cent.
    public var perMonth: Cents { (amount + Cents(monthsInTerm) - 1) / Cents(max(monthsInTerm, 1)) }
}

extension AppData {
    /// The next payment of each scheduled expense paid for a term (quarterly, twice a year, yearly) that's still on,
    /// due on or after `day`, soonest first.
    public func termPayments(from day: Day) -> [TermPayment] {
        let cal = BusinessCalendar(years: (day.year - 2)...(day.year + 2), settings: settings)
        return rules.filter { $0.direction == .expense && $0.paysForATerm && $0.isActive }.compactMap { r -> TermPayment? in
            guard let n = r.nextPayment(onOrAfter: day, calendar: cal), let months = r.schedule.recurrence.monthsApart else { return nil }
            return TermPayment(ruleID: r.id, name: r.name, how: HowOften(r.schedule.recurrence), due: n.due, paid: n.actual,
                               amount: n.amount, monthsInTerm: months)
        }.sorted { ($0.paid, $0.name) < ($1.paid, $1.name) }
    }
}
