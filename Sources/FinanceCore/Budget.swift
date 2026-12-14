import Foundation

/// Where a category's money sits on the Budget screen.
public enum BudgetKind: String, Codable, CaseIterable, Sendable {
    /// Bills, the mortgage, loan payments and what comes off your pay: planned by your schedule, nothing to decide.
    case fixed
    /// Spending you decide day by day: groceries, takeout, fun.
    case dayToDay
    /// Costs that come once or twice a year, saved for a little each month.
    case setAside

    public var label: String {
        switch self {
        case .fixed: "Bills and fixed"
        case .dayToDay: "Day to day"
        case .setAside: "Set aside"
        }
    }
}

/// One category in a month's budget, with the categories inside it.
public struct BudgetNode: Identifiable, Hashable, Sendable {
    public var category: Category
    public var children: [BudgetNode]
    /// Spent this month on items filed under this category itself (positive = money out).
    public var ownSpent: Cents
    /// Still scheduled this month for this category itself.
    public var ownScheduled: Cents
    /// Planned for this category itself: its bills this month when bills are filed under it, its scheduled payments
    /// when it's fixed and they come to more than its budget, otherwise its budget.
    public var ownPlanned: Cents
    /// Planned from its bills (received, or estimated), or from the mortgage schedule, rather than a budget you set.
    public var auto: AutoPlan?
    /// Where this category's own money shows on the Budget screen.
    public var kind: BudgetKind = .dayToDay
    /// It has a plan of its own this month: a plan from this month on or before, a month planned on its own (at $0
    /// too), or money covering moved into it. A day-to-day category without one, and with none above it to share, is
    /// "not in your budget".
    public var isPlanned = false
    public var fromBills: Bool { auto == .bills }

    public enum AutoPlan: Sendable {
        case bills, mortgage, payroll

        /// What plans a category instead of a budget you set: your pay first, then the mortgage, then its bills.
        static func of(_ id: UUID, pay: Set<UUID>, mortgage: Set<UUID>, bills: Set<UUID>) -> AutoPlan? {
            pay.contains(id) ? .payroll : mortgage.contains(id) ? .mortgage : bills.contains(id) ? .bills : nil
        }

        /// What the plan comes from, in words: "its bills".
        public var from: String {
            switch self {
            case .payroll: "what comes off the pay"
            case .mortgage: "the mortgage's payments"
            case .bills: "its bills"
            }
        }

        /// Where Cover it would be on a plan that's over: what sets the plan, so covering can't change it.
        public var setBy: String {
            switch self {
            case .payroll: "Set by your pay"
            case .mortgage: "Set by your mortgage"
            case .bills: "Set by its bills"
            }
        }
    }

    public var id: UUID { category.id }
    /// This category's own plan plus everything inside it.
    public var planned: Cents { ownPlanned + children.reduce(0) { $0 + $1.planned } }
    public var spent: Cents { ownSpent + children.reduce(0) { $0 + $1.spent } }
    public var scheduled: Cents { ownScheduled + children.reduce(0) { $0 + $1.scheduled } }
    public var left: Cents { planned - spent - scheduled }
    public var hasActivity: Bool { planned != 0 || spent != 0 || scheduled != 0 }
    /// Budget, spending or scheduled items on the category itself, apart from what's inside it.
    public var hasOwnActivity: Bool { ownPlanned != 0 || ownSpent != 0 || ownScheduled != 0 }

    /// Only the parts of this branch of one kind: its own figures count when it's that kind, and the categories inside
    /// it that are (or hold some that are) stay. Nil when nothing in the branch is that kind.
    public func only(_ k: BudgetKind) -> BudgetNode? {
        var n = self
        n.children = children.compactMap { $0.only(k) }
        if kind != k { n.ownSpent = 0; n.ownScheduled = 0; n.ownPlanned = 0 }
        // A category of this kind stays even with nothing in it yet, so it can be planned; one with categories inside
        // it stays only for what's in it, unless something is filed under it directly.
        let keepsItself = kind == k && (hasOwnActivity || children.isEmpty)
        return keepsItself || !n.children.isEmpty ? n : nil
    }

