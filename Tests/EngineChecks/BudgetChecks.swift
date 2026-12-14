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
    if let s = p.budgetSpending {
        print("\nForecast follows the budget: planned \(d(s.plannedThisMonth)), left \(d(s.leftThisMonth)), at pace +\(d(s.paceExtra)), "
              + "in place of \(d(s.estimatePerMonth))/mo of estimates, from \(data.account(s.accountID)?.name ?? "?")")
        for it in p.items where it.source == .budget && it.date <= today.adding(months: 2) {
            print("  \(it.date.short) \(d(-it.amount)): " + (it.lines ?? []).map { "\($0.name) \(d($0.amount))" }.joined(separator: ", "))
        }
        if let a = data.accounts.first(where: { $0.kind == .chequing }) {
            let c = BudgetEngine.cashCheck(data, projection: p, account: a, through: today.lastOfMonth, today: today)
            print("Cash check", a.name, String(describing: c))
        }
        for (id, why) in s.countedOnTop { print("  \(data.rule(id)?.name ?? "?"): \(why.text(today: today))") }
    } else {
        print("\nForecast uses the spending estimates")
    }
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
        // Records start on Sep 1, so September is a full month (#208).
        data.transactions = [
            t(Day(2026, 9, 1), "Corner Market", -58_000, groceries), t(Day(2026, 10, 12), "Corner Market", -62_000, groceries),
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
        // Into next month's plan for a category instead. All of what was left moves: a closed month ends on plan, so
        // closing with less would pass the rest on to December's day to day too (#229).
        var h2 = household()
        h2.data.closeMonth(nov, leftover: left, to: .category(h2.fun), label: "December's Fun")
        expect(month(h2).allNodes.first { $0.id == h2.fun }?.ownPlanned == 20_000 + left)
        expect(month(h2).yoursToSpend == month(household()).yoursToSpend + left)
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
        let hist = BudgetEngine.history(h.data, categories: [h.groceries], before: today, today: today)
        expect(hist.months.count == 3 && hist.median == 58_000 && hist.lastThreeAverage == 58_333, "\(hist.months.map(\.spent))")
        let p = ProjectionEngine.project(h.data, today: today)
        let s = BudgetEngine.suggestions(h.data, projection: p, month: today)
        let food = s.first { $0.category.name == "Food" }
        expect(food?.typical == 58_000 && food?.covers.contains(h.groceries) == true, "\(String(describing: food?.typical))")
        BudgetEngine.apply(s.map { ($0, $0.typical) }, cushion: 15_000, from: today, to: &h.data)
        expect(h.data.category(h.groceries)?.monthlyBudget == 0 && h.data.categories.first { $0.name == "Food" }?.monthlyBudget == 58_000)
        expect(h.data.categories.first { $0.name == "Cushion" }?.monthlyBudget == 15_000)
        let unfiled = BudgetEngine.unfiled(h.data, month: today)
        expect(unfiled.count == 1 && unfiled[0].suggestion == h.groceries, "\(unfiled.map(\.suggestion))")
        h.data.file(unfiled[0].transaction.id, under: h.groceries)
        expect(BudgetEngine.unfiled(h.data, month: today).isEmpty)
    }

    /// Planning a month ahead goes by full months only: December isn't over on Wed 9 Dec, so January plans from
    /// September to November, $580.00, $620.00 and $550.00: $583.33 on average, and Build from what you spend starts
    /// Food at the middle one, $580.00. February plans from the same three. With only November's $550.00 and the $150.00
    /// so far in December, January suggests $550.00; with only December's, there's nothing to go on. On Fri 1 Jan 2027,
    /// December is over, and January plans from October to December.
    func planningAMonthAhead() {
        let h = household()
        let jan = Day(2027, 1, 1), feb = Day(2027, 2, 1)
        let p = ProjectionEngine.project(h.data, today: today)
        func food(_ d: AppData, _ m: Day, _ p: Projection) -> Cents? {
            BudgetEngine.suggestions(d, projection: p, month: m).first { $0.category.name == "Food" }?.typical
        }
        for m in [jan, feb] {
            let hist = BudgetEngine.history(h.data, categories: [h.groceries], before: m, today: today)
            expect(hist.months.map(\.month) == [Day(2026, 9, 1), Day(2026, 10, 1), Day(2026, 11, 1)]
                   && hist.lastThreeAverage == 58_333, "\(m): \(hist.months.map { "\($0.month) \($0.spent)" })")
            expect(food(h.data, m, p) == 58_000, "\(m): \(String(describing: food(h.data, m, p)))")
        }
        var short = h
        short.data.transactions.removeAll { $0.date < Day(2026, 11, 1) }
        expect(food(short.data, jan, ProjectionEngine.project(short.data, today: today)) == 55_000)
        short.data.transactions.removeAll { $0.date < Day(2026, 12, 1) }
        let dec = BudgetEngine.history(short.data, categories: [h.groceries], before: jan, today: today)
        expect(dec.months.isEmpty && dec.lastThreeAverage == nil, "\(dec.months.map(\.spent))")
        expect(food(short.data, jan, ProjectionEngine.project(short.data, today: today)) == 0)

        expect(BudgetEngine.historyEnd(before: jan, today: today) == Day(2026, 12, 1)
               && BudgetEngine.historyEnd(before: today, today: today) == Day(2026, 12, 1)
               && BudgetEngine.historyEnd(before: Day(2026, 11, 1), today: today) == Day(2026, 11, 1))

        let newYear = Day(2027, 1, 1)
        let after = BudgetEngine.history(h.data, categories: [h.groceries], before: jan, today: newYear)
        expect(after.months.suffix(3).map(\.spent) == [62_000, 55_000, 15_000], "\(after.months.map(\.spent))")
    }

    /// Records that start part way through a month don't count it once a later month is over (#208): starting Wed 25
    /// Nov, January planned on Sat 9 Jan 2027 goes by December only. On Wed 9 Dec, November is all there is, so it
    /// counts, as before. Records from Sun 1 Nov count November in both.
    func firstFullMonth() {
        let jan = Day(2027, 1, 1), nov = Day(2026, 11, 1), dec = Day(2026, 12, 1)
        func starting(_ first: Day) -> AppData {
            var d = household().data
            d.transactions.removeAll { $0.date < dec }
            d.transactions.append(Transaction(accountID: d.accounts[0].id, date: first, payee: "Corner Market", amount: -40_000,
                                              categoryID: d.categoryID(named: "Groceries")))
            return d
        }
        func months(_ d: AppData, today: Day) -> [Day] {
            BudgetEngine.history(d, categories: [d.categoryID(named: "Groceries")!], before: jan, today: today).months.map(\.month)
        }
        let late = starting(Day(2026, 11, 25)), first = starting(nov)
        expect(months(late, today: Day(2027, 1, 9)) == [dec], "\(months(late, today: Day(2027, 1, 9)))")
        expect(months(late, today: today) == [nov], "a part month alone: \(months(late, today: today))")
        expect(months(first, today: Day(2027, 1, 9)) == [nov, dec] && months(first, today: today) == [nov], "from the 1st")
        expect(BudgetEngine.historyStart(late, end: jan) == dec && BudgetEngine.historyStart(late, end: dec) == nov
               && BudgetEngine.historyStart(AppData(), end: jan) == nil, "historyStart")
        // A suggestion for January on 9 Jan: December's $150, not the higher of it and November's $400.
        let p = ProjectionEngine.project(late, today: Day(2027, 1, 9))
        let food = BudgetEngine.suggestions(late, projection: p, month: jan).first { $0.category.name == "Food" }?.typical
        expect(food == 15_000, "\(String(describing: food))")
    }

    /// The first month counted is always a month there's data in or after, never after the month planned, and is
    /// skipped only when records start after its 1st and a later month is over. A history that starts before the
    /// records' first month doesn't change.
    func firstFullMonthRule() {
        for first in [Day(2026, 11, 1), Day(2026, 11, 2), Day(2026, 11, 30), Day(2027, 2, 28)] {
            for end in [Day(2026, 11, 1), Day(2026, 12, 1), Day(2027, 1, 1), Day(2027, 3, 1), Day(2028, 1, 1)] {
                let s = BudgetEngine.firstFullMonth(firstDay: first, end: end)
                let skipped = s != first.firstOfMonth
                expect(s >= first.firstOfMonth && s <= first.firstOfMonth.adding(months: 1), "\(first) \(end): \(s)")
                expect(skipped == (first.day > 1 && first.firstOfMonth.adding(months: 1) < end), "\(first) \(end): \(s)")
            }
        }
        var long = household().data
        long.transactions.append(Transaction(accountID: long.accounts[0].id, date: Day(2026, 8, 14), payee: "Corner Market",
                                             amount: -1_000, categoryID: long.categoryID(named: "Groceries")))
        let h = BudgetEngine.history(long, categories: [long.categoryID(named: "Groceries")!], before: today, today: today, months: 3)
        expect(h.months.map(\.spent) == [58_000, 62_000, 55_000], "\(h.months.map(\.spent))")
    }

    /// Changing a plan from a month on leaves the months before it as they were.
    func datedPlans() {
        var h = household()
        let nov = Day(2026, 11, 1), jan = Day(2027, 1, 1)
        h.data.setPlan(h.insurance, to: 30_000, month: today, onlyThisMonth: false)
        let c = h.data.category(h.insurance)!
        expect(h.data.planned(c, in: nov) == 10_000 && h.data.planned(c, in: today) == 30_000 && h.data.planned(c, in: jan) == 30_000)
        let p = ProjectionEngine.project(h.data, today: today)
        let pot = BudgetEngine.pots(h.data, projection: p, month: today).first { $0.id == h.insurance }!
        expect(pot.balance == 3 * 10_000 + 30_000, "\(pot.balance)")
        // A second change keeps both earlier plans.
        h.data.setPlan(h.insurance, to: 5_000, month: jan, onlyThisMonth: false)
        let c2 = h.data.category(h.insurance)!
        expect(h.data.planned(c2, in: nov) == 10_000 && h.data.planned(c2, in: today) == 30_000 && h.data.planned(c2, in: jan) == 5_000)
        // Going back to an earlier month replaces what came after it.
        h.data.setPlan(h.insurance, to: 20_000, month: nov, onlyThisMonth: false)
        let c3 = h.data.category(h.insurance)!
        expect(h.data.planned(c3, in: Day(2026, 10, 1)) == 10_000 && h.data.planned(c3, in: today) == 20_000
               && h.data.planned(c3, in: jan) == 20_000)
    }

    /// Pots count only what's spent from them, are listed whenever they're funded, and count each month's plan.
    func potFunding() {
        var h = household()
        let jan = Day(2027, 1, 1)
        // A transfer into savings filed under the pot isn't spending from it.
        if let i = h.data.rules.firstIndex(where: { $0.name == "To savings" }) {
            h.data.rules[i].categoryID = h.insurance
            h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 11, 21), payee: "To savings",
                                                   amount: -50_000, categoryID: h.insurance, ruleID: h.data.rules[i].id,
                                                   fulfills: Day(2026, 11, 21)))
        }
        var p = ProjectionEngine.project(h.data, today: today)
        var pot = BudgetEngine.pots(h.data, projection: p, month: today).first { $0.id == h.insurance }!
        expect(pot.balance == 40_000, "savings aren't spent from the pot: \(pot.balance)")
        expect(BudgetEngine.history(h.data, categories: [h.insurance], before: today, today: today).months.allSatisfy { $0.spent == 0 })
        expect(BudgetEngine.entries(h.data, projection: p, month: Day(2026, 11, 1), categories: [h.insurance]).isEmpty)
        // A one-month plan in January counts toward what's due in March.
        h.data.setPlan(h.insurance, to: 70_000, month: jan, onlyThisMonth: true)
        p = ProjectionEngine.project(h.data, today: today)
        pot = BudgetEngine.pots(h.data, projection: p, month: today).first { $0.id == h.insurance }!
        expect(pot.short == 0, "\(pot.short)")
        // A pot funded only by one month's plan is still listed.
        let gifts = h.data.addCategory(name: "Gifts", under: nil)!
        h.data.setKind(gifts, .irregular)
        h.data.setPlan(gifts, to: 5_000, month: today, onlyThisMonth: true)
        expect(BudgetEngine.pots(h.data, projection: p, month: today).contains { $0.id == gifts && $0.balance == 5_000 })
    }

    /// Merging a category carries what was covered or closed into it; deleting one it refers to isn't allowed.
    func mergingKeepsTheBook() {
        var h = household()
        let nov = Day(2026, 11, 1)
        let other = h.data.addCategory(name: "Home insurance", under: nil)!
        h.data.setKind(other, .irregular)
        h.data.closeMonth(nov, leftover: 10_000, to: .pot(h.insurance), label: "Car insurance")
        expect(!h.data.canDeleteCategory(h.insurance) || h.data.usage(of: h.insurance).total > 0)
        let p = ProjectionEngine.project(h.data, today: today)
        let before = BudgetEngine.pots(h.data, projection: p, month: today).first { $0.id == h.insurance }!.balance
        h.data.mergeCategory(h.insurance, into: other)
        let after = BudgetEngine.pots(h.data, projection: ProjectionEngine.project(h.data, today: today), month: today)
            .first { $0.id == other }
        expect(after?.balance == before, "\(String(describing: after?.balance)) \(before)")
        let fresh = h.data.addCategory(name: "Boat", under: nil)!
        h.data.cover(h.fun, amount: 1_000, in: today, from: .category(fresh))
        expect(!h.data.canDeleteCategory(fresh), "a category money moved from can't be deleted")
    }

    /// Building a budget plans from the chosen month on, plans groups as one, and never plans bills.
    func buildingABudget() {
        var h = household()
        let nov = Day(2026, 11, 1), jan = Day(2027, 1, 1)
        h.data.setPlan(h.groceries, to: 70_000, month: jan, onlyThisMonth: true)
        let p = ProjectionEngine.project(h.data, today: today)
        let s = BudgetEngine.suggestions(h.data, projection: p, month: today)
        BudgetEngine.apply(s.map { ($0, $0.typical) }, cushion: 0, from: today, to: &h.data)
        let g = h.data.category(h.groceries)!
        expect(h.data.planned(g, in: nov) == 60_000 && h.data.planned(g, in: today) == 0 && h.data.planned(g, in: jan) == 0,
               "earlier months keep their plan; later one-month plans give way")
        // Groceries shares Food's plan.
        let b = month(h)
        let food = b.envelopes.first { $0.node.category.name == "Food" }
        expect(food?.planned == 58_000 && food?.spent == 15_000 && food?.categories.contains(h.groceries) == true,
               "\(String(describing: food?.spent))")
        expect(!b.envelopes.contains { $0.id == h.groceries })
        // A day-to-day category inside a fixed one is suggested on its own, not through its parent.
        var h2 = household()
        let food2 = h2.data.categories.first { $0.name == "Food" }!.id
        h2.data.setBudgetKind(food2, .fixed)
        let s2 = BudgetEngine.suggestions(h2.data, projection: ProjectionEngine.project(h2.data, today: today), month: today)
        expect(s2.contains { $0.id == h2.groceries } && !s2.contains { $0.id == food2 }, "\(s2.map(\.category.name))")
    }

    /// Building a budget with a cushion, when there's no Cushion category yet, adds one planned from the chosen month
    /// on, like the other plans: the months before it plan nothing for it (#171).
    func buildingANewCushion() {
        var h = household()
        let nov = Day(2026, 11, 1), jan = Day(2027, 1, 1)
        expect(!h.data.categories.contains { $0.name == "Cushion" }, "no Cushion to start with")
        let s = BudgetEngine.suggestions(h.data, projection: ProjectionEngine.project(h.data, today: today), month: today)
        BudgetEngine.apply(s.map { ($0, $0.typical) }, cushion: 15_000, from: today, to: &h.data)
        guard let c = h.data.categories.first(where: { $0.name == "Cushion" && $0.parentID == nil }) else {
            return expect(false, "Build added a Cushion")
        }
        expect(h.data.planned(c, in: nov) == 0 && h.data.planned(c, in: today) == 15_000 && h.data.planned(c, in: jan) == 15_000,
               "planned \(h.data.planned(c, in: nov)), \(h.data.planned(c, in: today)), \(h.data.planned(c, in: jan))")
        expect(c.budgetKind == .dayToDay, "the Cushion is day to day")
        expect(!month(h, nov).inBudget.contains { $0.id == c.id }, "November has no Cushion plan")
        expect(month(h).inBudget.first { $0.id == c.id }?.planned == 15_000, "December plans the cushion")
    }

    /// Only the part of a split transaction with no category needs one.
    func partlyFiled() {
        var h = household()
        var t = Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Hardware store", amount: -10_000)
        t.lines = [LineItem(name: "Paint", amount: 8_000, categoryID: h.hobbies)]
        h.data.transactions.append(t)
        let u = BudgetEngine.unfiled(h.data, month: today).first { $0.transaction.id == t.id }
        expect(u?.amount == 2_000, "\(String(describing: u?.amount))")
        expect(month(h).uncategorizedSpent == 3_000 + 2_000)
    }
}


