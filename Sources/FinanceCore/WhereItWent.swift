import Foundation

// Where it went: what came in and went out in a month, a year or a run of days, by category, against another period. It reads what's
// recorded only, counted the way the Budget counts it (`BudgetScope.parts`), and changes nothing.

/// A month, a calendar year, or a run of days from one date to another.
public struct SpendingPeriod: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case month, year, days }
    public let kind: Kind
    /// The period's first day.
    public let first: Day
    /// The period's last day.
    public let last: Day

    /// The month or year with the day in it; for `.days`, that day alone.
    public init(_ kind: Kind, containing day: Day) {
        self.kind = kind
        switch kind {
        case .month: first = day.firstOfMonth; last = day.lastOfMonth
        case .year: first = Day(day.year, 1, 1); last = Day(day.year, 12, 31)
        case .days: first = day; last = day
        }
    }

    /// The days from one date through another, both counted, in either order.
    public init(from a: Day, through b: Day) {
        kind = .days
        first = min(a, b)
        last = max(a, b)
    }

    /// The last `n` days, ending with `day`.
    public static func lastDays(_ n: Int, endingOn day: Day) -> SpendingPeriod {
        SpendingPeriod(from: day.adding(days: 1 - max(1, n)), through: day)
    }

    /// January 1st through `day`.
    public static func yearToDate(_ day: Day) -> SpendingPeriod { SpendingPeriod(from: Day(day.year, 1, 1), through: day) }

    /// How many days it covers, both ends counted.
    public var days: Int { first.days(until: last) + 1 }
    public func contains(_ d: Day) -> Bool { d >= first && d <= last }
    /// The one before, or `n` before or after. A run of days moves by its own length, so the days just before it.
    public func moved(by n: Int) -> SpendingPeriod {
        switch kind {
        case .month: SpendingPeriod(.month, containing: first.adding(months: n))
        case .year: SpendingPeriod(.year, containing: Day(first.year + n, 1, 1))
        case .days: SpendingPeriod(from: first.adding(days: n * days), through: last.adding(days: n * days))
        }
    }
    /// The same month a year earlier; for a year, the year before; for a run of days, as many days from the same date
    /// a year earlier (Feb 29th becomes Feb 28th).
    public var yearEarlier: SpendingPeriod {
        switch kind {
        case .month: return moved(by: -12)
        case .year: return moved(by: -1)
        case .days:
            let start = Day.clamped(year: first.year - 1, month: first.month, day: first.day)
            return SpendingPeriod(from: start, through: start.adding(days: days - 1))
        }
    }
    /// "December 2026", "2026", "Dec 16, 2026", "Nov 17 – Dec 16, 2026" or "Dec 20, 2025 – Jan 5, 2026".
    public var name: String {
        switch kind {
        case .month: first.monthNameYear
        case .year: "\(first.year)"
        case .days where first == last: first.medium
        case .days where first.year == last.year: "\(first.monthDay) – \(last.medium)"
        case .days: "\(first.medium) – \(last.medium)"
        }
    }
}

/// What a period is set against.
public enum Comparison: String, CaseIterable, Sendable {
    case previous, yearEarlier, nothing

    public func period(for p: SpendingPeriod) -> SpendingPeriod? {
        switch self {
        case .previous: p.moved(by: -1)
        case .yearEarlier: p.kind == .year ? nil : p.yearEarlier
        case .nothing: nil
        }
    }
}

public struct WhereItWent: Sendable {
    /// One category's total with what's inside it, or what isn't filed yet. Amounts are in the row's own direction:
    /// spent for money out (negative when more came back than went), received for money in.
    public struct Row: Identifiable, Sendable {
        public var id: String
        public var name: String
        /// Whose transactions the row adds up: the category and those inside it. Empty for what isn't filed.
        public var categoryIDs: Set<UUID>
        public var amount: Cents
        public var compared: Cents?
        /// The categories inside it, with what's filed under it directly as "<name>, general". Largest first.
        public var children: [Row]
        /// The category the row is for; nil for what isn't filed and for a row by payee.
        public var categoryID: UUID?
        /// The row for what's filed under its category directly, beside the categories inside it.
        public var isGeneral = false
        /// The payee whose transactions the row adds up (`AppData.payeeKey`), for a row by payee.
        public var payeeKey: String? = nil
        public var isNotFiled: Bool { categoryIDs.isEmpty && payeeKey == nil }
    }

