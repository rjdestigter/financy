import Foundation

/// Overspending you covered and months you closed on the Budget screen. Each is a set of adjustments that add up to
/// nothing: money moves between categories and months. A plan set over covering adds one alone (`isMakeUp`).
public struct BudgetBook: Codable, Hashable, Sendable {
    public var adjustments: [BudgetAdjustment] = []
    /// Months whose leftover (or overspending) you've decided what to do with.
    public var closed: [ClosedMonth] = []

    public init(adjustments: [BudgetAdjustment] = [], closed: [ClosedMonth] = []) {
        self.adjustments = adjustments; self.closed = closed
    }

    public func closing(_ month: Day) -> ClosedMonth? { closed.first { $0.month == month.firstOfMonth } }

    public func total(_ target: BudgetAdjustment.Target, in month: Day) -> Cents {
        let m = month.firstOfMonth
        return adjustments.reduce(0) { $0 + ($1.target == target && $1.month == m ? $1.amount : 0) }
    }

    /// What covering and closing moved, leaving out what a plan set over covering made up for it.
    public func moved(_ target: BudgetAdjustment.Target, in month: Day) -> Cents {
        let m = month.firstOfMonth, makeUps = self.makeUps
        return adjustments.reduce(0) { $0 + ($1.target == target && $1.month == m && !makeUps.contains($1.id) ? $1.amount : 0) }
    }

    /// Whether the two books add up to the same in every month, whichever adjustments make that up.
    public func sameTotals(as other: BudgetBook?) -> Bool {
        struct Key: Hashable { let target: BudgetAdjustment.Target, month: Day }
        func totals(_ b: BudgetBook?) -> [Key: Cents] {
            Dictionary((b?.adjustments ?? []).map { (Key(target: $0.target, month: $0.month), $0.amount) }, uniquingKeysWith: +)
                .filter { $0.value != 0 }
        }
        return totals(self) == totals(other)
    }

    /// The adjustments `setPlan` adds to make up for covering: the only ones made alone, not in a pair.
    var makeUps: Set<UUID> {
        Set(Dictionary(grouping: adjustments, by: \.action).values.compactMap { $0.count == 1 ? $0[0].id : nil })
    }
}

/// A month you closed: what was left (negative: overspent) before it moved, and where it went, in words.
public struct ClosedMonth: Codable, Hashable, Sendable {
    public var month: Day
    public var leftover: Cents
    public var destination: String
    public init(month: Day, leftover: Cents, destination: String) {
        self.month = month.firstOfMonth; self.leftover = leftover; self.destination = destination
    }
}

public struct BudgetAdjustment: Codable, Hashable, Sendable, Identifiable {
    public enum Target: Codable, Hashable, Sendable {
        /// A category's plan for the month.
        case plan(UUID)
        /// The month's day-to-day money as a whole (yours to spend).
        case room
        /// A pot's balance, as if that much more had been set aside that month.
        case pot(UUID)
    }
    public var id: UUID
    /// The adjustments made together, by one cover or one month's close.
    public var action: UUID
    public var month: Day
    public var target: Target
    public var amount: Cents

    public init(action: UUID, month: Day, target: Target, amount: Cents) {
        id = UUID(); self.action = action; self.month = month.firstOfMonth; self.target = target; self.amount = amount
    }
}

/// Where the money comes from to cover a category that's gone over.
public enum CoverSource: Hashable, Sendable {
    /// Another category with room left this month.
    case category(UUID)
    /// The same category's plan next month.
    case nextMonth
}

/// Where a month's leftover goes when you close it, or what covers its overspending.
public enum CloseDestination: Hashable, Sendable {
    /// Into a pot (leftover only).
    case pot(UUID)
    /// Into, or out of, a category's plan next month: the first month after it that isn't closed.
    case category(UUID)
    /// Into, or out of, next month's day-to-day money: the first month after it that isn't closed.
    case nextMonth
}

extension AppData {
    public func isClosed(_ month: Day) -> Bool { budgetBook?.closing(month) != nil }

    /// The first month after `month` that isn't closed: where what moves on from a closed month ends up.
    public func firstOpenMonth(after month: Day) -> Day {
        var m = month.firstOfMonth.adding(months: 1)
        while isClosed(m) { m = m.adding(months: 1) }
        return m
    }

