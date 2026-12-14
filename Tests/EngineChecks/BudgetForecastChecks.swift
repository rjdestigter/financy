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
        // Named for the budget, so it can't be taken for a scheduled estimate of the same name.
        expect(first?.name == "Budget: day to day", "\(String(describing: first?.name))")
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
        // Staying above $1,900 would take planning less than the $650-a-month estimate, which is still counted then
        // (issue #124): planning less can't do it.
        h.data.accounts[i].lowBalanceAlert = 190_000
        let short = BudgetEngine.cashCheck(h.data, projection: ProjectionEngine.project(h.data, today: today),
                                           account: h.data.accounts[i], through: today.lastOfMonth, today: today)
        expect(short?.status == .notPlannedYet, "\(String(describing: short))")
        h.data.accounts[i].lowBalanceAlert = 180_000
        var p = ProjectionEngine.project(h.data, today: today)
        var a = h.data.accounts[i]
        guard let c = BudgetEngine.cashCheck(h.data, projection: p, account: a, through: today.lastOfMonth, today: today),
              case .tooMuch(let trim) = c.status else { expect(false, "too much"); return }
        expect(c.low.balance < 180_000 && trim > 0 && trim % 1_000 == 0, "\(c)")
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

    /// Plans set to nothing for this month keep the budget in charge; later months use their own plans.
    func eachMonthsOwnPlans() {
        var (h, estimate) = household()
        let jan = Day(2027, 1, 1)
        for c in [h.groceries, h.fun, h.hobbies] { h.data.setPlan(c, to: 0, month: today, onlyThisMonth: true) }
        let gifts = h.data.addCategory(name: "Gifts", under: nil)!
        h.data.setPlan(gifts, to: 7_000, month: jan, onlyThisMonth: true)
        let p = ProjectionEngine.project(h.data, today: today)
        expect(p.budgetSpending != nil && !p.items.contains { $0.source == .rule(estimate) }, "the estimate doesn't come back")
        expect(spending(p, in: today) == 0, "\(spending(p, in: today))")
        // January: Fun's plan resumes, and Gifts, planned only for January, counts.
        expect(spending(p, in: jan) == 110_000 - 4_500 + 7_000, "\(spending(p, in: jan))")
        expect(p.items.contains { $0.source == .budget && ($0.lines ?? []).contains { $0.categoryID == gifts } })
    }

    /// A shorter forecast cuts the weeks off; it doesn't squeeze the month into them.
    func shortForecast() {
        let (h, _) = household()
        let long = ProjectionEngine.project(h.data, today: today)
        let short = ProjectionEngine.project(h.data, today: today, months: 1)
        let early = long.items.filter { $0.source == .budget && $0.date <= short.through }
        let cut = short.items.filter { $0.source == .budget }
        expect(early.map(\.amount) == cut.map(\.amount) && !cut.isEmpty, "\(early.map(\.amount)) vs \(cut.map(\.amount))")
    }

    /// Bills that take the account under are bills, even when you're also spending fast; a trim on offer always works.
    func cashCheckCauses() {
        var (h, _) = household()
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Corner Market",
                                               amount: -60_000, categoryID: h.groceries))
        let i = h.data.accounts.firstIndex { $0.id == h.chequing }!
        h.data.accounts[i].lowBalanceAlert = 250_000
        let bills = BudgetEngine.cashCheck(h.data, projection: ProjectionEngine.project(h.data, today: today),
                                           account: h.data.accounts[i], through: today.lastOfMonth, today: today)
        expect(bills?.status == .notFromSpending, "\(String(describing: bills))")
        // Spending fast, with plans bigger than your pace: planning less can bring your pace in, so a trim is only
        // offered when it really keeps the account above its alert.
        h.data.setPlan(h.groceries, to: 300_000, month: today, onlyThisMonth: true)
        for alert in [Cents(60_000), 100_000, 140_000, 180_000] {
            var d = h.data
            d.accounts[i].lowBalanceAlert = alert
            let p = ProjectionEngine.project(d, today: today)
            guard let c = BudgetEngine.cashCheck(d, projection: p, account: d.accounts[i], through: today.lastOfMonth, today: today)
            else { expect(false); continue }
            if case .tooMuch(let trim) = c.status {
                d.planLess(trim, in: today, envelopes: BudgetEngine.month(d, projection: p, month: today).envelopes)
                let after = BudgetEngine.cashCheck(d, projection: ProjectionEngine.project(d, today: today), account: d.accounts[i],
                                                   through: today.lastOfMonth, today: today)
                expect(after?.status == .fits, "alert \(alert): \(trim) leaves \(String(describing: after))")
            }
        }
    }

    /// Planning less never takes off more than asked, however the plans' room is spread.
    func planLessAddsUp() {
        var (h, _) = household()
        // Left: Groceries $950, Fun $49, Hobbies $1.
        h.data.setPlan(h.groceries, to: 110_000, month: today, onlyThisMonth: true)
        h.data.setPlan(h.fun, to: 4_900, month: today, onlyThisMonth: true)
        h.data.setPlan(h.hobbies, to: 4_600, month: today, onlyThisMonth: true)
        let b = BudgetEngine.month(h.data, projection: ProjectionEngine.project(h.data, today: today), month: today)
        let cuts = h.data.planLess(1_000, in: today, envelopes: b.envelopes)
        expect(cuts.reduce(0) { $0 + $1.cut } == 1_000, "\(cuts)")
    }

    /// Planning less on a plan that was topped up by covering takes off what it says it does: only the plan you set
    /// can come off, not what covering moved in.
    func planLessAfterCovering() {
        var h = base.household()
        // Fun: $200 of its own, plus $300 moved over from Groceries.
        h.data.cover(h.fun, amount: 30_000, in: today, from: .category(h.groceries))
        let b = BudgetEngine.month(h.data, projection: ProjectionEngine.project(h.data, today: today), month: today)
        func total() -> Cents { [h.groceries, h.fun, h.hobbies].reduce(0) { $0 + h.data.planned(h.data.category($1)!, in: today) } }
        let before = total()
        let cuts = h.data.planLess(60_000, in: today, envelopes: b.envelopes)
        let said = cuts.reduce(0) { $0 + $1.cut }
        expect(said == 60_000 && before - total() == said, "said \(said) came off \(cuts), but the plans dropped \(before - total())")
        expect(h.data.planned(h.data.category(h.fun)!, in: today) >= 30_000, "Fun keeps what covering moved in")
    }

    /// The trim on offer is what comes off, also when covered money leaves less to take than the plans have left.
    func cashCheckAfterCovering() {
        // With no spending estimate, so the plans are the whole story and any trim can come off them: with one,
        // planning less than it doesn't help (`cashCheck`).
        var h = base.household()
        h.data.cover(h.fun, amount: 30_000, in: today, from: .category(h.groceries))
        let i = h.data.accounts.firstIndex { $0.id == h.chequing }!
        let p = ProjectionEngine.project(h.data, today: today)
        let envelopes = BudgetEngine.month(h.data, projection: p, month: today).envelopes
        guard let low = p.lowest(h.chequing, from: today, through: today.lastOfMonth)?.balance else { expect(false); return }
        var offers = 0
        for above in stride(from: Cents(18_000), through: 19_000, by: 50) {
            var d = h.data
            d.accounts[i].lowBalanceAlert = low + above
            guard let c = BudgetEngine.cashCheck(d, projection: p, account: d.accounts[i], through: today.lastOfMonth, today: today),
                  case .tooMuch(let trim) = c.status else { continue }
            offers += 1
            func total() -> Cents { [h.groceries, h.fun, h.hobbies].reduce(0) { $0 + d.planned(d.category($1)!, in: today) } }
            let before = total()
            d.planLess(trim, in: today, envelopes: envelopes)
            let came = before - total()
            expect(came == trim, "offered \(trim), but \(came) came off")
        }
        expect(offers > 0, "a trim is offered")
    }

    /// On the month's last day, with the balance dated that day, what's left of this month's plans is still forecast,
    /// the day after.
    func lastDayOfMonth() {
        let last = Day(2026, 12, 31)
        var (h, _) = household()
        for i in h.data.accounts.indices { h.data.accounts[i].balanceDate = last }
        let p = ProjectionEngine.project(h.data, today: last)
        let left = p.budgetSpending?.leftThisMonth ?? -1
        let thisMonth = p.items.filter { $0.source == .budget && $0.nominal <= last }
        let spent = thisMonth.reduce(0) { $0 - $1.amount }
        expect(left > 0 && spent == left, "\(left) left of December's plans, \(spent) of it forecast")
        expect(thisMonth.allSatisfy { $0.date == last.adding(days: 1) }, "\(thisMonth.map(\.date))")
    }

    /// A one-time estimate, or one on a few set dates, isn't everyday spending, so the budget doesn't stand in for it:
    /// it stays in the forecast, with no category or one the budget plans day to day (issue #43).
    func oneTimeEstimatesStay() {
        let (h, estimate) = household()
        let base = ProjectionEngine.project(h.data, today: today)
        let end = Day(2027, 1, 31)
        // Scheduled the way the Scheduled screen makes one: starting today.
        func adding(_ name: String, _ amount: Cents, _ on: Recurrence, category: UUID?) -> (p: Projection, id: UUID, moved: Cents) {
            var d = h.data
            let r = RecurringRule(name: name, direction: .expense, amount: .fixed(amount), schedule: Schedule(on, start: today),
                                  accountID: h.chequing, categoryID: category, isEstimate: true)
            d.rules.append(r)
            let p = ProjectionEngine.project(d, today: today)
            return (p, r.id, (base.balance(h.chequing, on: end) ?? 0) - (p.balance(h.chequing, on: end) ?? 0))
        }
        let trip = adding("Trip", 200_000, .once(Day(2027, 1, 10)), category: nil)
        expect(trip.p.items.filter { $0.source == .rule(trip.id) }.count == 1, "the $2,000 trip is in the forecast")
        expect(trip.moved == 200_000, "adding a $2,000 trip moved the balance by \(trip.moved) cents")
        let repairs = adding("Repairs", 40_000, .dates([Day(2026, 12, 20), Day(2027, 1, 20)]), category: nil)
        expect(repairs.p.items.filter { $0.source == .rule(repairs.id) }.count == 2, "both repairs are in the forecast")
        expect(repairs.moved == 80_000, "adding two $400 repairs moved the balance by \(repairs.moved) cents")
        // Filed under Fun, it comes out of January's $200 plan first, the way any scheduled item filed there does.
        let show = adding("Show", 200_000, .once(Day(2027, 1, 10)), category: h.fun)
        expect(show.p.items.filter { $0.source == .rule(show.id) }.count == 1, "the $2,000 show is in the forecast")
        expect(show.moved == 180_000, "a $2,000 show under a $200 plan moved the balance by \(show.moved) cents")
        // The weekly estimate is still the one the budget stands in for.
        for p in [trip.p, repairs.p, show.p] {
            expect(p.budgetSpending?.replaced == [estimate], "\(p.budgetSpending?.replaced.count ?? -1) replaced")
        }
    }
}

extension BudgetForecastChecks: CheckList {
    static var checks: [Check] {
        [
            ("followsThePlan", { BudgetForecastChecks().followsThePlan() }),
            ("atYourPace", { BudgetForecastChecks().atYourPace() }),
            ("cashCheck", { BudgetForecastChecks().cashCheck() }),
            ("planEffect", { BudgetForecastChecks().planEffect() }),
            ("eachMonthsOwnPlans", { BudgetForecastChecks().eachMonthsOwnPlans() }),
            ("shortForecast", { BudgetForecastChecks().shortForecast() }),
            ("cashCheckCauses", { BudgetForecastChecks().cashCheckCauses() }),
            ("planLessAddsUp", { BudgetForecastChecks().planLessAddsUp() }),
            ("planLessAfterCovering", { BudgetForecastChecks().planLessAfterCovering() }),
            ("cashCheckAfterCovering", { BudgetForecastChecks().cashCheckAfterCovering() }),
            ("lastDayOfMonth", { BudgetForecastChecks().lastDayOfMonth() }),
            ("oneTimeEstimatesStay", { BudgetForecastChecks().oneTimeEstimatesStay() }),
        ]
    }
}
