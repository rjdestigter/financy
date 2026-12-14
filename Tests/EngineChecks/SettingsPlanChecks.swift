import Foundation
import FinanceCore

/// Settings › Categories' Monthly budget plans the way the Budget does, from this month on (issue #156).
struct SettingsPlanChecks {
    /// Coffee from $70 to $40 on December 7, 2026: November keeps $70, December and after plan $40.
    func pastMonthsKeepTheirPlans() {
        let today = Day(2026, 12, 7), month = today.firstOfMonth
        var d = Demo.make(today: today)
        let coffee = d.categories.first { $0.name == "Coffee" }!.id
        func planned(_ m: Day) -> Cents? {
            BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today, months: 3), month: m)
                .allNodes.first { $0.id == coffee }?.ownPlanned
        }
        let november = month.adding(months: -1), january = month.adding(months: 1)
        expect(planned(november) == 7_000 && planned(month) == 7_000, "the demo plans $70 for Coffee")
        // The field passes on each keystroke: $4, then $40.
        d.setMonthlyBudget(coffee, to: 400, today: today)
        d.setMonthlyBudget(coffee, to: 4_000, today: today)
        expect(planned(november) == 7_000, "November keeps $70: \(String(describing: planned(november)))")
        expect(planned(month) == 4_000 && planned(january) == 4_000,
               "December and January plan $40: \(String(describing: planned(month))) \(String(describing: planned(january)))")
        expect(d.category(coffee)?.monthlyBudget == 4_000, "the field shows $40")
    }

    /// Lowering a day-to-day plan from Settings until its class makes up most of it keeps it day to day (#126).
    func dayToDayStaysDayToDay() {
        let b = BudgetPlanChecks()
        var h = b.household()
        func kind() -> BudgetKind? { b.month(h).allNodes.first { $0.id == h.hobbies }?.kind }
        expect(kind() == .dayToDay, "Hobbies starts day to day")
        h.data.setMonthlyBudget(h.hobbies, to: 5_000, today: b.today)
        expect(kind() == .dayToDay, "lowered to $50: \(String(describing: kind()))")
        expect(h.data.category(h.hobbies)?.budgetKind == .dayToDay, "kept there, so Where Financy puts it can undo it")
    }
}

extension SettingsPlanChecks: CheckList {
    static var checks: [Check] {
        [
            ("pastMonthsKeepTheirPlans", { SettingsPlanChecks().pastMonthsKeepTheirPlans() }),
            ("dayToDayStaysDayToDay", { SettingsPlanChecks().dayToDayStaysDayToDay() }),
        ]
    }
}
