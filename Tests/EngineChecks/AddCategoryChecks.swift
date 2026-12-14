import Foundation
import FinanceCore

/// Adding a category from the Budget screen: its name, its plan, and where it shows.
struct AddCategoryChecks {
    let today = Day(2026, 12, 11)

    func month(_ d: AppData, _ m: Day? = nil) -> BudgetMonth {
        BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today, months: 2), month: m ?? today.firstOfMonth)
    }
    func group(_ d: AppData, _ name: String) -> UUID { d.topCategories.first { $0.name == name }!.id }

    func whereItShows() {
        let demo = Demo.make(today: today)
        let home = group(demo, "Home"), food = group(demo, "Food"), irregular = group(demo, "Irregular")
        expect(demo.category(home)!.monthlyBudget > 0, "the demo's Home has a plan of its own")

        // Inside a planned group with no plan: no row of its own, it shares the group's plan.
        var shared = demo
        let pets = shared.addCategory(" Pet care ", under: home, plan: 0, from: today.firstOfMonth)
        expect(pets != nil && shared.category(pets!)?.name == "Pet care", "added, the name trimmed")
        let b = month(shared)
        expect(!b.envelopes.contains { $0.id == pets }, "no row of its own")
        let homeRow = b.envelopes.first { $0.id == home }
        expect(homeRow?.categories.contains(pets!) == true, "it shares Home's plan")
        expect(homeRow?.planned == month(demo).envelopes.first { $0.id == home }?.planned, "Home's plan is unchanged")

        // With a plan: a row of its own, planned from this month on, and nothing before it.
        var planned = demo
        let own = planned.addCategory("Pet care", under: home, plan: 8_000, from: today.firstOfMonth)!
        let row = month(planned).envelopes.first { $0.id == own }
        expect(row?.planned == 8_000, "its own row at $80: \(String(describing: row?.planned))")
        expect(month(planned, today.firstOfMonth.adding(months: 1)).envelopes.first { $0.id == own }?.planned == 8_000,
               "and next month")
        expect(planned.basePlan(planned.category(own)!, in: today.firstOfMonth.adding(months: -1)) == 0, "nothing last month")
        expect(month(planned).dayToDayPlanned == month(demo).dayToDayPlanned + 8_000, "day to day plans $80 more")

        // A group of its own, with no plan, goes under Not in your budget, where it can be added to the budget.
        var top = demo
        let alone = top.addCategory("Pet care", under: nil, plan: 0, from: today.firstOfMonth)!
        expect(top.category(alone)?.parentID == nil && month(top).notInBudget.categories.contains { $0.id == alone },
               "under Not in your budget")

        // Inside a group with no plan of its own and none given: there's no plan to share, so no row until it has one.
        var unplanned = demo
        expect(demo.category(food)!.monthlyBudget == 0, "the demo's Food has no plan of its own")
        let snacks = unplanned.addCategory("Snacks", under: food, plan: 0, from: today.firstOfMonth)!
        expect(!month(unplanned).inBudget.contains { $0.categories.contains(snacks) }, "no row until it has a plan")
        expect(month(unplanned).notInBudget.categories.contains { $0.id == snacks }, "it's under Not in your budget")

        // Inside a group marked irregular: set aside, plan or not.
        var aside = demo
        let wash = aside.addCategory("Car wash", under: irregular, plan: 2_000, from: today.firstOfMonth)!
        let node = month(aside).allNodes.first { $0.id == wash }
        expect(node?.kind == .setAside && node?.ownPlanned == 2_000, "set aside: \(String(describing: node?.kind))")
    }

    func refusesNames() {
        let demo = Demo.make(today: today)
        let home = group(demo, "Home")
        for (name, parent) in [("", Optional(home)), ("   ", nil), ("household SUPPLIES", home), ("Home", home), ("food", nil)] {
            var d = demo
            expect(d.newCategoryProblem(name, under: parent) != nil, "\"\(name)\" is refused")
            expect(d.addCategory(name, under: parent, plan: 5_000, from: today.firstOfMonth) == nil && d == demo,
                   "\"\(name)\" changes nothing")
        }
        // A plan below nothing isn't dropped quietly: nothing is added.
        var negative = demo
        expect(negative.addCategory("Pet care", under: home, plan: -8_000, from: today.firstOfMonth) == nil && negative == demo,
               "a negative plan changes nothing")
        // The same name in another group is fine.
        expect(demo.newCategoryProblem("Coffee", under: home) == nil)
        expect(demo.newCategoryProblem("Pet care", under: nil) == nil)
    }
}

extension AddCategoryChecks: CheckList {
    static var checks: [Check] {
        [
            ("whereItShows", { AddCategoryChecks().whereItShows() }),
            ("refusesNames", { AddCategoryChecks().refusesNames() }),
        ]
    }
}
