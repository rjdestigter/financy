import Foundation
import FinanceCore

/// While the day-to-day plans come to less than the spending estimates they stand in for, the forecast keeps the rest
/// of the estimate, as "Not planned yet". A later month with no plan of its own spends the estimate itself, and one
/// planned at nothing on purpose spends nothing (issues #124 and #125).
struct NotPlannedYetChecks {
    let today = Day(2026, 12, 9)
    let jan = Day(2027, 1, 1), feb = Day(2027, 2, 1)
    let forecast = BudgetForecastChecks()

    /// The household in `BudgetForecastChecks`, with its $150-a-week estimate ($650 a month) and no day-to-day plans.
    func unplanned() -> (h: BudgetPlanChecks.Household, estimate: UUID) {
        var (h, estimate) = forecast.household()
        for i in h.data.categories.indices { h.data.categories[i].monthlyBudget = 0 }
        return (h, estimate)
    }

    func estimateSpent(_ p: Projection, _ estimate: UUID, in month: Day) -> Cents {
        p.items.filter { $0.source == .rule(estimate) && $0.date.firstOfMonth == month }.reduce(0) { $0 - $1.amount }
    }

    /// Planning $20 a month for Fun keeps the other $630 of the $650-a-month estimate in every month.
    func partPlanned() {
        var (h, estimate) = unplanned()
        let before = ProjectionEngine.project(h.data, today: today)
        expect(before.budgetSpending == nil && estimateSpent(before, estimate, in: jan) == 75_000, "the estimate runs January")
        h.data.setPlan(h.fun, to: 2_000, month: today, onlyThisMonth: false)
        let p = ProjectionEngine.project(h.data, today: today)
        guard let s = p.budgetSpending else { return expect(false, "the plan runs the forecast") }
        expect(s.estimatePerMonth == 65_000 && s.plannedThisMonth == 2_000, "\(s)")
        expect(s.notPlannedPerMonth == 63_000, "not planned yet, a month: \(s.notPlannedPerMonth)")
        expect(!p.items.contains { $0.source == .rule(estimate) }, "the estimate itself isn't forecast")
        // January and February: the $20 plan and the $630 the plans don't cover yet, on its own line.
        for m in [jan, feb] {
            expect(forecast.spending(p, in: m) == 65_000, "\(m.monthYear): \(forecast.spending(p, in: m))")
            let lines = p.items.filter { $0.source == .budget && $0.date.firstOfMonth == m }.flatMap { $0.lines ?? [] }
            let gap = lines.filter { $0.name == "Not planned yet" }.reduce(0) { $0 + $1.amount }
            let fun = lines.filter { $0.categoryID == h.fun }.reduce(0) { $0 + $1.amount }
            expect(gap == 63_000 && fun == 2_000, "\(m.monthYear): not planned yet \(gap), Fun \(fun)")
        }
        // This month: spending outside the plan so far comes out of what isn't planned yet, so the month comes to the
        // estimate: what's spent and scheduled day to day, and what the forecast spends for the rest of it.
        let b = BudgetEngine.month(h.data, projection: p, month: today)
        let outside = b.dayToDaySpent + b.dayToDayScheduled
        expect(outside > 0 && s.notPlannedThisMonth == 63_000 - outside, "\(s.notPlannedThisMonth), outside the plan \(outside)")
        expect(s.leftThisMonth == 2_000 && forecast.spending(p, in: today) == 2_000 + s.notPlannedThisMonth,
               "\(forecast.spending(p, in: today))")
        expect(forecast.spending(p, in: today) + outside == 65_000, "December comes to the estimate")
    }

    /// Plans that come to the estimate or more cover it: nothing is added.
    func coveredByThePlans() {
        let (h, estimate) = forecast.household()
        let p = ProjectionEngine.project(h.data, today: today)
        guard let s = p.budgetSpending else { return expect(false) }
        expect(s.notPlannedPerMonth == 0 && s.notPlannedThisMonth == 0, "\(s)")
        expect(!p.items.contains { $0.source == .budget && ($0.lines ?? []).contains { $0.name == "Not planned yet" } })
        expect(!p.items.contains { $0.source == .rule(estimate) })
    }

    /// Plans for December only: later months have no plan of their own, so they spend the estimate, as they will once
    /// they come and still have none. A month planned at nothing on purpose stays at nothing.
    func laterMonthsWithoutPlans() {
        var (h, estimate) = unplanned()
        h.data.setPlan(h.groceries, to: 60_000, month: today, onlyThisMonth: true)
        h.data.setPlan(h.fun, to: 20_000, month: today, onlyThisMonth: true)
        let p = ProjectionEngine.project(h.data, today: today)
        guard let s = p.budgetSpending else { return expect(false, "December's plans run the forecast") }
        expect(s.notPlannedPerMonth == 0 && estimateSpent(p, estimate, in: today.firstOfMonth) == 0, "December is covered: \(s)")
        expect(s.firstMonthWithoutPlans == jan, "\(String(describing: s.firstMonthWithoutPlans))")
        for (m, want) in [(jan, Cents(75_000)), (feb, 60_000)] {
            expect(estimateSpent(p, estimate, in: m) == want, "\(m.monthYear): the estimate spends \(estimateSpent(p, estimate, in: m))")
            expect(forecast.spending(p, in: m) == 0, "\(m.monthYear): no plan, so no budget spending: \(forecast.spending(p, in: m))")
        }
        // The Scheduled screen still shows when the estimate comes next.
        expect(p.next(ofRule: estimate)?.date.firstOfMonth == jan, "\(String(describing: p.next(ofRule: estimate)))")

        // January planned at nothing on purpose: no spending that month. February still has no plan.
        var zero = h
        zero.data.setPlan(h.groceries, to: 0, month: jan, onlyThisMonth: true)
        let q = ProjectionEngine.project(zero.data, today: today)
        expect(estimateSpent(q, estimate, in: jan) == 0 && forecast.spending(q, in: jan) == 0,
               "January: estimate \(estimateSpent(q, estimate, in: jan)), budget \(forecast.spending(q, in: jan))")
        expect(estimateSpent(q, estimate, in: feb) == 60_000, "February: \(estimateSpent(q, estimate, in: feb))")
        expect(q.budgetSpending?.firstMonthWithoutPlans == feb, "\(String(describing: q.budgetSpending?.firstMonthWithoutPlans))")
    }