extension BudgetPlanChecks {
    /// A bill paid this month for more than it was scheduled for is pointed out; less, or nothing scheduled, isn't.
    func billsOver() {
        var h = household()
        expect(BudgetEngine.billsOver(h.data, month: today).isEmpty, "everything was paid as scheduled")
        func paid(_ payee: String, _ amount: Cents) {
            if let i = h.data.transactions.firstIndex(where: { $0.payee == payee && $0.date.month == 12 }) {
                h.data.transactions[i].amount = amount
            }
        }
        paid("Phone", -9_200)
        // Paid for less, and paid 50 cents over: neither is a real difference.
        paid("Pottery class", -4_550)
        var over = BudgetEngine.billsOver(h.data, month: today)
        expect(over.count == 1 && over.first?.name == "Phone" && over.first?.over == 1_200 && over.first?.expected == 8_000,
               "\(over.map { "\($0.name) \($0.over)" })")
        expect(over.first?.categoryID == h.phone, "it's filed under Phone")
        paid("Pottery class", -4_000)
        expect(BudgetEngine.billsOver(h.data, month: today).map(\.name) == ["Phone"], "paid for less says nothing")
        // A payment with nothing scheduled says nothing, and neither does one with no item behind it.
        let parking = RecurringRule(name: "Parking", direction: .expense, amount: .fixed(0),
                                    schedule: Schedule(.monthly(.day(6)), start: Day(2026, 9, 1)), accountID: h.chequing,
                                    categoryID: h.phone)
        h.data.rules.append(parking)
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 6), payee: "Parking", amount: -2_000,
                                               categoryID: h.phone, ruleID: parking.id, fulfills: Day(2026, 12, 6)))
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 6), payee: "Phone shop", amount: -5_000,
                                               categoryID: h.phone))
        expect(BudgetEngine.billsOver(h.data, month: today).map(\.name) == ["Phone"])
        // Only the categories asked about, and only this month.
        expect(BudgetEngine.billsOver(h.data, month: today, categories: [h.hobbies]).isEmpty)
        expect(BudgetEngine.billsOver(h.data, month: today, categories: [h.phone]).count == 1)
        // One with no category is always among them: it shows nowhere else on the Budget.
        var unfiled = h.data
        for i in unfiled.rules.indices where unfiled.rules[i].name == "Phone" { unfiled.rules[i].categoryID = nil }
        for i in unfiled.transactions.indices where unfiled.transactions[i].payee == "Phone" { unfiled.transactions[i].categoryID = nil }
        expect(BudgetEngine.billsOver(unfiled, month: today, categories: [h.hobbies]).map(\.name) == ["Phone"], "a bill with no category")
        expect(BudgetEngine.billsOver(h.data, month: Day(2026, 11, 1)).isEmpty)

        // A bill with a template is held to its estimate, not to the bill that came in.
        guard let r = h.data.rules.firstIndex(where: { $0.name == "Phone" }) else { return expect(false, "no phone") }
        let plan = BillLine(name: "Plan", basis: .fixed, fixed: 7_500)
        h.data.rules[r].bill = BillTemplate(lines: [plan])
        h.data.rules[r].bills = [Bill(date: Day(2026, 12, 1), lines: [LineItem(name: "Plan", amount: 9_200, billLineID: plan.id)])]
        over = BudgetEngine.billsOver(h.data, month: today)
        expect(over.first?.expected == 7_500 && over.first?.over == 1_700, "\(over.map { "\($0.expected) \($0.over)" })")
        // Once the template has learned from that bill, it's still held to what the bills before it gave.
        h.data.rules[r].bills?.insert(Bill(date: Day(2026, 11, 1), lines: [LineItem(name: "Plan", amount: 7_000, billLineID: plan.id)]), at: 0)
        h.data.rules[r].bill?.lines[0].fixed = 9_200
        over = BudgetEngine.billsOver(h.data, month: today)
        expect(over.first?.expected == 7_000 && over.first?.over == 2_200, "\(over.map { "\($0.expected) \($0.over)" })")
        // The Budget screen's bills are fixed: Phone is one of them.
        let fixed = Set(month(h).allNodes.filter { $0.kind == .fixed }.map(\.id))
        expect(fixed.contains(h.phone))
    }

    /// Lowering a day-to-day plan keeps the category day to day, though its class now makes up most of it (#126).
    func planKeepsItsPlace() {
        func kind(_ h: Household) -> BudgetKind? { month(h).allNodes.first { $0.id == h.hobbies }?.kind }
        // Hobbies' $45 class is three quarters or more of $60, $50 and $0: left to itself, Financy would call it fixed.
        for plan: Cents in [10_000, 6_000, 5_000, 0] {
            var h = household()
            h.data.setPlan(h.hobbies, to: plan, month: today, onlyThisMonth: false)
            expect(kind(h) == .dayToDay, "planned \(plan): \(String(describing: kind(h)))")
            // The forecast spends it as a day-to-day plan, not only the class.
            let s = ProjectionEngine.project(h.data, today: today).budgetSpending
            expect(s?.plannedThisMonth == 60_000 + 20_000 + plan, "planned \(plan): \(String(describing: s?.plannedThisMonth))")
            // "Where Financy puts it" still puts it back.
            h.data.setBudgetKind(h.hobbies, nil)
            expect(kind(h) == (plan == 10_000 ? .dayToDay : .fixed), "planned \(plan), put back: \(String(describing: kind(h)))")
        }
        // A plan for one month doesn't change where it goes, so it's left to Financy, and the month planned at nothing
        // stays a day-to-day plan.
        var month0 = household()
        month0.data.setPlan(month0.hobbies, to: 0, month: today, onlyThisMonth: true)
        expect(month0.data.category(month0.hobbies)?.budgetKind == nil && kind(month0) == .dayToDay)
        // Planning from past spending keeps it day to day too.
        var suggested = household()
        let p = ProjectionEngine.project(suggested.data, today: today)
        let hobbies = BudgetEngine.suggestions(suggested.data, projection: p, month: today).filter { $0.id == suggested.hobbies }
        expect(hobbies.count == 1)
        BudgetEngine.apply(hobbies.map { ($0, 5_000) }, cushion: 0, from: today, to: &suggested.data)
        expect(kind(suggested) == .dayToDay, "suggested: \(String(describing: kind(suggested)))")
        // A plan that doesn't move it leaves it to Financy.
        var raised = household()
        raised.data.setPlan(raised.hobbies, to: 40_000, month: today, onlyThisMonth: false)
        expect(raised.data.category(raised.hobbies)?.budgetKind == nil && kind(raised) == .dayToDay)
    }
}

