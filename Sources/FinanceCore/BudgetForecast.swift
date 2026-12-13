import Foundation

// The budget's day-to-day plan is the forecast's spending plan. Once you've planned day-to-day spending for this
// month, the forecast spends what's left of each plan over the rest of the month, and each later month's plan over
// that month, in place of the spending estimates on Scheduled. While a month's plans come to less than those
// estimates, it spends the rest of the estimate too, as "Not planned yet", and a later month with no plan of its own
// spends the estimates themselves. When you're spending faster than planned this month, it spends at your pace
// instead. So the forecast never looks better than your estimate, or than what you're doing.

/// How the forecast spends day to day when it follows your budget.
public struct BudgetSpending: Hashable, Sendable {
    /// The account the spending comes out of: the one you chose on the Budget, or the app's pick (`spendingAccount`).
    public var accountID: UUID
    /// The repeating spending estimates the budget stands in for. They stay on Scheduled but aren't forecast.
    public var replaced: [UUID]
    /// What those estimates came to, a month.
    public var estimatePerMonth: Cents
    /// This month's day-to-day plans.
    public var plannedThisMonth: Cents
    /// What's left of them (each plan's own, never below nothing), forecast over the rest of the month.
    public var leftThisMonth: Cents
    /// What this month's plans don't cover of the estimates they replace, a month: the estimates less the plans,
    /// never below nothing. Nothing when the month is planned at nothing on purpose.
    public var notPlannedPerMonth: Cents
    /// What's left of that this month, less what's spent or scheduled day to day outside the plans, forecast over the
    /// rest of the month on a line of its own.
    public var notPlannedThisMonth: Cents
    /// More than that, when you're spending faster than planned: what your pace so far adds by the month's end.
    public var paceExtra: Cents
    /// The first month after this one, in the forecast, with no day-to-day plan of its own: it spends the estimates
    /// themselves, as it will once it comes and still has none.
    public var firstMonthWithoutPlans: Day?
    /// Repeating expenses that look like day-to-day spending (a spending estimate, or with no category or a day-to-day
    /// one) but that the forecast counts on top of the plans, and why. Not those you've said to keep
    /// (`RecurringRule.keptWithBudget`).
    public var countedOnTop: [UUID: CountedOnTop] = [:]
    /// This month's day-to-day categories: a spending estimate running today and filed under one, or under none, is one
    /// the plans stand in for.
    public var dayToDayCategories: [UUID] = []
}

/// Why the forecast counts a repeating expense on top of your budget's day-to-day plans, though it looks like
/// day-to-day spending: each part is one of the forecast's own tests (`BudgetEngine.estimatesReplaced`) it fails.
public struct CountedOnTop: Hashable, Sendable {
    /// Not ticked as a spending estimate, so it's forecast as a real payment.
    public var notAnEstimate = false
    /// A spending estimate filed under a category that isn't day to day: the category, and its kind in the Budget
    /// (nil when the Budget doesn't show it, an income category say).
    public var filedUnder: UUID? = nil
    public var filedUnderName = ""
    public var filedUnderKind: BudgetKind? = nil
    /// Starts after today. Only spending that's running today is replaced.
    public var startsOn: Day? = nil
    /// Filed under a day-to-day plan, the forecast spends it out of that plan first, so it's on top only for what's
    /// more than the plan. It's here only when it comes to more than the plan by itself: the plan's name and amount.
    public var planName: String? = nil
    public var planned: Cents = 0

    public init() {}

    /// Each reason in plain words, in the order the forecast asks.
    public func reasons(today: Day) -> [String] {
        var out: [String] = []
        if filedUnder != nil {
            let kind = switch filedUnderKind { case .fixed: "a bill"; case .setAside: "set aside"; default: "not day to day" }
            out.append("filed under \(filedUnderName), \(kind)")
        }
        if notAnEstimate { out.append("not marked as an estimate") }
        if let planName { out.append("more than the \(Money.format(planned, decimals: false)) plan for \(planName)") }
        if let d = startsOn {
            out.append("starts \(Day.monthNames[d.month - 1]) \(d.day)" + (d.year == today.year ? "" : ", \(d.year)"))
        }
        return out
    }

    /// "Counted on top of your budget: filed under Phone, a bill".
    public func text(today: Day) -> String {
        "Counted on top of your budget: " + reasons(today: today).joined(separator: ", and ")
    }

