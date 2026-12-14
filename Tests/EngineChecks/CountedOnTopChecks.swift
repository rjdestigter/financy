import Foundation
import FinanceCore

/// Once a budget is in charge, Scheduled says why a repeating expense that looks like day-to-day spending is still
/// counted on top of the plans, and offers to let the budget plan it or keep both (issue #114). Each reason is one of
/// the forecast's own tests, on the made-up household in `BudgetPlanChecks` (plans: Groceries $600, Fun $200,
/// Hobbies $300).
struct CountedOnTopChecks {
    let today = Day(2026, 12, 9)
    let jan31 = Day(2027, 1, 31)
    let base = BudgetPlanChecks()

    /// The household with a $150-a-week item ($650 a month) from chequing, set up by `edit`.
    typealias Edit = (inout RecurringRule, inout BudgetPlanChecks.Household) -> Void

    func household(_ edit: Edit) -> (h: BudgetPlanChecks.Household, item: UUID) {
        var h = base.household()
        var r = RecurringRule(name: "Day-to-day spending", direction: .expense, amount: .fixed(15_000),
                              schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 9, 5)), start: Day(2026, 9, 1)),
                              accountID: h.chequing, isEstimate: true)
        edit(&r, &h)
        h.data.rules.append(r)
        return (h, r.id)
    }

    /// Puts a category in Day to day yourself, so payments scheduled in it don't make it a bill.
    static func placeInDayToDay(_ h: inout BudgetPlanChecks.Household, _ c: UUID) {
        if let i = h.data.categories.firstIndex(where: { $0.id == c }) { h.data.categories[i].budgetKind = .dayToDay }
    }

    /// Each way of setting up the item, what Scheduled says about it, and whether the budget replaces it.
    func variants() -> [(label: String, edit: Edit, says: String?, replaced: Bool)] {
        [("an estimate, no category", { _, _ in }, nil, true),
         ("an estimate under Groceries", { r, h in r.categoryID = h.groceries }, nil, true),
         ("not an estimate, no category", { r, _ in r.isEstimate = false },
          "Counted on top of your budget: not marked as an estimate", false),
         // $650 a month of payments make up most of Fun's $200 plan, so the Budget shows Fun as a bill, planned by its
         // schedule: the Budget plans the payment as a bill, not on top.
         ("not an estimate, under Fun", { r, h in r.isEstimate = false; r.categoryID = h.fun }, nil, false),
         // Put in Day to day yourself, Fun's plan is spent first, and the rest of the $650 is on top of it.
         ("not an estimate, under Fun put in Day to day", { r, h in
             r.isEstimate = false; r.categoryID = h.fun; Self.placeInDayToDay(&h, h.fun) },
          "Counted on top of your budget: not marked as an estimate, and more than the $200 plan for Fun", false),
         ("an estimate under Phone", { r, h in r.categoryID = h.phone },
          "Counted on top of your budget: filed under Phone, a bill", false),
         ("an estimate under Car insurance", { r, h in r.categoryID = h.insurance },
          "Counted on top of your budget: filed under Car insurance, set aside", false),
         ("an estimate starting Dec 14", { r, _ in r.schedule.start = Day(2026, 12, 14) },
          "Counted on top of your budget: starts Dec 14", false)]
    }

    /// The line names the forecast's own reason, and is there exactly when the forecast counts the item on its own.
    func saysWhy() {
        for v in variants() {
            let (h, item) = household(v.edit)
            let p = ProjectionEngine.project(h.data, today: today)
            guard let s = p.budgetSpending else { expect(false, "\(v.label): the budget is in charge"); continue }
            let says = s.countedOnTop[item]?.text(today: today)
            expect(says == v.says, "\(v.label): \(says ?? "nothing")")
            // It agrees with the forecast: replaced and not forecast, or forecast as its own payments and not replaced.
            let forecast = p.items.contains { $0.source == .rule(item) }
            expect(s.replaced.contains(item) == v.replaced && forecast == !v.replaced,
                   "\(v.label): replaced \(s.replaced.contains(item)), forecast \(forecast)")
            // The household's own bills and the class under Hobbies (inside its plan) aren't asked about.
            expect(s.countedOnTop.keys.allSatisfy { $0 == item }, "\(v.label): \(s.countedOnTop.keys.count) items")
        }
        // Without day-to-day plans the forecast spends the estimates, and there's nothing to say.
        var (h, _) = household { r, _ in r.isEstimate = false }
        for i in h.data.categories.indices { h.data.categories[i].monthlyBudget = 0 }
        expect(ProjectionEngine.project(h.data, today: today).budgetSpending == nil)
        // The $45 class within its $300 plan is spent out of it; once it's more than the plan by itself, it's on top.
        var (big, _) = household { r, h in r.categoryID = h.groceries; Self.placeInDayToDay(&h, h.hobbies) }
        if let i = big.data.rules.firstIndex(where: { $0.name == "Pottery class" }) { big.data.rules[i].amount = .fixed(35_000) }
        let class_ = big.data.rules.first { $0.name == "Pottery class" }!.id
        let says = ProjectionEngine.project(big.data, today: today).budgetSpending?.countedOnTop[class_]?.text(today: today)
        expect(says == "Counted on top of your budget: not marked as an estimate, and more than the $300 plan for Hobbies",
               says ?? "nothing")
    }

    /// A bill with no category of its own whose lines are all filed under bills is a bill to the Budget, and isn't
    /// asked about; with a line left unfiled, it is. An estimate that has ended, with its last payment moved past
    /// today, has nothing left for the budget to plan: no line, rather than "starts" a day long gone.
    func billsAndEndings() {
        for (fileAll, says) in [(true, nil), (false, "Counted on top of your budget: not marked as an estimate")] {
            let (h, item) = household { r, h in
                r.isEstimate = false
                r.bill = BillTemplate(lines: [BillLine(name: "Plan", basis: .fixed, categoryID: h.phone, fixed: 10_000),
                                              BillLine(name: "Data", basis: .fixed, categoryID: fileAll ? h.phone : nil, fixed: 5_000)])
            }
            let p = ProjectionEngine.project(h.data, today: today)
            expect(p.items.contains { $0.source == .rule(item) }, "the bill is forecast")
            let got = p.budgetSpending?.countedOnTop[item]?.text(today: today)
            expect(got == says, "lines filed under Phone \(fileAll ? "all" : "but one"): \(got ?? "nothing")")
        }
        // Sundays until Dec 13, moved to the Monday after: the last one is Monday Dec 14, today.
        let monday = Day(2026, 12, 14)
        let (h, item) = household { r, _ in
            r.schedule = Schedule(.weekly(weeks: 1, anchor: Day(2026, 9, 6)), shift: .after, start: Day(2026, 9, 1), end: .on(Day(2026, 12, 13)))
        }
        let p = ProjectionEngine.project(h.data, today: monday)
        expect(p.items.contains { $0.source == .rule(item) && $0.date >= monday }, "its last payment is still to come")
        expect(p.budgetSpending?.countedOnTop[item] == nil, "\(String(describing: p.budgetSpending?.countedOnTop[item]))")
    }

    /// "Let the budget plan this" makes the forecast replace it at once: its payments leave the forecast, the line goes,
    /// and the balance goes up by what was counted twice.
    func letTheBudgetPlanIt() {
        for v in variants() where v.says != nil {
            var (h, item) = household(v.edit)
            let p = ProjectionEngine.project(h.data, today: today)
            guard let why = p.budgetSpending?.countedOnTop[item] else { expect(false, v.label); continue }
            let done = h.data.letBudgetPlan(item, why, today: today, category: why.needsCategory ? h.groceries : nil) ?? []
            expect(!done.isEmpty, "\(v.label): says what changed")
            let q = ProjectionEngine.project(h.data, today: today)
            guard let s = q.budgetSpending else { expect(false, v.label); continue }
            expect(s.replaced.contains(item) && s.countedOnTop.isEmpty, "\(v.label): \(s.replaced) \(s.countedOnTop)")
            expect(!q.items.contains { $0.source == .rule(item) }, "\(v.label): its payments leave the forecast")
            let up = (q.balance(h.chequing, on: jan31) ?? 0) - (p.balance(h.chequing, on: jan31) ?? 0)
            expect(up > 0, "\(v.label): Jan 31 is \(up) higher")
        }
        // With a plan smaller than the item, what the plans don't cover is still counted, as "Not planned yet".
        var (h, item) = household { r, _ in r.isEstimate = false }
        for i in h.data.categories.indices { h.data.categories[i].monthlyBudget = 0 }
        h.data.setPlan(h.fun, to: 2_000, month: today, onlyThisMonth: false)
        guard let why = ProjectionEngine.project(h.data, today: today).budgetSpending?.countedOnTop[item] else {
            return expect(false, "a $20 plan is in charge")
        }
        h.data.letBudgetPlan(item, why, today: today)
        let s = ProjectionEngine.project(h.data, today: today).budgetSpending
        expect(s?.replaced == [item] && s?.notPlannedPerMonth == 63_000, "\(String(describing: s))")
    }

    /// "Keep both" sticks: the line doesn't come back for that item, the forecast is the same, and it can be undone. An
    /// older file, without it, opens as not answered.
    func keepBoth() throws {
        var (h, item) = household { r, h in r.categoryID = h.phone }
        let p = ProjectionEngine.project(h.data, today: today)
        expect(p.budgetSpending?.countedOnTop[item] != nil)
        guard let i = h.data.rules.firstIndex(where: { $0.id == item }) else { return expect(false) }
        h.data.rules[i].keptWithBudget = true
        let kept = ProjectionEngine.project(h.data, today: today)
        expect(kept.budgetSpending?.countedOnTop.isEmpty == true, "not asked again")
        expect(kept.balance(h.chequing, on: jan31) == p.balance(h.chequing, on: jan31), "still counted")
        // Saved and opened again, it's still kept.
        let back = try JSONDecoder.dataFile().decode(AppData.self, from: JSONEncoder().encode(h.data))
        expect(back.rules.first { $0.id == item }?.keptWithBudget == true)
        // Undone, it's asked about again.
        h.data.rules[i].keptWithBudget = nil
        expect(ProjectionEngine.project(h.data, today: today).budgetSpending?.countedOnTop[item] != nil, "asked again")
        // Nil isn't written, so a file from before reads the same.
        let json = String(decoding: try JSONEncoder().encode(h.data.rules[i]), as: UTF8.self)
        expect(!json.contains("keptWithBudget"), json)
        expect(try JSONDecoder().decode(RecurringRule.self, from: Data(json.utf8)).keptWithBudget == nil)
    }
}

extension CountedOnTopChecks: CheckList {
    static var checks: [Check] {
        [
            ("saysWhy", { CountedOnTopChecks().saysWhy() }),
            ("billsAndEndings", { CountedOnTopChecks().billsAndEndings() }),
            ("letTheBudgetPlanIt", { CountedOnTopChecks().letTheBudgetPlanIt() }),
            ("keepBoth", { try CountedOnTopChecks().keepBoth() }),
        ]
    }
}