    /// This category and everything inside it, depth first.
    public var flattened: [BudgetNode] { [self] + children.flatMap(\.flattened) }
}

/// A day-to-day plan and the spending it covers: a category with a plan of its own, and the day-to-day categories
/// inside it that have none, which share it.
public struct BudgetEnvelope: Identifiable, Hashable, Sendable {
    public var node: BudgetNode
    public var planned: Cents
    public var spent: Cents
    public var scheduled: Cents
    /// The category and those sharing its plan.
    public var categories: [UUID]
    public var id: UUID { node.id }
    public var left: Cents { planned - spent - scheduled }
    /// How many categories inside it share its plan.
    public var sharing: Int { categories.count - 1 }
    /// A plan on the Budget's list, rather than categories under "Not in your budget".
    public var inBudget: Bool { node.isPlanned }
    /// Whether covering can move money into or out of it: not when the plan is worked out from bills, pay or the
    /// mortgage, which ignore what covering moves, nor when it's off the Budget.
    public var takesCovering: Bool { node.auto == nil && inBudget }
}

/// The day-to-day categories with no plan of their own this month and none above them to share: one row at the bottom
/// of the Budget's list. What's spent in them still counts against what's left, as spending with no category does.
public struct NotInBudget: Hashable, Sendable {
    /// Each category with its own spending, in category order.
    public var categories: [BudgetNode] = []
    public var spent: Cents { categories.reduce(0) { $0 + $1.ownSpent } }
    public var scheduled: Cents { categories.reduce(0) { $0 + $1.ownScheduled } }
    public var isEmpty: Bool { categories.isEmpty }
}

/// Money a scheduled transfer moves into savings or an investment account this month.
public struct SavingsLine: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var date: Day
    public var amount: Cents
    /// Already moved (recorded), rather than still to come.
    public var done: Bool
    public var toAccountID: UUID?
}

public struct BudgetMonth: Sendable {
    public var month: Day
    /// Top-level spending categories, monthly and irregular. Income isn't budgeted.
    public var groups: [BudgetNode]
    public var incomeReceived: Cents
    public var incomeExpected: Cents
    public var uncategorizedSpent: Cents
    /// Payments still scheduled this month with no category: counted as day to day too, until they're filed.
    public var uncategorizedScheduled: Cents = 0
    /// Scheduled transfers into savings and investments, done and still to come.
    public var savings: [SavingsLine] = []
    /// Money carried into this month (or out of it) by covering overspending and closing months, and what closed months
    /// before it passed on (`sinceClosing`).
    public var carried: Cents = 0
    /// A closed month: what's changed in it since it closed (negative: spent), what came to it from a closed month
    /// before it included. It moves on to the month after, and on to the first one still open, so this month stays on
    /// plan (`left` is 0) and the open month carries it.
    public var sinceClosing: Cents = 0
    /// Day-to-day spending (including what has no category yet) on each day of the month, 1 through its last.
    public var spentByDay: [Cents] = []

    public var income: Cents { incomeReceived + incomeExpected }
    public var budgeted: Cents { groups.reduce(0) { $0 + $1.planned } }
    public var spent: Cents { groups.reduce(0) { $0 + $1.spent } }
    public var scheduled: Cents { groups.reduce(0) { $0 + $1.scheduled } }

    /// Every category, depth first.
    public var allNodes: [BudgetNode] { groups.flatMap(\.flattened) }
    /// The branches holding categories of one kind, with only that kind's figures.
    public func groups(_ k: BudgetKind) -> [BudgetNode] { groups.compactMap { $0.only(k) } }
    private func own(_ k: BudgetKind) -> [BudgetNode] { allNodes.filter { $0.kind == k } }
    /// The categories under Bills and fixed.
    public var fixedCategories: Set<UUID> { Set(own(.fixed).map(\.id)) }