    /// Letting the budget plan it needs a day-to-day category to file it under.
    public var needsCategory: Bool { filedUnder != nil }
}

/// A day-to-day plan for the forecast: the category it's set on, those sharing it, and what's to be spent.
struct Plan {
    var id: UUID
    var name: String
    var categories: [UUID]
    var amount: Cents
}

extension BudgetEngine {
    /// The repeating spending estimates on Scheduled that are running `today`: the everyday spending they stand for.
    /// A one-time estimate, or one on a few set dates, isn't everyday spending.
    static func repeatingEstimates(_ data: AppData, today: Day) -> [RecurringRule] {
        data.rules.filter {
            $0.isEstimate && $0.direction == .expense && $0.schedule.recurrence.perYear != nil
                && $0.runs(on: today, settings: data.settings)
        }
    }

    /// The accounts the budget's day-to-day spending can come out of: money on hand, or a credit card. Not a locked-in
    /// account (a LIRA), which refuses withdrawals.
    public static func canSpendFrom(_ a: Account) -> Bool {
        (a.kind.isCash || a.kind == .creditCard) && a.registration?.isLockedIn != true
    }

    /// The account the forecast takes the budget's day-to-day spending from: the one you chose, while it's still
    /// there. Otherwise the app picks: the account on the largest spending estimate the budget replaces (`replaced`),
    /// or your first chequing account.
    public static func spendingAccount(_ data: AppData, replaced: [RecurringRule], today: Day) -> UUID? {
        if let chosen = data.account(data.settings.budgetAccountID), canSpendFrom(chosen) { return chosen.id }
        let largest = replaced.max { ($0.perMonth(on: today) ?? 0) < ($1.perMonth(on: today) ?? 0) }
        return largest?.accountID ?? data.accounts.first(where: { $0.kind == .chequing })?.id
    }

    /// The account the forecast takes the budget's day-to-day spending from: `p`'s, or, when it doesn't follow the
    /// budget yet, as `spendingAccount(_:replaced:today:)` with the estimates this month's plans would replace.
    public static func spendingAccount(_ data: AppData, projection p: Projection) -> UUID? {
        // The forecast's own, when it follows the budget: the month it chose from leaves the estimates out.
        if let s = p.budgetSpending { return s.accountID }
        let b = month(data, projection: p, month: p.today)
        return spendingAccount(data, replaced: estimatesReplaced(data, budget: b, today: p.today), today: p.today)
    }

    /// The spending estimates the day-to-day plans in `b` stand in for in the forecast: repeating ones with no
    /// category, or a day-to-day one. Estimates under Bills or Set aside, and one-time ones, are forecast on top.
    public static func estimatesReplaced(_ data: AppData, budget b: BudgetMonth, today: Day) -> [RecurringRule] {
        let dayToDay = Set(b.allNodes.filter { $0.kind == .dayToDay }.map(\.id))
        return repeatingEstimates(data, today: today).filter { $0.categoryID.map(dayToDay.contains) ?? true }
    }

