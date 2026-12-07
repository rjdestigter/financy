import Foundation

/// One category in a month's budget, with the categories inside it.
public struct BudgetNode: Identifiable, Hashable, Sendable {
    public var category: Category
    public var children: [BudgetNode]
    /// Spent this month on items filed under this category itself (positive = money out).
    public var ownSpent: Cents
    /// Still scheduled this month for this category itself.
    public var ownScheduled: Cents
    /// Planned for this category itself: its bills this month when bills are filed under it, otherwise its budget.
    public var ownPlanned: Cents
    /// Planned from its bills (received, or estimated), or from the mortgage schedule, rather than a budget you set.
    public var auto: AutoPlan?
    public var fromBills: Bool { auto == .bills }

    public enum AutoPlan: Sendable { case bills, mortgage, payroll }

    public var id: UUID { category.id }
    /// This category's own plan plus everything inside it.
    public var planned: Cents { ownPlanned + children.reduce(0) { $0 + $1.planned } }
    public var spent: Cents { ownSpent + children.reduce(0) { $0 + $1.spent } }
    public var scheduled: Cents { ownScheduled + children.reduce(0) { $0 + $1.scheduled } }
    public var left: Cents { planned - spent - scheduled }
    public var hasActivity: Bool { planned != 0 || spent != 0 || scheduled != 0 }
    /// Budget, spending or scheduled items on the category itself, apart from what's inside it.
    public var hasOwnActivity: Bool { ownPlanned != 0 || ownSpent != 0 || ownScheduled != 0 }
}

public struct BudgetMonth: Sendable {
    public var month: Day
    /// Top-level spending categories, monthly and irregular. Income isn't budgeted.
    public var groups: [BudgetNode]
    public var incomeReceived: Cents
    public var incomeExpected: Cents
    public var uncategorizedSpent: Cents

    public var income: Cents { incomeReceived + incomeExpected }
    public var budgeted: Cents { groups.reduce(0) { $0 + $1.planned } }
    public var spent: Cents { groups.reduce(0) { $0 + $1.spent } }
    public var scheduled: Cents { groups.reduce(0) { $0 + $1.scheduled } }
    public var leftToAssign: Cents { income - budgeted }
}

/// Something that counts toward a category in a month: a transaction, one line of a split one, or a scheduled item.
public struct BudgetEntry: Identifiable, Hashable, Sendable {
    public var id: String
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

public enum BudgetEngine {
    /// What makes up the spending in these categories for the month, newest first, then what's still scheduled.
    public static func entries(_ data: AppData, projection p: Projection, month: Day, categories: Set<UUID>) -> [BudgetEntry] {
        let first = month.firstOfMonth, last = month.lastOfMonth
        var out: [BudgetEntry] = []
        let mortgageAccounts = Set(data.accounts.filter { $0.kind == .mortgage }.map(\.id))
        // The mortgage account's side of a payment isn't counted: the payment is, where the money left.
        for t in data.transactions where t.date >= first && t.date <= last && !mortgageAccounts.contains(t.accountID) {
            for (i, a) in t.allocations.enumerated() {
                guard let c = a.categoryID, categories.contains(c), a.amount != 0 else { continue }
                out.append(BudgetEntry(id: "\(t.id)|\(i)", date: t.date, payee: t.payee,
                                       line: a.line?.name ?? (t.isSplit ? "Rest of it" : nil),
                                       quantity: a.line?.quantityText, categoryID: c, spent: -a.amount,
                                       transactionID: t.id, isScheduled: false))
            }
        }
        out.sort { $0.date > $1.date }
        var scheduled: [BudgetEntry] = []
        for it in p.items where it.date >= max(first, p.today) && it.date <= last {
            for (i, a) in it.allocations.enumerated() {
                guard let c = a.categoryID, categories.contains(c), a.amount != 0 else { continue }
                scheduled.append(BudgetEntry(id: "\(it.id)|\(i)", date: it.date, payee: it.name,
                                             line: a.line?.name, quantity: a.line?.quantityText, categoryID: c,
                                             spent: -a.amount, transactionID: nil, isScheduled: true))
            }
        }
        return out + scheduled
    }