    public var savingsTotal: Cents { savings.reduce(0) { $0 + $1.amount } }
    /// Bills and fixed costs: each at its plan, or at what it comes to once that's more.
    public var fixed: Cents { own(.fixed).reduce(0) { $0 + max($1.ownPlanned, $1.ownSpent + $1.ownScheduled) } }
    public var fixedPaid: Cents { own(.fixed).reduce(0) { $0 + $1.ownSpent } }
    /// Put away for costs that come once or twice a year.
    public var forLater: Cents { own(.setAside).reduce(0) { $0 + $1.ownPlanned } }
    public var setAside: Cents { savingsTotal + forLater }
    /// What's left for day-to-day spending once everything else is taken care of.
    public var yoursToSpend: Cents { income - fixed - setAside + carried }
    public var dayToDayPlanned: Cents { own(.dayToDay).reduce(0) { $0 + $1.ownPlanned } }
    /// Spent day to day, counting spending that has no category yet.
    public var dayToDaySpent: Cents { own(.dayToDay).reduce(0) { $0 + $1.ownSpent } + uncategorizedSpent }
    /// Still scheduled day to day, counting payments that have no category yet.
    public var dayToDayScheduled: Cents { own(.dayToDay).reduce(0) { $0 + $1.ownScheduled } + uncategorizedScheduled }
    /// Yours to spend, less what's spent and still scheduled day to day.
    public var left: Cents { yoursToSpend - dayToDaySpent - dayToDayScheduled }
    /// Yours to spend that no day-to-day category is planned for yet (negative: the plans come to more).
    public var unplanned: Cents { yoursToSpend - dayToDayPlanned }
    public var daysInMonth: Int { Day.daysIn(month.year, month.month) }

    /// Day-to-day plans, in category order, those not in your budget included (`inBudget`, `notInBudget`). A
    /// day-to-day category with no plan of its own shares the plan of the nearest day-to-day category above it that
    /// has one, so a group planned as a whole is judged as a whole.
    public var envelopes: [BudgetEnvelope] {
        var out: [BudgetEnvelope] = []
        func walk(_ n: BudgetNode, holder: Int?) {
            var h: Int? = nil
            if n.kind == .dayToDay {
                // A month planned at $0 on purpose keeps a row of its own.
                if let holder, n.ownPlanned == 0, !n.isPlanned {
                    out[holder].spent += n.ownSpent
                    out[holder].scheduled += n.ownScheduled
                    out[holder].categories.append(n.id)
                    h = holder
                } else {
                    out.append(BudgetEnvelope(node: n, planned: n.ownPlanned, spent: n.ownSpent, scheduled: n.ownScheduled,
                                              categories: [n.id]))
                    h = out.count - 1
                }
            }
            for c in n.children { walk(c, holder: h) }
        }
        for g in groups { walk(g, holder: nil) }
        // A heading with nothing of its own and nothing sharing it isn't a plan.
        return out.filter {
            $0.inBudget || $0.spent != 0 || $0.scheduled != 0 || $0.node.children.isEmpty || $0.sharing > 0
        }
    }

    /// The day-to-day plans the Budget lists: those whose category has a plan this month.
    public var inBudget: [BudgetEnvelope] { envelopes.filter(\.inBudget) }

    /// The day-to-day categories with no plan of their own and none above them to share, whatever is spent in them.
    public var notInBudget: NotInBudget {
        let nodes = Dictionary(allNodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // A heading counts only for what's filed under it directly; the categories inside it are listed themselves.
        return NotInBudget(categories: envelopes.filter { !$0.inBudget }.flatMap {
            $0.categories.compactMap { nodes[$0] }.filter { $0.children.isEmpty || $0.hasOwnActivity }
        })
    }
}

/// Something that counts toward a category in a month: a transaction, one line of a split one, or a scheduled item.
public struct BudgetEntry: Identifiable, Hashable, Sendable {
    public var id: String
    /// The id of the transaction or scheduled item it's part of, which all the lines of one payment share.
    public var itemID: String
    public var date: Day
    public var payee: String
    /// The line's name for part of a split transaction.
    public var line: String?
    public var quantity: String?
    public var categoryID: UUID?
    /// Positive = money out.
    public var spent: Cents
    public var transactionID: UUID?
    public var isScheduled: Bool
}

/// Which money the Budget counts. Two kinds aren't income or spending: the mortgage account's own side of a payment
/// (the payment counts, where the money left), and money a scheduled transfer moves into savings (it's set aside).
struct BudgetScope {
    private let mortgageAccounts: Set<UUID>
    private let savings: [UUID: RecurringRule]

