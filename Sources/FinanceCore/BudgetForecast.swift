import Foundation

// The budget's day-to-day plan is the forecast's spending plan. Once you've planned day-to-day spending for this
// month, the forecast spends what's left of each plan over the rest of the month, and each later month's plan over
// that month, in place of the spending estimates on Scheduled. When you're spending faster than planned this month,
// it spends at your pace instead, so the forecast never looks better than what you're doing.

/// How the forecast spends day to day when it follows your budget.
public struct BudgetSpending: Hashable, Sendable {
    /// The account the spending comes out of: the spending estimate's, or your chequing account.
    public var accountID: UUID
    /// The repeating spending estimates the budget stands in for. They stay on Scheduled but aren't forecast.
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

/// A day-to-day plan for the forecast: the category it's set on, those sharing it, and what's to be spent.
struct Plan {
    var id: UUID
    var name: String
    var categories: [UUID]
    var amount: Cents
}

extension ProjectionEngine {
    /// Spending at your pace counts once a week of the month has gone by; before that it says too little.
    static let paceAfterDays = 7

    /// The budget's day-to-day spending for the forecast, or nil when there are no day-to-day plans this month.
    /// `items` are the forecast's items so far. `trim` leaves out this month's spending.
    static func budgetSpending(_ data: AppData, today: Day, through: Day, items: [ProjectedItem], accounts: [UUID: Account],
                               stopsAt: Day?, inflation: Double, trim: Bool) -> (items: [ProjectedItem], summary: BudgetSpending)? {
        let month = today.firstOfMonth
        // Only repeating ones are everyday spending: a one-time estimate, or one on a few set dates, stays in the forecast.
        let estimates = data.rules.filter {
            $0.isEstimate && $0.direction == .expense && $0.schedule.recurrence.perYear != nil
                && $0.runs(on: today, settings: data.settings)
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
        // A plan you've set to nothing for this month (planning less, say) still counts: the budget stays in charge.
        let key = AppData.monthKey(month)
        let setHere = b.allNodes.contains { $0.kind == .dayToDay && $0.category.monthPlans?[key] != nil }
        guard b.dayToDayPlanned > 0 || setHere else { return nil }
        let dayToDay = Set(b.allNodes.filter { $0.kind == .dayToDay }.map(\.id))
        let replaced = estimates.filter { $0.categoryID.map(dayToDay.contains) ?? true }
        let largest = replaced.max { ($0.perMonth(on: today) ?? 0) < ($1.perMonth(on: today) ?? 0) }
        guard let accountID = largest?.accountID ?? data.accounts.first(where: { $0.kind == .chequing })?.id,
              let account = accounts[accountID] else { return nil }

        // Day-to-day spending already scheduled in later months (classes, a membership), by month and category.
        var scheduled: [Day: [UUID: Cents]] = [:]
        for it in rest where it.date > month.lastOfMonth {
            for a in it.allocations {
                guard let c = a.categoryID, dayToDay.contains(c) else { continue }
                scheduled[it.date.firstOfMonth, default: [:]][c, default: 0] += -a.amount
            }
        }
        // This month's plans, with what each has left.
        let envelopes = b.envelopes.filter { $0.planned > 0 }
        let thisMonth = envelopes.map { Plan(id: $0.id, name: $0.node.category.name, categories: $0.categories, amount: max($0.left, 0)) }
        // A later month's plans, worked out for that month the way the Budget does: a day-to-day category with no plan
        // of its own that month shares the one above it.
        func plans(in m: Day) -> [Plan] {
            var out: [Plan] = []
            func walk(_ n: BudgetNode, holder: Int?) {
                var h: Int? = nil
                if n.kind == .dayToDay {
                    let own = data.planned(n.category, in: m)
                    if let holder, own == 0 {
                        out[holder].categories.append(n.id)
                        h = holder
                    } else {
                        out.append(Plan(id: n.id, name: n.category.name, categories: [n.id], amount: own))
                        h = out.count - 1
                    }
                }
                for c in n.children { walk(c, holder: h) }
            }
            for g in b.groups { walk(g, holder: nil) }
            return out.filter { $0.amount > 0 }
        }

        var leftNow = thisMonth
        var extra: Cents = 0
        // When the Budget says you're ahead of pace (or over), the rest of the month is spent at your pace so far,
        // if that's more than the plans have left.
        let pace = BudgetEngine.pace(b, today: today)
        let fast: Bool = switch pace.status { case .fast, .over: true; default: false }
        let elapsed = pace.dayOfMonth, remaining = b.daysInMonth - elapsed
        if fast && elapsed >= paceAfterDays && remaining > 0 {
            let atPace = b.dayToDaySpent * Cents(remaining) / Cents(elapsed)
            extra = max(atPace - leftNow.reduce(0) { $0 + $1.amount } - b.dayToDayScheduled, 0)
        }
        let summary = BudgetSpending(accountID: accountID, replaced: replaced.map(\.id),
                                     estimatePerMonth: replaced.reduce(0) { $0 + ($1.perMonth(on: today) ?? 0) },
                                     plannedThisMonth: b.dayToDayPlanned, leftThisMonth: leftNow.reduce(0) { $0 + $1.amount },
                                     paceExtra: extra)
        if trim { leftNow = []; extra = 0 }

        // Plans a year out and more rise with inflation, so a long forecast isn't stuck at today's prices.
        func rise(_ m: Day) -> Double { pow(1 + inflation, Double(monthsBetween(month, m) / 12)) }
        var out: [ProjectedItem] = []
        // The forecast's last day, or the day before an automatic retirement plan takes over. A month is spread over all
        // its days either way, and the weeks after the cutoff are left off.
        let cutoff = min(through, stopsAt.map { $0.adding(days: -1) } ?? through)
        var m = month
        while m <= cutoff {
            let start = m == month ? today : m, end = m.lastOfMonth
            let monthPlans: [Plan] = m == month ? leftNow : plans(in: m).map { p in
                let planned = Cents((Double(p.amount) * rise(m)).rounded())
                let booked = p.categories.reduce(0) { $0 + (scheduled[m]?[$1] ?? 0) }
                return Plan(id: p.id, name: p.name, categories: p.categories, amount: max(planned - booked, 0))
            }
            let more = m == month ? extra : 0
            // Each plan (and what your pace adds) spread over the weeks on its own, so each adds up to the cent.
            let parts = monthPlans.map(\.amount) + [more]
            if parts.contains(where: { $0 > 0 }) {
                let days = start.days(until: end) + 1
                var spanStart = start
                var given = parts.map { _ in Cents(0) }
                while spanStart <= end {
                    let spanEnd = min(spanStart.adding(days: 6), end)
                    let covered = start.days(until: spanEnd) + 1
                    // Each week's share, dated the first day of the week: spending is counted before it happens.
                    let shares = parts.indices.map { i in
                        let upTo = spanEnd == end ? parts[i] : parts[i] * Cents(covered) / Cents(days)
                        defer { given[i] = upTo }
                        return upTo - given[i]
                    }
                    // An account's balance as of a day doesn't include what's still to be spent that day or after: a
                    // week that starts by then is counted the day after. On the month's last day that's tomorrow, in the
                    // next month.
                    let day = max(spanStart, account.balanceDate.adding(days: 1))
                    if shares.contains(where: { $0 > 0 }) && day <= max(end, today.adding(days: 1)) && day <= cutoff {
                        out.append(item(day, week: spanStart, shares: shares, plans: monthPlans, account: accountID,
                                        thisMonth: m == month))
                    }
                    spanStart = spanEnd.adding(days: 1)
                }
            }
            m = m.adding(months: 1)
        }
        return (out, summary)
    }

    /// One week's spending, a line for each plan, and a last one for what your pace adds.
    private static func item(_ day: Day, week: Day, shares: [Cents], plans: [Plan], account: UUID,
                             thisMonth: Bool) -> ProjectedItem {
        var lines: [LineItem] = []
        for (i, p) in plans.enumerated() where shares[i] > 0 {
            lines.append(LineItem(name: p.name, amount: shares[i], categoryID: p.id))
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
        // The same forecast with nothing more spent day to day this month. If that goes under too, bills do it.
        let months = max(monthsBetween(today.firstOfMonth, end.firstOfMonth) + 1, 1)
        let without = ProjectionEngine.project(data, today: today, months: months, withoutThisMonthsPlan: true)
        guard let free = without.daily[a.id], free.count >= pts.count,
              free.prefix(pts.count).allSatisfy({ $0.balance >= floor }) else { return check(.notFromSpending) }
        if s.paceExtra > 0 { return check(.atPace) }
        let left = s.leftThisMonth
        guard left > 0 else { return check(.notFromSpending) }
        // Planning less takes the balance on each day part of the way to that, in proportion, so the trim is what lifts
        // the worst day to the floor.
        var need: Cents = 0
        for (i, pt) in pts.enumerated() where pt.balance < floor {
            let gain = free[i].balance - pt.balance
            need = max(need, ((floor - pt.balance) * left + gain - 1) / gain)
        }
        // In whole $10s, which is how you'd plan it. Then tried on a copy: planning less can leave your pace to count
        // instead, and only a trim that really keeps the account above its floor is offered: what came off the copy,
        // which is less than was tried when money moved in by covering makes up the rest.
        let b = month(data, projection: p, month: today)
        func fits(_ trim: Cents) -> (ok: Bool, atPace: Bool, cut: Cents) {
            var d = data
            let cut = d.planLess(trim, in: today, envelopes: b.envelopes).reduce(0) { $0 + $1.cut }
            let q = ProjectionEngine.project(d, today: today, months: months)
            let ok = q.daily[a.id].map { $0.prefix(pts.count).allSatisfy { $0.balance >= floor } } ?? false
            return (ok, (q.budgetSpending?.paceExtra ?? 0) > 0, cut)
        }
        for trim in [min((need + 999) / 1_000 * 1_000, left), left] {
            let t = fits(trim)
            if t.ok { return check(.tooMuch(trim: t.cut)) }
            if t.atPace { return check(.atPace) }
        }
        return check(.notFromSpending)
    }
}

extension AppData {
    /// Plans `amount` less day to day for `month` only, taken from each plan in proportion to what can come off it.
    /// Returns each plan's name and what came off it.
    @discardableResult
    public mutating func planLess(_ amount: Cents, in month: Day, envelopes: [BudgetEnvelope]) -> [(name: String, cut: Cents)] {
        // What can come off a plan: what it has left, but only out of the plan you set. What covering moved in stays
        // on top, as it does when you set a plan, so it can't come off.
        let open: [(id: UUID, c: Category, room: Cents)] = envelopes.compactMap { e in
            guard e.left > 0, e.planned > 0, let c = category(e.id) else { return nil }
            let room = min(e.left, basePlan(c, in: month))
            return room > 0 ? (e.id, c, room) : nil
        }
        let total = open.reduce(0) { $0 + $1.room }
        guard amount > 0, total > 0 else { return [] }
        var out: [(name: String, cut: Cents)] = []
        var given: Cents = 0
        for (i, (id, c, room)) in open.enumerated() {
            // Whole dollars, the last one taking what's left so the cuts add up.
            // Never more than is still to come off, so the cuts never add up to more than was asked.
            var cut = i == open.count - 1 ? amount - given : (amount * room / total + 99) / 100 * 100
            cut = min(max(cut, 0), room, amount - given)
            guard cut > 0 else { continue }
            setPlan(id, to: planned(c, in: month) - cut, month: month, onlyThisMonth: true)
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
