import Foundation
import FinanceCore

/// cover_overspending (`AssistantBudget.swift`): a day-to-day plan that's gone over, covered by an assistant the way
/// the Budget's Cover it does. On 7 Dec 2026 the demo's Gifts & donations is over its plan. Reading off unless said.
struct CoverToolChecks {
    let today = Day(2026, 12, 7)
    var dec: Day { Day(2026, 12, 1) }

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("cover_overspending", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool("cover_overspending", args, today: today, documents: nil); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }
    func budget(_ d: AppData, _ month: Day? = nil) -> BudgetMonth {
        let m = month ?? dec
        return BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today, months: 2), month: m)
    }
    func envelope(_ d: AppData, _ name: String, _ month: Day? = nil) -> BudgetEnvelope? {
        budget(d, month).envelopes.first { $0.node.category.name == name }
    }
    func amounts(_ s: String) -> Set<String> {
        let re = try! NSRegularExpression(pattern: "\\$[0-9,]+(\\.[0-9]{2})?")
        return Set(re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) })
    }

    /// From Takeout: Gifts ends on plan, Takeout has that much less left, and the month's day-to-day left doesn't move.
    /// It's what the Budget's Cover it leaves, and with reading off the answer gives no figure.
    func fromAnotherCategory() throws {
        let before = allowed()
        guard let gifts = envelope(before, "Gifts & donations"), gifts.left < 0, let takeout = envelope(before, "Takeout"),
              takeout.left >= -gifts.left else { return expect(false, "the demo's Gifts is over and Takeout has room") }
        var d = before
        let r = try call(&d, ["category": "Gifts & donations", "from": "Takeout"])
        expect(envelope(d, "Gifts & donations")?.left == 0 && envelope(d, "Takeout")?.left == takeout.left + gifts.left,
               "moved what it was over by")
        expect(budget(d).left == budget(before).left, "the month's day-to-day left is the same")
        expect((d.budgetBook?.adjustments ?? []).reduce(0) { $0 + $1.amount } == 0, "the adjustments add up to nothing")
        var screen = before
        let b = budget(before)
        screen.cover(gifts.id, amount: b.coverAmount(gifts, from: .category(takeout.id)), in: dec, from: .category(takeout.id))
        expect(d.categories == screen.categories && d.budgetBook?.adjustments.map(\.amount) == screen.budgetBook?.adjustments.map(\.amount)
               && d.budgetBook?.adjustments.map(\.target) == screen.budgetBook?.adjustments.map(\.target), "as Cover it does")
        expect(amounts(r.text).isEmpty && r.text.contains("Covered all of Gifts"), r.text)
        expect(r.banner == "covered \(Money.format(-gifts.left)) of Gifts & donations from Takeout.", r.banner ?? "no banner")
        var reading = before
        reading.settings.claudeReads = true
        let on = try call(&reading, ["category": "Gifts & donations", "from": "Takeout"])
        expect(amounts(on.text) == [Money.format(-gifts.left)], on.text)
    }

    /// From next month: December's Gifts is on plan, January's plans that much less, and so does January's day to day.
    func fromNextMonth() throws {
        let before = allowed()
        guard let gifts = envelope(before, "Gifts & donations"), let g = before.category(gifts.id) else { return expect(false, "gifts") }
        let jan = Day(2027, 1, 1)
        var d = before
        _ = try call(&d, ["category": "Gifts & donations", "from": "nextMonth"])
        expect(envelope(d, "Gifts & donations")?.left == 0, "December on plan")
        expect(d.planned(d.category(g.id)!, in: jan) == before.planned(g, in: jan) + gifts.left, "January plans less")
        expect(d.carried(into: jan) == gifts.left && d.carried(into: dec) == -gifts.left, "and the months' day to day carry it")
    }

    /// Part of it: $50 of what's over. The answer gives only the $50, and says it's still over.
    func partOfIt() throws {
        var d = allowed()
        guard let over = envelope(d, "Gifts & donations").map({ -$0.left }), over > 5_000 else {
            return expect(false, "over by more than $50")
        }
        let r = try call(&d, ["category": "Gifts & donations", "from": "Takeout", "amount": 50])
        expect(envelope(d, "Gifts & donations")?.left == 5_000 - over, "still over by the rest")
        expect(amounts(r.text) == ["$50.00"] && r.text.contains("still over"), r.text)
    }

    /// Refused, with nothing changed.
    func refusals() throws {
        let d = allowed()
        var empty = d
        let coffee = empty.categoryID(fromText: "Coffee")!
        empty.setPlan(coffee, to: envelope(d, "Coffee")!.spent + envelope(d, "Coffee")!.scheduled, month: dec, onlyThisMonth: true)
        var closed = d
        closed.closeMonth(dec, leftover: 0, to: .nextMonth, label: "next month")
        let over = envelope(d, "Gifts & donations").map { -$0.left } ?? 0
        let room = envelope(d, "Coffee")?.left ?? 0
        let cases: [(AppData, [String: Any], String)] = [
            (d, ["category": "Takeout", "from": "Coffee"], "isn't over"),
            (d, ["category": "Gifts & donations", "from": "Gifts & donations"], "from itself"),
            (empty, ["category": "Gifts & donations", "from": "Coffee"], "nothing left"),
            (d, ["category": "Gifts & donations", "from": "nextMonth", "amount": Double(over + 1) / 100],
             "more than Gifts & donations is over by"),
            (d, ["category": "Gifts & donations", "from": "Coffee", "amount": Double(min(room, over) + 1) / 100], "more than"),
            (d, ["category": "Gifts & donations", "from": "Takeout", "amount": 0], "more than zero"),
            (d, ["category": "Gifts & donations", "from": "Takeout", "month": "2026-11"], "is over"),
            (closed, ["category": "Gifts & donations", "from": "Takeout"], "is closed"),
            (d, ["category": "Utilities", "from": "Takeout"], "isn't a day-to-day plan"),
            (d, ["category": "Gifts & donations", "from": "Utilities"], "isn't a day-to-day plan"),
            (d, ["category": "Yachts", "from": "Takeout"], "isn't a category"),
            (d, ["category": "Gifts & donations"], "needs `from`"),
            (d, ["category": "Gifts & donations", "from": "Takeout", "month": "Dec"], "like 2026-12")
        ]
        for (data, args, says) in cases {
            let m = refusal(data, args)
            expect(m?.contains(says) == true && m?.contains("Nothing was changed") == true, "\(args): \(m ?? "went through")")
            expect(m.map(amounts)?.isEmpty != false, "no figure with reading off: \(m ?? "")")
        }
        var off = d
        off.settings.claudeActs = nil
        do { _ = try call(&off, ["category": "Gifts & donations", "from": "Takeout"]); expect(false, "needs the switch") }
        catch let e as AssistantSwitchOff { expect(e.which == .acting) }
    }

    /// Review of #328: a day-to-day plan from bills isn't covered or covered from (covering wouldn't change it); a
    /// category not on the Budget isn't given a plan by covering; and a month takes exactly yyyy-mm.
    func reviewCases() throws {
        var d = allowed()
        let utilities = d.categoryID(fromText: "Utilities")!
        d.categories[d.categories.firstIndex { $0.id == utilities }!].budgetKind = .dayToDay
        expect(envelope(d, "Utilities")?.node.auto == .bills, "Utilities is day to day, planned by its bills")
        for args: [String: Any] in [["category": "Utilities", "from": "Takeout"], ["category": "Gifts & donations", "from": "Utilities"]] {
            let m = refusal(d, args) ?? "went through"
            expect(m.contains("comes from its bills") && m.contains("Nothing was changed"), m)
        }
        let plain = allowed()
        if let off = budget(plain).envelopes.first(where: { !$0.inBudget && $0.left < 0 }) {
            let m = refusal(plain, ["category": plain.path(of: off.id), "from": "Takeout"]) ?? "went through"
            expect(m.contains("isn't planned on the Budget"), m)
        } else {
            // Hobby supplies, day to day with no plan, and $60 spent in it: off the Budget, so not covered.
            var none = plain
            let h = none.addCategory(name: "Hobby supplies", under: nil)!
            none.categories[none.categories.firstIndex { $0.id == h }!].budgetKind = .dayToDay
            let chequing = none.accounts.first { $0.name == "Everyday Chequing" }!.id
            none.transactions.append(Transaction(accountID: chequing, date: Day(2026, 12, 6), payee: "Craft store", amount: -6_000,
                                                 categoryID: h))
            let e = envelope(none, "Hobby supplies")
            expect(e.map { !$0.inBudget && $0.left < 0 } == true, "off the Budget and over: \(String(describing: e?.inBudget))")
            let m = refusal(none, ["category": "Hobby supplies", "from": "Takeout"]) ?? "went through"
            expect(m.contains("isn't planned on the Budget"), m)
        }
        // Second review: only months the forecast covers whole.
        let far = refusal(plain, ["category": "Gifts & donations", "from": "Takeout", "month": "2046-12"]) ?? "went through"
        expect(far.contains("Nov 2046 is the last") && far.contains("Nothing was changed"), far)
        for month in ["2026-12-99", "2026-invalid-12"] {
            let m = refusal(plain, ["category": "Gifts & donations", "from": "Takeout", "month": month]) ?? "went through"
            expect(m.contains("like 2026-12") && m.contains("Nothing was changed"), "\(month): \(m)")
        }
    }

    /// Undo takes the cover back.
    func undo() throws {
        let before = allowed()
        var d = before
        let r = try call(&d, ["category": "Gifts & donations", "from": "Takeout"])
        let undo = DataUndo(before: before, after: d)
        expect(r.banner != nil && undo.isSafe(on: d) && undo.before == before, "Undo takes it back")
    }
}

extension CoverToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("fromAnotherCategory", { try CoverToolChecks().fromAnotherCategory() }),
            ("fromNextMonth", { try CoverToolChecks().fromNextMonth() }),
            ("partOfIt", { try CoverToolChecks().partOfIt() }),
            ("refusals", { try CoverToolChecks().refusals() }),
            ("reviewCases", { try CoverToolChecks().reviewCases() }),
            ("undo", { try CoverToolChecks().undo() }),
        ]
    }
}
