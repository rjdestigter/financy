import Foundation
import FinanceCore

/// "Clear my budget" on the Budget: day-to-day plans go to nothing from this month on, Undo brings every one back, and
/// nothing else changes. On the made-up household in `BudgetForecastChecks`, with its weekly spending estimate.
struct ClearBudgetChecks {
    let today = Day(2026, 12, 9)
    var month: Day { today.firstOfMonth }
    let base = BudgetForecastChecks()

    /// The household with plans in every shape: a plan changed this month (November keeps the old one), a past month
    /// planned on its own, a later one, and this month planned at nothing on purpose.
    func household() -> (h: BudgetPlanChecks.Household, estimate: UUID) {
        var (h, estimate) = base.household()
        h.data.setPlan(h.fun, to: 25_000, month: month, onlyThisMonth: false)
        h.data.setPlan(h.groceries, to: 55_000, month: Day(2026, 11, 1), onlyThisMonth: true)
        h.data.setPlan(h.groceries, to: 70_000, month: Day(2027, 1, 1), onlyThisMonth: true)
        h.data.setPlan(h.hobbies, to: 0, month: Day(2027, 2, 1), onlyThisMonth: true)
        return (h, estimate)
    }

    /// Months around this one, for comparing plans.
    func months(_ range: ClosedRange<Int>) -> [Day] { range.map { month.adding(months: $0) } }

    /// The data with every category's plans and place on the Budget taken from `from`: what's left to compare once
    /// clearing's own change is set aside.
    func withPlans(of from: AppData, _ d: AppData) -> AppData {
        var out = d
        for i in out.categories.indices {
            guard let c = from.category(out.categories[i].id) else { continue }
            out.categories[i].monthlyBudget = c.monthlyBudget
            out.categories[i].monthPlans = c.monthPlans
            out.categories[i].planSince = c.planSince
            out.categories[i].planHistory = c.planHistory
            out.categories[i].budgetKind = c.budgetKind
            out.categories[i].budgetKindSince = c.budgetKindSince
        }
        return out
    }

    /// Day-to-day plans go from this month on; past months, bills, set-asides and everything else stay.
    func clearsOnlyDayToDayPlans() {
        let (h, estimate) = household()
        let before = h.data
        expect(ProjectionEngine.project(before, today: today).budgetSpending != nil, "the budget is in charge before")
        var after = before
        let cleared = after.clearDayToDayPlans(from: today)
        // Food has no plan of its own; Phone and Gym are bills, Car insurance is set aside.
        expect(Set(cleared) == [h.groceries, h.fun, h.hobbies], "\(cleared.compactMap { before.category($0)?.name })")

        for id in cleared {
            let c = after.category(id)!
            for m in months(0...24) { expect(after.basePlan(c, in: m) == 0, "\(c.name) has no plan in \(m)") }
        }
        // Past months keep every plan, the ones changed this month included.
        for c in before.categories {
            let now = after.category(c.id)!
            for m in months(-24...(-1)) {
                expect(before.basePlan(c, in: m) == after.basePlan(now, in: m) && before.planned(c, in: m) == after.planned(now, in: m),
                       "\(c.name) keeps its \(m) plan")
            }
        }
        let fun = after.category(h.fun)!, groceries = after.category(h.groceries)!
        expect(after.basePlan(fun, in: Day(2026, 11, 1)) == 20_000 && after.basePlan(groceries, in: Day(2026, 11, 1)) == 55_000)
        // Bills and money set aside keep theirs.
        for id in [h.gym, h.insurance, h.phone] { expect(after.category(id) == before.category(id), "\(before.category(id)!.name) untouched") }
        // Hobbies has a regular class: with no plan it would move to Bills and fixed. It stays day to day, as when its
        // plan is set to nothing by hand.
        expect(before.category(h.hobbies)!.budgetKind == nil && after.category(h.hobbies)!.budgetKind == .dayToDay)
        for c in before.categories where c.id != h.hobbies { expect(after.category(c.id)!.budgetKind == c.budgetKind, c.name) }
        // Nothing else changed: categories, transactions, scheduled items, accounts, settings.
        expect(withPlans(of: before, after) == before, "only plans changed")
        expect(after.categories.map(\.id) == before.categories.map(\.id) && after.transactions == before.transactions
               && after.rules == before.rules && after.accounts == before.accounts && after.settings == before.settings)

        // The forecast goes back to the estimate, and the Budget shows nothing planned for day to day.
        let p = ProjectionEngine.project(after, today: today)
        expect(p.budgetSpending == nil && p.items.contains { $0.source == .rule(estimate) } && !p.items.contains { $0.source == .budget },
               "the estimate is the forecast's spending again")
        expect(BudgetEngine.afterClearing(after, today: today) == .estimates(15_000 * 52 / 12), "the Budget names the estimate")
        let b = BudgetEngine.month(after, projection: p, month: today)
        expect(b.dayToDayPlanned == 0, "\(b.dayToDayPlanned)")
        expect(b.allNodes.first { $0.id == h.hobbies }?.kind == .dayToDay)
        // Nothing's left to clear, and clearing again changes nothing.
        expect(after.dayToDayPlans(from: today).isEmpty)
        var again = after
        expect(again.clearDayToDayPlans(from: today).isEmpty && again == after, "clearing again is no change")
    }

