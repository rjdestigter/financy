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
    /// The demo with Gym: planned $50, with a $45 monthly membership, so under Bills and fixed.
    func withGym() -> (AppData, gym: UUID)? {
        var d = Demo.make(today: today)
        guard let gym = d.addCategory(name: "Gym", under: nil),
              let chequing = d.accounts.first(where: { $0.name == "Everyday Chequing" }) else { return nil }
        d.categories[d.categories.firstIndex { $0.id == gym }!].monthlyBudget = 5_000
        d.rules.append(RecurringRule(name: "Gym membership", direction: .expense, amount: .fixed(4_500),
                                     schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 1)), accountID: chequing.id,
                                     categoryID: gym))
        return (d, gym)
    }
    /// Where the Budget shows a category in a month, seen on a day.
    func kind(_ d: AppData, _ id: UUID, _ m: Day, seen day: Day? = nil) -> BudgetKind? {
        let on = day ?? today
        let b = BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: on, months: 3), month: m)
        return b.allNodes.first { $0.id == id }?.kind
    }

    func coveredFromAFixedPlanStaysFixed() {
        guard var (d, gym) = withGym() else { return expect(false, "Gym and chequing") }
        let (g, _) = ids(d)
        func kind(_ m: Day) -> BudgetKind? { self.kind(d, gym, m) }
        expect(kind(dec) == .fixed, "Gym is fixed: \(String(describing: kind(dec)))")
        d.cover(g, amount: 2_000, in: dec, from: .category(gym))
        d.setPlan(gym, to: 5_000, month: dec, onlyThisMonth: false)
        let jan = Day(2027, 1, 1)
        let kept = d.category(gym)?.budgetKind
        expect(kept == nil && kind(jan) == .fixed, "Gym: \(String(describing: kept)), January \(String(describing: kind(jan)))")
        let plans = [dec, jan].map { planned(d, gym, $0) }
        expect(plans == [5_000, 5_000], "Gym plans $50: \(plans)")
    }

    /// The issue's case: the same Gym, seen from January once December is over, still shows under Bills and fixed in
    /// December, at $50. A plan from November on, set before, reaches December again with covering on top.
    func pastCoveredMonthKeepsItsPlace() {
        guard var (d, gym) = withGym() else { return expect(false, "Gym and chequing") }
        let (g, _) = ids(d)
        d.cover(g, amount: 2_000, in: dec, from: .category(gym))
        d.setPlan(gym, to: 5_000, month: dec, onlyThisMonth: false)
        let jan = Day(2027, 1, 5)
        let past = kind(d, gym, dec, seen: jan)
        expect(past == .fixed, "December seen from January: \(String(describing: past))")
        expect(planned(d, gym, dec) == 5_000, "December plans $50: \(planned(d, gym, dec))")
        d.setPlan(gym, to: 6_000, month: Day(2026, 11, 1), onlyThisMonth: false)
        expect(planned(d, gym, dec) == 4_000, "from November on, $60 less the $20 covering took: \(planned(d, gym, dec))")
    }

    /// Review of #370: $20 covered out of Gym, $50 from December on, then $80 for December alone: a plan from November
    /// on later leaves December at $80, its own plan, whatever was made up for covering before.
    func monthOnlyPlanStandsAlone() {
        guard var (d, gym) = withGym() else { return expect(false, "Gym and chequing") }
        let (g, _) = ids(d)
        d.cover(g, amount: 2_000, in: dec, from: .category(gym))
        d.setPlan(gym, to: 5_000, month: dec, onlyThisMonth: false)
        d.setPlan(gym, to: 8_000, month: dec, onlyThisMonth: true)
        d.setPlan(gym, to: 6_000, month: Day(2026, 11, 1), onlyThisMonth: false)
        expect(planned(d, gym, dec) == 8_000, "December: \(planned(d, gym, dec))")
    }

    /// Invariant: however Gym's December was covered and planned, December shows Gym where it did while it was the
    /// month you're in, once it's over too.
    func aMonthKeepsItsPlaceOnceOver() {
        for (cover, amount) in [(2_000, 5_000), (500, 5_000), (2_000, 9_000), (2_000, 0), (0, 5_000)] as [(Cents, Cents)] {
            for out in [true, false] {
                guard var (d, gym) = withGym() else { return expect(false, "Gym and chequing") }
                let (g, t) = ids(d)
                if out { d.cover(g, amount: cover, in: dec, from: .category(gym)) }
                else { d.cover(gym, amount: cover, in: dec, from: .category(t)) }
                d.setPlan(gym, to: amount, month: dec, onlyThisMonth: false)
                let then = kind(d, gym, dec), later = kind(d, gym, dec, seen: Day(2027, 1, 5))
                let label = "$\(amount / 100) after $\(cover / 100) \(out ? "out of" : "into") Gym"
                expect(then == later, "\(label): \(String(describing: then)) in December, \(String(describing: later)) once over")
            }
        }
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
                expect(planned(d, g, dec) == max(amount, moved(before, g, dec)), "\(label): December \(planned(d, g, dec))")
                for m in months.dropFirst() {
                    expect(planned(d, g, m) == amount + moved(before, g, m), "\(label): \(m.monthYear) \(planned(d, g, m))")
                }
                for m in (1...12).map({ dec.adding(months: -$0) }) {
                    expect(planned(d, g, m) == planned(before, g, m), "\(label): \(m.monthYear) changed")
                }
                // What covering moved is all still there; at most one change is added, to December, alone.
                let was = before.budgetBook?.adjustments ?? [], now = d.budgetBook?.adjustments ?? []
                let added = now.filter { !was.contains($0) }
                expect(was.allSatisfy(now.contains) && added.count <= 1, "\(label): what covering moved changed")
                expect(added.allSatisfy { a in a.target == .plan(g) && a.month == dec && !was.contains { $0.action == a.action } },
                       "\(label): added \(added)")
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
            ("pastCoveredMonthKeepsItsPlace", { PlanOverCoveringChecks().pastCoveredMonthKeepsItsPlace() }),
            ("monthOnlyPlanStandsAlone", { PlanOverCoveringChecks().monthOnlyPlanStandsAlone() }),
            ("aMonthKeepsItsPlaceOnceOver", { PlanOverCoveringChecks().aMonthKeepsItsPlaceOnceOver() }),
            ("everyMonthFollowsTheAmount", { PlanOverCoveringChecks().everyMonthFollowsTheAmount() }),
        ]
    }
}