    init(_ data: AppData) {
        mortgageAccounts = Set(data.accounts.filter { $0.kind == .mortgage }.map(\.id))
        savings = data.savingsRules
    }

    func isMortgageSide(_ t: Transaction) -> Bool { mortgageAccounts.contains(t.accountID) }

    /// The scheduled transfer into savings that made it, if one did.
    func savingsTransfer(_ t: Transaction) -> RecurringRule? { t.ruleID.flatMap { savings[$0] } }
    func savingsTransfer(_ it: ProjectedItem) -> RecurringRule? {
        if case .rule(let r) = it.source { return savings[r] }
        return nil
    }

    func counts(_ t: Transaction) -> Bool { !isMortgageSide(t) && savingsTransfer(t) == nil }

    /// What a transaction counts as: each part under its category, signed like `amount`, nil while it isn't filed. A
    /// transfer between accounts with no category counts as nothing, and so does anything `counts` leaves out.
    func parts(_ t: Transaction) -> [(categoryID: UUID?, amount: Cents, line: LineItem?)] {
        guard counts(t) else { return [] }
        return t.allocations.filter { $0.categoryID != nil || !t.isTransfer }
    }
}

public enum BudgetEngine {
    /// What makes up the spending in these categories for the month, newest first, then what's still scheduled.
    public static func entries(_ data: AppData, projection p: Projection, month: Day, categories: Set<UUID>) -> [BudgetEntry] {
        let first = month.firstOfMonth, last = month.lastOfMonth
        var out: [BudgetEntry] = []
        let scope = BudgetScope(data)
        for t in data.transactions where t.date >= first && t.date <= last && scope.counts(t) {
            for (i, a) in t.allocations.enumerated() {
                guard let c = a.categoryID, categories.contains(c), a.amount != 0 else { continue }
                out.append(BudgetEntry(id: "\(t.id)|\(i)", itemID: "\(t.id)", date: t.date, payee: t.payee,
                                       line: a.line?.name ?? (t.isSplit ? "Rest of it" : nil),
                                       quantity: a.line?.quantityText, categoryID: c, spent: -a.amount,
                                       transactionID: t.id, isScheduled: false))
            }
        }
        out.sort { $0.date > $1.date }
        var scheduled: [BudgetEntry] = []
        for it in p.items where it.date >= max(first, p.today) && it.date <= last {
            if scope.savingsTransfer(it) != nil { continue }
            if case .budget = it.source { continue }
            for (i, a) in it.allocations.enumerated() {
                guard let c = a.categoryID, categories.contains(c), a.amount != 0 else { continue }
                scheduled.append(BudgetEntry(id: "\(it.id)|\(i)", itemID: it.id, date: it.date, payee: it.name,
                                             line: a.line?.name, quantity: a.line?.quantityText, categoryID: c,
                                             spent: -a.amount, transactionID: nil, isScheduled: true))
            }
        }
        return out + scheduled
    }

    /// A month's budget. What changes in a closed month after it's closed, a late purchase or refund, say, moves on
    /// to the month after it, and on through any closed months to the first one still open (`sinceClosing`), so the
    /// closed month stays on plan and every dollar still counts somewhere (#229).
    public static func month(_ data: AppData, projection p: Projection, month: Day) -> BudgetMonth {
        let first = month.firstOfMonth
        // The closed months right before this one, oldest first, each passing on what came to it and what changed in it
        // since it closed.
        var run: [Day] = []
        var m = first.adding(months: -1)
        while data.isClosed(m) { run.insert(m, at: 0); m = m.adding(months: -1) }
        // Months before today's leave the forecast out, so what they pass on is kept for this data (`ClosedRunMemo`).
        let past = Array(run.prefix { $0 < p.today.firstOfMonth })
        var incoming = ClosedRunMemo.passedOn(data, run: past) {
            figures(data, projection: p, month: $0, incoming: $1).sinceClosing
        }
        for c in run.dropFirst(past.count) { incoming = figures(data, projection: p, month: c, incoming: incoming).sinceClosing }
        return figures(data, projection: p, month: first, incoming: incoming)
    }