    /// Undo puts back the data as it was, plan for plan, and the forecast with it.
    func undoGivesItAllBack() {
        let before = household().h.data
        var after = before
        after.clearDayToDayPlans(from: today)
        let undo = DataUndo(before: before, after: after)
        expect(undo.isSafe(on: after) && undo.before != after, "Undo has the clearing to take back")
        let restored = undo.before
        expect(restored == before, "identical data")
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        expect((try? enc.encode(restored)) == (try? enc.encode(before)), "identical in the file")
        func key(_ d: AppData) -> [String] { ProjectionEngine.project(d, today: today).items.map { "\($0.date) \($0.amount) \($0.name)" } }
        expect(key(restored) == key(before), "the forecast is back")
    }

    /// With no spending estimate running, one that's paused, or one filed under a bill, clearing leaves the forecast
    /// with no day-to-day spending at all, which the Budget says before you clear (`BudgetEngine.afterClearing`).
    func withoutAnEstimate() {
        let (h, estimate) = household()
        var none = h.data, paused = h.data, underABill = h.data
        none.rules.removeAll { $0.id == estimate }
        paused.rules[paused.rules.firstIndex { $0.id == estimate }!].isActive = false
        underABill.rules[underABill.rules.firstIndex { $0.id == estimate }!].categoryID = h.phone
        for var d in [none, paused, underABill] {
            expect(ProjectionEngine.project(d, today: today).budgetSpending != nil)
            d.clearDayToDayPlans(from: today)
            expect(BudgetEngine.afterClearing(d, today: today) == .nothing, "nothing to go back to")
            let p = ProjectionEngine.project(d, today: today)
            expect(p.budgetSpending == nil && !p.items.contains { $0.source == .budget }, "no day-to-day spending from the budget")
        }
    }

    /// What covering and closing moved stays: those adjustments add up to nothing across categories and months, and
    /// some belong to months already closed. The account spending comes from stays chosen.
    func keepsTheBookAndTheAccount() {
        var (h, _) = household()
        h.data.cover(h.groceries, amount: 4_000, in: today, from: .category(h.fun))
        h.data.closeMonth(Day(2026, 11, 1), leftover: 6_000, to: .category(h.fun), label: "Fun")
        h.data.settings.budgetAccountID = h.chequing
        var after = h.data
        after.clearDayToDayPlans(from: today)
        expect(after.budgetBook == h.data.budgetBook && after.settings.budgetAccountID == h.chequing)
        // Only what was moved is left on each plan: Groceries +40, Fun −40 and +60.
        expect(after.planned(after.category(h.groceries)!, in: today) == 4_000)
        expect(after.planned(after.category(h.fun)!, in: today) == 2_000)
        // So the forecast still follows the budget for those $60, and the Budget says so before you clear.
        expect(BudgetEngine.afterClearing(after, today: today) == .stillPlanned(6_000), "\(BudgetEngine.afterClearing(after, today: today))")
    }

    /// On the demo household: everything day to day is cleared, and past months and bills keep theirs.
    func demo() {
        let before = Demo.make(today: today)
        var after = before
        let cleared = after.clearDayToDayPlans(from: today)
        expect(!cleared.isEmpty && after.dayToDayPlans(from: today).isEmpty, "\(cleared.count)")
        expect(withPlans(of: before, after) == before, "only plans changed")
        for c in before.categories where !cleared.contains(c.id) { expect(after.category(c.id) == c, "\(c.name) untouched") }
        let p = ProjectionEngine.project(after, today: today)
        expect(p.budgetSpending == nil && BudgetEngine.month(after, projection: p, month: today).dayToDayPlanned == 0)
        for c in before.categories {
            for m in months(-12...(-1)) { expect(before.basePlan(c, in: m) == after.basePlan(after.category(c.id)!, in: m), c.name) }
        }
    }
}

extension ClearBudgetChecks: CheckList {
    static var checks: [Check] {
        [
            ("clearsOnlyDayToDayPlans", { ClearBudgetChecks().clearsOnlyDayToDayPlans() }),
            ("undoGivesItAllBack", { ClearBudgetChecks().undoGivesItAllBack() }),
            ("withoutAnEstimate", { ClearBudgetChecks().withoutAnEstimate() }),
            ("keepsTheBookAndTheAccount", { ClearBudgetChecks().keepsTheBookAndTheAccount() }),
            ("demo", { ClearBudgetChecks().demo() }),
        ]
    }
}