    /// Money in or out, for the period and the one it's set against.
    public struct Total: Sendable, Equatable {
        public var amount: Cents
        public var compared: Cents?
    }

    public var period: SpendingPeriod
    public var compared: SpendingPeriod?
    /// Whose transactions it counts.
    public var accounts: AccountFilter
    public var moneyIn: Total
    public var moneyOut: Total
    /// Where the money went, largest first.
    public var out: [Row]
    /// Where it came from, largest first.
    public var `in`: [Row]

    /// Id of the row for what isn't filed under a category yet.
    public static let notFiledID = "not-filed"

    public init(_ data: AppData, period: SpendingPeriod, comparedWith other: SpendingPeriod?, accounts: AccountFilter = .all) {
        self.period = period
        compared = other
        self.accounts = accounts
        let now = Self.sums(data, period, accounts), then = other.map { Self.sums(data, $0, accounts) }
        let incomeIDs = Self.incomeIDs(data)
        func side(_ income: Bool) -> [Row] {
            let sign: Cents = income ? 1 : -1
            func pick(_ s: Sums) -> [UUID: Cents] {
                s.byCategory.filter { Self.isMoneyIn($0.key, $0.value, income: incomeIDs) == income }.mapValues { sign * $0 }
            }
            var rows = Self.tree(data, pick(now), then.map(pick), seen: now.seen.union(then?.seen ?? []))
            let loose = sign * (income ? now.notFiledIn : now.notFiledOut)
            let looseThen = then.map { sign * (income ? $0.notFiledIn : $0.notFiledOut) }
            if loose != 0 || (looseThen ?? 0) != 0 {
                rows.append(Row(id: Self.notFiledID, name: "Not filed yet", categoryIDs: [], amount: loose,
                                compared: looseThen, children: []))
            }
            return rows.sorted(by: Self.largestFirst)
        }
        func total(_ rows: [Row]) -> Total {
            Total(amount: rows.reduce(0) { $0 + $1.amount }, compared: then.map { _ in rows.reduce(0) { $0 + ($1.compared ?? 0) } })
        }
        let outRows = side(false), inRows = side(true)
        out = outRows
        self.in = inRows
        moneyIn = total(inRows)
        moneyOut = total(outRows)
    }

