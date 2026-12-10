import Foundation

// The budget's day-to-day plan is the forecast's spending plan. Once you've planned day-to-day spending for this
// month, the forecast spends what's left of each plan over the rest of the month, and each later month's plan over
// that month, in place of the spending estimates on Scheduled. When you're spending faster than planned this month,
// it spends at your pace instead, so the forecast never looks better than what you're doing.

/// How the forecast spends day to day when it follows your budget.
public struct BudgetSpending: Hashable, Sendable {
    /// The account the spending comes out of: the spending estimate's, or your chequing account.
    public var accountID: UUID
    /// The spending estimates the budget stands in for. They stay on Scheduled but aren't forecast.
    public var replaced: [UUID]
    /// What those estimates came to, a month.
    public var estimatePerMonth: Cents
    /// This month's day-to-day plans.
    public var plannedThisMonth: Cents
    /// What's left of them (each plan's own, never below nothing), forecast over the rest of the month.
    public var leftThisMonth: Cents
    /// More than that, when you're spending faster than planned: what your pace so far adds by the month's end.
    public var paceExtra: Cents
}

extension ProjectionEngine {
    /// Spending at your pace counts once a week of the month has gone by; before that it says too little.
    static let paceAfterDays = 7

    /// The budget's day-to-day spending for the forecast, or nil when there are no day-to-day plans this month.
    /// `items` are the forecast's items so far. `trim` leaves out this month's spending.
    static func budgetSpending(_ data: AppData, today: Day, through: Day, items: [ProjectedItem], accounts: [UUID: Account],
                               stopsAt: Day?, inflation: Double, trim: Bool) -> (items: [ProjectedItem], summary: BudgetSpending)? {
        let month = today.firstOfMonth
        let estimates = data.rules.filter {
            $0.isEstimate && $0.direction == .expense && $0.runs(on: today, settings: data.settings)
        }
        let estimateIDs = Set(estimates.map(\.id))
        func isEstimate(_ it: ProjectedItem) -> Bool {
            if case .rule(let r) = it.source { estimateIDs.contains(r) } else { false }
        }
        // The month as the budget sees it, without the estimates (one filed under a day-to-day category would
        // otherwise count as already scheduled).
        let rest = items.filter { !isEstimate($0) }
        let b = BudgetEngine.month(data, projection: Projection(today: today, through: through, items: rest, daily: [:]),
                                   month: month)
        guard b.dayToDayPlanned > 0 else { return nil }
        let dayToDay = Set(b.allNodes.filter { $0.kind == .dayToDay }.map(\.id))
        let replaced = estimates.filter { $0.categoryID.map(dayToDay.contains) ?? true }
        let largest = replaced.max { ($0.perMonth(on: today) ?? 0) < ($1.perMonth(on: today) ?? 0) }
        guard let accountID = largest?.accountID ?? data.accounts.first(where: { $0.kind == .chequing })?.id,
              let account = accounts[accountID] else { return nil }

        let envelopes = b.envelopes.filter { $0.planned > 0 }
        var envelopeOf: [UUID: Int] = [:]
        for (i, e) in envelopes.enumerated() { for c in e.categories { envelopeOf[c] = i } }
        // Day-to-day spending already scheduled in later months, by envelope (classes, a membership).
        var scheduled: [Day: [Int: Cents]] = [:]
        for it in rest where it.date > month.lastOfMonth {
            for a in it.allocations {
                guard let c = a.categoryID, let i = envelopeOf[c] else { continue }
                scheduled[it.date.firstOfMonth, default: [:]][i, default: 0] += -a.amount
            }
        }

        var leftNow = envelopes.map { max($0.left, 0) }
        var extra: Cents = 0
        // When the Budget says you're ahead of pace (or over), the rest of the month is spent at your pace so far,
        // if that's more than the plans have left.
        let pace = BudgetEngine.pace(b, today: today)
        let fast: Bool = switch pace.status { case .fast, .over: true; default: false }
        let elapsed = pace.dayOfMonth, remaining = b.daysInMonth - elapsed
        if fast && elapsed >= paceAfterDays && remaining > 0 {
            let atPace = b.dayToDaySpent * Cents(remaining) / Cents(elapsed)
            extra = max(atPace - leftNow.reduce(0, +) - b.dayToDayScheduled, 0)
        }
        let summary = BudgetSpending(accountID: accountID, replaced: replaced.map(\.id),
                                     estimatePerMonth: replaced.reduce(0) { $0 + ($1.perMonth(on: today) ?? 0) },
                                     plannedThisMonth: b.dayToDayPlanned, leftThisMonth: leftNow.reduce(0, +), paceExtra: extra)
        if trim { leftNow = leftNow.map { _ in 0 }; extra = 0 }

        // Plans a year out and more rise with inflation, so a long forecast isn't stuck at today's prices.
        func rise(_ m: Day) -> Double { pow(1 + inflation, Double(monthsBetween(month, m) / 12)) }
        var out: [ProjectedItem] = []
        var m = month
        while m <= through {
            let end = min(m.lastOfMonth, through, stopsAt.map { $0.adding(days: -1) } ?? m.lastOfMonth)
            let start = m == month ? today : m
            guard start <= end else { break }
            let lefts: [Cents] = m == month ? leftNow : envelopes.indices.map { i in
                let plan = Cents((Double(data.planned(envelopes[i].node.category, in: m)) * rise(m)).rounded())
                return max(plan - (scheduled[m]?[i] ?? 0), 0)
            }
            let more = m == month ? extra : 0
            // Each plan (and what your pace adds) spread over the weeks on its own, so each adds up to the cent.
            let parts = lefts + [more]
            guard parts.contains(where: { $0 > 0 }) else { m = m.adding(months: 1); continue }
            let days = start.days(until: end) + 1
            var spanStart = start
            var given = parts.map { _ in Cents(0) }
            while spanStart <= end {
                let spanEnd = min(spanStart.adding(days: 6), end)
                let covered = start.days(until: spanEnd) + 1
                // Each week's share, dated the first day of the week: spending is counted before it happens, not after.
                let shares = parts.indices.map { i in
                    let upTo = spanEnd == end ? parts[i] : parts[i] * Cents(covered) / Cents(days)
                    defer { given[i] = upTo }
                    return upTo - given[i]
                }
                // An account's balance as of a day doesn't include what's still to be spent that day or after: a week
                // that starts by then is counted the day after.
                let day = max(spanStart, account.balanceDate.adding(days: 1))
                if shares.contains(where: { $0 > 0 }) && day <= end {
                    out.append(item(day, week: spanStart, shares: shares, envelopes: envelopes, account: accountID, thisMonth: m == month))
                }
                spanStart = spanEnd.adding(days: 1)
            }
            m = m.adding(months: 1)
        }
        return (out, summary)
    }

