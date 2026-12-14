import Foundation
import FinanceCore

/// set_budget_plan (`AssistantBudget.swift`): a category's plan, set by an assistant the way the Budget's plan editor
/// sets it, and where the Budget shows it. Made-up plans on the demo household, with reading off unless said.
struct BudgetPlanToolChecks {
    let today = Day(2026, 12, 5)
    var dec: Day { Day(2026, 12, 1) }

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("set_budget_plan", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool("set_budget_plan", args, today: today, documents: nil); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }
    func plan(_ d: AppData, _ path: String, _ month: Day) -> Cents {
        guard let id = d.categoryID(fromText: path), let c = d.category(id) else { return -1 }
        return d.planned(c, in: month)
    }
    /// Every dollar figure in a text.
    func amounts(_ s: String) -> Set<String> {
        let re = try! NSRegularExpression(pattern: "\\$[0-9,]+(\\.[0-9]{2})?")
        return Set(re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) })
    }

    /// $600 a month for groceries from this month on: December and after plan $600, November keeps $1,150, and the
    /// data is what the plan editor's Save would leave. With reading off the answer gives no figure but the $600.
    func fromThisMonthOn() throws {
        var d = allowed()
        var screen = d
        let r = try call(&d, ["category": "Groceries", "amount": 600])
        expect(plan(d, "Food › Groceries", dec) == 60_000 && plan(d, "Food › Groceries", Day(2027, 3, 1)) == 60_000, r.text)
        expect(plan(d, "Food › Groceries", Day(2026, 11, 1)) == 115_000, "the month before keeps its plan")
        screen.setPlan(screen.categoryID(fromText: "Food › Groceries")!, to: 60_000, month: dec, onlyThisMonth: false)
        expect(d.categories == screen.categories, "the same change as the plan editor's")
        expect(r.banner == "planned $600.00 a month for Groceries from Dec 2026.", r.banner ?? "no banner")
        expect(amounts(r.text) == ["$600.00"], "only the amount sent: \(r.text)")
    }

    /// Just December: gifts $300 that month, January back at $120.
    func onlyThisMonth() throws {
        var d = allowed()
        let r = try call(&d, ["category": "Gifts & donations", "amount": 300, "month": "2026-12", "onlyThisMonth": true])
        expect(plan(d, "Gifts & donations", dec) == 30_000 && plan(d, "Gifts & donations", Day(2027, 1, 1)) == 12_000
               && plan(d, "Gifts & donations", Day(2026, 11, 1)) == 12_000, r.text)
        expect(r.banner == "planned $300.00 for Gifts & donations for Dec 2026.", r.banner ?? "no banner")
        // A later month on its own keeps its plan when the standing plan changes after.
        var e = allowed()
        _ = try call(&e, ["category": "Takeout", "amount": 50, "month": "2027-02", "onlyThisMonth": true])
        _ = try call(&e, ["category": "Takeout", "amount": 250])
        expect(plan(e, "Takeout", Day(2027, 2, 1)) == 5_000 && plan(e, "Takeout", Day(2027, 3, 1)) == 25_000
               && plan(e, "Takeout", dec) == 25_000, "February keeps its own plan")
    }

    /// Setting a plan moves no money and touches nothing else: every other category's plans, and this one's in the
    /// months before, are the same for the two years around it, and nothing but categories changes.
    func touchesNothingElse() throws {
        let before = allowed()
        var d = before
        _ = try call(&d, ["category": "Coffee", "amount": 45, "month": "2027-01"])
        let coffee = d.categoryID(fromText: "Coffee")!
        for i in -12...12 {
            let m = dec.adding(months: i)
            for c in before.categories where c.id != coffee || m < Day(2027, 1, 1) {
                expect(before.planned(c, in: m) == d.planned(d.category(c.id)!, in: m), "\(c.name) in \(m.monthYear)")
            }
        }
        var same = d
        same.categories = before.categories
        expect(same == before, "only the categories changed")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == before.transactions.reduce(0) { $0 + $1.amount }, "no money moves")
    }

    /// showUnder moves a category, the same as the editor's "Show it under"; auto puts it back, and asking for where
    /// it already is changes nothing and puts nothing in the banner.
    func showUnder() throws {
        var d = allowed()
        let travel = d.categoryID(fromText: "Irregular › Travel")!
        let r = try call(&d, ["category": "Irregular › Travel", "showUnder": "dayToDay"])
        expect(d.category(travel)?.budgetKind == .dayToDay && r.banner == "moved Travel to Day to day.", r.banner ?? r.text)
        let again = try call(&d, ["category": "Travel", "showUnder": "dayToDay"])
        expect(again.banner == nil && d.category(travel)?.budgetKind == .dayToDay, again.text)
        let back = try call(&d, ["category": "Travel", "showUnder": "auto", "amount": 400])
        expect(d.category(travel)?.budgetKind == nil && plan(d, "Travel", dec) == 40_000
               && back.banner?.contains(" and planned $400.00") == true, back.banner ?? back.text)
    }

    /// With reading on, the answer may say the spending estimate Cash flow still spends; with it off, not its amount.
    func estimateOnlyWhenReading() throws {
        var d = allowed()
        // Planning almost nothing day to day leaves the plans under the estimate.
        for c in ["Takeout", "Coffee", "Home", "Household supplies", "Gas & parking", "Kids' activities", "Childcare",
                  "Health & wellness", "Subscriptions", "Gifts & donations", "Bank fees"] {
            _ = try call(&d, ["category": c, "amount": 0])
        }
        var reading = d
        reading.settings.claudeReads = true
        let off = try call(&d, ["category": "Groceries", "amount": 10])
        let on = try call(&reading, ["category": "Groceries", "amount": 10])
        expect(off.text.contains("still spends the spending estimate") && amounts(off.text) == ["$10.00"], off.text)
        expect(on.text.contains("-a-month spending estimate") && amounts(on.text).count == 2, on.text)
        // A later month's estimates aren't today's, so nothing is said about them.
        let later = try call(&d, ["category": "Groceries", "amount": 10, "month": "2027-01"])
        expect(!later.text.contains("estimate"), later.text)
        // Moved into Day to day in the same call, Travel's plan counts against the estimate as it ends up.
        let moved = try call(&d, ["category": "Travel", "amount": 5, "showUnder": "dayToDay"])
        expect(moved.text.contains("still spends the spending estimate"), moved.text)
    }

    /// Refused, with nothing changed.
    func refusals() throws {
        var d = allowed()
        let closed = allowed()
        var closedDec = closed
        closedDec.closeMonth(dec, leftover: 0, to: .nextMonth, label: "next month")
        var archived = allowed()
        let coffee = archived.categoryID(fromText: "Coffee")!
        archived.categories[archived.categories.firstIndex { $0.id == coffee }!].archived = true
        let cases: [(AppData, [String: Any], String)] = [
            (d, ["category": "Yachts", "amount": 10], "isn't a category"),
            (archived, ["category": "Coffee", "amount": 10], "archived"),
            (d, ["category": "Salary", "amount": 10], "income category"),
            (d, ["category": "Utilities", "amount": 10], "comes from its bills"),
            (d, ["category": d.mortgageCategories.first.map { d.path(of: $0) } ?? "no mortgage category", "amount": 10],
             "comes from the mortgage"),
            (d, ["category": d.payrollCategories.first.map { d.path(of: $0) } ?? "no payroll category", "amount": 10], "comes off the pay"),
            (d, ["category": "Groceries", "amount": -10], "zero or more"),
            (d, ["category": "Groceries", "amount": 10, "month": "2026-11"], "is over"),
            (closedDec, ["category": "Groceries", "amount": 10], "is closed"),
            (d, ["category": "Groceries", "amount": 10, "month": "December"], "like 2026-12"),
            (d, ["category": "Groceries"], "needs an `amount`"),
            (d, ["category": "Groceries", "showUnder": "somewhere"], "should be one of"),
            (d, ["category": "Groceries", "amount": 2_000_000_000], "in dollars"),
            (d, ["category": "Groceries", "amount": 10, "month": "2046-12"], "Nov 2046 is the last")
        ]
        for (data, args, says) in cases {
            let m = refusal(data, args)
            expect(m?.contains(says) == true && m?.contains("changed") == true, "\(args): \(m ?? "went through")")
        }
        // Off, it's refused like the other chores.
        d.settings.claudeActs = nil
        do { _ = try call(&d, ["category": "Groceries", "amount": 10]); expect(false, "needs the switch") }
        catch let e as AssistantSwitchOff { expect(e.which == .acting) }
    }

    /// Review of #319: a month given with `showUnder` alone is checked too; `auto` stays where Financy puts it when the
    /// plan in the same call would keep the category day to day; and covering this month is said, not hidden.
    func reviewCases() throws {
        let d = allowed()
        let past = refusal(d, ["category": "Groceries", "showUnder": "fixed", "month": "2026-11"])
        expect(past?.contains("is over") == true, past ?? "went through")
        var closed = d
        closed.closeMonth(dec, leftover: 0, to: .nextMonth, label: "next month")
        expect(refusal(closed, ["category": "Groceries", "showUnder": "fixed", "month": "2026-12"])?.contains("is closed") == true)
        expect((try? { var e = d; return try call(&e, ["category": "Groceries", "showUnder": "fixed"]) }()) != nil,
               "no month: it goes through")

        // Swim lessons ($96 a month) is filed under Kids' activities: a $0 plan would make it Bills and fixed, so setPlan
        // keeps it day to day, unless auto was asked for.
        var kids = d
        let k = kids.categoryID(fromText: "Kids' activities")!
        kids.categories[kids.categories.firstIndex { $0.id == k }!].budgetKind = .dayToDay
        let floor = try call(&kids, ["category": "Kids' activities", "amount": 0, "showUnder": "auto"])
        expect(kids.category(k)?.budgetKind == nil, "auto stays")
        // As a fixed category its scheduled payments are its plan on the Budget, and the answer says so.
        expect(floor.text.contains("scheduled payments come to more") && floor.banner?.contains("changed Kids' activities's plan") == true,
               floor.text)

        // A write takes exactly yyyy-mm; get_budget's reading stays as it was.
        for m in ["2027-invalid-02", "2027-02-31", "2027-2"] {
            expect(refusal(d, ["category": "Groceries", "amount": 10, "month": m])?.contains("like 2026-12") == true, m)
        }

        // Covered $117 into Gifts in December, then $300 from December on: December and later months plan $300 (#324),
        // so the answer has only the amount.
        var gifts = d
        let g = gifts.categoryID(fromText: "Gifts & donations")!, t = gifts.categoryID(fromText: "Takeout")!
        gifts.cover(g, amount: 11_700, in: dec, from: .category(t))
        var reading = gifts
        reading.settings.claudeReads = true
        let off = try call(&gifts, ["category": "Gifts & donations", "amount": 300])
        let standing = gifts.basePlan(gifts.category(g)!, in: Day(2027, 1, 1))
        expect(plan(gifts, "Gifts & donations", dec) == 30_000 && standing == 30_000, "December $300, January \(standing)")
        expect(off.banner == "planned $300.00 a month for Gifts & donations from Dec 2026." && amounts(off.text) == ["$300.00"],
               "\(off.banner ?? "no banner"): \(off.text)")
        let on = try call(&reading, ["category": "Gifts & donations", "amount": 300])
        expect(amounts(on.text) == ["$300.00"], on.text)

        // The last month the forecast covers whole: its plan is set, and the answer says what it shows.
        var far = d
        let last = try call(&far, ["category": "Groceries", "amount": 10, "month": "2046-11"])
        expect(plan(far, "Groceries", Day(2046, 11, 1)) == 1_000 && last.text.contains("Planned $10.00"), last.text)
    }

    /// Review of #370, a plan set over covering. $117 covered into Gifts, $300 and then $50 from December on: December
    /// shows the $117 covering moved, and the answer says covering did it. Takeout, $20 covered out of it, set back to
    /// its own plan: only the book changes, and it's a change with a banner; asked again, it's already set.
    func overCovering() throws {
        var d = allowed()
        d.settings.claudeReads = true
        let g = d.categoryID(fromText: "Gifts & donations")!, t = d.categoryID(fromText: "Takeout")!
        d.cover(g, amount: 11_700, in: dec, from: .category(t))
        _ = try call(&d, ["category": "Gifts & donations", "amount": 300])
        let low = try call(&d, ["category": "Gifts & donations", "amount": 50])
        expect(plan(d, "Gifts & donations", dec) == 11_700 && low.text.contains("covering overspending moved"), low.text)

        var e = allowed()
        let g2 = e.categoryID(fromText: "Gifts & donations")!, t2 = e.categoryID(fromText: "Takeout")!
        let own = e.category(t2)!.monthlyBudget
        e.cover(g2, amount: 2_000, in: dec, from: .category(t2))
        let back = try call(&e, ["category": "Takeout", "amount": Double(own) / 100])
        expect(plan(e, "Takeout", dec) == own && back.banner != nil, "\(plan(e, "Takeout", dec)): \(back.text)")
        let book = e.budgetBook
        let again = try call(&e, ["category": "Takeout", "amount": Double(own) / 100])
        expect(again.text.contains("already set") && e.budgetBook == book, again.text)

        // Second review: $20 covered into Gifts from January, its own plan set from December on, from January on, then
        // from December on again. January is back at its plan less the $20, and that's a change.
        var f = allowed()
        let g3 = f.categoryID(fromText: "Gifts & donations")!, jan = Day(2027, 1, 1)
        let gifts = Double(f.category(g3)!.monthlyBudget) / 100
        f.cover(g3, amount: 2_000, in: dec, from: .nextMonth)
        _ = try call(&f, ["category": "Gifts & donations", "amount": gifts])
        _ = try call(&f, ["category": "Gifts & donations", "amount": gifts, "month": "2027-01"])
        let redo = try call(&f, ["category": "Gifts & donations", "amount": gifts])
        let january = plan(f, "Gifts & donations", jan)
        expect(january == f.category(g3)!.monthlyBudget - 2_000 && !redo.text.contains("already set"), "\(january): \(redo.text)")
    }

    /// Undo puts the plans back as they were.
    func undo() throws {
        let before = allowed()
        var d = before
        let r = try call(&d, ["category": "Groceries", "amount": 900, "showUnder": "dayToDay"])
        let undo = DataUndo(before: before, after: d)
        expect(r.banner != nil && undo.isSafe(on: d) && undo.before == before, "Undo takes it back")
    }
}

extension BudgetPlanToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("fromThisMonthOn", { try BudgetPlanToolChecks().fromThisMonthOn() }),
            ("onlyThisMonth", { try BudgetPlanToolChecks().onlyThisMonth() }),
            ("touchesNothingElse", { try BudgetPlanToolChecks().touchesNothingElse() }),
            ("showUnder", { try BudgetPlanToolChecks().showUnder() }),
            ("estimateOnlyWhenReading", { try BudgetPlanToolChecks().estimateOnlyWhenReading() }),
            ("refusals", { try BudgetPlanToolChecks().refusals() }),
            ("reviewCases", { try BudgetPlanToolChecks().reviewCases() }),
            ("overCovering", { try BudgetPlanToolChecks().overCovering() }),
            ("undo", { try BudgetPlanToolChecks().undo() }),
        ]
    }
}
