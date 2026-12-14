import Foundation
import FinanceCore

/// A closed month's Budget stays as it was when you change a plan. Plans keep their past in `planHistory`, but only
/// when the change goes through `AppData.setBasePlan`; changes that went around it moved past months (#126, #156).
/// These run every way the engine changes a plan, one at a time on a fresh copy of one household, and hold each past
/// month's Budget to what it was before: its plans and who shares them, where each category shows, and what's yours to
/// spend. Where it moves today, the check is named "known difference" and pins what happens, so the fix changes it.
/// Made-up households only.
///
/// The actions, and the engine functions the app's buttons call:
/// - a plan from this month on, or for this month only: `setPlan`;
/// - Plan less and covering: `planLess`, `cover`;
/// - Build your budget: `BudgetEngine.suggestions` and `BudgetEngine.apply` (which plans with `replacePlans`);
/// - Remove from budget: `removeFromBudget`; Clear my budget: `clearDayToDayPlans`;
/// - Settings › Categories' Monthly budget: `setMonthlyBudget`;
/// - merging two categories: `mergeCategory`.
///
/// Not here: closing a month (`closeMonth`) and covering into a past month change that month on purpose, and moving a
/// category to another part of the Budget (`setBudgetKind`) isn't a plan.
///
/// Rules already pinned elsewhere, so not copied here: what one plan change does to this month and later
/// (`BudgetPlanChecks`, `SettingsPlanChecks`, `ClearBudgetChecks`), and a lowered plan keeping its category day to day
/// in this month (#126, `SettingsPlanChecks.dayToDayStaysDayToDay`).
struct ClosedMonthChecks {
    /// The 7th of December: September, October and November are past, and closed.
    let today = Day(2026, 12, 7)
    let sep = Day(2026, 9, 1), oct = Day(2026, 10, 1), nov = Day(2026, 11, 1), dec = Day(2026, 12, 1)
    var past: [Day] { [sep, oct, nov] }

    struct Household {
        var data: AppData
        var groceries, takeout, home, cleaning, hardware, gifts, gym, phone: UUID
    }

