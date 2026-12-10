import Foundation

/// A day, week or month at a glance: every account's balance going in and coming out, each money movement
/// (what happened for days gone by, what's expected for days ahead), and the totals.
public struct PeriodSnapshot: Sendable {
    public struct Balance: Identifiable, Sendable {
        public var accountID: UUID
        public var id: UUID { accountID }
        /// At the end of the day before the period.
        public var opening: Cents?
        /// At the end of the period's last day.
        public var closing: Cents?
        /// The closing balance is from before the account's last update, for an account whose value also moves on
        /// its own (an investment or a home) or a mortgage: it leaves out the changes in between.
        public var approximate: Bool
        public var change: Cents? { opening.flatMap { o in closing.map { $0 - o } } }
    }

    public enum Kind: Sendable, Hashable {
        /// In your statements, or typed in.
        case recorded
        /// Expected from the forecast.
        case expected
        /// Expected, but you chose to skip it.
        case skipped
    }

    public struct Entry: Identifiable, Sendable {
        public var id: String
        public var date: Day
        public var name: String
        public var detail: String
        public var accountID: UUID
        /// The other account, for a move between your own accounts.
        public var toAccountID: UUID?
        /// Signed for `accountID`.
        public var amount: Cents
        public var categoryID: UUID?
        public var isTransfer: Bool
        public var isEstimate: Bool
        public var isLate: Bool
        public var kind: Kind
        /// Pay from one of your jobs.
        public var isPay: Bool
        /// Growth on an investment or a change in a home's value: not money in or out.
        public var isGrowth: Bool
        public var transactionID: UUID?
        public var item: ProjectedItem?
        /// Where the money went, by category, signed like `amount`.
        public var allocations: [Allocation]
        /// Counted in money in and money out.
        public var counts: Bool { kind != .skipped && !isTransfer && !isGrowth }
    }

    public struct Allocation: Sendable, Hashable {
        public var categoryID: UUID?
        public var amount: Cents
    }

    public struct Spending: Identifiable, Sendable, Hashable {
        /// The top-level category's name, or "No category".
        public var group: String
        /// A category in the group, for its colour.
        public var categoryID: UUID?
        public var amount: Cents
        public var id: String { group }
    }

    public struct DaySummary: Identifiable, Sendable, Hashable {
        public var day: Day
        public var id: Day { day }
        public var moneyIn: Cents
        public var moneyOut: Cents
        public var count: Int
        public var hasPay: Bool
        /// End of the day, in the accounts counted as cash on hand.
        public var cash: Cents?
        /// A cash account ends the day below its alert or below zero.
        public var low: Bool
    }

    /// A cash account's lowest point in the period, when it's below its alert or below zero.
    public struct LowPoint: Identifiable, Sendable, Hashable {
        public var accountID: UUID
        public var id: UUID { accountID }
        public var day: Day
        public var balance: Cents
        public var alert: Cents?
    }

    public var start: Day
    public var end: Day
    public var today: Day
    public var balances: [Balance]
    public var entries: [Entry]
    public var days: [DaySummary]
    public var lows: [LowPoint]
    /// Not counting moves between your own accounts or growth.
    public var moneyIn: Cents
    /// Positive.
    public var moneyOut: Cents
    public var net: Cents { moneyIn - moneyOut }
    /// Money out by top-level category, largest first, as positive amounts.
    public var spending: [Spending]
    /// Cash on hand at the start and end.
    public var cashOpening: Cents?
    public var cashClosing: Cents?
    /// The forecast ends before the period does.
    public var beyondForecast: Bool

    public var isPast: Bool { end < today }
    public var isFuture: Bool { start > today }
    public var containsToday: Bool { start <= today && today <= end }

    public func balance(_ account: UUID) -> Balance? { balances.first { $0.accountID == account } }
}

extension Day {
    /// The first day of the week this day is in. `firstWeekday` is 1 for Monday through 7 for Sunday.
    public func startOfWeek(firstWeekday: Int) -> Day {
        adding(days: -((weekday - firstWeekday + 7) % 7))
    }
}