    private mutating func record(_ adjustments: [BudgetAdjustment], closing: ClosedMonth? = nil) {
        var book = budgetBook ?? BudgetBook()
        book.adjustments += adjustments
        if let closing, book.closing(closing.month) == nil { book.closed.append(closing) }
        budgetBook = book
    }

    /// Moves `amount` into `category`'s plan for `month`, from another category's plan that month or from the same
    /// category next month (which takes the money from next month's day-to-day as well).
    public mutating func cover(_ category: UUID, amount: Cents, in month: Day, from source: CoverSource) {
        guard amount > 0 else { return }
        let a = UUID(), m = month.firstOfMonth, next = m.adding(months: 1)
        switch source {
        case .category(let other):
            record([BudgetAdjustment(action: a, month: m, target: .plan(category), amount: amount),
                    BudgetAdjustment(action: a, month: m, target: .plan(other), amount: -amount)])
        case .nextMonth:
            record([BudgetAdjustment(action: a, month: m, target: .plan(category), amount: amount),
                    BudgetAdjustment(action: a, month: m, target: .room, amount: amount),
                    BudgetAdjustment(action: a, month: next, target: .plan(category), amount: -amount),
                    BudgetAdjustment(action: a, month: next, target: .room, amount: -amount)])
        }
    }

    /// Closes a month: its leftover (positive) or overspending (negative) leaves it, so it ends on plan, and goes to
    /// a pot, a category's plan next month, or next month's day-to-day money. `label` says where, in words. "Next
    /// month" is the first month after it that isn't closed, so money closed out of order still reaches a month you
    /// can spend from (#230).
    public mutating func closeMonth(_ month: Day, leftover: Cents, to destination: CloseDestination, label: String) {
        let a = UUID(), m = month.firstOfMonth, next = firstOpenMonth(after: m)
        let closing = ClosedMonth(month: m, leftover: leftover, destination: label)
        guard leftover != 0 else { record([], closing: closing); return }
        var adj = [BudgetAdjustment(action: a, month: m, target: .room, amount: -leftover)]
        switch destination {
        case .pot(let c):
            adj.append(BudgetAdjustment(action: a, month: m, target: .pot(c), amount: leftover))
        case .category(let c):
            adj.append(BudgetAdjustment(action: a, month: next, target: .room, amount: leftover))
            adj.append(BudgetAdjustment(action: a, month: next, target: .plan(c), amount: leftover))
        case .nextMonth:
            adj.append(BudgetAdjustment(action: a, month: next, target: .room, amount: leftover))
        }
        record(adj, closing: closing)
    }

    /// Sets a category's plan: from `month` on (its monthly budget), or for that month only. Months before it keep
    /// the plan they had.
    public mutating func setPlan(_ category: UUID, to amount: Cents, month: Day, onlyThisMonth: Bool) {
        // What covering moved in or out of this month stays on top of it, so the month shows the amount you set.
        // Made up already: the new plan makes it up afresh, here and in the months it replaces.
        dropPlanMakeUps(category, from: month, onlyThisMonth: onlyThisMonth)
        let moved = budgetBook?.total(.plan(category), in: month) ?? 0
        let base = max(amount - moved, 0)
        guard !onlyThisMonth, moved != 0, self.category(category) != nil else {
            return setBasePlan(category, to: base, month: month, onlyThisMonth: onlyThisMonth)
        }
        // From this month on the plan is the amount itself, so every month, past ones too, is placed by it.
        // The book makes up what covering moved this month.
        setBasePlan(category, to: amount, month: month, onlyThisMonth: false)
        if base != amount {
            record([BudgetAdjustment(action: UUID(), month: month.firstOfMonth, target: .plan(category), amount: base - amount)])
        }
    }

    /// Takes out what `setPlan` made up for covering, from `month` on (or in it alone): a plan set then replaces the
    /// plans it was made for, and covering goes back on top. A later month with a plan of its own keeps its make-up.
    private mutating func dropPlanMakeUps(_ category: UUID, from month: Day, onlyThisMonth: Bool = false) {
        guard var book = budgetBook else { return }
        let m = month.firstOfMonth, makeUps = book.makeUps, own = self.category(category)?.monthPlans ?? [:]
        book.adjustments.removeAll {
            guard $0.target == .plan(category), makeUps.contains($0.id) else { return false }
            return $0.month == m || (!onlyThisMonth && $0.month > m && own[AppData.monthKey($0.month)] == nil)
        }
        budgetBook = book
    }

