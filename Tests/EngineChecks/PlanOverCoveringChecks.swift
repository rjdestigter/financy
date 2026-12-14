import Foundation
import FinanceCore

/// A plan set from a month on, after covering moved money into or out of that month (`AppData.setPlan`): the month
/// shows the amount set, and later months plan the amount itself. On 7 Dec 2026 the demo's Gifts & donations is over.
struct PlanOverCoveringChecks {
    let today = Day(2026, 12, 7)
    var dec: Day { Day(2026, 12, 1) }
    var months: [Day] { (0..<13).map { dec.adding(months: $0) } }

    func ids(_ d: AppData) -> (gifts: UUID, takeout: UUID) {
        (d.categoryID(fromText: "Gifts & donations")!, d.categoryID(fromText: "Takeout")!)
    }
    func planned(_ d: AppData, _ id: UUID, _ m: Day) -> Cents { d.planned(d.category(id)!, in: m) }
    func moved(_ d: AppData, _ id: UUID, _ m: Day) -> Cents { d.budgetBook?.total(.plan(id), in: m) ?? 0 }

    /// The issue's case: $117 covered into Gifts from Takeout, then $300 from December on. December and every month
    /// after plan $300; covering from January instead leaves January $117 short, as covering asked.
    func coveredThenPlanned() {
        var d = Demo.make(today: today)
        let (g, t) = ids(d)
        d.cover(g, amount: 11_700, in: dec, from: .category(t))
        d.setPlan(g, to: 30_000, month: dec, onlyThisMonth: false)
        let plans = months.prefix(3).map { planned(d, g, $0) }
        expect(plans == [30_000, 30_000, 30_000], "from Takeout: \(plans)")

        // Each demo has ids of its own.
        var next = Demo.make(today: today)
        let ng = ids(next).gifts
        next.cover(ng, amount: 11_700, in: dec, from: .nextMonth)
        next.setPlan(ng, to: 30_000, month: dec, onlyThisMonth: false)
        let fromJan = months.prefix(3).map { planned(next, ng, $0) }
        expect(fromJan == [30_000, 18_300, 30_000], "from next month: \(fromJan)")
    }

    /// A later month planned on its own keeps its plan, and months before keep theirs. December's plan isn't one of its
    /// own: a plan from November on reaches it, with covering on top, as before.
    func ownAndEarlierMonthsKeep() {
        var d = Demo.make(today: today)
        let (g, t) = ids(d)
        let nov = planned(d, g, Day(2026, 11, 1))
        d.setPlan(g, to: 5_000, month: Day(2027, 1, 1), onlyThisMonth: true)
        d.cover(g, amount: 11_700, in: dec, from: .category(t))
        d.setPlan(g, to: 30_000, month: dec, onlyThisMonth: false)
        let plans = [Day(2026, 11, 1), dec, Day(2027, 1, 1), Day(2027, 2, 1)].map { planned(d, g, $0) }
        expect(plans == [nov, 30_000, 5_000, 30_000], "Nov, Dec, Jan on its own, Feb: \(plans)")
        d.setPlan(g, to: 40_000, month: Day(2026, 11, 1), onlyThisMonth: false)
        let later = [Day(2026, 11, 1), dec, Day(2027, 2, 1)].map { planned(d, g, $0) }
        expect(later == [40_000, 51_700, 40_000], "from November on: \(later)")
    }

    /// Review of #363: Gym, planned $50 with a $45 membership, shows under Bills and fixed. $20 of it covered Gifts in
    /// December; planning it back at $50 from December on keeps it there, then and after, not day to day.
    func coveredFromAFixedPlanStaysFixed() {
        var d = Demo.make(today: today)
        let (g, _) = ids(d)
        guard let gym = d.addCategory(name: "Gym", under: nil),
              let chequing = d.accounts.first(where: { $0.name == "Everyday Chequing" }) else {
            return expect(false, "Gym and chequing")
        }
        d.categories[d.categories.firstIndex { $0.id == gym }!].monthlyBudget = 5_000
        d.rules.append(RecurringRule(name: "Gym membership", direction: .expense, amount: .fixed(4_500),
                                     schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 1)), accountID: chequing.id,
                                     categoryID: gym))
        func kind(_ m: Day) -> BudgetKind? {
            let b = BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today, months: 3), month: m)
            return b.allNodes.first { $0.id == gym }?.kind
        }
        expect(kind(dec) == .fixed, "Gym is fixed: \(String(describing: kind(dec)))")
        d.cover(g, amount: 2_000, in: dec, from: .category(gym))
        d.setPlan(gym, to: 5_000, month: dec, onlyThisMonth: false)
        let jan = Day(2027, 1, 1)
        let kept = d.category(gym)?.budgetKind
        expect(kept == nil && kind(jan) == .fixed, "Gym: \(String(describing: kept)), January \(String(describing: kind(jan)))")
        let plans = [dec, jan].map { planned(d, gym, $0) }
        expect(plans == [5_000, 5_000], "Gym plans $50: \(plans)")
    }

    /// Invariant: whatever was covered, and either way, a plan from a month on leaves that month at the amount (or what
    /// covering moved, if that's more), each later month at the amount plus what covering moved there, months before
    /// as they were, and what covering moved where it was.
    func everyMonthFollowsTheAmount() {
        for (amount, cover) in [(30_000, 11_700), (5_000, 11_700), (0, 11_700), (30_000, 0)] as [(Cents, Cents)] {
            for fromTakeout in [false, true] {
                var d = Demo.make(today: today)
                let (g, t) = ids(d)
                let source: CoverSource = fromTakeout ? .category(t) : .nextMonth
                d.cover(g, amount: cover, in: dec, from: source)
                let before = d
                d.setPlan(g, to: amount, month: dec, onlyThisMonth: false)
                let label = "\(amount) after \(cover) from \(fromTakeout ? "Takeout" : "next month")"
                expect(planned(d, g, dec) == max(amount, moved(d, g, dec)), "\(label): December \(planned(d, g, dec))")
                for m in months.dropFirst() {
                    expect(planned(d, g, m) == amount + moved(d, g, m), "\(label): \(m.monthYear) \(planned(d, g, m))")
                }
                for m in (1...12).map({ dec.adding(months: -$0) }) {
                    expect(planned(d, g, m) == planned(before, g, m), "\(label): \(m.monthYear) changed")
                }
                expect(d.budgetBook == before.budgetBook, "\(label): what covering moved changed")
                if fromTakeout { expect(planned(d, t, dec) == planned(before, t, dec), "\(label): Takeout's December changed") }
            }
        }
    }
}

extension PlanOverCoveringChecks: CheckList {
    static var checks: [Check] {
        [
            ("coveredThenPlanned", { PlanOverCoveringChecks().coveredThenPlanned() }),
            ("ownAndEarlierMonthsKeep", { PlanOverCoveringChecks().ownAndEarlierMonthsKeep() }),
            ("coveredFromAFixedPlanStaysFixed", { PlanOverCoveringChecks().coveredFromAFixedPlanStaysFixed() }),
            ("everyMonthFollowsTheAmount", { PlanOverCoveringChecks().everyMonthFollowsTheAmount() }),
        ]
    }
}
