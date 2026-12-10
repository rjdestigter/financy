import Foundation
import FinanceCore

/// `swift run EngineChecks budget`: the demo's budget for this month, as the Budget screen adds it up.
func budgetReport() {
    let today = ProcessInfo.processInfo.environment["FINANCES_TODAY"].flatMap { Day(iso: $0) } ?? Day(2026, 12, 9)
    let data = Demo.make(today: today)
    let p = ProjectionEngine.project(data, today: today)
    let b = BudgetEngine.month(data, projection: p, month: today)
    func d(_ c: Cents) -> String { Money.format(c, decimals: false) }
    print("Coming in", d(b.income), "(in \(d(b.incomeReceived)), to come \(d(b.incomeExpected)))")
    print("Fixed", d(b.fixed), "paid", d(b.fixedPaid))
    print("Set aside", d(b.setAside), "savings", d(b.savingsTotal), "for later", d(b.forLater))
    print("Yours to spend", d(b.yoursToSpend), "planned day to day", d(b.dayToDayPlanned), "unplanned", d(b.unplanned))
    print("Spent", d(b.dayToDaySpent), "scheduled", d(b.dayToDayScheduled), "left", d(b.left))
    let pace = BudgetEngine.pace(b, today: today)
    print("Pace", pace.status, "expected", d(pace.expectedByToday), "per week", d(pace.perWeek), "days left", pace.daysLeft)
    print("Payday", BudgetEngine.nextPay(data, projection: p, month: today).map { "\($0.day.short) \(d($0.amount))" } ?? "-")
    for k in BudgetKind.allCases {
        print("\n\(k.label)")
        for n in b.groups(k).flatMap(\.flattened) where n.kind == k && n.hasOwnActivity {
            print("  \(data.path(of: n.id)): planned \(d(n.ownPlanned)) spent \(d(n.ownSpent)) sched \(d(n.ownScheduled))")
        }
    }
    print("\nSavings"); for s in b.savings { print("  \(s.date.short) \(s.name) \(d(s.amount)) \(s.done ? "done" : "")") }
    print("\nPots")
    for pot in BudgetEngine.pots(data, projection: p, month: today) {
        print("  \(pot.path): \(d(pot.monthly))/mo balance \(d(pot.balance)) spent \(d(pot.spentThisMonth)) target \(pot.target.map(d) ?? "-") due \(pot.due?.short ?? "-") short \(d(pot.short))")
    }
    print("\nSuggestions")
    for s in BudgetEngine.suggestions(data, projection: p, month: today) { print("  \(s.category.name): \(d(s.typical))") }
    print("\nUnfiled", BudgetEngine.unfiled(data, month: today).count)
}

/// The Budget screen's sums, on a small made-up household on Wed Dec 9 2026.
struct BudgetPlanChecks {
    let today = Day(2026, 12, 9)
    struct Household {
        var data: AppData
        var groceries, fun, hobbies, phone, gym, insurance, salary: UUID
        var chequing, savings: UUID
    }