    public static func month(_ data: AppData, projection p: Projection, month: Day) -> BudgetMonth {
        let first = month.firstOfMonth, last = month.lastOfMonth
        var spent: [UUID: Cents] = [:], sched: [UUID: Cents] = [:]
        var incomeIn = 0, incomeExp = 0, uncategorized = 0
        let incomeCats = Set(data.categories.filter(\.isIncome).map(\.id))
        let mortgageAccounts = Set(data.accounts.filter { $0.kind == .mortgage }.map(\.id))
        for t in data.transactions where t.date >= first && t.date <= last && !mortgageAccounts.contains(t.accountID) {
            // A split transaction counts each line under its own category.
            for a in t.allocations {
                guard let c = a.categoryID else {
                    if !t.isTransfer && a.amount < 0 { uncategorized += -a.amount }
                    continue
                }
                if incomeCats.contains(c) { incomeIn += a.amount } else { spent[c, default: 0] += -a.amount }
            }
        }
        for it in p.items where it.date >= max(first, p.today) && it.date <= last {
            for a in it.allocations {
                guard let c = a.categoryID else { continue }
                if incomeCats.contains(c) { incomeExp += a.amount } else { sched[c, default: 0] += -a.amount }
            }
        }
        // Categories bills are filed under are planned from the bills paid this month, not a budget.
        let billCats = data.billCategories
        let billPlan = data.billPlan(from: first, through: last)
        // So are the parts of the mortgage payment, from its schedule.
        let mortgageCats = data.mortgageCategories
        let mortgagePlan = mortgageCats.isEmpty ? [:] : data.mortgagePlan(from: first, through: last)
        // And what comes off your pay, from your pay statements and the pay calculator.
        let payCats = data.payrollCategories
        let payPlan = payCats.isEmpty ? [:] : data.payrollPlan(from: first, through: last)
        // Archived categories drop out unless something this month is still filed under them.
        func node(_ c: Category) -> BudgetNode? {
            let auto: BudgetNode.AutoPlan? = payCats.contains(c.id) ? .payroll : mortgageCats.contains(c.id) ? .mortgage
                : billCats.contains(c.id) ? .bills : nil
            let planned = switch auto {
            case .payroll: payPlan[c.id] ?? 0
            case .mortgage: mortgagePlan[c.id] ?? 0
            case .bills: billPlan[c.id] ?? 0
            case nil: c.monthlyBudget
            }
            let n = BudgetNode(category: c, children: data.children(of: c.id).compactMap(node),
                               ownSpent: spent[c.id] ?? 0, ownScheduled: sched[c.id] ?? 0,
                               ownPlanned: planned, auto: auto)
            return c.isArchived && !n.hasActivity ? nil : n
        }
        let groups = data.topCategories.filter { !$0.isIncome }.compactMap(node)
        return BudgetMonth(month: first, groups: groups, incomeReceived: incomeIn, incomeExpected: incomeExp,
                           uncategorizedSpent: uncategorized)
    }
}

extension AppData {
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
    /// otherwise the estimate (`RecurringRule.expectedPayment`), split by line.
    public func billPlan(from first: Day, through last: Day) -> [UUID: Cents] {
        let cal = BusinessCalendar(years: (first.year - 1)...(last.year + 1), settings: settings)
        var out: [UUID: Cents] = [:]
        for r in rules where r.isActive && r.amountFromBills {
            let received = r.billsByPayment(calendar: cal)
            for o in r.schedule.occurrences(from: first.adding(days: -7), through: last.adding(days: 7), calendar: cal)
            where o.actual >= first && o.actual <= last {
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