extension BudgetPlanChecks: CheckList {
    static var checks: [Check] {
        [
            ("addsUp", { BudgetPlanChecks().addsUp() }),
            ("pace", { BudgetPlanChecks().pace() }),
            ("covering", { BudgetPlanChecks().covering() }),
            ("closing", { BudgetPlanChecks().closing() }),
            ("pots", { BudgetPlanChecks().pots() }),
            ("planning", { BudgetPlanChecks().planning() }),
            ("fromHistory", { BudgetPlanChecks().fromHistory() }),
            ("planningAMonthAhead", { BudgetPlanChecks().planningAMonthAhead() }),
            ("datedPlans", { BudgetPlanChecks().datedPlans() }),
            ("potFunding", { BudgetPlanChecks().potFunding() }),
            ("mergingKeepsTheBook", { BudgetPlanChecks().mergingKeepsTheBook() }),
            ("buildingABudget", { BudgetPlanChecks().buildingABudget() }),
            ("buildingANewCushion", { BudgetPlanChecks().buildingANewCushion() }),
            ("partlyFiled", { BudgetPlanChecks().partlyFiled() }),
            ("billsOver", { BudgetPlanChecks().billsOver() }),
            ("planKeepsItsPlace", { BudgetPlanChecks().planKeepsItsPlace() }),
            ("firstFullMonth", { BudgetPlanChecks().firstFullMonth() }),
            ("firstFullMonthRule", { BudgetPlanChecks().firstFullMonthRule() }),
        ]
    }
}