    /// A month's budget, with `incoming` passed on to it from a closed month before it.
    private static func figures(_ data: AppData, projection p: Projection, month: Day, incoming: Cents) -> BudgetMonth {
        let first = month.firstOfMonth, last = month.lastOfMonth
        var spent: [UUID: Cents] = [:], sched: [UUID: Cents] = [:]
        var incomeIn = 0, incomeExp = 0, uncategorized = 0, uncategorizedSched = 0
        let incomeCats = Set(data.categories.filter(\.isIncome).map(\.id))
        let scope = BudgetScope(data)
        let regularRules = data.regularRuleIDs
        // What the schedule's regular payments come to under each category this month, done and to come.
        var fromSchedule: [UUID: Cents] = [:]
        // Each day's spending by category (nil: no category yet), for the day-to-day running total.
        var byDay: [(day: Int, category: UUID?, amount: Cents)] = []
        var savings: [SavingsLine] = []
        for t in data.transactions where t.date >= first && t.date <= last && !scope.isMortgageSide(t) {
            // Money moved into savings by a scheduled transfer is set aside, not income or spending.
            if let rule = scope.savingsTransfer(t) {
                if t.accountID == rule.accountID && t.amount < 0 {
                    savings.append(SavingsLine(id: t.id.uuidString, name: rule.name, date: t.date, amount: -t.amount,
                                               done: true, toAccountID: rule.toAccountID))
                }
                continue
            }
            // A split transaction counts each line under its own category.
            for a in scope.parts(t) {
                guard let c = a.categoryID else {
                    if a.amount < 0 {
                        uncategorized += -a.amount
                        byDay.append((t.date.day, nil, -a.amount))
                    }
                    continue
                }
                if incomeCats.contains(c) { incomeIn += a.amount; continue }
                spent[c, default: 0] += -a.amount
                byDay.append((t.date.day, c, -a.amount))
                if let r = t.ruleID, regularRules.contains(r) { fromSchedule[c, default: 0] += -a.amount }
            }
        }
        for it in p.items where it.date >= max(first, p.today) && it.date <= last {
            // The forecast's spending from your plan isn't something scheduled against it.
            if case .budget = it.source { continue }
            if let rule = scope.savingsTransfer(it) {
                if it.accountID == rule.accountID {
                    savings.append(SavingsLine(id: it.id, name: rule.name, date: it.date, amount: abs(it.amount), done: false,
                                               toAccountID: rule.toAccountID))
                }
                continue
            }
            for a in it.allocations {
                guard let c = a.categoryID else {
                    // Like a transaction with no category, a scheduled payment with none counts as day to day.
                    if case .rule = it.source, !it.isTransfer && a.amount < 0 { uncategorizedSched += -a.amount }
                    continue
                }
                if incomeCats.contains(c) { incomeExp += a.amount; continue }
                sched[c, default: 0] += -a.amount
                if case .rule(let r) = it.source, regularRules.contains(r) { fromSchedule[c, default: 0] += -a.amount }
            }
        }
        savings.sort { $0.date < $1.date }
        let groups = BudgetTree(data).groups(month: first, today: p.today,
                                             activity: CategoryActivity(spent: spent, scheduled: sched, fromSchedule: fromSchedule))
        var b = BudgetMonth(month: first, groups: groups, incomeReceived: incomeIn, incomeExpected: incomeExp,
                            uncategorizedSpent: uncategorized, uncategorizedScheduled: uncategorizedSched, savings: savings,
                            carried: data.carried(into: first) + incoming)
        // A closed month ends on plan: whatever it has left now, it had none when it closed, so it changed since.
        if data.isClosed(first) {
            b.sinceClosing = b.left
            b.carried -= b.sinceClosing
        }
        let dayToDay = Set(b.allNodes.filter { $0.kind == .dayToDay }.map(\.id))
        var days = [Cents](repeating: 0, count: b.daysInMonth)
        for e in byDay where e.category.map(dayToDay.contains) ?? true { days[e.day - 1] += e.amount }
        b.spentByDay = days
        return b
    }
}

/// What every month's categories on the Budget are built from: the tree, where plans come from other than a budget, and
/// the regular payments that make a category fixed. Worked out once, so the forecast builds each later month cheaply.
struct BudgetTree {
    let data: AppData
    private let billCats: Set<UUID>, mortgageCats: Set<UUID>, payCats: Set<UUID>
    /// Mortgage, where the mortgage plans a payment nothing can split into interest, principal and property tax. Only one
    /// paid off ($0.00 owed) can leave one unsplit, so the others don't work out the mortgage's plan again here.
    private let mortgageParent: UUID?
    private let children: [UUID?: [Category]]
    private let regular: [RecurringRule]