    /// What makes up a row in a period, newest first: each transaction, or its line under that category.
    public static func entries(_ data: AppData, period: SpendingPeriod, row: Row, moneyIn: Bool,
                               accounts: AccountFilter = .all) -> [Entry] {
        let income = incomeIDs(data)
        var namer = PayeeNamer(data)
        var out: [Entry] = []
        for (t, parts) in counted(data, period, accounts) {
            let payee = row.payeeKey.map { k in AppData.payeeKey(namer.name(t)) == k }
            if payee == false { continue }
            for (i, a) in parts.enumerated() where a.amount != 0 {
                let fits = payee == true ? isMoneyIn(a.categoryID, a.amount, income: income) == moneyIn
                    : a.categoryID.map(row.categoryIDs.contains) ?? (row.isNotFiled && (a.amount > 0) == moneyIn)
                guard fits else { continue }
                out.append(Entry(id: "\(t.id)|\(i)", transactionID: t.id, date: t.date, payee: t.payee, line: a.line?.name,
                                 accountID: t.accountID, amount: a.amount))
            }
        }
        return out.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// How many transactions a row's list comes from: a split receipt with two lines in it counts once.
    public static func transactionCount(_ entries: [Entry]) -> Int {
        Set(entries.map(\.transactionID)).count
    }

    /// A transaction, or one line of a split one, in a row's list.
    public struct Entry: Identifiable, Sendable, Equatable {
        public var id: String
        public var transactionID: UUID
        public var date: Day
        public var payee: String
        public var line: String?
        public var accountID: UUID
        /// Signed like the transaction: negative is money out.
        public var amount: Cents
    }

    // MARK: Working it out

    private struct Sums {
        var byCategory: [UUID: Cents] = [:]
        /// Categories with anything in the period, even when it adds up to nothing (a purchase and its refund).
        var seen: Set<UUID> = []
        var notFiledIn: Cents = 0
        var notFiledOut: Cents = 0
    }

    static func incomeIDs(_ data: AppData) -> Set<UUID> { Set(data.categories.filter(\.isIncome).map(\.id)) }

    /// Whether a part is money in: under an income category, or not filed and positive. Both views sort parts with it.
    static func isMoneyIn(_ categoryID: UUID?, _ amount: Cents, income: Set<UUID>) -> Bool {
        categoryID.map(income.contains) ?? (amount > 0)
    }

    /// The period's transactions in these accounts with what each counts as (`BudgetScope.parts`): the one count every
    /// view adds up.
    static func counted(_ data: AppData, _ p: SpendingPeriod, _ accounts: AccountFilter = .all)
        -> [(Transaction, [(categoryID: UUID?, amount: Cents, line: LineItem?)])] {
        let scope = BudgetScope(data)
        return data.transactions.filter { p.contains($0.date) && accounts.includes($0.accountID) }.map { ($0, scope.parts($0)) }
    }

    private static func sums(_ data: AppData, _ p: SpendingPeriod, _ accounts: AccountFilter) -> Sums {
        var s = Sums()
        for (_, parts) in counted(data, p, accounts) {
            for a in parts {
                if let c = a.categoryID {
                    s.byCategory[c, default: 0] += a.amount
                    if a.amount != 0 { s.seen.insert(c) }
                }
                else if a.amount > 0 { s.notFiledIn += a.amount } else { s.notFiledOut += a.amount }
            }
        }
        return s
    }

    /// Top-level rows, each adding up what's under it, for the categories with anything in either period.
    private static func tree(_ data: AppData, _ now: [UUID: Cents], _ then: [UUID: Cents]?, seen: Set<UUID>) -> [Row] {
        let children = Dictionary(grouping: data.categories, by: \.parentID)
        func node(_ c: Category) -> Row? {
            let inside = (children[c.id] ?? []).compactMap(node)
            let own = now[c.id] ?? 0, ownThen = then.map { $0[c.id] ?? 0 }
            let hasOwn = seen.contains(c.id) && (now[c.id] != nil || then?[c.id] != nil)
            guard hasOwn || !inside.isEmpty else { return nil }
            var kids = inside
            if hasOwn && !inside.isEmpty {
                kids.append(Row(id: "\(c.id)|own", name: "\(c.name), general", categoryIDs: [c.id], amount: own,
                                compared: ownThen, children: [], categoryID: c.id, isGeneral: true))
            }
            let ids = Set((hasOwn ? [c.id] : []) + inside.flatMap(\.categoryIDs))
            return Row(id: c.id.uuidString, name: c.name, categoryIDs: ids,
                       amount: own + inside.reduce(0) { $0 + $1.amount },
                       compared: ownThen.map { o in o + inside.reduce(0) { $0 + ($1.compared ?? 0) } },
                       children: kids.sorted(by: largestFirst), categoryID: c.id)
        }
        // A category whose parent is gone is shown at the top, so nothing counted is lost.
        let known = Set(data.categories.map(\.id))
        let tops = data.categories.filter { $0.parentID.map { !known.contains($0) } ?? true }
        return tops.compactMap(node)
    }

    static func largestFirst(_ a: Row, _ b: Row) -> Bool {
        if a.isNotFiled != b.isNotFiled { return b.isNotFiled }
        return (a.amount, b.name) > (b.amount, a.name)
    }
}

/// How a row's amount compares with the other period's, in words that don't judge it.
public enum SpendingChange: Equatable, Sendable {
    case more(Cents), less(Cents), aboutTheSame, new, none

    /// Closer than this is the same, as the screen shows whole dollars.
    public static let sameWithin: Cents = 100

    public init(_ amount: Cents, comparedWith other: Cents?) {
        guard let other else { self = .none; return }
        let d = amount - other
        if other == 0 && amount != 0 { self = .new } else if abs(d) < Self.sameWithin { self = .aboutTheSame }
        else { self = d > 0 ? .more(d) : .less(-d) }
    }
}