    /// Settings › Categories' Monthly budget: the plan you set for a category, from this month on, the way the Budget
    /// sets it. Months before keep their plans, and a day-to-day category stays day to day.
    public mutating func setMonthlyBudget(_ category: UUID, to base: Cents, today: Day) {
        setBasePlan(category, to: max(base, 0), month: today.firstOfMonth, onlyThisMonth: false)
    }

    /// Sets the plan you set for a category, before covering.
    public mutating func setBasePlan(_ category: UUID, to base: Cents, month: Day, onlyThisMonth: Bool) {
        guard let i = categories.firstIndex(where: { $0.id == category }) else { return }
        let key = AppData.monthKey(month)
        var c = categories[i]
        if onlyThisMonth {
            var plans = c.monthPlans ?? [:]
            plans[key] = base
            c.monthPlans = plans
        } else {
            dropPlanMakeUps(category, from: month)
            // The plan in place before this month is kept for the months before it.
            var history = (c.planHistory ?? [:]).filter { $0.key < key }
            if let since = c.planSince {
                if since < key { history[since] = c.monthlyBudget }
            } else if c.monthlyBudget != base {
                history[Category.fromTheStart] = c.monthlyBudget
            }
            c.planHistory = history.isEmpty ? nil : history
            c.planSince = history.isEmpty ? nil : key
            c.monthlyBudget = base
            // A month planned on its own keeps its plan; this month follows the new one.
            c.monthPlans?[key] = nil
            if c.monthPlans?.isEmpty == true { c.monthPlans = nil }
        }
        let old = categories[i]
        categories[i] = c
        if !onlyThisMonth { keepDayToDay(old, at: i, month: month) }
    }

    /// Where the Budget shows a category is worked out from its plan when you haven't put it somewhere yourself, so
    /// lowering a day-to-day plan until a class or membership in it makes up most of it would move it to Bills and
    /// fixed. A plan set on a day-to-day category keeps it there instead, from that month on, so closed months stay
    /// as they were; "Where Financy puts it" undoes that.
    private mutating func keepDayToDay(_ old: Category, at i: Int, month: Day) {
        // Kept from a later month already: a plan from an earlier one keeps it from then. One you moved stays as it is.
        if let since = old.budgetKindSince, AppData.monthKey(month) < since { categories[i].budgetKindSince = AppData.monthKey(month) }
        guard old.budgetKind == nil else { return }
        let auto = autoPlan(of: old.id) != nil
        let scheduled = regularMonthly(around: month)[old.id] ?? 0
        if budgetKind(old, auto: auto, regularMonthly: scheduled) == .dayToDay
            && budgetKind(categories[i], auto: auto, regularMonthly: scheduled) != .dayToDay {
            categories[i].budgetKind = .dayToDay
            categories[i].budgetKindSince = AppData.monthKey(month)
        }
    }

    /// Whether covering or closing a month refers to this category, so it can't be deleted.
    public func budgetMentions(_ category: UUID) -> Bool {
        budgetBook?.adjustments.contains { $0.target == .plan(category) || $0.target == .pot(category) } ?? false
    }

    /// After merging categories: what covering and closing moved to or from `from` now belongs to `into`.
    mutating func moveBudgetBook(from: UUID, into: UUID) {
        guard var book = budgetBook else { return }
        for i in book.adjustments.indices {
            switch book.adjustments[i].target {
            case .plan(from): book.adjustments[i].target = .plan(into)
            case .pot(from): book.adjustments[i].target = .pot(into)
            default: break
            }
        }
        budgetBook = book
    }

    /// Moves a category to another part of the Budget screen, or back to where the app would put it (`nil`).
    public mutating func setBudgetKind(_ category: UUID, _ kind: BudgetKind?) {
        guard let i = categories.firstIndex(where: { $0.id == category }) else { return }
        categories[i].budgetKind = kind
        categories[i].budgetKindSince = nil
    }