    /// The repeating expenses in the forecast's `items` that look like day-to-day spending (a spending estimate, or with
    /// no category or a day-to-day one) but aren't among the estimates the plans in `b` replace, and why. One filed
    /// under a day-to-day plan is spent out of that plan first, so it's here only when it comes to more than the plan.
    static func countedOnTop(_ data: AppData, items: [ProjectedItem], budget b: BudgetMonth, replaced: Set<UUID>,
                             today: Day) -> [UUID: CountedOnTop] {
        let nodes = Dictionary(b.allNodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let plans = b.envelopes.filter { $0.planned > 0 }
        var byRule: [UUID: [ProjectedItem]] = [:]
        for it in items { if case .rule(let r) = it.source { byRule[r, default: []].append(it) } }
        var out: [UUID: CountedOnTop] = [:]
        for r in data.rules where r.direction == .expense && r.schedule.recurrence.perYear != nil && r.keptWithBudget != true
            && !replaced.contains(r.id) {
            guard let its = byRule[r.id], !its.isEmpty else { continue }
            // One that has ended, with a last payment moved past today, has nothing left for the budget to plan.
            guard r.runs(on: today, settings: data.settings) || r.schedule.start > today else { continue }
            let dayToDay = r.categoryID.map { nodes[$0]?.kind == .dayToDay } ?? true
            guard r.isEstimate || dayToDay else { continue }
            // A bill with no category of its own whose lines are all filed under categories that aren't day to day (a
            // breakdown under Phone, say) is a bill to the Budget.
            if !r.isEstimate, r.categoryID == nil, its.allSatisfy({ $0.allocations.allSatisfy { a in
                a.categoryID.map { nodes[$0].map { $0.kind != .dayToDay } ?? true } ?? false } }) { continue }
            var why = CountedOnTop()
            why.notAnEstimate = !r.isEstimate
            if !dayToDay, let c = r.categoryID {
                why.filedUnder = c
                why.filedUnderName = data.categories.first { $0.id == c }?.name ?? ""
                why.filedUnderKind = nodes[c]?.kind
            }
            if r.schedule.start > today { why.startsOn = r.schedule.start }
            if dayToDay, let c = r.categoryID, let plan = plans.first(where: { $0.categories.contains(c) }) {
                guard (r.perMonth(on: today) ?? 0) > plan.planned else { continue }
                why.planName = plan.node.category.name
                why.planned = plan.planned
            }
            out[r.id] = why
        }
        return out
    }
}

extension AppData {
    /// Lets the budget's day-to-day plans stand in for a repeating expense they're counted on top of (`why`, from
    /// `BudgetSpending.countedOnTop`): ticks it as a spending estimate, starts it today, and files it under `category`,
    /// a day-to-day one, as each reason needs. Returns what changed, in plain words, or nil when it isn't there.
    @discardableResult
    public mutating func letBudgetPlan(_ id: UUID, _ why: CountedOnTop, today: Day, category: UUID? = nil) -> [String]? {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return nil }
        var done: [String] = []
        if why.notAnEstimate {
            rules[i].isEstimate = true
            done.append("it's marked as a spending estimate")
        }
        if why.needsCategory, let category, let name = categories.first(where: { $0.id == category })?.name {
            rules[i].categoryID = category
            done.append("it's filed under \(name)")
        }
        if let d = why.startsOn, d > today {
            rules[i].schedule.start = today
            done.append("it starts today instead of \(d.medium)")
        }
        return done
    }
}

extension ProjectionEngine {
    /// Spending at your pace counts once a week of the month has gone by; before that it says too little.
    static let paceAfterDays = 7