    /// Since September:
    /// - Groceries $600, then $700 from October;
    /// - Takeout $200;
    /// - Home $300, then $350 from November, planned as a whole: Cleaning and Hardware inside it have no plan of their
    ///   own;
    /// - Gifts planned for November only, at $150;
    /// - Gym $100, with a $60 membership on the 1st that makes up most of it but not three quarters, so it's day to day
    ///   (#126's rule);
    /// - Phone, a $80 bill on the 5th with no plan, so it's Bills and fixed.
    ///
    /// Pay is $4,000 on the 15th, and rent $2,000 on the 1st. Each past month has its pay, rent, the membership, the
    /// phone bill and some spending. October's groceries went $50 over, covered from Takeout. Each month was closed,
    /// its leftover going into the next.
    func household() -> Household {
        let start = sep
        let chq = Account(name: "Chequing", kind: .chequing, balance: 600_000, balanceDate: today)
        var d = AppData(accounts: [chq], categories: [
            FinanceCore.Category(name: "Groceries", group: "Groceries", monthlyBudget: 60_000),
            FinanceCore.Category(name: "Takeout", group: "Takeout", monthlyBudget: 20_000),
            FinanceCore.Category(name: "Home", group: "Home", monthlyBudget: 30_000),
            FinanceCore.Category(name: "Gifts", group: "Gifts"),
            FinanceCore.Category(name: "Gym", group: "Gym", monthlyBudget: 10_000),
            FinanceCore.Category(name: "Phone", group: "Phone"),
            FinanceCore.Category(name: "Rent", group: "Rent"),
            FinanceCore.Category(name: "Salary", group: "Salary", isIncome: true)])
        func id(_ n: String) -> UUID { d.categories.first { $0.name == n }!.id }
        let cleaning = d.addCategory(name: "Cleaning", under: id("Home"))!
        let hardware = d.addCategory(name: "Hardware", under: id("Home"))!
        // Plans changed the way the Budget changes them, so each month keeps its own.
        d.setPlan(id("Groceries"), to: 70_000, month: oct, onlyThisMonth: false)
        d.setPlan(id("Home"), to: 35_000, month: nov, onlyThisMonth: false)
        d.setPlan(id("Gifts"), to: 15_000, month: nov, onlyThisMonth: true)

        func monthly(_ day: Int) -> Schedule { Schedule(.monthly(.day(day)), start: start) }
        let pay = RecurringRule(name: "Pay", direction: .income, amount: .fixed(400_000), schedule: monthly(15),
                                accountID: chq.id, categoryID: id("Salary"))
        let gym = RecurringRule(name: "Gym membership", direction: .expense, amount: .fixed(6_000), schedule: monthly(1),
                                accountID: chq.id, categoryID: id("Gym"))
        let phone = RecurringRule(name: "Phone", direction: .expense, amount: .fixed(8_000), schedule: monthly(5),
                                  accountID: chq.id, categoryID: id("Phone"))
        let rent = RecurringRule(name: "Rent", direction: .expense, amount: .fixed(200_000), schedule: monthly(1),
                                 accountID: chq.id, categoryID: id("Rent"))
        d.rules = [pay, gym, phone, rent]

        func paid(_ m: Day, _ day: Int, _ payee: String, _ amount: Cents, _ category: UUID, rule: UUID? = nil) {
            let on = Day(m.year, m.month, day)
            d.transactions.append(Transaction(accountID: chq.id, date: on, payee: payee, amount: amount, categoryID: category,
                                              ruleID: rule, fulfills: rule == nil ? nil : on))
        }
        for (i, m) in past.enumerated() {
            paid(m, 15, "Pay", 400_000, id("Salary"), rule: pay.id)
            paid(m, 1, "Gym membership", -6_000, id("Gym"), rule: gym.id)
            paid(m, 5, "Phone", -8_000, id("Phone"), rule: phone.id)
            paid(m, 1, "Rent", -200_000, id("Rent"), rule: rent.id)
            paid(m, 9, "Grocer", -[55_000, 75_000, 65_000][i], id("Groceries"))
            paid(m, 12, "Pizza place", -4_500, id("Takeout"))
            paid(m, 20, "Hardware store", -(8_000 + 1_000 * i), hardware)
            paid(m, 22, "Cleaning supplies", -2_500, cleaning)
        }
        paid(nov, 25, "Gift shop", -12_000, id("Gifts"))

        // October's groceries went $50 over, covered from Takeout.
        d.cover(id("Groceries"), amount: 5_000, in: oct, from: .category(id("Takeout")))
        // Each past month closed, the way the Budget closes one: what was left goes into the next month.
        for m in past {
            let left = BudgetEngine.month(d, projection: forecast(d), month: m).left
            d.closeMonth(m, leftover: left, to: .nextMonth, label: "Next month")
        }

        return Household(data: d, groceries: id("Groceries"), takeout: id("Takeout"), home: id("Home"), cleaning: cleaning,
                         hardware: hardware, gifts: id("Gifts"), gym: id("Gym"), phone: id("Phone"))
    }