    /// Files a transaction under a category from the Budget screen.
    public mutating func file(_ transaction: UUID, under category: UUID) {
        guard let i = transactions.firstIndex(where: { $0.id == transaction }) else { return }
        transactions[i].categoryID = category
        transactions[i].needsReview = false
    }
}

// MARK: - Clearing the budget

extension AppData {
    /// Sets a category's plan from `month` on, in place of every plan it had from then, months planned on their own
    /// included. Months before it keep theirs.
    public mutating func replacePlans(_ category: UUID, with base: Cents, from month: Day) {
        setBasePlan(category, to: max(base, 0), month: month, onlyThisMonth: false)
        guard let i = categories.firstIndex(where: { $0.id == category }) else { return }
        let key = AppData.monthKey(month)
        let earlier = (categories[i].monthPlans ?? [:]).filter { $0.key < key }
        categories[i].monthPlans = earlier.isEmpty ? nil : earlier
    }

    /// "Remove from budget": a category's plan goes to nothing from `month` on, months planned on their own included,
    /// the way Build and "Clear my budget" plan. Months before keep theirs. With no plan above it to share, the Budget
    /// then lists it under "Not in your budget"; a day-to-day category stays day to day.
    public mutating func removeFromBudget(_ category: UUID, from month: Day) {
        replacePlans(category, with: 0, from: month.firstOfMonth)
    }

    /// The categories the Budget shows as day to day in `month`, archived ones included.
    func dayToDayCategoryIDs(in month: Day) -> [UUID] {
        let auto = billCategories.union(mortgageCategories).union(payrollCategories)
        let regular = regularMonthly(around: month.firstOfMonth)
        return categories.filter {
            !$0.isIncome && budgetKind($0, auto: auto.contains($0.id), regularMonthly: regular[$0.id] ?? 0) == .dayToDay
        }.map(\.id)
    }

    /// Whether a category has a plan of its own for `month` or a later month. A month planned at nothing on its own
    /// counts: it keeps the budget in charge of the forecast.
    func hasPlan(_ c: Category, from month: Day) -> Bool {
        let key = AppData.monthKey(month)
        if c.monthlyBudget != 0 || (c.monthPlans ?? [:]).keys.contains(where: { $0 >= key }) { return true }
        // Months before `planSince` follow the plan that was in place then.
        guard let since = c.planSince, since > key else { return false }
        return basePlan(c, in: month) != 0 || (c.planHistory ?? [:]).contains { $0.key > key && $0.key < since && $0.value != 0 }
    }

    /// The day-to-day categories "Clear my budget" would clear from `month` on: those with a plan then or later.
    public func dayToDayPlans(from month: Day) -> [UUID] {
        let m = month.firstOfMonth
        return dayToDayCategoryIDs(in: m).filter { id in category(id).map { hasPlan($0, from: m) } ?? false }
    }

    /// "Clear my budget": every day-to-day plan goes to nothing from `month` on, months planned on their own included,
    /// so the forecast goes back to the spending estimates on Scheduled. Months before keep their plans. Categories,
    /// transactions, scheduled items, bills, money set aside, what covering and closing moved and the account spending
    /// comes from stay as they are. A category that a regular payment would otherwise move to Bills and fixed once its
    /// plan is nothing stays day to day, as when you set its plan to nothing yourself. Returns the categories cleared.
    @discardableResult public mutating func clearDayToDayPlans(from month: Day) -> [UUID] {
        let m = month.firstOfMonth
        let ids = dayToDayPlans(from: m)
        for id in ids { replacePlans(id, with: 0, from: m) }
        return ids
    }
}

/// What the forecast spends day to day once the day-to-day plans are cleared, for "Clear my budget" to say first.
public enum AfterClearing: Hashable, Sendable {
    /// Still the budget: what covering and closing moved into this month's plans stays on them, this much.
    case stillPlanned(Cents)
    /// The spending estimates the plans stood in for, this much a month.
    case estimates(Cents)
    /// Nothing: no spending estimate with no category or a day-to-day one is running, so the forecast has no
    /// day-to-day spending and looks better than it should.
    case nothing
}

