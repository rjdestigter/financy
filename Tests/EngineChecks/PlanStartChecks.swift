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
        d.rules = d.rules.filter { !$0.name.hasPrefix("Extra spending: ") && !d.isAppMadeTransfer($0) }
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
        let r = forecast(d)
        expect(!d.planGaps(r.plan, today: today, projection: r.p).contains { $0.kind == .short }, "nothing is left short")
        expect(r.p.items.contains { it in made.contains { it.source == .rule($0.id) } }, "they move money")
        // Opening the file again leaves it as it is.
        var again = d
        _ = again.bringUpToDate(today: today)
        expect(again.rules == d.rules && again.retirement == d.retirement, "opening it changes nothing")
    }

    /// A file from before 0.1, with withdrawal periods and none of what a plan has now, still opens: the plan keeps its
    /// answers and gets a comfortable amount, its items stay as they are, and no transfers are added.
    func opensAnOldPlan() throws {
        var d = noPlan()
        d.retirement = plan
        d.retirement?.cppAt65 = 1_200_000
        d.retirement?.pensions = [RetirementIncome(name: "Work pension", annual: 900_000, fromAge: 60)]
        let home = d.accounts.first { $0.kind == .asset }!
        d.retirement?.homeSale = HomeSale(homeAccountID: home.id, age: 80)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as! [String: Any]
        var old = json["retirement"] as! [String: Any]
        old["oneForecast"] = nil
        old["drawdown"] = ["monthly": 260_000, "periods": [["id": UUID().uuidString, "from": "2049-05-01", "monthly": 260_000]],
                           "risesWithInflation": true, "day": 1, "withholdTax": true] as [String: Any]
        old["spending"] = [["id": UUID().uuidString, "name": "Retirement", "monthly": 500_000]]
        json["retirement"] = old
        var opened = try JSONDecoder.dataFile().decode(AppData.self, from: JSONSerialization.data(withJSONObject: json))
        let before = opened.rules
        expect(opened.retirement?.moves == nil && opened.retirement?.oneForecast == nil, "the file has neither")
        expect(opened.bringUpToDate(today: today), "so it's saved again")
        let r = opened.retirement!
        expect(r.birth == plan.birth && r.retireAge == 62 && r.cppAt65 == 1_200_000 && r.pensions.map(\.name) == ["Work pension"], "its answers stay")
        expect(r.homeSale?.homeAccountID == home.id && r.homeSale?.date == plan.birthday(80), "and the home sale: \(String(describing: r.homeSale))")
        expect(opened.rules == before, "its items stay as they are")
        expect(r.moves?.cushion == 600_000 && r.moves?.accountID == nil, "two months of spending is comfortable: \(String(describing: r.moves))")
        expect(!opened.bringUpToDate(today: today), "opening it again changes nothing")
        expect(!forecast(opened).f.years.isEmpty, "and it has a forecast")
        // What's written has the two marks that keep version 0.4 from converting it.
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as! [String: Any]
        let saved = written["retirement"] as! [String: Any]
        expect(saved["oneForecast"] as? Bool == true && (saved["moves"] as? [String: Any])?["scheduled"] as? Bool == true, "marked for 0.4")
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
    /// transfers stay, fixed or marked as needed.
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
        expect(!d.rules.contains { d.isAppMadeTransfer($0) }, "none of its transfers: \(d.rules.filter { d.isAppMadeTransfer($0) }.map(\.name))")
        expect(d.rules.contains { $0.id == mine.id } && d.rules.contains { $0.id == marked.id }, "your own transfers stay, fixed and as needed")
        // Without the one marked as needed, starting again gives what the first start gave.
        d.deleteRules([marked.id])
        d.startPlan(plan, today: today)
        expect(d.rules.count == first.rules.count, "as many items as the first time: \(first.rules.count), now \(d.rules.count)")
        let a = forecast(first).f.years.map(\.money), b = forecast(d).f.years.map(\.money)
        expect(a == b, "and the same forecast")
    }
}

extension PlanStartChecks: CheckList {
    static var checks: [Check] {
        [
            ("startsWithAFewTransfers", { PlanStartChecks().startsWithAFewTransfers() }),
            ("opensAnOldPlan", { try PlanStartChecks().opensAnOldPlan() }),
            ("endsWork", { PlanStartChecks().endsWork() }),
            ("startingOver", { PlanStartChecks().startingOver() }),
        ]
    }
}