    init(_ data: AppData) {
        self.data = data
        billCats = data.billCategories
        mortgageCats = data.mortgageCategories
        payCats = data.payrollCategories
        mortgageParent = data.mortgage?.balance == 0 ? data.categoryID(role: .mortgage) : nil
        children = Dictionary(grouping: data.categories, by: \.parentID)
        regular = data.categoryRegularPayments
    }

    /// A month's categories as the Budget shows them: each one's kind and plan that month, with `a` under it. The
    /// forecast plans its later months from these too. `dayToDayOnly` leaves the other kinds' plans at nothing.
    func groups(month first: Day, today: Day, activity a: CategoryActivity, dayToDayOnly: Bool = false) -> [BudgetNode] {
        let last = first.lastOfMonth
        // Bills, the mortgage and your pay plan their categories, not a budget: each worked out once, when needed.
        var autoPlans: [BudgetNode.AutoPlan: [UUID: Cents]] = [:]
        func autoPlan(_ auto: BudgetNode.AutoPlan) -> [UUID: Cents] {
            if let p = autoPlans[auto] { return p }
            let p = switch auto {
            case .payroll: data.payrollPlan(from: first, through: last)
            case .mortgage: data.mortgagePlan(from: first, through: last)
            case .bills: data.billPlan(from: first, through: last)
            }
            autoPlans[auto] = p
            return p
        }
        let regularMonthly = AppData.regularMonthly(regular, around: first)
        // A past month shows each category where its plan then put it; this month and later, where today's does.
        let kindMonth: Day? = first < today.firstOfMonth ? first : nil
        let key = AppData.monthKey(first)
        // Archived categories drop out unless something this month is still filed under them.
        func node(_ c: Category) -> BudgetNode? {
            let auto = BudgetNode.AutoPlan.of(c.id, pay: payCats, mortgage: mortgageCats, bills: billCats)
            // A mortgage payment nothing can split is planned whole under Mortgage, a fixed cost like the split ones.
            let unsplit = c.id == mortgageParent ? autoPlan(.mortgage)[c.id] ?? 0 : 0
            let kind = data.budgetKind(c, auto: auto != nil || unsplit != 0, regularMonthly: regularMonthly[c.id] ?? 0, in: kindMonth)
            let own = data.planned(c, in: first, key: key)
            let base = data.basePlan(c, key: key)
            let ownMonth = c.monthPlans?[key] != nil
            var planned: Cents = if dayToDayOnly && kind != .dayToDay { 0 } else if let auto { autoPlan(auto)[c.id] ?? 0 }
                else { kind == .fixed ? max(own, a.fromSchedule[c.id] ?? 0) : own }
            if !dayToDayOnly || kind == .dayToDay { planned += unsplit }
            let n = BudgetNode(category: c, children: (children[c.id] ?? []).compactMap(node),
                               ownSpent: a.spent[c.id] ?? 0, ownScheduled: a.scheduled[c.id] ?? 0,
                               ownPlanned: planned, auto: auto, kind: kind,
                               isPlanned: planned != 0 || (auto == nil && (base != 0 || ownMonth)))
            return c.isArchived && !n.hasActivity ? nil : n
        }
        return (children[nil] ?? []).filter { !$0.isIncome }.compactMap(node)
    }
}

/// What's filed under each category in a month, positive = money out: spent, still scheduled, and the part of both
/// the schedule's regular payments make up.
struct CategoryActivity {
    var spent: [UUID: Cents] = [:]
    var scheduled: [UUID: Cents] = [:]
    var fromSchedule: [UUID: Cents] = [:]
}

extension AppData {
    /// Scheduled transfers from a cash account into savings or an investment account, by id.
    var savingsRules: [UUID: RecurringRule] {
        var out: [UUID: RecurringRule] = [:]
        for r in rules where r.direction == .transfer {
            guard let to = account(r.toAccountID), to.kind == .savings || to.kind == .investment,
                  let from = account(r.accountID), from.kind == .chequing || from.kind == .cash else { continue }
            out[r.id] = r
        }
        return out
    }