    func household() -> Household {
        let start = Day(2026, 9, 1)
        let chq = Account(name: "Chequing", kind: .chequing, balance: 200_000, balanceDate: today)
        let sav = Account(name: "Savings", kind: .savings, balance: 500_000, balanceDate: today)
        func cat(_ n: String, _ budget: Cents, irregular: Bool = false, income: Bool = false) -> FinanceCore.Category {
            FinanceCore.Category(name: n, group: n, monthlyBudget: budget, isIrregular: irregular, isIncome: income)
        }
        var data = AppData(accounts: [chq, sav], categories: [
            cat("Food", 0), cat("Fun", 20_000), cat("Hobbies", 30_000), cat("Phone", 0), cat("Gym", 5_000),
            cat("Car insurance", 10_000, irregular: true), cat("Salary", 0, income: true)])
        func id(_ n: String) -> UUID { data.categories.first { $0.name == n }!.id }
        let groceries = data.addCategory(name: "Groceries", under: id("Food"))!
        if let i = data.categories.firstIndex(where: { $0.id == groceries }) { data.categories[i].monthlyBudget = 60_000 }
        func monthly(_ d: Int) -> Schedule { Schedule(.monthly(.day(d)), start: start) }
        let pay = RecurringRule(name: "Pay", direction: .income, amount: .fixed(300_000), schedule: monthly(15),
                                accountID: chq.id, categoryID: id("Salary"))
        let phone = RecurringRule(name: "Phone", direction: .expense, amount: .fixed(8_000), schedule: monthly(5),
                                  accountID: chq.id, categoryID: id("Phone"))
        let gym = RecurringRule(name: "Gym", direction: .expense, amount: .fixed(4_500), schedule: monthly(21),
                                accountID: chq.id, categoryID: id("Gym"))
        let hobby = RecurringRule(name: "Pottery class", direction: .expense, amount: .fixed(4_500), schedule: monthly(2),
                                  accountID: chq.id, categoryID: id("Hobbies"))
        // Filed under Salary on purpose: a transfer into savings is set aside whatever it's filed under.
        let toSavings = RecurringRule(name: "To savings", direction: .transfer, amount: .fixed(50_000), schedule: monthly(21),
                                      accountID: chq.id, toAccountID: sav.id, categoryID: id("Salary"))
        let insurance = RecurringRule(name: "Car insurance", direction: .expense, amount: .fixed(120_000),
                                      schedule: Schedule(.yearly(month: 3, .day(3)), start: start), accountID: chq.id,
                                      categoryID: id("Car insurance"))
        data.rules = [pay, phone, gym, hobby, toSavings, insurance]
        func t(_ d: Day, _ payee: String, _ amount: Cents, _ c: UUID?, rule: RecurringRule? = nil) -> Transaction {
            Transaction(accountID: chq.id, date: d, payee: payee, amount: amount, categoryID: c, ruleID: rule?.id,
                        fulfills: rule == nil ? nil : d)
        }
        data.transactions = [
            t(Day(2026, 9, 12), "Corner Market", -58_000, groceries), t(Day(2026, 10, 12), "Corner Market", -62_000, groceries),
            t(Day(2026, 11, 12), "Corner Market", -55_000, groceries),
            t(Day(2026, 11, 16), "Pay", 300_000, id("Salary"), rule: pay),
            t(Day(2026, 12, 2), "Pottery class", -4_500, id("Hobbies"), rule: hobby),
            t(Day(2026, 12, 3), "Corner Market", -15_000, groceries),
            t(Day(2026, 12, 5), "Phone", -8_000, id("Phone"), rule: phone),
            t(Day(2026, 12, 7), "corner market ", -3_000, nil)]
        return Household(data: data, groceries: groceries, fun: id("Fun"), hobbies: id("Hobbies"), phone: id("Phone"),
                         gym: id("Gym"), insurance: id("Car insurance"), salary: id("Salary"), chequing: chq.id, savings: sav.id)
    }

    func month(_ h: Household, _ m: Day? = nil) -> BudgetMonth {
        BudgetEngine.month(h.data, projection: ProjectionEngine.project(h.data, today: today), month: m ?? today)
    }