extension BudgetEngine {
    /// What the spending estimates on Scheduled that the day-to-day plans stand in for come to in `month`: what Cash
    /// flow spends day to day until that month's plans add up to it. A later month counts the ones running then (#333).
    public static func spendingEstimate(_ data: AppData, projection p: Projection, budget b: BudgetMonth, today: Day,
                                        in month: Day) -> Cents {
        let ids = p.budgetSpending.map { Set($0.replaced) }
        let replaced = ids.map { ids in data.rules.filter { ids.contains($0.id) } } ?? estimatesReplaced(data, budget: b, today: today)
        guard month.firstOfMonth > today.firstOfMonth else {
            if let s = p.budgetSpending { return s.estimatePerMonth }
            return replaced.reduce(0) { $0 + ($1.perMonth(on: today) ?? 0) }
        }
        return estimate(data, replaced: replaced, in: month.firstOfMonth, inflation: data.inflationRate)
    }

    /// What an estimate comes to a month on `d`, grown as it's set to rise, as the forecast grows its payments.
    static func grownPerMonth(_ r: RecurringRule, on d: Day, inflation: Double) -> Cents {
        Cents((Double(r.perMonth(on: d) ?? 0) * (r.rises?.factor(on: d, inflation: inflation) ?? 1)).rounded())
    }

    /// What `replaced` estimates come to in the month starting `m`: only the ones still running then, each grown.
    static func estimate(_ data: AppData, replaced: [RecurringRule], in m: Day, inflation: Double) -> Cents {
        replaced.filter { $0.runs(on: m, settings: data.settings) }.reduce(0) { $0 + grownPerMonth($1, on: m, inflation: inflation) }
    }

    /// The spending estimate Cash flow still spends after `category`'s day-to-day plan goes from `current` to `amount`
    /// in `b`'s month: while the plans come to less than it, the forecast spends the estimate. Nil when it doesn't.
    public static func estimateStillSpent(_ data: AppData, projection p: Projection, budget b: BudgetMonth, today: Day,
                                          category: UUID, from current: Cents, to amount: Cents, onlyThisMonth: Bool) -> Cents? {
        guard b.month >= today.firstOfMonth else { return nil }
        let estimate = spendingEstimate(data, projection: p, budget: b, today: today, in: b.month)
        let after = b.dayToDayPlanned - current + amount
        // A month planned at nothing on purpose spends nothing in the forecast, not the estimate.
        let key = AppData.monthKey(b.month)
        let onPurpose = after == 0 && (onlyThisMonth || b.allNodes.contains {
            $0.kind == .dayToDay && $0.id != category && $0.category.monthPlans?[key] != nil
        })
        return estimate > 0 && after < estimate && !onPurpose ? estimate : nil
    }

    /// What the forecast spends day to day with `cleared`, data whose day-to-day plans `clearDayToDayPlans` cleared.
    public static func afterClearing(_ cleared: AppData, today: Day) -> AfterClearing {
        let p = ProjectionEngine.project(cleared, today: today, months: 1)
        if let s = p.budgetSpending { return .stillPlanned(s.plannedThisMonth) }
        let b = month(cleared, projection: p, month: today)
        let perMonth = estimatesReplaced(cleared, budget: b, today: today).reduce(0) { $0 + ($1.perMonth(on: today) ?? 0) }
        return perMonth > 0 ? .estimates(perMonth) : .nothing
    }
}

// MARK: - Covering overspending

extension BudgetMonth {
    /// Overspending can be covered until the month is over.
    public func canCover(today: Day) -> Bool { today <= month.lastOfMonth }

    /// The other plans with room left this month, most room first: where covering `envelope` can take money from.
    public func coverSources(for envelope: BudgetEnvelope) -> [BudgetEnvelope] {
        envelopes.filter { $0.id != envelope.id && $0.takesCovering && $0.left > 0 }.sorted { $0.left > $1.left }
    }

    /// What covering `envelope` from `source` moves: what it's over by, or what another plan has left if that's less.
    public func coverAmount(_ envelope: BudgetEnvelope, from source: CoverSource) -> Cents {
        let over = max(-envelope.left, 0)
        if case .category(let id) = source, let o = envelopes.first(where: { $0.id == id }) { return min(over, max(o.left, 0)) }
        return over
    }
}