    /// Bills the schedule pays at least monthly, whether or not the amount varies: what makes a category fixed.
    var regularRuleIDs: Set<UUID> {
        Set(rules.filter { r in
            r.isActive && !r.isEstimate && r.direction != .income && (r.schedule.recurrence.perYear ?? 0) >= 12
        }.map(\.id))
    }

    /// Those regular payments that are filed under a category and aren't moving money into savings.
    var categoryRegularPayments: [RecurringRule] {
        let ids = regularRuleIDs, savings = savingsRules
        return rules.filter { ids.contains($0.id) && $0.categoryID != nil && savings[$0.id] == nil }
    }

    /// What those regular payments come to in a typical month, by category, at the amounts of this month.
    func regularMonthly(around month: Day) -> [UUID: Cents] { Self.regularMonthly(categoryRegularPayments, around: month) }

    /// What `payments` (`categoryRegularPayments`) come to in a typical month, by category, at that month's amounts.
    static func regularMonthly(_ payments: [RecurringRule], around month: Day) -> [UUID: Cents] {
        var out: [UUID: Cents] = [:]
        let mid = month.firstOfMonth.adding(days: 14)
        for r in payments {
            guard let c = r.categoryID else { continue }
            let perYear = r.schedule.recurrence.perYear ?? 12
            out[c, default: 0] += r.amount.amount(on: mid) * perYear / 12
        }
        return out
    }

    /// Where a category shows on the Budget screen: where you put it, otherwise set aside when it's irregular, fixed
    /// when it's planned from bills, the mortgage or your pay, or when regular scheduled payments make up most of its
    /// budget, and day to day otherwise. Given a month, the budget is the plan in place then (`standingPlan`), so a
    /// past month keeps its place when the plan changes later (#170); without one, it's the plan from now on.
    public func budgetKind(_ c: Category, auto: Bool, regularMonthly scheduled: Cents, in month: Day? = nil) -> BudgetKind {
        if let k = c.budgetKind, month.map({ AppData.monthKey($0) >= (c.budgetKindSince ?? "") }) ?? true { return k }
        if c.isIrregular { return .setAside }
        if auto { return .fixed }
        let plan = month.map { standingPlan(c, in: $0) } ?? c.monthlyBudget
        if scheduled > 0 && (plan == 0 || scheduled * 4 >= plan * 3) { return .fixed }
        return .dayToDay
    }

    /// "2026-12", the key for a month's own plan.
    public static func monthKey(_ d: Day) -> String { String(format: "%04d-%02d", d.year, d.month) }

    /// A category's own plan for a month: that month's plan if it has one, otherwise its monthly budget, plus what
    /// covering overspending moved into or out of it.
    public func planned(_ c: Category, in month: Day) -> Cents { planned(c, in: month, key: AppData.monthKey(month)) }

    /// `planned(_:in:)` with the month's key (`monthKey`) worked out already.
    func planned(_ c: Category, in month: Day, key: String) -> Cents {
        basePlan(c, key: key) + (budgetBook?.total(.plan(c.id), in: month) ?? 0)
    }

    /// The plan you set for a month, before covering: its own plan, otherwise the plan in place then.
    public func basePlan(_ c: Category, in month: Day) -> Cents { basePlan(c, key: AppData.monthKey(month)) }

