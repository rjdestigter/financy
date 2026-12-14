import Foundation
import FinanceCore

/// add_scheduled_item (`AssistantSchedule.swift`): a repeating payment or income an assistant adds by name. A yearly one
/// shows in the forecast once a year, its matchText ties the bank transaction to it on import, Undo takes it away,
/// and what's unclear or already there is refused with nothing changed. Made-up items on the demo household.
struct ScheduledItemChecks {
    let today = Day(2026, 7, 25)

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("add_scheduled_item", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool("add_scheduled_item", args, today: today, documents: nil); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }

    /// Prairie Shield Auto, $612.00 a year from Everyday Chequing from 15 Sep 2026, under Irregular › Insurance.
    var insurance: [String: Any] {
        ["name": "Prairie Shield Auto", "amount": 612.0, "account": "Everyday Chequing", "category": "Irregular › Insurance",
         "frequency": "yearly", "startDate": "2026-09-15", "matchText": ["prairie shield"]]
    }

    /// A yearly item: one payment a year, on 15 Sep, for the whole amount, under its category.
    func yearlyOnceAYear() throws {
        var d = allowed()
        let r = try call(&d, insurance)
        guard let rule = d.rules.first(where: { $0.name == "Prairie Shield Auto" }) else { return expect(false, r.text) }
        expect(rule.direction == .expense && rule.amount == .fixed(61_200) && rule.schedule.recurrence == .yearly(month: 9, .day(15))
               && rule.schedule.start == Day(2026, 9, 15) && rule.schedule.end == .never && rule.matchText == ["prairie shield"]
               && rule.categoryID == d.categoryID(fromText: "Irregular › Insurance") && !rule.isEstimate, "\(rule)")
        expect(r.text.hasPrefix("Scheduled Prairie Shield Auto: −$612.00 from Everyday Chequing, yearly from Sep 15, 2026, under Irregular › Insurance. Next: Sep 15, 2026."), r.text)
        expect(r.banner(by: "Claude") == "Claude scheduled Prairie Shield Auto (−$612.00 from Everyday Chequing, yearly).", r.banner ?? "")
        let p = ProjectionEngine.project(d, today: today, months: 30)
        let its = p.items.filter { if case .rule(let id) = $0.source { return id == rule.id }; return false }
        expect(its.map(\.date) == [Day(2026, 9, 15), Day(2027, 9, 15), Day(2028, 9, 15)] && its.allSatisfy { $0.amount == -61_200 }, "\(its.map { ($0.date, $0.amount) })")

        // Each frequency starts on the day given and repeats as it says; an end date stops it.
        let cases: [(String, Recurrence)] = [
            ("weekly", .weekly(weeks: 1, anchor: Day(2026, 8, 3))), ("biweekly", .weekly(weeks: 2, anchor: Day(2026, 8, 3))),
            ("monthly", .monthly(.day(3))), ("quarterly", .everyMonths(months: 3, anchor: Day(2026, 8, 3))),
            ("semiannual", .everyMonths(months: 6, anchor: Day(2026, 8, 3))), ("yearly", .yearly(month: 8, .day(3)))]
        for (word, rec) in cases {
            var e = allowed()
            _ = try call(&e, ["name": "Lawn care", "amount": 45, "account": "Everyday Chequing", "category": "Irregular › Home & yard",
                              "frequency": word, "startDate": "2026-08-03", "endDate": "2027-08-02"])
            let x = e.rules.first { $0.name == "Lawn care" }
            expect(x?.schedule.recurrence == rec && x?.schedule.end == .on(Day(2027, 8, 2)) && x?.matchText == ["lawn care"], "\(word): \(String(describing: x?.schedule))")
        }
        // Income goes under an income category.
        var pay = allowed()
        let incomeCat = pay.categories.first { $0.isIncome && !$0.isArchived }.map { pay.path(of: $0.id) } ?? ""
        _ = try call(&pay, ["name": "Tutoring", "amount": 200, "kind": "income", "account": "Everyday Chequing", "category": incomeCat,
                            "frequency": "biweekly", "startDate": "2026-08-07"])
        expect(pay.rules.first { $0.name == "Tutoring" }?.direction == .income, "income")
    }

