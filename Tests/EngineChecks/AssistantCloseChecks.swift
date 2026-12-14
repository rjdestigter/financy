import Foundation
import FinanceCore

/// close_budget_month (`AssistantClose.swift`): a finished month closed as the Budget's Close sheet closes it, from the
/// same choices (`closeChoices`), with the amount the app works out. On `MonthCloseChecks`' made-up household on Mon 7 Dec
/// 2026: November finished $400 under plan, and Car insurance is a pot.
struct AssistantCloseChecks {
    let base = MonthCloseChecks()
    var today: Day { base.today }
    var nov: Day { base.nov }
    var dec: Day { base.dec }

    func allowed(reading: Bool = false) -> (AppData, MonthCloseChecks.Household) {
        let h = base.household()
        var d = h.data
        d.settings.claudeActs = true
        d.settings.claudeReads = reading ? true : nil
        return (d, h)
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("close_budget_month", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try call(&copy, args); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }
    func toSpend(_ d: AppData, _ m: Day) -> Cents { base.budget(d, m).yoursToSpend }

    /// Without `to`, nothing changes and the answer lists the sheet's choices, the pot first. The $400 is given only
    /// with reading on.
    func listsChoicesWithoutTo() {
        let (d, _) = allowed()
        let m = refusal(d, [:]) ?? ""
        expect(m.contains("November 2026 finished under plan") && m.contains("Car insurance; nextMonth (December's day to day)")
               && !m.contains("$400"), m)
        let (r, _) = allowed(reading: true)
        expect(refusal(r, ["month": "2026-11"])?.contains("finished $400.00 under plan") == true, "with reading on")
        let names = d.closeChoices(month: nov, left: 40_000, projection: base.forecast(d), today: today).map(\.name)
        expect(names == ["Car insurance", "December's day to day"], "\(names)")
    }

    /// Last month's $400 to December's day to day: November ends on plan with $500 to spend, December has $1,300, and
    /// the two months' money to spend adds up to the same $1,800 as before. The answer gives no amount with reading off;
    /// the banner, in the app, does.
    func leftoverToNextMonth() throws {
        var (d, _) = allowed()
        let before = toSpend(d, nov) + toSpend(d, dec)
        let r = try call(&d, ["to": "nextMonth"])
        expect(d.budgetBook?.closing(nov) == ClosedMonth(month: nov, leftover: 40_000, destination: "December's day to day"), "closed")
        expect(base.budget(d, nov).left == 0 && toSpend(d, nov) == 50_000 && toSpend(d, dec) == 130_000, "moved $400")
        expect(toSpend(d, nov) + toSpend(d, dec) == before, "nothing made up: \(before)")
        expect(r.text == "Closed November 2026: what was left under plan went to December's day to day. It now ends on plan." && !r.text.contains("$"), r.text)
        expect(r.banner == "closed November: $400.00 went to December's day to day.", r.banner ?? "no banner")
    }

    /// Into the Car insurance pot, by name: it holds $400 more at the end of December.
    func leftoverToPot() throws {
        var (d, h) = allowed()
        let was = base.pot(d, h.insurance, dec) ?? 0
        _ = try call(&d, ["month": "2026-11", "to": "car insurance"])
        expect(base.pot(d, h.insurance, dec) == was + 40_000 && base.budget(d, nov).left == 0, "pot \(Money.format(was)) → \(Money.format(base.pot(d, h.insurance, dec) ?? 0))")
    }

    /// A $550 concert on 20 Nov puts November $150 over. A pot can't cover it; December's day to day can, leaving $750.
    func overspentCoveredByNextMonth() throws {
        var (d, h) = allowed()
        base.spend(&d, h, Day(2026, 11, 20), "Concert", -55_000, h.fun)
        let m = refusal(d, ["to": "Car insurance"]) ?? ""
        expect(m.contains("A pot can't cover overspending") && m.contains("nextMonth (December's day to day)") && !m.contains("Car insurance;"), m)
        let r = try call(&d, ["to": "December's day to day"])
        expect(toSpend(d, dec) == 75_000 && base.budget(d, nov).left == 0, "December gives up $150: \(toSpend(d, dec))")
        expect(r.text == "Closed November 2026: December's day to day covers what it went over plan. It now ends on plan.", r.text)
    }

    /// A Cushion category in December is offered, and "Cushion" picks it: its plan grows by the $400.
    func cushion() throws {
        var (d, _) = allowed()
        guard let id = d.addCategory(name: Category.cushionName, under: nil) else { return expect(false, "a Cushion") }
        d.setMonthlyBudget(id, to: 5_000, today: today)
        let names = d.closeChoices(month: nov, left: base.budget(d, nov).left, projection: base.forecast(d), today: today).map(\.name)
        guard names.contains("December's Cushion") else { return expect(false, "offered: \(names)") }
        _ = try call(&d, ["to": "Cushion"])
        expect(base.plan(d, id, dec) == 45_000, "Cushion \(base.plan(d, id, dec).map { Money.format($0) } ?? "none")")
    }

    /// Two pots called "Tires", under Second car and Third car: the bare name is refused, naming both paths, and each path
    /// picks one. "Car insurance" picks the top-level pot, not Second car › Car insurance. "Next month" isn't a pot's.
    func sharedPotNames() throws {
        var (d, h) = allowed()
        guard let car = d.addCategory(name: "Second car", under: nil), let third = d.addCategory(name: "Third car", under: nil),
              let second = d.addCategory(name: "Car insurance", under: car), let tires2 = d.addCategory(name: "Tires", under: car),
              let tires3 = d.addCategory(name: "Tires", under: third), let odd = d.addCategory(name: "Next month", under: nil)
        else { return expect(false, "the pots") }
        let all = [car, third, second, tires2, tires3, odd]
        for id in all { d.categories[d.categories.firstIndex { $0.id == id }!].isIrregular = true }
        for id in [second, tires2, tires3, odd] { d.setMonthlyBudget(id, to: 5_000, today: today) }
        func into(_ to: String) throws -> UUID? {
            var copy = d
            _ = try call(&copy, ["to": to])
            return copy.budgetBook?.adjustments.compactMap { if case .pot(let c) = $0.target { c } else { nil } }.first
        }
        let m = refusal(d, ["to": "Tires"]) ?? "went through"
        expect(m.contains("2 pots are called") && m.contains(d.path(of: tires2)) && m.contains(d.path(of: tires3)), m)
        expect(try into(d.path(of: tires2)) == tires2 && into(d.path(of: tires3)) == tires3, "each path picks its pot")
        expect(try into("Car insurance") == h.insurance && into(d.path(of: second)) == second, "the top-level pot by its name")
        var next = d
        _ = try call(&next, ["to": "next month"])
        let moved = next.budgetBook?.adjustments ?? []
        expect(moved.contains { $0.month == dec && $0.target == .room && $0.amount > 0 } && !moved.contains { if case .pot = $0.target { true } else { false } },
               "next month's day to day, not the pot: \(moved)")
    }

    /// Undo takes the close back.
    func undoTakesItBack() throws {
        let (before, _) = allowed()
        var d = before
        let r = try call(&d, ["to": "nextMonth"])
        let undo = DataUndo(before: before, after: d)
        expect(r.banner != nil && undo.isSafe(on: d) && undo.before == before && !undo.before.isClosed(nov), "Undo")
    }

    /// Each refusal says why and changes nothing: a month not over, already closed, on plan, not a month, not a choice.
    func refusals() throws {
        var (d, h) = allowed()
        var onPlan = d
        base.spend(&onPlan, h, Day(2026, 10, 20), "Concert", -40_000, h.fun)
        _ = try call(&d, ["to": "nextMonth"])
        let cases: [(AppData, [String: Any], String)] = [
            (d, ["month": "2026-12", "to": "nextMonth"], "isn't over yet"),
            (d, ["month": "2027-02", "to": "nextMonth"], "isn't over yet"),
            (d, ["month": "2026-11", "to": "nextMonth"], "already closed (December's day to day)"),
            (onPlan, ["month": "2026-10", "to": "nextMonth"], "finished on plan"),
            (d, ["month": "2026-13", "to": "nextMonth"], "should be like 2026-11"),
            (d, ["month": "Oct", "to": "nextMonth"], "should be like 2026-11"),
            (d, ["month": "2026-10", "to": "Rent"], "isn't one of the choices"),
            (d, ["month": "2026-10", "to": ["nextMonth"]], "`to` should be text"),
            (d, ["month": 202610, "to": "nextMonth"], "should be like 2026-11"),
            (d, ["month": "2026--11", "to": "nextMonth"], "should be like 2026-11"),
            (d, ["month": "-2026-11", "to": "nextMonth"], "should be like 2026-11"),
            (d, ["month": "2026-11-", "to": "nextMonth"], "should be like 2026-11"),
            (d, ["month": "9223372036854775807-11", "to": "nextMonth"], "should be like 2026-11")
        ]
        for (data, args, says) in cases {
            let m = refusal(data, args) ?? "went through"
            expect(m.contains(says) && m.contains("Nothing was changed"), "\(args): \(m)")
        }
    }
}

extension AssistantCloseChecks: CheckList {
    static var checks: [Check] {
        [
            ("listsChoicesWithoutTo", { AssistantCloseChecks().listsChoicesWithoutTo() }),
            ("leftoverToNextMonth", { try AssistantCloseChecks().leftoverToNextMonth() }),
            ("leftoverToPot", { try AssistantCloseChecks().leftoverToPot() }),
            ("overspentCoveredByNextMonth", { try AssistantCloseChecks().overspentCoveredByNextMonth() }),
            ("cushion", { try AssistantCloseChecks().cushion() }),
            ("sharedPotNames", { try AssistantCloseChecks().sharedPotNames() }),
            ("undoTakesItBack", { try AssistantCloseChecks().undoTakesItBack() }),
            ("refusals", { try AssistantCloseChecks().refusals() }),
        ]
    }
}
