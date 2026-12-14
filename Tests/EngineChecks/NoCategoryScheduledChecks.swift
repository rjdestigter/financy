import Foundation
import FinanceCore

/// A scheduled payment with no category counts on the Budget the way a transaction with none does: as day to day,
/// under "No category yet". A spending estimate with none that the budget stands in for isn't counted again.
struct NoCategoryScheduledChecks {
    let today = Day(2026, 12, 9)

    private func month(_ d: AppData) -> (BudgetMonth, Projection) {
        let p = ProjectionEngine.project(d, today: today)
        return (BudgetEngine.month(d, projection: p, month: today), p)
    }
    private func rule(_ name: String, _ amount: Cents, day: Int, account: UUID, to: UUID? = nil,
                      direction: Direction = .expense, estimate: Bool = false) -> RecurringRule {
        RecurringRule(name: name, direction: direction, amount: .fixed(amount),
                      schedule: Schedule(.monthly(.day(day)), start: Day(2026, 9, 1)), accountID: account, toAccountID: to,
                      isEstimate: estimate)
    }

    /// A $100 payment on the 20th with no category comes off what's left, as day to day, and the forecast is the same.
    func fixedPaymentCounts() {
        let h = BudgetPlanChecks().household()
        let (before, p0) = month(h.data)
        var d = h.data
        d.rules.append(rule("Streaming", 10_000, day: 20, account: h.chequing))
        let (b, p) = month(d)
        expect(p.items.contains { $0.name == "Streaming" && $0.date.firstOfMonth == today.firstOfMonth }, "it's in December's forecast")
        expect(b.uncategorizedScheduled == 10_000, "still to come with no category: \(b.uncategorizedScheduled)")
        expect(b.dayToDayScheduled - before.dayToDayScheduled == 10_000,
               "day to day still to come: \(before.dayToDayScheduled) to \(b.dayToDayScheduled)")
        expect(before.left - b.left == 10_000, "left: \(before.left) to \(b.left)")
        expect(b.yoursToSpend == before.yoursToSpend && b.fixed == before.fixed, "it isn't a fixed cost")
        // Nothing about the forecast's own spending changes: the same plans, spent the same way. Scheduled says the
        // payment is counted on top of them (`CountedOnTopChecks`).
        var same = p.budgetSpending
        let streaming = d.rules.first { $0.name == "Streaming" }!.id
        expect(same?.countedOnTop.keys.map { $0 } == [streaming], "\(String(describing: same?.countedOnTop))")
        same?.countedOnTop = [:]
        expect(same == p0.budgetSpending, "\(String(describing: same)) vs \(String(describing: p0.budgetSpending))")

        // Once it's paid with no category, it's counted the same, as spent instead of still to come.
        var paid = d
        let r = paid.rules.first { $0.name == "Streaming" }!
        paid.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 9), payee: "Streaming", amount: -10_000,
                                             ruleID: r.id, fulfills: Day(2026, 12, 20)))
        let (after, _) = month(paid)
        expect(after.uncategorizedScheduled == 0 && after.uncategorizedSpent - b.uncategorizedSpent == 10_000,
               "\(after.uncategorizedScheduled), \(after.uncategorizedSpent)")
        expect(after.left == b.left, "the same before it's paid and after: \(b.left) to \(after.left)")
    }

    /// Counted as day to day, the payment is part of what your pace already spends, and can take you over.
    func paceCountsIt() {
        var h = BudgetPlanChecks().household()
        // $825 spent in 9 days: ahead of pace, so the forecast spends more than the plans have left.
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Corner Market",
                                               amount: -60_000, categoryID: h.groceries))
        let (_, p0) = month(h.data)
        var d = h.data
        d.rules.append(rule("Streaming", 10_000, day: 20, account: h.chequing))
        let (_, p) = month(d)
        guard let s0 = p0.budgetSpending, let s = p.budgetSpending else { return expect(false, "the plans run the forecast") }
        expect(s0.paceExtra > 10_000 && s0.paceExtra - s.paceExtra == 10_000 && s.leftThisMonth == s0.leftThisMonth,
               "at your pace \(s0.paceExtra) to \(s.paceExtra), plans' left \(s0.leftThisMonth) to \(s.leftThisMonth)")

        // A payment larger than what's left takes the month over, by what it's over.
        let (b0, _) = month(BudgetPlanChecks().household().data)
        var big = BudgetPlanChecks().household().data
        big.rules.append(rule("Roof repair", b0.left + 5_500, day: 20, account: h.chequing))
        let (b, _) = month(big)
        let status = BudgetEngine.pace(b, today: today).status
        if case .over(let by) = status { expect(by == 5_500 && b.left == -5_500, "over by \(by), left \(b.left)") }
        else { expect(false, "\(status), left \(b.left)") }
    }

    /// A spending estimate with no category: while the budget stands in for it, it isn't forecast and isn't counted
    /// again. With no day-to-day plans the forecast spends it, and the Budget counts it once.
    func spendingEstimate() {
        let h = BudgetPlanChecks().household()
        let (before, p0) = month(h.data)
        expect(p0.budgetSpending != nil, "the household's day-to-day plans run the forecast")
        var d = h.data
        d.rules.append(rule("Everyday", 40_000, day: 20, account: h.chequing, estimate: true))
        let id = d.rules.last!.id
        let (b, p) = month(d)
        expect(p.budgetSpending?.replaced == [id], "the budget stands in for it: \(String(describing: p.budgetSpending?.replaced))")
        expect(!p.items.contains { $0.name == "Everyday" }, "so it isn't forecast")
        expect(b.uncategorizedScheduled == 0 && b.left == before.left && b.dayToDayScheduled == before.dayToDayScheduled,
               "not counted on top of the plans: left \(before.left) to \(b.left)")
        expect(p.budgetSpending?.leftThisMonth == p0.budgetSpending?.leftThisMonth
               && p.budgetSpending?.paceExtra == p0.budgetSpending?.paceExtra, "the forecast spends the same plans")

        // No day-to-day plans: the forecast spends the estimate, and the Budget counts it once, with no category.
        var none = d, noneBefore = h.data
        for i in none.categories.indices { none.categories[i].monthlyBudget = 0; noneBefore.categories[i].monthlyBudget = 0 }
        let (nb0, np0) = month(noneBefore)
        let (nb, np) = month(none)
        expect(np.budgetSpending == nil && np0.budgetSpending == nil, "the forecast spends the estimates")
        expect(np.items.contains { $0.name == "Everyday" && $0.date.firstOfMonth == today.firstOfMonth }, "it's in December's forecast")
        expect(nb.uncategorizedScheduled == 40_000 && nb0.left - nb.left == 40_000,
               "\(nb.uncategorizedScheduled), left \(nb0.left) to \(nb.left)")
    }

    /// Money moved between your own accounts, and income, aren't spending, with a category or without.
    func notSpending() {
        var h = BudgetPlanChecks().household()
        let (before, _) = month(h.data)
        let card = Account(name: "Visa", kind: .creditCard, balance: -50_000, balanceDate: today)
        h.data.accounts.append(card)
        h.data.rules += [rule("Visa payment", 30_000, day: 18, account: h.chequing, to: card.id, direction: .transfer),
                         rule("Side job", 25_000, day: 22, account: h.chequing, direction: .income)]
        let (b, _) = month(h.data)
        expect(b.uncategorizedScheduled == 0 && b.left == before.left && b.income == before.income,
               "\(b.uncategorizedScheduled), left \(before.left) to \(b.left)")
    }

    /// The plan editor's estimate for a later month (#333): a $1,000 estimate that ends Dec 31 comes to $1,000 in
    /// December and nothing in January; one rising 10% a year from Dec 1 comes to $400 in December and $440 in January.
    func estimateInLaterMonths() {
        let h = BudgetPlanChecks().household()
        var d = h.data
        var ending = rule("Everyday", 100_000, day: 20, account: h.chequing, estimate: true)
        ending.schedule.end = .on(Day(2026, 12, 31))
        var rising = rule("Groceries run", 40_000, day: 5, account: h.chequing, estimate: true)
        rising.rises = AmountRise(rate: 0.1, from: Day(2026, 12, 1))
        d.rules += [ending, rising]
        let (b, p) = month(d)
        func estimate(_ m: Day) -> Cents { BudgetEngine.spendingEstimate(d, projection: p, budget: b, today: today, in: m) }
        let replaced = Set(p.budgetSpending?.replaced ?? [])
        expect(replaced.isSuperset(of: [ending.id, rising.id]), "the plans stand in for both: \(replaced)")
        let others = estimate(Day(2027, 1, 1)) - 44_000
        expect(estimate(today) == p.budgetSpending!.estimatePerMonth && estimate(today) - estimate(Day(2027, 1, 1)) == 100_000 - 4_000,
               "December \(estimate(today)), January \(estimate(Day(2027, 1, 1)))")
        expect(others >= 0, "the household's own estimates: \(others)")
    }

    /// For every month in two years, the estimate is never below nothing, counts only estimates running that month,
    /// and this month's is the forecast's own figure.
    func estimateInLaterMonthsInvariant() {
        let h = BudgetPlanChecks().household()
        var d = h.data
        var ending = rule("Everyday", 100_000, day: 20, account: h.chequing, estimate: true)
        ending.schedule.end = .on(Day(2027, 3, 31))
        d.rules.append(ending)
        let (b, p) = month(d)
        var without = d
        without.rules.removeAll { $0.id == ending.id }
        let (b0, p0) = month(without)
        for k in 0..<24 {
            let m = today.firstOfMonth.adding(months: k)
            let e = BudgetEngine.spendingEstimate(d, projection: p, budget: b, today: today, in: m)
            let e0 = BudgetEngine.spendingEstimate(without, projection: p0, budget: b0, today: today, in: m)
            expect(e >= 0 && e - e0 == (m <= Day(2027, 3, 1) ? 100_000 : 0), "\(m): \(e) with, \(e0) without")
        }
        let now = BudgetEngine.spendingEstimate(d, projection: p, budget: b, today: today, in: today)
        expect(now == p.budgetSpending?.estimatePerMonth, "now: \(now)")
    }
}

extension NoCategoryScheduledChecks: CheckList {
    static var checks: [Check] {
        [
            ("fixedPaymentCounts", { NoCategoryScheduledChecks().fixedPaymentCounts() }),
            ("paceCountsIt", { NoCategoryScheduledChecks().paceCountsIt() }),
            ("spendingEstimate", { NoCategoryScheduledChecks().spendingEstimate() }),
            ("notSpending", { NoCategoryScheduledChecks().notSpending() }),
            ("estimateInLaterMonths", { NoCategoryScheduledChecks().estimateInLaterMonths() }),
            ("estimateInLaterMonthsInvariant", { NoCategoryScheduledChecks().estimateInLaterMonthsInvariant() }),
        ]
    }
}
