import FinanceCore
import Foundation

/// A payment you've skipped isn't part of the month's plan, whether it's a bill or another fixed payment.
struct SkippedBillChecks {
    let today = Day(2026, 12, 7)

    /// Skips `name`'s payment due on `due` and checks that exactly `amount` leaves Bills and fixed, and its own
    /// category's plan, and comes back to what's yours to spend.
    func check(_ name: String, due: Day, amount: Cents, in start: AppData) {
        var d = start
        let rule = d.rules.first { $0.name == name }!
        func month() -> BudgetMonth {
            BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today, months: 2), month: due)
        }
        func plan(_ b: BudgetMonth) -> Cents { b.allNodes.first { $0.id == rule.categoryID }?.ownPlanned ?? 0 }
        let before = month()
        Manual.skip(rule: rule.id, nominal: due, in: &d)
        let after = month()
        expect(before.fixed - after.fixed == amount && after.left - before.left == amount,
               "\(name) skipped, \(amount) off: fixed \(before.fixed) to \(after.fixed), left \(before.left) to \(after.left)")
        expect(plan(before) - plan(after) == amount,
               "\(name) skipped, \(amount) off its category: planned \(plan(before)) to \(plan(after))")
        // The rest of the month's plan stays as it was.
        let others = before.allNodes.filter { $0.id != rule.categoryID }.map(\.ownPlanned)
        expect(others == after.allNodes.filter { $0.id != rule.categoryID }.map(\.ownPlanned),
               "\(name) skipped: no other category's plan changes")
    }

    func skippedBillLeavesTheBudget() {
        let demo = Demo.make(today: today)
        // What the forecast takes off for a payment before it's skipped.
        func expected(_ d: AppData, _ name: String, _ due: Day) -> Cents {
            let p = ProjectionEngine.project(d, today: today, months: 2)
            return -(p.items.first { $0.name == name && $0.nominal == due }?.amount ?? 0)
        }
        // A fixed payment that isn't a bill, in a category with no budget of its own.
        var d = demo
        let loan = d.rules.first { $0.name == "Car loan payment" }!.categoryID
        d.categories[d.categories.firstIndex { $0.id == loan }!].monthlyBudget = 0
        check("Car loan payment", due: Day(2026, 12, 22), amount: expected(d, "Car loan payment", Day(2026, 12, 22)), in: d)
        // A bill still to come this month.
        let enmaxDue = Day(2026, 12, 20)
        let enmaxAmount = expected(demo, "Enmax", enmaxDue)
        expect(enmaxAmount > 0, "Enmax is due \(enmaxDue)")
        check("Enmax", due: enmaxDue, amount: enmaxAmount, in: demo)
        // A month that's over: November's Enmax payment, taken out and skipped instead.
        var n = demo
        let enmax = n.rules.first { $0.name == "Enmax" }!.id
        let paid = n.transactions.filter { $0.ruleID == enmax && $0.fulfills == Day(2026, 11, 20) }
        expect(paid.count == 1, "November's Enmax payment is recorded")
        n.transactions.removeAll { $0.ruleID == enmax && $0.fulfills == Day(2026, 11, 20) }
        check("Enmax", due: Day(2026, 11, 20), amount: -(paid.first?.amount ?? 0), in: n)
    }

    /// A bill paid twice on one date (twice a month on the 30th and the last day, in April): skipping one takes only
    /// its own payment off the plan, and the one that isn't skipped stays.
    func sameDayPayments() {
        var d = Demo.make(today: today)
        let i = d.rules.firstIndex { $0.name == "Enmax" }!
        d.rules[i].schedule = Schedule(.twiceMonthly(.day(30), .last), start: Day(2027, 4, 1))
        let due = Day(2027, 4, 30)
        let both = ProjectionEngine.project(d, today: today, months: 6).items.filter { $0.name == "Enmax" && $0.nominal == due }
        expect(both.count == 2, "two Enmax payments on \(due): \(both.count)")
        check("Enmax", due: due, amount: -(both.first?.amount ?? 0), in: d)
    }
}

extension SkippedBillChecks: CheckList {
    static var checks: [Check] {
        [
            ("skippedBillLeavesTheBudget", { SkippedBillChecks().skippedBillLeavesTheBudget() }),
            ("sameDayPayments", { SkippedBillChecks().sameDayPayments() }),
        ]
    }
}