    /// The budget's day-to-day spending for the forecast, or nil when there are no day-to-day plans this month.
    /// `items` are the forecast's items so far. `trim` leaves out this month's spending. `keep` is the months with no
    /// plan of their own, where the replaced estimates stay in the forecast.
    static func budgetSpending(_ data: AppData, today: Day, through: Day, items: [ProjectedItem], accounts: [UUID: Account],
                               inflation: Double, trim: Bool) -> (items: [ProjectedItem], summary: BudgetSpending, keep: Set<Day>)? {
        let month = today.firstOfMonth
        // Only repeating ones are everyday spending: a one-time estimate, or one on a few set dates, stays in the forecast.
        let estimates = BudgetEngine.repeatingEstimates(data, today: today)
        let estimateIDs = Set(estimates.map(\.id))
        func isEstimate(_ it: ProjectedItem) -> Bool {
            if case .rule(let r) = it.source { estimateIDs.contains(r) } else { false }
        }
        // The month as the budget sees it, without the estimates (one filed under a day-to-day category would
        // otherwise count as already scheduled).
        let rest = items.filter { !isEstimate($0) }
        let b = BudgetEngine.month(data, projection: Projection(today: today, through: through, items: rest, daily: [:]),
                                   month: month, passingOn: false)
        // A plan you've set to nothing for a month (planning less, say) still counts: the budget stays in charge, and
        // a month planned at nothing on purpose spends nothing.
        func setOnPurpose(_ m: Day) -> Bool {
            let key = AppData.monthKey(m)
            return b.allNodes.contains { $0.kind == .dayToDay && $0.category.monthPlans?[key] != nil }
        }
        guard b.dayToDayPlanned > 0 || setOnPurpose(month) else { return nil }
        let dayToDay = Set(b.allNodes.filter { $0.kind == .dayToDay }.map(\.id))
        let replaced = BudgetEngine.estimatesReplaced(data, budget: b, today: today)
        // What an estimate comes to a month on a day, grown as it's set to rise, as the forecast grows its payments.
        func perMonth(_ r: RecurringRule, on d: Day) -> Cents {
            Cents((Double(r.perMonth(on: d) ?? 0) * (r.rises?.factor(on: d, inflation: inflation) ?? 1)).rounded())
        }
        // What the replaced estimates come to in a month, while they're running.
        func estimate(in m: Day) -> Cents {
            replaced.filter { $0.runs(on: m, settings: data.settings) }.reduce(0) { $0 + perMonth($1, on: m) }
        }
        guard let accountID = BudgetEngine.spendingAccount(data, replaced: replaced, today: today),
              let account = accounts[accountID] else { return nil }

        // Day-to-day spending already scheduled in later months (classes, a membership), by month and category, and
        // in all, counting payments with no category, as the Budget does. Money moved into savings isn't spending.
        let scope = BudgetScope(data)
        var scheduled: [Day: [UUID: Cents]] = [:]
        var scheduledAll: [Day: Cents] = [:]
        for it in rest where it.date > month.lastOfMonth && scope.savingsTransfer(it) == nil {
            for a in it.allocations {
                guard let c = a.categoryID else {
                    if case .rule = it.source, !it.isTransfer && a.amount < 0 { scheduledAll[it.date.firstOfMonth, default: 0] += -a.amount }
                    continue
                }
                guard dayToDay.contains(c) else { continue }
                scheduled[it.date.firstOfMonth, default: [:]][c, default: 0] += -a.amount
                scheduledAll[it.date.firstOfMonth, default: 0] += -a.amount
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
                    // As on the Budget, a month planned at $0 on purpose isn't shared (`BudgetNode.isPlanned`).
                    let onPurpose = data.basePlan(n.category, in: m) != 0 || n.category.monthPlans?[AppData.monthKey(m)] != nil
                    if let holder, own == 0, !onPurpose {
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
        let estimatePerMonth = replaced.reduce(0) { $0 + perMonth($1, on: today) }
        // What the plans don't cover of the estimates yet. Spending outside the plans this month, so far and still
        // scheduled, comes out of it, so the month comes to the estimate.
        let notPlanned = b.dayToDayPlanned > 0 ? max(estimatePerMonth - b.dayToDayPlanned, 0) : 0
        let inPlans = envelopes.reduce(0) { $0 + min(max($1.spent + $1.scheduled, 0), $1.planned) }
        let outside = max(b.dayToDaySpent + b.dayToDayScheduled - inPlans, 0)
        var notPlannedNow = max(notPlanned - outside, 0)
        var extra: Cents = 0
        // When the Budget says you're ahead of pace (or over), the rest of the month is spent at your pace so far,
        // if that's more than the forecast spends already.
        let pace = BudgetEngine.pace(b, today: today)
        let fast: Bool = switch pace.status { case .fast, .over: true; default: false }
        let elapsed = pace.dayOfMonth, remaining = b.daysInMonth - elapsed
        if fast && elapsed >= paceAfterDays && remaining > 0 {
            let atPace = b.dayToDaySpent * Cents(remaining) / Cents(elapsed)
            extra = max(atPace - leftNow.reduce(0) { $0 + $1.amount } - notPlannedNow - b.dayToDayScheduled, 0)
        }
        var summary = BudgetSpending(accountID: accountID, replaced: replaced.map(\.id), estimatePerMonth: estimatePerMonth,
                                     plannedThisMonth: b.dayToDayPlanned, leftThisMonth: leftNow.reduce(0) { $0 + $1.amount },
                                     notPlannedPerMonth: notPlanned, notPlannedThisMonth: notPlannedNow, paceExtra: extra)
        summary.countedOnTop = BudgetEngine.countedOnTop(data, items: items, budget: b, replaced: Set(replaced.map(\.id)),
                                                         today: today)
        summary.dayToDayCategories = b.allNodes.filter { $0.kind == .dayToDay }.map(\.id)
        if trim { leftNow = []; notPlannedNow = 0; extra = 0 }

        // Plans a year out and more rise with inflation, so a long forecast isn't stuck at today's prices.
        func rise(_ m: Day) -> Double { pow(1 + inflation, Double(monthsBetween(month, m) / 12)) }
        var out: [ProjectedItem] = []
        var keep = Set<Day>()
        // A month is spread over all its days either way, and the weeks after the forecast's last day are left off.
        var m = month
        while m <= through {
            let start = m == month ? today : m, end = m.lastOfMonth
            var monthPlans = leftNow
            var gap = notPlannedNow
            if m != month {
                let own = plans(in: m)
                let planned = own.reduce(0) { $0 + $1.amount }
                // No plan of its own: the month spends the estimates themselves.
                if planned == 0 && !setOnPurpose(m) {
                    keep.insert(m)
                    if summary.firstMonthWithoutPlans == nil { summary.firstMonthWithoutPlans = m }
                    m = m.adding(months: 1)
                    continue
                }
                var inPlans: Cents = 0, risen: Cents = 0
                monthPlans = own.map { p in
                    let planned = Cents((Double(p.amount) * rise(m)).rounded())
                    let booked = p.categories.reduce(0) { $0 + (scheduled[m]?[$1] ?? 0) }
                    inPlans += min(booked, planned)
                    risen += planned
                    return Plan(id: p.id, name: p.name, categories: p.categories, amount: max(planned - booked, 0))
                }
                // What the plans don't cover of the estimates (each grown as it's set to rise, the plans with
                // inflation), less what's scheduled day to day outside the plans.
                let short = planned > 0 ? max(estimate(in: m) - risen, 0) : 0
                gap = max(short - max((scheduledAll[m] ?? 0) - inPlans, 0), 0)
            }
            let more = m == month ? extra : 0
            // Each plan, what's not planned yet and what your pace adds, spread over the weeks on its own, so each adds
            // up to the cent.
            let parts = monthPlans.map(\.amount) + [gap, more]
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
                    if shares.contains(where: { $0 > 0 }) && day <= max(end, today.adding(days: 1)) && day <= through {
                        out.append(item(day, week: spanStart, shares: shares, plans: monthPlans, account: accountID,
                                        thisMonth: m == month, notPlanned: gap > 0))
                    }
                    spanStart = spanEnd.adding(days: 1)
                }
            }
            m = m.adding(months: 1)
        }
        return (out, summary, keep)
    }

    /// One week's spending: a line for each plan, then what's not planned yet, then what your pace adds.
    private static func item(_ day: Day, week: Day, shares: [Cents], plans: [Plan], account: UUID,
                             thisMonth: Bool, notPlanned: Bool) -> ProjectedItem {
        var lines: [LineItem] = []
        for (i, p) in plans.enumerated() where shares[i] > 0 {
            lines.append(LineItem(name: p.name, amount: shares[i], categoryID: p.id))
        }
        let gap = shares[plans.count], more = shares[plans.count + 1]
        if gap > 0 { lines.append(LineItem(name: "Not planned yet", amount: gap)) }
        if more > 0 { lines.append(LineItem(name: "More, at the pace you're spending", amount: more)) }
        let amount = shares.reduce(0, +)
        let what = switch (thisMonth, notPlanned) {
        case (true, false): "What's left of your budget this month"
        case (true, true): "What's left of your budget and estimate this month"
        case (false, false): "Your budget's plan"
        case (false, true): "Your budget's plan and the rest of your estimate"
        }
        return ProjectedItem(id: "budget|\(week)", date: day, nominal: week, name: "Budget: day to day",
                             detail: what + ", spread over the weeks",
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
        /// What your plans don't cover of your spending estimate takes it below. Planning less can't help: what comes
        /// off a plan is still counted as not planned yet, until the estimate is lowered.
        case notPlannedYet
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
        // What's not planned yet doesn't come off by planning less. Taking every plan to nothing would plan the month
        // at nothing, which drops it too, but offering that as "$20 too much" would hide the estimate, not plan it.
        if s.notPlannedThisMonth > 0 { return check(.notPlannedYet) }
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
        // Planning less than your spending estimate doesn't help either: the rest of it is counted as not planned yet.
        func fits(_ trim: Cents) -> (ok: Bool, atPace: Bool, notPlanned: Bool, cut: Cents) {
            var d = data
            let cut = d.planLess(trim, in: today, envelopes: b.envelopes).reduce(0) { $0 + $1.cut }
            let q = ProjectionEngine.project(d, today: today, months: months)
            let ok = q.daily[a.id].map { $0.prefix(pts.count).allSatisfy { $0.balance >= floor } } ?? false
            return (ok, (q.budgetSpending?.paceExtra ?? 0) > 0, (q.budgetSpending?.notPlannedThisMonth ?? 0) > 0, cut)
        }
        for trim in [min((need + 999) / 1_000 * 1_000, left), left] {
            let t = fits(trim)
            if t.ok { return check(.tooMuch(trim: t.cut)) }
            if t.atPace { return check(.atPace) }
            if t.notPlanned { return check(.notPlannedYet) }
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