    /// Lowering the estimate to the plans, or pausing it, says the plans are the whole story: nothing more is added.
    func estimateLoweredOrPaused() {
        var (h, estimate) = unplanned()
        h.data.setPlan(h.fun, to: 2_000, month: today, onlyThisMonth: false)
        let i = h.data.rules.firstIndex { $0.id == estimate }!
        var lowered = h
        lowered.data.rules[i].amount = .fixed(461)   // $4.61 a week: $19.97 a month
        var paused = h
        paused.data.rules[i].isActive = false
        for (what, d) in [("lowered", lowered.data), ("paused", paused.data)] {
            let p = ProjectionEngine.project(d, today: today)
            expect(p.budgetSpending?.notPlannedPerMonth == 0 && p.budgetSpending?.notPlannedThisMonth == 0,
                   "\(what): \(String(describing: p.budgetSpending))")
            expect(forecast.spending(p, in: jan) == 2_000 && estimateSpent(p, estimate, in: jan) == 0,
                   "\(what): January spends \(forecast.spending(p, in: jan)) and \(estimateSpent(p, estimate, in: jan))")
        }
    }

    /// Planning less can't take off what isn't planned yet: when that's what takes the account under its alert, the
    /// Budget says so instead of offering a trim. Your pace still counts on top.
    func cashCheckAndPace() {
        var (h, _) = unplanned()
        h.data.setPlan(h.fun, to: 2_000, month: today, onlyThisMonth: false)
        let i = h.data.accounts.firstIndex { $0.id == h.chequing }!
        let p = ProjectionEngine.project(h.data, today: today)
        guard let low = p.lowest(h.chequing, from: today, through: today.lastOfMonth)?.balance else { return expect(false) }
        h.data.accounts[i].lowBalanceAlert = low + 5_000
        let c = BudgetEngine.cashCheck(h.data, projection: p, account: h.data.accounts[i], through: today.lastOfMonth, today: today)
        expect(c?.status == .notPlannedYet, "\(String(describing: c))")

        // Spending fast: what your pace adds is on top of what the forecast already spends, plans and not planned yet.
        var fast = h
        fast.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Corner Market",
                                                  amount: -60_000, categoryID: h.groceries))
        let q = ProjectionEngine.project(fast.data, today: today)
        guard let s = q.budgetSpending else { return expect(false) }
        let b = BudgetEngine.month(fast.data, projection: q, month: today)
        let atPace = b.dayToDaySpent * Cents(b.daysInMonth - 9) / 9
        expect(s.paceExtra > 0 && s.leftThisMonth + s.notPlannedThisMonth + s.paceExtra + b.dayToDayScheduled == atPace,
               "\(s), scheduled \(b.dayToDayScheduled), at pace \(atPace)")
        expect(forecast.spending(q, in: today) == s.leftThisMonth + s.notPlannedThisMonth + s.paceExtra)
    }

    /// A transfer into savings filed under a day-to-day category isn't spending, so it doesn't make what's not planned
    /// yet any smaller.
    func savingsAreNotSpending() {
        var (h, _) = unplanned()
        h.data.setPlan(h.fun, to: 2_000, month: today, onlyThisMonth: false)
        guard let t = h.data.rules.firstIndex(where: { $0.name == "To savings" }) else { return expect(false, "no transfer") }
        h.data.rules[t].categoryID = h.groceries
        let p = ProjectionEngine.project(h.data, today: today)
        expect(forecast.spending(p, in: jan) == 65_000, "January: \(forecast.spending(p, in: jan))")
    }

    /// What's not planned yet grows as the estimate is set to rise, as the estimate itself would.
    func risesWithTheEstimate() {
        var (h, estimate) = unplanned()
        h.data.setPlan(h.fun, to: 2_000, month: today, onlyThisMonth: false)
        let e = h.data.rules.firstIndex { $0.id == estimate }!
        h.data.rules[e].rises = AmountRise(rate: 0.10, from: today)
        let p = ProjectionEngine.project(h.data, today: today)
        expect(p.budgetSpending?.notPlannedPerMonth == 63_000, "December is in today's dollars: \(String(describing: p.budgetSpending))")
        expect(forecast.spending(p, in: jan) == 71_500, "January, 10% more: \(forecast.spending(p, in: jan))")
    }
}

extension NotPlannedYetChecks: CheckList {
    static var checks: [Check] {
        [
            ("partPlanned", { NotPlannedYetChecks().partPlanned() }),
            ("coveredByThePlans", { NotPlannedYetChecks().coveredByThePlans() }),
            ("laterMonthsWithoutPlans", { NotPlannedYetChecks().laterMonthsWithoutPlans() }),
            ("estimateLoweredOrPaused", { NotPlannedYetChecks().estimateLoweredOrPaused() }),
            ("cashCheckAndPace", { NotPlannedYetChecks().cashCheckAndPace() }),
            ("savingsAreNotSpending", { NotPlannedYetChecks().savingsAreNotSpending() }),
            ("risesWithTheEstimate", { NotPlannedYetChecks().risesWithTheEstimate() }),
        ]
    }
}