    /// One week's spending, a line for each plan, and a last one for what your pace adds.
    private static func item(_ day: Day, week: Day, shares: [Cents], envelopes: [BudgetEnvelope], account: UUID,
                             thisMonth: Bool) -> ProjectedItem {
        var lines: [LineItem] = []
        for (i, e) in envelopes.enumerated() where shares[i] > 0 {
            lines.append(LineItem(name: e.node.category.name, amount: shares[i], categoryID: e.id))
        }
        if let more = shares.last, more > 0 { lines.append(LineItem(name: "More, at the pace you're spending", amount: more)) }
        let amount = shares.reduce(0, +)
        return ProjectedItem(id: "budget|\(week)", date: day, nominal: week, name: "Day-to-day spending",
                             detail: thisMonth ? "What's left of your budget this month, spread over the weeks"
                                 : "Your budget's plan, spread over the weeks",
                             accountID: account, amount: -amount, toAccountID: nil, categoryID: nil, source: .budget,
                             isEstimate: true, isTransfer: false, isLate: false, movedReason: nil, lines: lines)
    }
}

/// Whether your day-to-day plan fits the money you'll have: an account's lowest point over a stretch, against the
/// low-balance alert you set for it (or zero), and what would fix it.
public struct CashCheck: Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        /// The balance stays at or above the floor.
        case fits
        /// Planning this much less day to day this month keeps it there.
        case tooMuch(trim: Cents)
        /// You're spending faster than planned, and it's your pace that takes it below.
        case atPace
        /// It goes below even with nothing more spent day to day: bills or transfers do it.
        case notFromSpending
        /// The forecast spends your estimates, not a budget.
        case noPlan
    }
    public var status: Status
    public var low: BalancePoint
    public var floor: Cents
    /// Whether the floor is a low-balance alert you set, rather than zero.
    public var isAlert: Bool
}

