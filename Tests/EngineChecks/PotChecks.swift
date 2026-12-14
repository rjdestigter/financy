import Foundation
import FinanceCore

/// Pots, worked out by hand: money set aside each month in an irregular category for a payment the schedule makes
/// from it, as the Budget's Set aside card shows it (`BudgetEngine.pots` in `BudgetInsights.swift`). These write down
/// the engine as it is, so the next change here can tell what it moved. Made-up figures only, on Wed 9 Dec 2026.
///
/// How the engine works out a pot, which every figure below follows:
/// - In it: what it started with, plus each month's plan from the month it started up to this one, less what was
///   spent from it.
/// - Its next payment is the first one the forecast makes from it from today on, an overdue one moved to today included.
/// - Short: the payment, less what's in it and the plans for the months after this one up to the month it's due in.
/// - A month needs what's left to put in, shared over those months, rounded up to the cent. Nothing when it's due this
///   month, or when it's on track.
///
/// Rules already pinned elsewhere, so not copied here: a pot due in March and a bigger plan putting it on track
/// (`BudgetPlanChecks.pots`), plans that change from a month on (`BudgetPlanChecks.datedPlans`), savings filed under a
/// pot and one-month plans (`BudgetPlanChecks.potFunding`), and closing a month into a pot (`BudgetPlanChecks.closing`).
struct PotChecks {
    // MARK: - Household

    let today = Day(2026, 12, 9)

    /// Chequing with $2,000.00 as of Tue 1 Dec 2026, and Car insurance: irregular, $100.00 a month set aside from
    /// September 2026, paid once a year from chequing, $1,200.00 on `due`'s day. Nothing paid this year yet.
    func household(due: Day, opening: Cents? = nil) -> (data: AppData, insurance: UUID) {
        let chq = Account(name: "Chequing", kind: .chequing, balance: 200_000, balanceDate: Day(2026, 12, 1))
        var insurance = FinanceCore.Category(name: "Car insurance", group: "Car", monthlyBudget: 10_000, isIrregular: true)
        insurance.potStart = Day(2026, 9, 1)
        insurance.potOpening = opening
        var d = AppData(accounts: [chq], categories: [insurance])
        d.rules = [RecurringRule(name: "Car insurance", direction: .expense, amount: .fixed(120_000),
                                 schedule: Schedule(.yearly(month: due.month, .day(due.day)), start: Day(2026, 1, 1)),
                                 accountID: chq.id, categoryID: insurance.id)]
        return (d, insurance.id)
    }

    /// Something bought from the pot, filed under it.
    func spend(_ amount: Cents, on day: Day, from h: inout (data: AppData, insurance: UUID)) {
        guard let chq = h.data.accounts.first else { return }
        h.data.transactions.append(FinanceCore.Transaction(accountID: chq.id, date: day, payee: "ALBERTA REGISTRY",
                                                           amount: -amount, categoryID: h.insurance))
    }

    func pot(_ h: (data: AppData, insurance: UUID)) -> BudgetPot? {
        BudgetEngine.pots(h.data, projection: ProjectionEngine.project(h.data, today: today), month: today)
            .first { $0.id == h.insurance }
    }

    /// The pot as "in it $569.50; next $1,200.00 on 2027-04-15; short $230.50; a month $157.63", or "a month -".
    func summary(_ p: BudgetPot?) -> String {
        guard let p else { return "no pot" }
        return said(p.balance, p.target, p.due, short: p.short, monthly: p.neededMonthly)
    }
    func said(_ balance: Cents, _ target: Cents?, _ due: Day?, short: Cents, monthly: Cents?) -> String {
        "in it \(Money.format(balance)); next \(target.map { Money.format($0) } ?? "-") on \(due.map { "\($0)" } ?? "-"); "
            + "short \(Money.format(short)); a month \(monthly.map { Money.format($0) } ?? "-")"
    }

    // MARK: - Checks

    /// It started with $250.00 and has had $100.00 a month for September to December, $400.00, less $80.50 spent from it
    /// on 14 Oct: $569.50. The $1,200.00 is due Thu 15 Apr 2027. January to April put in $400.00 more, $969.50 by
    /// then: $230.50 short. To make it, a month needs $630.50 over those four months, $157.625, rounded up to $157.63.
    /// This month plans $100.00 and nothing's been spent from it.
    func balanceAndMonthlyNeeded() {
        var h = household(due: Day(2027, 4, 15), opening: 25_000)
        spend(8_050, on: Day(2026, 10, 14), from: &h)
        let p = pot(h)
        expect(summary(p) == said(56_950, 120_000, Day(2027, 4, 15), short: 23_050, monthly: 15_763), summary(p))
        expect(p?.monthly == 10_000 && p?.spentThisMonth == 0 && p?.onTrack == false,
               "\(String(describing: p?.monthly)) \(String(describing: p?.spentThisMonth))")
    }

