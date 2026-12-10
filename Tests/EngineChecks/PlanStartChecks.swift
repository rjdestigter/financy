import Foundation
import FinanceCore

/// Starting a plan on the Plan screen, and clearing it to start over.
struct PlanStartChecks {
    let today = Day(2026, 12, 5)
    let plan = RetirementPlan(birth: Day(1987, 4, 20), retireAge: 62)

    /// The demo household before it has a plan: none of the demo plan's own transfers or spending.
    func noPlan() -> AppData {
        var d = Demo.make(today: today)
        d.retirement = nil
        d.rules.removeAll { $0.detail == "From your old retirement plan" }
        return d
    }

    func forecast(_ d: AppData) -> (plan: RetirementPlan, p: Projection, f: RetirementForecast) {
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: .expected)
        return (plan, p, d.retirementForecast(plan, today: today, projection: p, scenario: .expected))
    }

    /// A new plan moves money by a few as-needed transfers, and they're enough: no account's left short.
    func startsWithAFewTransfers() {
        var d = noPlan()
        let before = d.rules
        d.startPlan(plan, today: today)
        let made = d.rules.filter { r in !before.contains { $0.id == r.id } }
        expect(!made.isEmpty && made.count <= 5, "a few transfers: \(made.map(\.name))")
        expect(made.allSatisfy { $0.asNeeded == true && $0.direction == .transfer }, "each as needed: \(made.map(\.detail))")
        expect(d.movesAreScheduled && d.retirement?.oneForecastNotes == nil, "nothing moves by rule, and there's no notice")
        let r = forecast(d)
        expect(!d.planGaps(r.plan, today: today, projection: r.p).contains { $0.kind == .short }, "nothing is left short")
        expect(r.p.items.contains { it in made.contains { it.source == .rule($0.id) } }, "they move money")
        // Opening the file again leaves it as it is.
        var again = d
        _ = again.bringUpToDate(today: today)
        expect(again.rules == d.rules && again.retirement == d.retirement, "opening it changes nothing")
    }

    /// Work ends the day before the birthday you stop at, unless the job has a last day of its own.
    func endsWork() {
        var d = noPlan()
        d.setLastDayOfWork(nil)
        var own = d
        d.startPlan(plan, today: today)
        expect(d.payrollRule?.schedule.end == .on(Day(2049, 4, 19)), "the day before 62: \(String(describing: d.payrollRule?.schedule.end))")
        own.setLastDayOfWork(Day(2040, 6, 30))
        own.startPlan(plan, today: today)
        expect(own.payrollRule?.schedule.end == .on(Day(2040, 6, 30)), "its own last day is kept")
    }

    /// Clearing the plan takes the app's transfers with it, so starting again doesn't add them a second time. Your own
    /// transfers stay, but for one you've marked as needed: with no plan it would move nothing.
    func startingOver() {
        var d = noPlan()
        let chequing = d.accounts.first { $0.kind == .chequing }!, savings = d.accounts.first { $0.kind == .savings }!
        let mine = RecurringRule(name: "Rainy day", direction: .transfer, amount: .fixed(5_000),
                                 schedule: Schedule(.monthly(.day(3)), start: today), accountID: chequing.id, toAccountID: savings.id)
        d.rules.append(mine)
        d.startPlan(plan, today: today)
        let first = d
        var marked = mine
        marked.id = UUID(); marked.name = "Marked as needed"; marked.asNeeded = true
        d.rules.append(marked)
        d.clearPlan()
        expect(d.retirement == nil, "no plan")
        expect(!d.rules.contains { $0.asNeeded == true || d.isAppMadeTransfer($0) }, "none of its transfers: \(d.rules.filter { $0.asNeeded == true }.map(\.name))")
        expect(d.rules.contains { $0.id == mine.id }, "your own fixed transfer stays")
        d.startPlan(plan, today: today)
        expect(d.rules.count == first.rules.count, "as many items as the first time: \(first.rules.count), now \(d.rules.count)")
        let a = forecast(first).f.years.map(\.money), b = forecast(d).f.years.map(\.money)
        expect(a == b, "and the same forecast")
    }
}