    func forecast(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today, months: 3) }
    func budget(_ d: AppData, _ m: Day) -> BudgetMonth { BudgetEngine.month(d, projection: forecast(d), month: m) }

    // MARK: - What a past month shows

    /// A month's Budget, as far as a plan can move it.
    struct Seen: Equatable {
        /// Each category's own plan, Bills and fixed included.
        var planned: [UUID: Cents] = [:]
        /// Each plan on the day-to-day list, by the category it's set on: the categories sharing it, it first.
        var shares: [UUID: [UUID]] = [:]
        /// Where each category shows.
        var kinds: [UUID: BudgetKind] = [:]
        var yoursToSpend: Cents = 0
    }

    func seen(_ d: AppData, _ m: Day) -> Seen {
        let b = budget(d, m)
        var s = Seen(yoursToSpend: b.yoursToSpend)
        for n in b.allNodes {
            s.planned[n.id] = n.ownPlanned
            s.kinds[n.id] = n.kind
        }
        for e in b.inBudget { s.shares[e.id] = e.categories }
        return s
    }

    func seenPast(_ d: AppData) -> [Day: Seen] { Dictionary(uniqueKeysWithValues: past.map { ($0, seen(d, $0)) }) }

    /// What moved in the past months, in words: "2026-09-01 Phone: Bills and fixed, now Day to day". Names come from the
    /// household before the change and after it, so a category merged away, or one added, still has one.
    func moved(_ before: [Day: Seen], _ after: [Day: Seen], names: AppData...) -> [String] {
        func name(_ id: UUID) -> String { names.lazy.compactMap { $0.category(id)?.name }.first ?? "\(id)" }
        func list(_ ids: [UUID]?) -> String { ids.map { $0.map(name).joined(separator: "+") } ?? "no plan" }
        var out: [String] = []
        for m in past {
            let a = before[m] ?? Seen(), b = after[m] ?? Seen()
            let ids = Set(a.planned.keys).union(b.planned.keys).union(a.shares.keys).union(b.shares.keys)
            for c in ids.sorted(by: { name($0) < name($1) }) {
                if a.kinds[c] != b.kinds[c] {
                    out.append("\(m) \(name(c)): \(a.kinds[c]?.label ?? "not shown"), "
                               + "now \(b.kinds[c]?.label ?? "not shown")")
                }
                if a.planned[c] != b.planned[c] {
                    out.append("\(m) \(name(c)): planned \(a.planned[c].map(String.init) ?? "not shown"), "
                               + "now \(b.planned[c].map(String.init) ?? "not shown")")
                }
                if a.shares[c] != b.shares[c] {
                    out.append("\(m) \(name(c)): \(list(a.shares[c])), now \(list(b.shares[c]))")
                }
            }
            if a.yoursToSpend != b.yoursToSpend {
                out.append("\(m) yours to spend: \(a.yoursToSpend), now \(b.yoursToSpend)")
            }
        }
        return out
    }

    /// Runs `change` on a fresh copy of the household and says what it moved in the past months. It has to move
    /// December, or it didn't plan anything.
    func movedBy(_ change: (inout Household) -> Void, line: UInt = #line) -> [String] {
        let h = household()
        var after = h
        change(&after)
        expect(seen(h.data, dec) != seen(after.data, dec), "the change at line \(line) didn't move December")
        return moved(seenPast(h.data), seenPast(after.data), names: h.data, after.data)
    }

    // MARK: - Checks

    /// The household is what it says: each past month has its own plans, a group shares one plan, Gifts is planned in
    /// November only, Gym is day to day and Phone is Bills and fixed. So the other checks hold something that can move.
    func householdIsAsSaid() {
        let h = household()
        let s = seenPast(h.data)
        func planned(_ c: UUID) -> [Cents?] { past.map { s[$0]?.planned[c] } }
        expect(planned(h.groceries) == [60_000, 75_000, 70_000],
               "Groceries, with October's $50 covered: \(planned(h.groceries))")
        expect(planned(h.takeout) == [20_000, 15_000, 20_000], "Takeout, which covered it: \(planned(h.takeout))")
        expect(planned(h.home) == [30_000, 30_000, 35_000], "Home: \(planned(h.home))")
        expect(past.allSatisfy { s[$0]?.shares[h.home] == [h.home, h.cleaning, h.hardware] }, "Home is planned as a whole")
        expect(planned(h.gifts) == [0, 0, 15_000] && past.map { s[$0]?.shares[h.gifts] != nil } == [false, false, true],
               "Gifts is planned in November only: \(planned(h.gifts))")
        expect(past.allSatisfy { s[$0]?.kinds[h.gym] == .dayToDay } && planned(h.gym) == [10_000, 10_000, 10_000],
               "Gym is day to day at $100")
        expect(past.allSatisfy { s[$0]?.kinds[h.phone] == .fixed } && planned(h.phone) == [8_000, 8_000, 8_000],
               "Phone is a bill at $80")
        // Closed, so each month ends on plan: what was yours to spend is what was spent day to day.
        for m in past {
            let b = budget(h.data, m)
            expect(h.data.isClosed(m) && b.left == 0 && b.yoursToSpend == b.dayToDaySpent && b.yoursToSpend > 0,
                   "\(m): \(b.left) \(b.yoursToSpend)")
        }
        expect(!h.data.isClosed(dec), "December is open")
    }

    /// A plan from this month on: raised, lowered, taken to nothing, and set on a category planned before only for one
    /// month. Gym lowered to $70, where its $60 membership is more than three quarters of it, stays day to day (#126),
    /// in December and in the months before. A bill's plan raised is `kindOnThatMonthsPlan`.
    func planFromThisMonthOn() {
        expect(movedBy { h in
            h.data.setPlan(h.groceries, to: 80_000, month: dec, onlyThisMonth: false)
            h.data.setPlan(h.takeout, to: 0, month: dec, onlyThisMonth: false)
            h.data.setPlan(h.home, to: 25_000, month: dec, onlyThisMonth: false)
            h.data.setPlan(h.cleaning, to: 5_000, month: dec, onlyThisMonth: false)
            h.data.setPlan(h.gifts, to: 5_000, month: dec, onlyThisMonth: false)
            h.data.setPlan(h.gym, to: 7_000, month: dec, onlyThisMonth: false)
        } == [])
        var h = household()
        h.data.setPlan(h.gym, to: 7_000, month: dec, onlyThisMonth: false)
        expect(budget(h.data, dec).allNodes.first { $0.id == h.gym }?.kind == .dayToDay, "Gym stays day to day in December")
    }

    /// A plan for this month only, Phone's included: it changes December and nothing before it.
    func planOnlyThisMonth() {
        expect(movedBy { h in
            for (c, amount) in [(h.groceries, 90_000), (h.takeout, 0), (h.home, 40_000), (h.hardware, 10_000),
                                (h.gifts, 20_000), (h.gym, 6_500), (h.phone, 20_000)] {
                h.data.setPlan(c, to: amount, month: dec, onlyThisMonth: true)
            }
        } == [])
    }

    /// Plan less takes this month's plans down for this month only, and covering moves money between this month's
    /// plans, or from next month's: neither reaches back.
    func planLessAndCovering() {
        expect(movedBy { h in
            let b = budget(h.data, dec)
            expect(!h.data.planLess(20_000, in: dec, envelopes: b.envelopes).isEmpty, "Plan less took something off")
        } == [])
        expect(movedBy { h in
            h.data.cover(h.gym, amount: 3_000, in: dec, from: .category(h.takeout))
            h.data.cover(h.groceries, amount: 5_000, in: dec, from: .nextMonth)
        } == [])
    }

    /// Build your budget from December, with no cushion: each suggestion's plan goes on its category, and the
    /// categories inside Home are planned as part of it.
    func buildPlans() {
        expect(movedBy { h in
            let s = BudgetEngine.suggestions(h.data, projection: forecast(h.data), month: dec)
            expect(Set(s.map(\.id)) == [h.groceries, h.takeout, h.home, h.gifts, h.gym], "\(s.map(\.category.name))")
            BudgetEngine.apply(s.map { ($0, $0.typical) }, cushion: 0, from: dec, to: &h.data)
        } == [])
    }

    /// Build your budget with a cushion when there's already a Cushion category: its plan goes through `replacePlans`
    /// like the others, so the months before keep the cushion they had.
    func buildPlansWithACushionThere() {
        // Added, then built: the snapshot is taken with the Cushion there, so only Build is checked.
        var h = household()
        let id = h.data.addCategory("Cushion", under: nil, plan: 5_000, from: oct)!
        h.data.setBudgetKind(id, .dayToDay)
        let before = seenPast(h.data)
        let s = BudgetEngine.suggestions(h.data, projection: forecast(h.data), month: dec).filter { $0.id != id }
        BudgetEngine.apply(s.map { ($0, $0.typical) }, cushion: 10_000, from: dec, to: &h.data)
        expect(moved(before, seenPast(h.data), names: h.data) == [], "\(moved(before, seenPast(h.data), names: h.data))")
        expect(before[sep]?.planned[id] == 0 && before[oct]?.planned[id] == 5_000, "the Cushion planned from October")
        expect(seen(h.data, dec).planned[id] == 10_000, "and $100 from December")
    }

    /// Remove from budget, on each category with a plan of its own: a group planned as a whole among them, and Gym,
    /// which stays day to day.
    func removeFromBudget() {
        for pick in [\Household.groceries, \.takeout, \.home, \.gym] {
            expect(movedBy { h in h.data.removeFromBudget(h[keyPath: pick], from: dec) } == [], "\(pick)")
        }
    }

    /// Clear my budget takes every day-to-day plan to nothing from December: Gym stays day to day, and Gifts, planned
    /// in November only, keeps November's plan.
    func clearMyBudget() {
        expect(movedBy { h in
            let cleared = h.data.clearDayToDayPlans(from: dec)
            expect(Set(cleared) == [h.groceries, h.takeout, h.home, h.gym],
                   "cleared \(cleared.compactMap { h.data.category($0)?.name })")
        } == [])
    }

    /// Settings › Categories' Monthly budget plans from this month on, as the Budget does (#156): raised, lowered,
    /// taken to nothing, and Gym lowered to $50, below its membership, which stays day to day.
    func settingsMonthlyBudget() {
        expect(movedBy { h in
            h.data.setMonthlyBudget(h.groceries, to: 65_000, today: today)
            h.data.setMonthlyBudget(h.takeout, to: 0, today: today)
            h.data.setMonthlyBudget(h.home, to: 40_000, today: today)
            h.data.setMonthlyBudget(h.gifts, to: 3_000, today: today)
            h.data.setMonthlyBudget(h.gym, to: 5_000, today: today)
        } == [])
    }

    /// Merging Takeout into Groceries (#166): each past month plans what the two planned then. September, before
    /// Groceries' plan changed, plans $800 ($600 + $200); October $900 with October's covering now inside one plan;
    /// November $900. Only Takeout's own rows and Groceries' plan move, and what was yours to spend stays as it was.
    func merging() {
        let h = household()
        var after = h.data
        after.mergeCategory(h.takeout, into: h.groceries)
        let before = seenPast(h.data), now = seenPast(after)
        expect(past.map { now[$0]?.planned[h.groceries] } == [80_000, 90_000, 90_000],
               "Groceries after: \(past.map { now[$0]?.planned[h.groceries] })")
        let want = ["2026-09-01 Groceries: planned 60000, now 80000",
                    "2026-09-01 Takeout: Day to day, now not shown", "2026-09-01 Takeout: planned 20000, now not shown",
                    "2026-09-01 Takeout: Takeout, now no plan",
                    "2026-10-01 Groceries: planned 75000, now 90000", "2026-10-01 Takeout: Day to day, now not shown",
                    "2026-10-01 Takeout: planned 15000, now not shown", "2026-10-01 Takeout: Takeout, now no plan",
                    "2026-11-01 Groceries: planned 70000, now 90000", "2026-11-01 Takeout: Day to day, now not shown",
                    "2026-11-01 Takeout: planned 20000, now not shown", "2026-11-01 Takeout: Takeout, now no plan"]
        expect(moved(before, now, names: h.data) == want, "\(moved(before, now, names: h.data))")
        expect(past.allSatisfy { before[$0]?.yoursToSpend == now[$0]?.yoursToSpend }, "yours to spend stays")
    }

    /// Whichever way round two day-to-day categories merge, and whichever of them has a plan history (both, changed in
    /// different months, for Groceries and Home) or a month planned on its own, every past month's plan after is the
    /// two plans before added up, and what was yours to spend stays.
    func mergingKeepsEachMonthsTotal() {
        let h = household()
        let pairs = [(h.takeout, h.groceries), (h.groceries, h.takeout), (h.groceries, h.gifts), (h.gifts, h.takeout),
                     (h.home, h.gym), (h.gym, h.home), (h.groceries, h.home), (h.home, h.groceries)]
        let before = seenPast(h.data)
        for (from, into) in pairs {
            var after = h.data
            after.mergeCategory(from, into: into)
            let now = seenPast(after)
            for m in past {
                let sum = (before[m]?.planned[from] ?? 0) + (before[m]?.planned[into] ?? 0)
                let name = "\(h.data.category(from)!.name) into \(h.data.category(into)!.name), \(m)"
                expect(now[m]?.planned[into] == sum, "\(name): \(now[m]?.planned[into] ?? 0), want \(sum)")
                expect(now[m]?.yoursToSpend == before[m]?.yoursToSpend, "\(name): yours to spend moved")
            }
        }
    }

    /// Where a past month shows a category is judged on the plan that month had, not the plan it has now (#170). Phone,
    /// an $80 bill with no plan, is Bills and fixed in every past month. Planned at $200 from December, in Settings or
    /// on the Budget, September to November still show it under Bills and fixed at $80, and what was yours to spend in
    /// each stays as it was. December, judged on the $200, shows it under Day to day.
    func kindOnThatMonthsPlan() {
        let settings = movedBy { h in h.data.setMonthlyBudget(h.phone, to: 20_000, today: today) }
        let budget = movedBy { h in h.data.setPlan(h.phone, to: 20_000, month: dec, onlyThisMonth: false) }
        expect(settings == [], "\(settings)")
        expect(budget == [], "\(budget)")
        var h = household()
        h.data.setPlan(h.phone, to: 20_000, month: dec, onlyThisMonth: false)
        let phone = self.budget(h.data, dec).allNodes.first { $0.id == h.phone }
        expect(phone?.kind == .dayToDay && phone?.ownPlanned == 20_000, "December: \(String(describing: phone?.kind))")
    }

    /// Phone planned at $200 from January: September to November stay as they were, and December, this month, shows
    /// Phone where today's plan puts it, under Day to day, as before #170. The forecast works later months out with
    /// this month's kinds (#168), so judging December on its own plan would drop Phone's January plan from it.
    func planFromALaterMonth() {
        let got = movedBy { h in h.data.setPlan(h.phone, to: 20_000, month: Day(2027, 1, 1), onlyThisMonth: false) }
        expect(got == [], "\(got)")
        var h = household()
        h.data.setPlan(h.phone, to: 20_000, month: Day(2027, 1, 1), onlyThisMonth: false)
        expect(budget(h.data, dec).allNodes.first { $0.id == h.phone }?.kind == .dayToDay, "Day to day in December")
    }

    /// #178: Phone planned at $200 from January, then at $70 from December. December, judged on the $200, is day to
    /// day, so the $70 keeps Phone there, from December on: September to November stay as they were, Phone under
    /// Bills and fixed at $80. December and January show it under Day to day.
    func laterPlanThenLowerKeepsClosedMonths() {
        func steps(_ h: inout Household) {
            h.data.setPlan(h.phone, to: 20_000, month: Day(2027, 1, 1), onlyThisMonth: false)
            h.data.setPlan(h.phone, to: 7_000, month: dec, onlyThisMonth: false)
        }
        let got = movedBy { steps(&$0) }
        expect(got == [], "\(got)")
        var h = household()
        steps(&h)
        let kinds = [dec, Day(2027, 1, 1)].map { budget(h.data, $0).allNodes.first { $0.id == h.phone }?.kind }
        expect(kinds == [.dayToDay, .dayToDay], "December and January: \(kinds)")
        expect(h.data.categories.first { $0.id == h.phone }?.budgetKindSince == "2026-12", "kept from December")
    }

    /// A file saved without the month a kept placement starts from (an older app drops it) reads as before: the
    /// placement holds for every month, so September shows Phone under Day to day, as it did before #178.
    func keptPlacementWithoutItsMonth() throws {
        var h = household()
        h.data.setPlan(h.phone, to: 20_000, month: Day(2027, 1, 1), onlyThisMonth: false)
        h.data.setPlan(h.phone, to: 7_000, month: dec, onlyThisMonth: false)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(h.data)) as? [String: Any] ?? [:]
        let phone = h.phone.uuidString
        json["categories"] = (json["categories"] as? [[String: Any]] ?? []).map { c in
            var c = c
            if c["id"] as? String == phone { expect(c["budgetKindSince"] as? String == "2026-12", "saved"); c["budgetKindSince"] = nil }
            return c
        }
        let old = try JSONDecoder().decode(AppData.self, from: JSONSerialization.data(withJSONObject: json))
        let kinds = [sep, dec].map { budget(old, $0).allNodes.first { $0.id == h.phone }?.kind }
        expect(kinds == [.dayToDay, .dayToDay], "every month: \(kinds)")
    }

    /// Gym lowered to $70 from January, then to $50 from December: kept day to day from December, the earlier month,
    /// so December stays there once it's past (judged on its own month in January), not moved to Bills and fixed.
    func earlierLowerPlanKeepsFromThen() {
        var h = household()
        h.data.setPlan(h.gym, to: 7_000, month: Day(2027, 1, 1), onlyThisMonth: false)
        expect(h.data.categories.first { $0.id == h.gym }?.budgetKindSince == "2027-01", "kept from January")
        h.data.setPlan(h.gym, to: 5_000, month: dec, onlyThisMonth: false)
        let gym = h.data.categories.first { $0.id == h.gym }!
        expect(gym.budgetKindSince == "2026-12", "kept from December: \(String(describing: gym.budgetKindSince))")
        expect(h.data.budgetKind(gym, auto: false, regularMonthly: 6_000, in: dec) == .dayToDay, "December, once it's past")
        expect(h.data.budgetKind(gym, auto: false, regularMonthly: 6_000, in: nov) == .dayToDay, "November, on its $100")
    }

    /// Phone inside Home, kept day to day from December as above, then Build your budget plans Home from December as
    /// a whole: Phone keeps its start month, so September to November still show it under Bills and fixed at $80.
    func buildYourBudgetKeepsTheStartMonth() {
        var h = household()
        if let i = h.data.categories.firstIndex(where: { $0.id == h.phone }) { h.data.categories[i].parentID = h.home }
        let before = seenPast(h.data)
        h.data.setPlan(h.phone, to: 20_000, month: Day(2027, 1, 1), onlyThisMonth: false)
        h.data.setPlan(h.phone, to: 7_000, month: dec, onlyThisMonth: false)
        let home = BudgetEngine.suggestions(h.data, projection: forecast(h.data), month: dec).first { $0.id == h.home }
        expect(home?.covers.contains(h.phone) == true, "Home's suggestion covers Phone: \(String(describing: home?.covers))")
        if let home { BudgetEngine.apply([(home, 35_000)], cushion: 0, from: dec, to: &h.data) }
        expect(h.data.category(h.phone)?.budgetKindSince == "2026-12", "\(String(describing: h.data.category(h.phone)?.budgetKindSince))")
        let got = moved(before, seenPast(h.data), names: h.data)
        expect(got == [], "\(got)")
    }

    /// Moved under Day to day yourself after the app kept it there, Phone shows there in every month, closed ones too:
    /// your own move has no start month.
    func movedYourselfCoversEveryMonth() {
        var h = household()
        h.data.setPlan(h.phone, to: 20_000, month: Day(2027, 1, 1), onlyThisMonth: false)
        h.data.setPlan(h.phone, to: 7_000, month: dec, onlyThisMonth: false)
        h.data.setBudgetKind(h.phone, .dayToDay)
        expect(h.data.categories.first { $0.id == h.phone }?.budgetKindSince == nil, "no start month")
        let kinds = (past + [dec]).map { budget(h.data, $0).allNodes.first { $0.id == h.phone }?.kind }
        expect(kinds.allSatisfy { $0 == .dayToDay }, "\(kinds)")
    }

    /// The other way (#170): Gym lowered to $70 from December stays day to day because it's kept there (#126). Undone
    /// with "Where Financy puts it", December is judged on the $70, which its $60 membership makes up most of, so it
    /// moves to Bills and fixed. September to November, judged on their $100, stay day to day.
    func keptPlacementUndone() {
        let got = movedBy { h in
            h.data.setPlan(h.gym, to: 7_000, month: dec, onlyThisMonth: false)
            h.data.setBudgetKind(h.gym, nil)
        }
        expect(got == [], "\(got)")
        var h = household()
        h.data.setPlan(h.gym, to: 7_000, month: dec, onlyThisMonth: false)
        h.data.setBudgetKind(h.gym, nil)
        expect(budget(h.data, dec).allNodes.first { $0.id == h.gym }?.kind == .fixed, "Gym is Bills and fixed in December")
    }

    /// Build your budget with a cushion when there's no Cushion category yet (#171): the new Cushion is planned from
    /// December, so the months before plan nothing for it. Like any category added from the Budget, it's listed in
    /// September to November too, as day to day at $0, with no plan: those months move just as they would if the
    /// Cushion had been added from the Budget in December, and what was yours to spend in each stays as it was.
    func buildPlansWithANewCushion() {
        var cushion: UUID?
        let got = movedBy { h in
            let s = BudgetEngine.suggestions(h.data, projection: forecast(h.data), month: dec)
            BudgetEngine.apply(s.map { ($0, $0.typical) }, cushion: 10_000, from: dec, to: &h.data)
            cushion = h.data.categories.first { $0.name == "Cushion" }?.id
            if let cushion { expect(seen(h.data, dec).planned[cushion] == 10_000, "the Cushion is planned $100 in December") }
        }
        let added = movedBy { h in
            let id = h.data.addCategory("Cushion", under: nil, plan: 10_000, from: dec)!
            h.data.setBudgetKind(id, .dayToDay)
        }
        let want = past.flatMap { m in ["\(m) Cushion: not shown, now Day to day", "\(m) Cushion: planned not shown, now 0"] }
        expect(cushion != nil, "Build added a Cushion")
        expect(got == want, "\(got)")
        expect(got == added, "as if added from the Budget: \(added)")
    }
}