extension BudgetEngine {
    /// `account`'s lowest point from today through `end`, and whether the budget's spending is what takes it under.
    public static func cashCheck(_ data: AppData, projection p: Projection, account a: Account, through end: Day,
                                 today: Day) -> CashCheck? {
        let days = today.days(until: end)
        guard days >= 0, let all = p.daily[a.id], !all.isEmpty else { return nil }
        let pts = Array(all.prefix(days + 1))
        guard let low = pts.min(by: { $0.balance < $1.balance }) else { return nil }
        let floor = a.lowBalanceAlert ?? 0
        func check(_ s: CashCheck.Status) -> CashCheck { CashCheck(status: s, low: low, floor: floor, isAlert: a.lowBalanceAlert != nil) }
        guard low.balance < floor else { return check(.fits) }
        guard let s = p.budgetSpending else { return check(.noPlan) }
        if s.paceExtra > 0 { return check(.atPace) }
        let left = s.leftThisMonth
        guard left > 0 else { return check(.notFromSpending) }
        // The same forecast with nothing more spent day to day this month. Planning less takes the balance on each day
        // part of the way there, in proportion, so the trim is what lifts the worst day to the floor.
        let months = max(monthsBetween(today.firstOfMonth, end.firstOfMonth) + 1, 1)
        let without = ProjectionEngine.project(data, today: today, months: months, withoutThisMonthsPlan: true)
        guard let free = without.daily[a.id] else { return check(.notFromSpending) }
        var need: Cents = 0
        for (i, pt) in pts.enumerated() where pt.balance < floor && i < free.count {
            let gain = free[i].balance - pt.balance
            guard gain > 0 else { return check(.notFromSpending) }
            let x = ((floor - pt.balance) * left + gain - 1) / gain
            guard x <= left else { return check(.notFromSpending) }
            need = max(need, x)
        }
        // In whole $10s, which is how you'd plan it.
        return check(.tooMuch(trim: min((need + 999) / 1_000 * 1_000, left)))
    }
}

extension AppData {
    /// Plans `amount` less day to day for `month` only, taken from each plan in proportion to what it has left.
    /// Returns each plan's name and what came off it.
    @discardableResult
    public mutating func planLess(_ amount: Cents, in month: Day, envelopes: [BudgetEnvelope]) -> [(name: String, cut: Cents)] {
        let open = envelopes.filter { $0.left > 0 && $0.planned > 0 }
        let total = open.reduce(0) { $0 + $1.left }
        guard amount > 0, total > 0 else { return [] }
        var out: [(name: String, cut: Cents)] = []
        var given: Cents = 0
        for (i, e) in open.enumerated() {
            // Whole dollars, the last one taking what's left so the cuts add up.
            var cut = i == open.count - 1 ? amount - given : (amount * e.left / total + 99) / 100 * 100
            cut = min(max(cut, 0), e.left)
            guard cut > 0, let c = category(e.id) else { continue }
            setPlan(e.id, to: planned(c, in: month) - cut, month: month, onlyThisMonth: true)
            given += cut
            out.append((c.name, cut))
        }
        return out
    }
}

extension Projection {
    /// An account's lowest end-of-day balance from one day through another, within the forecast.
    public func lowest(_ account: UUID, from: Day, through end: Day) -> BalancePoint? {
        guard let pts = daily[account] else { return nil }
        return pts.filter { $0.day >= from && $0.day <= end }.min { $0.balance < $1.balance }
    }
}

/// What a plan you're typing does to an account: its lowest point, and its balance at the end of the stretch.
public struct PlanEffect: Hashable, Sendable {
    public var lowBefore: BalancePoint
    public var lowAfter: BalancePoint
    public var endBefore: BalancePoint
    public var endAfter: BalancePoint
    public var lowMoves: Bool { lowBefore != lowAfter }
}

extension BudgetEngine {
    /// What planning `category` at `amount` does to `account` from `month` through the month after it (spending on a
    /// card is paid off the next month): its lowest point and its last balance, as forecast now and after. Nil when
    /// there's nothing to compare, or the plan changes neither.
    public static func planEffect(_ data: AppData, projection p: Projection, category: UUID, amount: Cents, month: Day,
                                  onlyThisMonth: Bool, account: UUID, today: Day) -> PlanEffect? {
        let from = max(today, month.firstOfMonth), end = month.adding(months: 1).lastOfMonth
        guard from <= end, let low = p.lowest(account, from: from, through: end),
              let last = p.balance(account, on: end).map({ BalancePoint(day: end, balance: $0) }) else { return nil }
        var d = data
        d.setPlan(category, to: amount, month: month, onlyThisMonth: onlyThisMonth)
        let months = monthsBetween(today.firstOfMonth, month.firstOfMonth) + 2
        let q = ProjectionEngine.project(d, today: today, months: months)
        guard let low2 = q.lowest(account, from: from, through: end),
              let last2 = q.balance(account, on: end).map({ BalancePoint(day: end, balance: $0) }),
              low2 != low || last2 != last else { return nil }
        return PlanEffect(lowBefore: low, lowAfter: low2, endBefore: last, endAfter: last2)
    }
}
