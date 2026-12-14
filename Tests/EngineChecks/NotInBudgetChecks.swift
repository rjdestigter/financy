import Foundation
import FinanceCore

/// "Not in your budget" on the Budget (issue #116): a day-to-day category with no plan of its own and none above it to
/// share leaves the list for one row at the bottom. Remove from budget puts one there, and a plan brings it back.
/// On the made-up demo household.
struct NotInBudgetChecks {
    let today = Day(2026, 12, 11)
    var month: Day { today.firstOfMonth }

    func project(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today, months: 3) }
    func budget(_ d: AppData, _ m: Day? = nil) -> BudgetMonth {
        BudgetEngine.month(d, projection: project(d), month: m ?? month)
    }
    func id(_ d: AppData, _ name: String) -> UUID { d.categories.first { $0.name == name }!.id }
    func listed(_ b: BudgetMonth, _ c: UUID) -> Bool { b.inBudget.contains { $0.categories.contains(c) } }
    func out(_ b: BudgetMonth, _ c: UUID) -> Bool { b.notInBudget.categories.contains { $0.id == c } }

    /// Taking a category out moves it to the row, with what's spent in it, and what's left stays the same.
    func spendingStillCounts() {
        var d = Demo.make(today: today)
        let coffee = id(d, "Coffee")
        let before = budget(d)
        let spent = before.allNodes.first { $0.id == coffee }!.ownSpent
        expect(spent > 0 && before.notInBudget.isEmpty, "the demo plans every day-to-day category: \(before.notInBudget)")
        d.removeFromBudget(coffee, from: month)
        let b = budget(d)
        expect(!listed(b, coffee) && out(b, coffee), "Coffee is under Not in your budget")
        expect(b.notInBudget.spent == spent, "with what's spent in it: \(b.notInBudget.spent)")
        expect(b.left == before.left && b.dayToDaySpent == before.dayToDaySpent, "still counted: \(b.left) \(before.left)")
        expect(b.dayToDayPlanned == before.dayToDayPlanned - before.allNodes.first { $0.id == coffee }!.ownPlanned)
        // From this month on, the way Build plans: last month keeps its plan, and "Clear my budget" has it no more.
        expect(budget(d, month.adding(months: -1)).inBudget.contains { $0.id == coffee }, "November keeps its plan")
        expect(out(budget(d, month.adding(months: 1)), coffee), "and January has none")
        expect(!d.dayToDayPlans(from: month).contains(coffee), "nothing for Clear my budget to clear")
    }

    /// A category inside a planned group that's taken out shares the group's plan instead.
    func sharesThePlanAbove() {
        var d = Demo.make(today: today)
        let home = id(d, "Home"), supplies = id(d, "Household supplies")
        d.removeFromBudget(supplies, from: month)
        let b = budget(d)
        expect(!out(b, supplies), "not under Not in your budget")
        expect(b.inBudget.first { $0.id == home }?.categories.contains(supplies) == true, "it shares Home's plan")
    }

    /// While the plans come to less than the spending estimate, taking a category out doesn't change the forecast:
    /// what it no longer plans is still spent as "Not planned yet" (#137).
    func forecastUnchanged() {
        var d = Demo.make(today: today)
        d.removeFromBudget(id(d, "Groceries"), from: month)
        let p = project(d)
        guard let s = p.budgetSpending else { return expect(false, "the plans run the forecast") }
        expect(s.plannedThisMonth < s.estimatePerMonth, "the plans come to less than the estimate: \(s)")
        var less = d
        less.removeFromBudget(id(d, "Takeout"), from: month)
        let q = project(less)
        let spending = BudgetForecastChecks().spending
        for m in [month, month.adding(months: 1), month.adding(months: 2)] {
            expect(spending(p, m) == spending(q, m), "\(m.monthYear): \(spending(p, m)) → \(spending(q, m))")
        }
        expect((q.budgetSpending?.notPlannedPerMonth ?? 0) > s.notPlannedPerMonth, "more of it is not planned yet")
    }

    /// A month planned at $0 on purpose stays a row of its own, in a group with no plan too.
    func oneMonthAtNothingStaysARow() {
        var d = Demo.make(today: today)
        let coffee = id(d, "Coffee")
        d.setPlan(coffee, to: 0, month: month, onlyThisMonth: true)
        let b = budget(d)
        expect(b.inBudget.first { $0.id == coffee }?.planned == 0 && !out(b, coffee), "a $0 row for December")
        expect(budget(d, month.adding(months: 1)).inBudget.first { $0.id == coffee }?.planned == 7_000, "January keeps $70")
        // Inside Food, which has no plan of its own.
        let snacks = d.addCategory("Snacks", under: id(d, "Food"), plan: 0, from: month)!
        expect(out(budget(d), snacks), "with no plan, Snacks is under Not in your budget")
        d.setPlan(snacks, to: 0, month: month, onlyThisMonth: true)
        expect(budget(d).inBudget.contains { $0.id == snacks }, "planned at $0 for December, a row of its own")
        // Inside Home, which has a plan: its own $0 row, rather than sharing Home's.
        let home = id(d, "Home"), supplies = id(d, "Household supplies")
        d.setPlan(supplies, to: 0, month: month, onlyThisMonth: true)
        let withHome = budget(d)
        expect(withHome.inBudget.first { $0.id == supplies }?.planned == 0, "Household supplies keeps a $0 row")
        expect(withHome.inBudget.first { $0.id == home }?.categories == [home], "and doesn't share Home's plan")
        // A heading planned at $0 for December, with nothing filed under it directly, keeps its row too.
        let food = id(d, "Food")
        d.setPlan(food, to: 0, month: month, onlyThisMonth: true)
        expect(budget(d).inBudget.contains { $0.id == food }, "Food keeps a $0 row for December")
    }

    /// After "Clear my budget", every day-to-day category is under Not in your budget, and adding one back gives it its
    /// row again, from this month on.
    func clearThenAddBack() {
        var d = Demo.make(today: today)
        let before = budget(d)
        let cleared = d.clearDayToDayPlans(from: month)
        let b = budget(d)
        expect(!cleared.isEmpty && b.inBudget.isEmpty, "no plans on the list: \(b.inBudget.map(\.node.category.name))")
        // Every one but a heading with nothing filed under it directly (Home), whose categories are listed instead.
        let nodes = Dictionary(uniqueKeysWithValues: before.allNodes.map { ($0.id, $0) })
        let dayToDay = before.inBudget.flatMap(\.categories).filter { nodes[$0]!.children.isEmpty || nodes[$0]!.ownSpent != 0 }
        expect(!dayToDay.contains(id(d, "Home")) && dayToDay.count > 5, "\(dayToDay.count)")
        expect(dayToDay.allSatisfy { out(b, $0) }, "every day-to-day category is under Not in your budget")
        expect(b.notInBudget.spent == before.dayToDaySpent - before.uncategorizedSpent, "with all the spending")
        // The spending estimates the forecast goes back to are scheduled there too, and count against what's left.
        expect(b.notInBudget.scheduled + b.uncategorizedScheduled == b.dayToDayScheduled
               && b.left == b.yoursToSpend - b.dayToDaySpent - b.dayToDayScheduled, "it all counts in what's left")

        let groceries = id(d, "Groceries")
        d.setPlan(groceries, to: 90_000, month: month, onlyThisMonth: false)
        let added = budget(d)
        expect(added.inBudget.map(\.id) == [groceries] && added.inBudget[0].planned == 90_000, "Groceries is back at $900")
        expect(!out(added, groceries) && added.notInBudget.categories.count == b.notInBudget.categories.count - 1)
        expect(budget(d, month.adding(months: 1)).inBudget.contains { $0.id == groceries }, "and in January")
        expect(d.dayToDayPlans(from: month) == [groceries], "the one plan Clear my budget would clear now")
    }
}

extension NotInBudgetChecks: CheckList {
    static var checks: [Check] {
        [
            ("spendingStillCounts", { NotInBudgetChecks().spendingStillCounts() }),
            ("sharesThePlanAbove", { NotInBudgetChecks().sharesThePlanAbove() }),
            ("forecastUnchanged", { NotInBudgetChecks().forecastUnchanged() }),
            ("oneMonthAtNothingStaysARow", { NotInBudgetChecks().oneMonthAtNothingStaysARow() }),
            ("clearThenAddBack", { NotInBudgetChecks().clearThenAddBack() }),
        ]
    }
}