extension ClosedMonthChecks: CheckList {
    static var checks: [Check] {
        [
            ("householdIsAsSaid", { ClosedMonthChecks().householdIsAsSaid() }),
            ("planFromThisMonthOn", { ClosedMonthChecks().planFromThisMonthOn() }),
            ("planOnlyThisMonth", { ClosedMonthChecks().planOnlyThisMonth() }),
            ("planLessAndCovering", { ClosedMonthChecks().planLessAndCovering() }),
            ("buildPlans", { ClosedMonthChecks().buildPlans() }),
            ("buildPlansWithACushionThere", { ClosedMonthChecks().buildPlansWithACushionThere() }),
            ("removeFromBudget", { ClosedMonthChecks().removeFromBudget() }),
            ("clearMyBudget", { ClosedMonthChecks().clearMyBudget() }),
            ("settingsMonthlyBudget", { ClosedMonthChecks().settingsMonthlyBudget() }),
            ("merging", { ClosedMonthChecks().merging() }),
            ("mergingKeepsEachMonthsTotal", { ClosedMonthChecks().mergingKeepsEachMonthsTotal() }),
            ("kindOnThatMonthsPlan", { ClosedMonthChecks().kindOnThatMonthsPlan() }),
            ("keptPlacementUndone", { ClosedMonthChecks().keptPlacementUndone() }),
            ("planFromALaterMonth", { ClosedMonthChecks().planFromALaterMonth() }),
            ("buildPlansWithANewCushion", { ClosedMonthChecks().buildPlansWithANewCushion() }),
            ("laterPlanThenLowerKeepsClosedMonths", { ClosedMonthChecks().laterPlanThenLowerKeepsClosedMonths() }),
            ("keptPlacementWithoutItsMonth", { try ClosedMonthChecks().keptPlacementWithoutItsMonth() }),
            ("earlierLowerPlanKeepsFromThen", { ClosedMonthChecks().earlierLowerPlanKeepsFromThen() }),
            ("buildYourBudgetKeepsTheStartMonth", { ClosedMonthChecks().buildYourBudgetKeepsTheStartMonth() }),
            ("movedYourselfCoversEveryMonth", { ClosedMonthChecks().movedYourselfCoversEveryMonth() }),
        ]
    }
}
