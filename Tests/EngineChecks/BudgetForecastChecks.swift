import Foundation
import FinanceCore

/// The forecast spends the budget's day-to-day plan, on the made-up household in `BudgetPlanChecks`.
struct BudgetForecastChecks {
    let today = Day(2026, 12, 9)
    let base = BudgetPlanChecks()

    /// The household, with a weekly spending estimate like the one Setup makes.
    func household() -> (h: BudgetPlanChecks.Household, estimate: UUID) {
        var h = base.household()
        let estimate = RecurringRule(name: "Day-to-day spending", direction: .expense, amount: .fixed(15_000),
                                     schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 9, 5)), start: Day(2026, 9, 1)),
                                     accountID: h.chequing, isEstimate: true)
        h.data.rules.append(estimate)
        return (h, estimate.id)
    }

    func spending(_ p: Projection, in month: Day) -> Cents {
        p.items.filter { $0.source == .budget && $0.date.firstOfMonth == month.firstOfMonth }.reduce(0) { $0 - $1.amount }
    }

    /// With day-to-day plans, the forecast spends what's left of them this month and each plan after, instead of
    /// the estimate. Without them, the estimate stays.
    func followsThePlan() {
        let (h, estimate) = household()
        let p = ProjectionEngine.project(h.data, today: today)
        guard let s = p.budgetSpending else { expect(false, "follows the budget"); return }
        expect(s.replaced == [estimate] && s.estimatePerMonth == 15_000 * 52 / 12, "\(s.replaced) \(s.estimatePerMonth)")
        expect(!p.items.contains { $0.source == .rule(estimate) }, "the estimate isn't forecast")
        // Groceries 600 − 150 spent, Fun 200, Hobbies 300 − the 45 class already paid.
        expect(s.plannedThisMonth == 110_000 && s.leftThisMonth == 45_000 + 20_000 + 25_500 && s.paceExtra == 0, "\(s)")
        expect(spending(p, in: today) == s.leftThisMonth, "\(spending(p, in: today))")
        let first = p.items.first { $0.source == .budget }
        expect(first?.date == Day(2026, 12, 10), "the balance is as of today, so this week starts tomorrow: \(String(describing: first?.date))")
        // January: each plan, less the class that's scheduled.
        expect(spending(p, in: Day(2027, 1, 1)) == 110_000 - 4_500, "\(spending(p, in: Day(2027, 1, 1)))")
        // Plans rise with inflation only from a year out.
        let later = spending(ProjectionEngine.project(h.data, today: today, months: 14), in: Day(2028, 1, 1))
        let risen = Double(110_000) * (1 + h.data.inflationRate) - 4_500
        expect(abs(Double(later) - risen) < 2, "\(later) vs \(risen)")
        // Split by plan, so the Calendar shows what it's for.
        let groceries = p.items.filter { $0.source == .budget && $0.date.firstOfMonth == today.firstOfMonth }
            .flatMap { $0.lines ?? [] }.filter { $0.categoryID == h.groceries }.reduce(0) { $0 + $1.amount }
        expect(groceries == 45_000, "\(groceries)")
        // The budget doesn't count its own spending as scheduled against it.
        let b = BudgetEngine.month(h.data, projection: p, month: today)
        expect(b.dayToDayScheduled == 0 && b.envelopes.first { $0.id == h.groceries }?.left == 45_000)
        // Nor can it be marked as paid.
        expect(first.map { !Manual.canConfirm($0) } ?? false)

        // A bigger plan spends more, and the balance follows.
        var more = h
        more.data.setPlan(h.fun, to: 30_000, month: today, onlyThisMonth: false)
        let q = ProjectionEngine.project(more.data, today: today)
        expect(spending(q, in: today) == spending(p, in: today) + 10_000)
        let end = today.lastOfMonth
        expect((p.balance(h.chequing, on: end) ?? 0) - (q.balance(h.chequing, on: end) ?? 0) == 10_000)

        // With no day-to-day plans, the estimate is the forecast's spending.
        var none = h
        for i in none.data.categories.indices { none.data.categories[i].monthlyBudget = 0 }
        let r = ProjectionEngine.project(none.data, today: today)
        expect(r.budgetSpending == nil && r.items.contains { $0.source == .rule(estimate) } && !r.items.contains { $0.source == .budget })
    }

    /// Ahead of pace, the rest of the month is spent at your pace, not the plan.
    func atYourPace() {
        var (h, _) = household()
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Corner Market",
                                               amount: -60_000, categoryID: h.groceries))
        let p = ProjectionEngine.project(h.data, today: today)
        guard let s = p.budgetSpending else { expect(false); return }
        // 825 spent in 9 days: about 2,017 more in the 22 left. The plans have 455 left.
        expect(s.leftThisMonth == 45_500 && s.paceExtra == 82_500 * 22 / 9 - 45_500, "\(s)")
        expect(spending(p, in: today) == s.leftThisMonth + s.paceExtra)
        expect(p.items.contains { $0.source == .budget && ($0.lines ?? []).contains { $0.name.hasPrefix("More, at the pace") } })
    }

    /// When the plan would take the account under its alert, planning the trim it names keeps it above.
    func cashCheck() {
        var (h, _) = household()
        let i = h.data.accounts.firstIndex { $0.id == h.chequing }!
        h.data.accounts[i].lowBalanceAlert = 190_000
        var p = ProjectionEngine.project(h.data, today: today)
        var a = h.data.accounts[i]
        guard let c = BudgetEngine.cashCheck(h.data, projection: p, account: a, through: today.lastOfMonth, today: today),
              case .tooMuch(let trim) = c.status else { expect(false, "too much"); return }
        expect(c.low.balance < 190_000 && trim > 0 && trim % 1_000 == 0, "\(c)")
        let b = BudgetEngine.month(h.data, projection: p, month: today)
        let cuts = h.data.planLess(trim, in: today, envelopes: b.envelopes)
        expect(cuts.reduce(0) { $0 + $1.cut } == trim, "\(cuts)")
        p = ProjectionEngine.project(h.data, today: today)
        a = h.data.accounts[i]
        let after = BudgetEngine.cashCheck(h.data, projection: p, account: a, through: today.lastOfMonth, today: today)
        expect(after?.status == .fits, "\(String(describing: after))")
        // Only this month: January keeps its plans.
        expect(h.data.planned(h.data.category(h.groceries)!, in: Day(2027, 1, 1)) == 60_000)

        // Under the alert already: no plan fixes that.
        h.data.accounts[i].lowBalanceAlert = 250_000
        let low = BudgetEngine.cashCheck(h.data, projection: ProjectionEngine.project(h.data, today: today),
                                         account: h.data.accounts[i], through: today.lastOfMonth, today: today)
        expect(low?.status == .notFromSpending, "\(String(describing: low))")
    }

    /// Typing a plan shows what it does to the lowest point.
    func planEffect() {
        let (h, _) = household()
        let p = ProjectionEngine.project(h.data, today: today)
        let e = BudgetEngine.planEffect(h.data, projection: p, category: h.groceries, amount: 90_000, month: today,
                                        onlyThisMonth: false, account: h.chequing, today: today)
        expect(e.map { $0.endAfter.balance < $0.endBefore.balance && $0.lowAfter.balance <= $0.lowBefore.balance } ?? false,
               "\(String(describing: e))")
        expect(BudgetEngine.planEffect(h.data, projection: p, category: h.groceries, amount: 60_000, month: today,
                                       onlyThisMonth: false, account: h.chequing, today: today) == nil, "no change, nothing to say")
    }
}