    /// Due later this month, on Mon 21 Dec. No month is left to put more in, so it's short all it doesn't hold, and no
    /// monthly amount would help. $400.00 in it, less $50.00 spent from it on 3 Dec: $350.00, $850.00 short. Started
    /// with $900.00 instead, it holds $1,250.00 and is on track.
    func paymentLaterThisMonth() {
        var h = household(due: Day(2026, 12, 21))
        spend(5_000, on: Day(2026, 12, 3), from: &h)
        let p = pot(h)
        expect(summary(p) == said(35_000, 120_000, Day(2026, 12, 21), short: 85_000, monthly: nil), summary(p))
        expect(p?.spentThisMonth == 5_000 && p?.onTrack == false, "\(String(describing: p?.spentThisMonth))")

        var full = household(due: Day(2026, 12, 21), opening: 90_000)
        spend(5_000, on: Day(2026, 12, 3), from: &full)
        let q = pot(full)
        expect(summary(q) == said(125_000, 120_000, Day(2026, 12, 21), short: 0, monthly: nil), summary(q))
        expect(q?.onTrack == true)
    }

    /// A payment due today, or overdue and still to pay, is the one the pot is for. The forecast has the $1,200.00 today
    /// either way: due Wed 9 Dec, or due Sat 5 Dec and moved to today. The pot holds $400.00, so it's $800.00 short,
    /// with no monthly amount, as it's due this month. Due tomorrow, Thu 10 Dec, it's the same. On Thu 31 Dec with the
    /// payment due that day, the last day of the month, the pot has had four months, still $400.00: $800.00 short.
    func paymentDueTodayOrOverdue() {
        for due in [Day(2026, 12, 9), Day(2026, 12, 5)] {
            let h = household(due: due)
            let forecast = ProjectionEngine.project(h.data, today: today).items.filter { $0.categoryID == h.insurance }
            expect(forecast.first.map { "\($0.date) \(Money.format($0.amount))" } == "\(today) \(Money.format(-120_000))",
                   "due \(due): \(forecast.map(\.date))")
            let p = pot(h)
            expect(summary(p) == said(40_000, 120_000, today, short: 80_000, monthly: nil), "due \(due): \(summary(p))")
            expect(p?.onTrack == false, "due \(due)")
        }
        let tomorrow = pot(household(due: Day(2026, 12, 10)))
        expect(summary(tomorrow) == said(40_000, 120_000, Day(2026, 12, 10), short: 80_000, monthly: nil), summary(tomorrow))

        let monthEnd = Day(2026, 12, 31)
        let h = household(due: monthEnd)
        let p = BudgetEngine.pots(h.data, projection: ProjectionEngine.project(h.data, today: monthEnd), month: monthEnd)
            .first { $0.id == h.insurance }
        expect(summary(p) == said(40_000, 120_000, monthEnd, short: 80_000, monthly: nil), summary(p))
    }

    /// Due this month, what the pot holds and what it's short add up to the payment, whatever day it's due on, overdue
    /// included, and whatever was spent from it before. The forecast keeps a late payment for `matchWindowDays`, from
    /// Thu 3 Dec; one older than that, or due on the balance's own date, it takes as paid. Paid today, the payment comes
    /// off the pot and leaves the forecast: the pot then looks to next year's, and what was in it, less the payment, is
    /// still counted.
    func dueThisMonthAddsUp() {
        let oldestLate = today.adding(days: -ProjectionEngine.matchWindowDays)
        for due in [oldestLate, Day(2026, 12, 5), Day(2026, 12, 8), today, Day(2026, 12, 10), Day(2026, 12, 21), Day(2026, 12, 31)] {
            var h = household(due: due)
            spend(2_500, on: Day(2026, 11, 20), from: &h)
            guard let p = pot(h), let target = p.target else { expect(false, "due \(due): no payment"); continue }
            expect(target == 120_000 && p.balance + p.short == target, "due \(due): \(summary(p))")
        }
        var paid = household(due: today, opening: 90_000)
        spend(120_000, on: today, from: &paid)
        if let i = paid.data.transactions.indices.last {
            paid.data.transactions[i].ruleID = paid.data.rules[0].id
            paid.data.transactions[i].fulfills = today
        }
        let p = pot(paid)
        expect(summary(p) == said(10_000, 120_000, Day(2027, 12, 9), short: 0, monthly: nil), summary(p))
    }
}

extension PotChecks: CheckList {
    static var checks: [Check] {
        [
            ("balanceAndMonthlyNeeded", { PotChecks().balanceAndMonthlyNeeded() }),
            ("paymentLaterThisMonth", { PotChecks().paymentLaterThisMonth() }),
            ("paymentDueTodayOrOverdue", { PotChecks().paymentDueTodayOrOverdue() }),
            ("dueThisMonthAddsUp", { PotChecks().dueThisMonthAddsUp() }),
        ]
    }
}