    /// The bank transaction with "PRAIRIE SHIELD" in it, imported on the due date, is matched to the item: no longer
    /// expected, and filed under its category.
    func matchTextLinksTheTransaction() throws {
        var d = allowed()
        _ = try call(&d, insurance)
        guard let rule = d.rules.first(where: { $0.name == "Prairie Shield Auto" }),
              let chq = d.accounts.first(where: { $0.name == "Everyday Chequing" }) else { return expect(false, "set up") }
        var row = ParsedRow(accountText: "", date: Day(2026, 9, 15), description: "PRAIRIE SHIELD INS PREM", amount: -61_200)
        row.accountID = chq.id
        let later = Day(2026, 9, 20)
        _ = Importer.apply([row], fileName: "chequing.csv", to: &d, today: later)
        let t = d.transactions.first { $0.payee == "PRAIRIE SHIELD INS PREM" }
        expect(t?.ruleID == rule.id && t?.fulfills == Day(2026, 9, 15) && t?.categoryID == rule.categoryID, "matched: \(String(describing: t))")
        let p = ProjectionEngine.project(d, today: later, months: 13)
        let its = p.items.filter { if case .rule(let id) = $0.source { return id == rule.id }; return false }
        expect(its.map(\.date) == [Day(2027, 9, 15)], "this year's is paid; next year's is expected: \(its.map(\.date))")
    }

    /// Undo puts the data back as it was: the item is gone. Behind the acting switch like the other chores.
    func undoRemovesIt() throws {
        let before = allowed()
        var d = before
        let r = try call(&d, insurance)
        expect(r.banner != nil, "a banner, so Undo is offered")
        let undo = DataUndo(before: before, after: d)
        expect(undo.isSafe(on: d) && !undo.before.rules.contains { $0.name == "Prairie Shield Auto" } && undo.before == before, "Undo takes it away")
        var off = Demo.make(today: today)
        off.settings.claudeActs = nil
        do { _ = try off.runAssistantTool("add_scheduled_item", insurance, today: today, documents: nil); expect(false, "needs the switch") }
        catch let e as AssistantSwitchOff { expect(e.which == .acting) }
        expect(!off.rules.contains { $0.name == "Prairie Shield Auto" })
    }

    /// Refused, with nothing changed: a name already scheduled (any case), an account or category the app doesn't
    /// have, the wrong kind of category, a frequency it doesn't know, a bad or reversed date, and no amount.
    func refusals() throws {
        var d = allowed()
        _ = try call(&d, insurance)
        func with(_ change: [String: Any]) -> [String: Any] { insurance.merging(change) { _, b in b } }
        let fresh = ["name": "Tenant insurance"]
        let cases: [([String: Any], String)] = [
            (["name": "PRAIRIE shield auto"], "An item called Prairie Shield Auto is already scheduled"),
            (with(fresh).merging(["account": "Nowhere Bank"]) { _, b in b }, "No account is called \"Nowhere Bank\""),
            (with(fresh).merging(["category": "Irregular › Yachts"]) { _, b in b }, "No category is called “Irregular › Yachts”"),
            (with(fresh).merging(["kind": "income"]) { _, b in b }, "Irregular › Insurance is a spending category"),
            (with(fresh).merging(["frequency": "daily"]) { _, b in b }, "`frequency` should be weekly, biweekly, monthly, quarterly, semiannual, yearly or twiceMonthly"),
            (with(fresh).merging(["startDate": "2026-02-30"]) { _, b in b }, "`startDate` should be a date"),
            (with(fresh).merging(["endDate": "2026-09-01"]) { _, b in b }, "`endDate` is before `startDate`"),
            (with(fresh).merging(["amount": 0]) { _, b in b }, "`amount` should be dollars"),
            // A first payment far off is refused before any calendar is worked out for it (it would take years' worth).
            (with(fresh).merging(["startDate": "9999-01-01"]) { _, b in b }, "`startDate` is more than 50 years from today"),
            (with(fresh).merging(["startDate": "100000000-01-01"]) { _, b in b }, "`startDate` should be a date"),
            (with(fresh).merging(["startDate": "2077-01-01"]) { _, b in b }, "`startDate` is more than 50 years from today"),
            (with(fresh).merging(["amount": 1e17]) { _, b in b }, "`amount` should be dollars"),
        ]
        for (args, says) in cases {
            let m = refusal(d, args) ?? "went through"
            expect(m.hasPrefix(says), "\(args): \(m)")
        }
    }
}

extension ScheduledItemChecks: CheckList {
    static var checks: [Check] {
        [
            ("yearlyOnceAYear", { try ScheduledItemChecks().yearlyOnceAYear() }),
            ("matchTextLinksTheTransaction", { try ScheduledItemChecks().matchTextLinksTheTransaction() }),
            ("undoRemovesIt", { try ScheduledItemChecks().undoRemovesIt() }),
            ("refusals", { try ScheduledItemChecks().refusals() }),
        ]
    }
}