    /// `basePlan(_:in:)` for a month key.
    func basePlan(_ c: Category, key: String) -> Cents { c.monthPlans?[key] ?? standingPlan(c, key: key) }

    /// The plan in place in a month, leaving out a plan set for that month alone: the monthly budget from `planSince`
    /// on, and before it the plan kept in `planHistory`. A plan for one month doesn't move where the category shows,
    /// so lowering it can't move a day-to-day category to Bills and fixed (#126).
    func standingPlan(_ c: Category, in month: Day) -> Cents { standingPlan(c, key: AppData.monthKey(month)) }

    /// `standingPlan` for a month key, `Category.fromTheStart` included.
    func standingPlan(_ c: Category, key: String) -> Cents {
        if let since = c.planSince, key < since, let h = c.planHistory, !h.isEmpty {
            let keys = h.keys.sorted()
            return h[keys.last { $0 <= key } ?? keys[0]] ?? c.monthlyBudget
        }
        return c.monthlyBudget
    }

    /// Money moved into a month's day-to-day spending from another month, or out of it.
    public func carried(into month: Day) -> Cents { budgetBook?.total(.room, in: month) ?? 0 }
}
extension AppData {
    /// What plans this category instead of a budget you set (`BudgetNode.auto`), or nil.
    public func autoPlan(of category: UUID) -> BudgetNode.AutoPlan? {
        .of(category, pay: payrollCategories, mortgage: mortgageCategories, bills: billCategories)
    }

    /// Where bills are filed: each template line's category, or its recurring item's for a line without one.
    public var billCategories: Set<UUID> {
        var out = Set<UUID>()
        for r in rules where r.isActive && r.amountFromBills {
            for l in r.bill?.lines ?? [] { if let c = l.categoryID ?? r.categoryID { out.insert(c) } }
            if let c = r.categoryID, (r.bill?.lines ?? []).contains(where: { $0.categoryID == nil }) { out.insert(c) }
        }
        return out
    }

    /// What the bills paid between these days come to, by category: each payment is the bill once it's in,
    /// otherwise the estimate (`RecurringRule.expectedPayment`), split by line. A payment you skipped isn't paid.
    public func billPlan(from first: Day, through last: Day) -> [UUID: Cents] {
        let cal = BusinessCalendar(years: (first.year - 1)...(last.year + 1), settings: settings)
        var out: [UUID: Cents] = [:]
        for r in rules where r.isActive && r.amountFromBills {
            let received = r.billsByPayment(calendar: cal)
            // As in the forecast, a skip on a date counts after the payments recorded for that date.
            var taken = TakenOccurrences(transactions.filter { $0.ruleID == r.id })
            let skipped = Set((r.skipped ?? []).map { taken.take(r.id, $0) })
            for o in r.schedule.occurrences(from: first.adding(days: -7), through: last.adding(days: 7), calendar: cal)
            where o.actual >= first && o.actual <= last && !skipped.contains("\(r.id)|\(o.key)") {
                let e = r.expectedPayment(on: o.nominal, received: received, inflation: inflationRate)
                var rest = e.amount
                for l in e.lines ?? [] {
                    rest -= l.amount
                    if let c = l.categoryID ?? r.categoryID { out[c, default: 0] += l.amount }
                }
                if rest != 0, let c = r.categoryID { out[c, default: 0] += rest }
            }
        }
        return out
    }
}

extension ProjectedItem {
    /// Like `Transaction.allocations`: each bill line under its own category, signed like `amount`.
    public var allocations: [(categoryID: UUID?, amount: Cents, line: LineItem?)] {
        let ls = lines ?? []
        let sign = amount < 0 ? -1 : 1
        var out = ls.map { (categoryID: $0.categoryID ?? categoryID, amount: sign * $0.amount, line: Optional($0)) }
        let rest = amount - out.reduce(0) { $0 + $1.amount }
        if rest != 0 || out.isEmpty { out.append((categoryID: categoryID, amount: rest, line: nil)) }
        return out
    }
}