public enum SnapshotEngine {
    /// Balances at the end of each day from `start - 1` through `end`, per account. Days before today are
    /// worked back from the last known balance through the recorded transactions; nil where the account's
    /// history doesn't reach. Today and later come from the forecast; nil past its end.
    public static func dailyBalances(_ data: AppData, _ p: Projection, from start: Day, through end: Day) -> [UUID: [Cents?]] {
        let first = start.adding(days: -1)
        let n = first.days(until: end) + 1
        guard n > 0 else { return [:] }
        let today = p.today
        var out: [UUID: [Cents?]] = [:]

        // One pass over the transactions: what's already in each balance, and each day's changes.
        let lastPast = min(end, today.adding(days: -1))
        var opening: [UUID: Cents] = [:]
        var deltas: [UUID: [Int: Cents]] = [:]
        var firstTx: [UUID: Day] = [:]
        let accounts = Dictionary(uniqueKeysWithValues: data.accounts.map { ($0.id, $0) })
        for t in data.transactions where t.date <= today {
            guard let a = accounts[t.accountID] else { continue }
            if firstTx[a.id].map({ t.date < $0 }) ?? true { firstTx[a.id] = t.date }
            guard first < today else { continue }
            let counted = ProjectionEngine.countsSinceBalance(t, a, today: today)
            if t.date <= first {
                // Typed in after the balance was set: not in it yet, so add it.
                if counted { opening[a.id, default: 0] += t.amount }
            } else {
                // Already in the balance though it's after `first`: take it back out.
                if !counted && t.date <= a.balanceDate { opening[a.id, default: 0] -= t.amount }
                if t.date <= lastPast { deltas[a.id, default: [:]][first.days(until: t.date), default: 0] += t.amount }
            }
        }

        for a in data.accounts {
            var row: [Cents?] = []
            row.reserveCapacity(n)
            var bal: Cents = a.balance + opening[a.id, default: 0]
            let mortgage = data.mortgage.flatMap { $0.accountID == a.id ? $0 : nil }
            for i in 0..<n {
                let d = first.adding(days: i)
                if d >= today {
                    if d <= p.through, let pts = p.daily[a.id], !pts.isEmpty {
                        row.append(pts[min(today.days(until: d), pts.count - 1)].balance)
                    } else {
                        row.append(nil)
                    }
                    continue
                }
                if let m = mortgage {
                    // Owed after the payments on its schedule up to that day; before its balance date, that balance.
                    let paid = d >= m.balanceDate ? p.mortgage?.rows.last { $0.date <= d } : nil
                    row.append(-(paid?.balance ?? m.balance))
                    continue
                }
                if i > 0 { bal += deltas[a.id]?[i] ?? 0 }
                // An investment or a home is worth roughly its last value even before its history starts.
                let known = d >= a.balanceDate || (firstTx[a.id].map { $0 <= d } ?? false) || a.kind.isValuedByHand
                row.append(known ? bal : nil)
            }
            out[a.id] = row
        }
        return out
    }