    /// Bills plan themselves, irregular costs are set aside, and only what's left is yours to spend.
    func addsUp() {
        let h = household()
        let b = month(h)
        let kinds = Dictionary(uniqueKeysWithValues: b.allNodes.map { ($0.id, $0.kind) })
        expect(kinds[h.phone] == .fixed && kinds[h.gym] == .fixed, "regular payments make up most of the plan")
        expect(kinds[h.hobbies] == .dayToDay, "a class that's a small part of the plan stays day to day")
        expect(kinds[h.groceries] == .dayToDay && kinds[h.insurance] == .setAside)
        expect(b.income == 300_000, "the transfer to savings isn't taken off income: \(b.income)")
        expect(b.savings.count == 1 && b.savingsTotal == 50_000 && b.savings[0].done == false, "\(b.savings)")
        // Phone is planned from its payment; Gym keeps its larger budget.
        expect(b.fixed == 8_000 + 5_000, "\(b.fixed)")
        expect(b.setAside == 50_000 + 10_000, "\(b.setAside)")
        expect(b.yoursToSpend == 300_000 - 13_000 - 60_000, "\(b.yoursToSpend)")
        expect(b.uncategorizedSpent == 3_000 && b.dayToDaySpent == 15_000 + 4_500 + 3_000, "\(b.dayToDaySpent)")
        expect(b.left == b.yoursToSpend - b.dayToDaySpent - b.dayToDayScheduled, "\(b.left)")
        expect(b.dayToDayPlanned == 60_000 + 20_000 + 30_000 && b.unplanned == b.yoursToSpend - 110_000)
        expect(b.spentByDay.count == 31 && b.spentByDay[2] == 15_000 && b.spentByDay[6] == 3_000 && b.spentByDay[4] == 0,
               "the phone bill isn't day-to-day spending")
        // Moved by hand, it stays where you put it.
        var moved = h
        moved.data.setBudgetKind(h.hobbies, .fixed)
        expect(month(moved).allNodes.first { $0.id == h.hobbies }?.kind == .fixed)
    }