    public static func snapshot(_ data: AppData, _ p: Projection, from start: Day, through end: Day) -> PeriodSnapshot {
        let today = p.today
        let daily = dailyBalances(data, p, from: start, through: end)
        let accounts = Dictionary(uniqueKeysWithValues: data.accounts.map { ($0.id, $0) })
        let jobRules = Set(data.jobRuleIDs)

        func isGrowth(_ it: ProjectedItem) -> Bool {
            guard case .interest(let id) = it.source else { return false }
            return accounts[id]?.kind.isValuedByHand ?? false
        }

        var entries: [PeriodSnapshot.Entry] = []

        // What happened: recorded transactions up to today. A transfer typed in by hand has two sides;
        // show it once, from the side the money left.
        let lastRecorded = min(end, today)
        if start <= lastRecorded {
            let recorded = data.transactions.filter { $0.date >= start && $0.date <= lastRecorded && accounts[$0.accountID] != nil }
            var pairs: [UUID: [Transaction]] = [:]
            for t in recorded { if let pid = t.pairID { pairs[pid, default: []].append(t) } }
            for t in recorded {
                var other: UUID?
                if let pid = t.pairID, let both = pairs[pid], both.count == 2 {
                    let o = both.first { $0.id != t.id }!
                    if t.amount > 0 || (t.amount == 0 && t.id.uuidString > o.id.uuidString) { continue }
                    other = o.accountID
                }
                let isPay = t.ruleID.map(jobRules.contains) ?? false
                // Like the budget: a transfer filed under categories (a mortgage payment split into interest,
                // principal and property tax) is spending; the mortgage account's own side isn't.
                let unfiled = t.allocations.allSatisfy { $0.categoryID == nil }
                let moves = (t.isTransfer && unfiled) || accounts[t.accountID]?.kind == .mortgage
                entries.append(.init(id: t.id.uuidString, date: t.date, name: t.payee, detail: t.memo,
                                     accountID: t.accountID, toAccountID: other, amount: t.amount, categoryID: t.categoryID,
                                     isTransfer: moves, isEstimate: false, isLate: false, kind: .recorded,
                                     isPay: isPay, isGrowth: false, transactionID: t.id, item: nil,
                                     allocations: t.allocations.map { .init(categoryID: $0.categoryID, amount: $0.amount) }))
            }
        }

        // What's expected: the forecast from today on, including anything late, which it puts on today.
        let firstExpected = max(start, today)
        if firstExpected <= end {
            func entry(_ it: ProjectedItem, _ kind: PeriodSnapshot.Kind) -> PeriodSnapshot.Entry {
                var isPay = false
                if case .rule(let id) = it.source { isPay = jobRules.contains(id) }
                return .init(id: (kind == .skipped ? "skip|" : "") + it.id, date: it.date, name: it.name, detail: it.detail,
                             accountID: it.accountID, toAccountID: it.toAccountID, amount: it.amount, categoryID: it.categoryID,
                             isTransfer: it.isTransfer && it.allocations.allSatisfy { $0.categoryID == nil },
                             isEstimate: it.isEstimate, isLate: it.isLate,
                             kind: kind, isPay: isPay, isGrowth: isGrowth(it), transactionID: nil, item: it,
                             allocations: it.allocations.map { .init(categoryID: $0.categoryID, amount: $0.amount) })
            }
            entries += p.items.filter { $0.date >= firstExpected && $0.date <= end }.map { entry($0, .expected) }
            entries += p.skipped.filter { $0.date >= firstExpected && $0.date <= end }.map { entry($0, .skipped) }
        }
        entries.sort {
            ($0.date, $0.kind == .recorded ? 0 : $0.kind == .expected ? 1 : 2, $0.amount > 0 ? 0 : 1, $0.name)
                < ($1.date, $1.kind == .recorded ? 0 : $1.kind == .expected ? 1 : 2, $1.amount > 0 ? 0 : 1, $1.name)
        }

        let counted = entries.filter(\.counts)
        let moneyIn = counted.reduce(0) { $0 + max($1.amount, 0) }
        let moneyOut = counted.reduce(0) { $0 - min($1.amount, 0) }

        // Spending: what went out, by top-level category. Refunds in a category take away from it. Deductions
        // on a pay deposit (tax, CPP) never left your account, so they aren't counted.
        var byGroup: [String: (Cents, UUID?)] = [:]
        var groupIsIncome: [String: Bool] = [:]
        for e in counted {
            for a in e.allocations where e.amount < 0 || a.amount > 0 {
                let c = data.category(a.categoryID)
                let g = c?.group ?? (e.amount > 0 ? "Income" : "No category")
                groupIsIncome[g] = c?.isIncome ?? (e.amount > 0)
                let cur = byGroup[g] ?? (0, a.categoryID)
                byGroup[g] = (cur.0 - a.amount, cur.1 ?? a.categoryID)
            }
        }
        let spending = byGroup
            .filter { !(groupIsIncome[$0.key] ?? false) && $0.value.0 > 0 }
            .map { PeriodSnapshot.Spending(group: $0.key, categoryID: $0.value.1, amount: $0.value.0) }
            .sorted { ($0.amount, $1.group) > ($1.amount, $0.group) }

        // Balances going in and coming out.
        let n = start.days(until: end) + 1
        let balances = data.accounts.map { a -> PeriodSnapshot.Balance in
            let row = daily[a.id] ?? []
            let m = data.mortgage.flatMap { $0.accountID == a.id ? $0 : nil }
            let updated = m?.balanceDate ?? a.balanceDate
            return .init(accountID: a.id, opening: row.first ?? nil, closing: row.last ?? nil,
                         approximate: (a.kind.isValuedByHand || m != nil) && end < today && end < updated)
        }

        // Each day, and the cash accounts' low points.
        let cash = data.accounts.filter { $0.kind.isCash && $0.includeInCash }
        func cashTotal(_ i: Int) -> Cents? {
            let vals = cash.compactMap { daily[$0.id]?[i] }
            return vals.isEmpty ? nil : vals.reduce(0, +)
        }
        var lows: [UUID: PeriodSnapshot.LowPoint] = [:]
        var days: [PeriodSnapshot.DaySummary] = []
        let byDay = Dictionary(grouping: entries, by: \.date)
        for i in 0..<max(n, 0) {
            let d = start.adding(days: i)
            let es = byDay[d] ?? []
            let c = es.filter(\.counts)
            var low = false
            for a in cash {
                guard let b = daily[a.id]?[i + 1] else { continue }
                let floor = max(a.lowBalanceAlert ?? 0, 0)
                if b < floor {
                    low = true
                    if lows[a.id].map({ b < $0.balance }) ?? true {
                        lows[a.id] = .init(accountID: a.id, day: d, balance: b, alert: a.lowBalanceAlert)
                    }
                }
            }
            days.append(.init(day: d, moneyIn: c.reduce(0) { $0 + max($1.amount, 0) },
                              moneyOut: c.reduce(0) { $0 - min($1.amount, 0) },
                              count: es.filter { $0.kind != .skipped }.count, hasPay: es.contains { $0.isPay && $0.kind != .skipped },
                              cash: cashTotal(i + 1), low: low))
        }

        return PeriodSnapshot(start: start, end: end, today: today, balances: balances, entries: entries, days: days,
                              lows: data.accounts.compactMap { lows[$0.id] },
                              moneyIn: moneyIn, moneyOut: moneyOut, spending: spending,
                              cashOpening: cashTotal(0), cashClosing: cashTotal(n), beyondForecast: end > p.through)
    }
}