    /// Spending is measured against how far through the month it is.
    func pace() {
        var h = household()
        var p = BudgetEngine.pace(month(h), today: today)
        expect(p.expectedByToday == 227_000 * 9 / 31 && p.daysLeft == 23, "\(p.expectedByToday) \(p.daysLeft)")
        if case .slow = p.status {} else { expect(false, "under pace: \(p.status)") }
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Concert", amount: -60_000,
                                               categoryID: h.fun))
        p = BudgetEngine.pace(month(h), today: today)
        if case .fast(_, let mostly) = p.status { expect(mostly == "Fun", "\(String(describing: mostly))") }
        else { expect(false, "ahead of pace: \(p.status)") }
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Sofa", amount: -200_000,
                                               categoryID: h.fun))
        p = BudgetEngine.pace(month(h), today: today)
        if case .over = p.status {} else { expect(false, "over: \(p.status)") }
        if case .finished = BudgetEngine.pace(month(h, Day(2026, 11, 1)), today: today).status {} else { expect(false) }
    }

    /// Covering overspending moves money between plans; it never makes any up.
    func covering() {
        var h = household()
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Concert", amount: -25_000,
                                               categoryID: h.fun))
        let before = month(h)
        h.data.cover(h.fun, amount: 5_000, in: today, from: .category(h.groceries))
        let after = month(h)
        let fun = after.allNodes.first { $0.id == h.fun }!, groceries = after.allNodes.first { $0.id == h.groceries }!
        expect(fun.left == 0 && groceries.ownPlanned == 55_000, "\(fun.left) \(groceries.ownPlanned)")
        expect(after.dayToDayPlanned == before.dayToDayPlanned && after.yoursToSpend == before.yoursToSpend)
        // From next month: this month gets the money, next month has that much less.
        var h2 = household()
        h2.data.cover(h2.fun, amount: 5_000, in: today, from: .nextMonth)
        let jan = month(h2, Day(2027, 1, 1)), janBefore = month(household(), Day(2027, 1, 1))
        expect(month(h2).yoursToSpend == before.yoursToSpend + 5_000 && jan.yoursToSpend == janBefore.yoursToSpend - 5_000)
        expect(jan.allNodes.first { $0.id == h2.fun }?.ownPlanned == 15_000)
    }

    /// Closing a month leaves it on plan and puts what was left where you choose.
    func closing() {
        var h = household()
        let nov = Day(2026, 11, 1)
        let left = month(h, nov).left
        let potBefore = BudgetEngine.pots(h.data, projection: ProjectionEngine.project(h.data, today: today), month: today)
            .first { $0.id == h.insurance }!.balance
        h.data.closeMonth(nov, leftover: left, to: .pot(h.insurance), label: "Car insurance")
        expect(h.data.budgetBook?.closing(nov)?.leftover == left)
        expect(h.data.isClosed(nov) && month(h, nov).left == 0, "\(month(h, nov).left)")
        let pot = BudgetEngine.pots(h.data, projection: ProjectionEngine.project(h.data, today: today), month: today)
            .first { $0.id == h.insurance }!
        expect(pot.balance == potBefore + left, "\(pot.balance)")
        // Into next month's plan for a category instead.
        var h2 = household()
        h2.data.closeMonth(nov, leftover: 10_000, to: .category(h2.fun), label: "December's Fun")
        expect(month(h2).allNodes.first { $0.id == h2.fun }?.ownPlanned == 30_000)
        expect(month(h2).yoursToSpend == month(household()).yoursToSpend + 10_000)
    }

    /// A pot fills each month, and says when it won't reach what's due.
    func pots() {
        var h = household()
        let p = ProjectionEngine.project(h.data, today: today)
        let pot = BudgetEngine.pots(h.data, projection: p, month: today).first { $0.id == h.insurance }!
        // September through December at $100.
        expect(pot.balance == 40_000 && pot.target == 120_000 && pot.due == Day(2027, 3, 3), "\(pot.balance) \(String(describing: pot.due))")
        expect(pot.short == 120_000 - 40_000 - 3 * 10_000 && pot.neededMonthly == 26_667, "\(pot.short) \(String(describing: pot.neededMonthly))")
        h.data.setPlan(h.insurance, to: 30_000, month: today, onlyThisMonth: false)
        let fixed = BudgetEngine.pots(h.data, projection: p, month: today).first { $0.id == h.insurance }!
        expect(fixed.onTrack, "\(fixed.short)")
    }

    /// Plans for one month, or from now on.
    func planning() {
        var h = household()
        let jan = Day(2027, 1, 1), feb = Day(2027, 2, 1)
        h.data.setPlan(h.groceries, to: 70_000, month: jan, onlyThisMonth: true)
        let g = h.data.category(h.groceries)!
        expect(h.data.planned(g, in: jan) == 70_000 && h.data.planned(g, in: feb) == 60_000)
        h.data.setPlan(h.groceries, to: 65_000, month: today, onlyThisMonth: false)
        let g2 = h.data.category(h.groceries)!
        expect(h.data.planned(g2, in: today) == 65_000 && h.data.planned(g2, in: jan) == 70_000 && h.data.planned(g2, in: feb) == 65_000)
    }

    /// Past spending suggests plans, and last time's category for a payee.
    func fromHistory() {
        var h = household()
        let hist = BudgetEngine.history(h.data, categories: [h.groceries], before: today)
        expect(hist.months.count == 3 && hist.median == 58_000 && hist.lastThreeAverage == 58_333, "\(hist.months.map(\.spent))")
        let p = ProjectionEngine.project(h.data, today: today)
        let s = BudgetEngine.suggestions(h.data, projection: p, month: today)
        let food = s.first { $0.category.name == "Food" }
        expect(food?.typical == 58_000 && food?.covers.contains(h.groceries) == true, "\(String(describing: food?.typical))")
        BudgetEngine.apply(s.map { ($0, $0.typical) }, cushion: 15_000, to: &h.data)
        expect(h.data.category(h.groceries)?.monthlyBudget == 0 && h.data.categories.first { $0.name == "Food" }?.monthlyBudget == 58_000)
        expect(h.data.categories.first { $0.name == "Cushion" }?.monthlyBudget == 15_000)
        let unfiled = BudgetEngine.unfiled(h.data, month: today)
        expect(unfiled.count == 1 && unfiled[0].suggestion == h.groceries, "\(unfiled.map(\.suggestion))")
        h.data.file(unfiled[0].transaction.id, under: h.groceries)
        expect(BudgetEngine.unfiled(h.data, month: today).isEmpty)
    }
}
