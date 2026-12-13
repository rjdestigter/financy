import Foundation
import FinanceCore

/// Bills paid for a term longer than a month (`BillTerms.swift`): a yearly biller set up by an assistant from its first
/// bill, a renewal that moves the due date a year on, a renewal whose term starts on another day, a bill for part of a
/// term, the forecast taking the whole amount on the due date only, and the budget spreading it over the term. A
/// monthly biller is set up as before. Made-up insurer and figures only, on the demo household.
///
/// Prairie Shield Auto, yearly from 15 Sep 2026, paid from Everyday Chequing, under Irregular › Insurance. Its first
/// bill, dated 20 Jul 2026 for the term 15 Sep 2026 to 15 Sep 2027, is $636.00: Liability $390.00, Accident benefits
/// $146.00, Collision $84.00 and Endorsement $16.00, each the same for the term. The renewal, dated 20 Jul 2027 for
/// 15 Sep 2027 to 15 Sep 2028, is $672.00: $410.00, $154.00, $90.00 and $18.00.
struct TermBillChecks {
    let today = Day(2026, 7, 25)

    func call(_ d: inout AppData, _ tool: String, _ args: [String: Any], today: Day? = nil) throws -> AssistantResult {
        try d.runAssistantTool(tool, args, today: today ?? self.today, documents: nil)
    }
    func refusal(_ d: AppData, _ tool: String, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool(tool, args, today: today, documents: nil); return nil } catch {
            expect(copy == d, "\(tool) refused but changed something")
            return error.localizedDescription
        }
    }

    static let lineNames = ["Liability", "Accident benefits", "Collision", "Endorsement"]

    func bill(_ date: String, from: String, to: String, _ amounts: [Double]) -> [String: Any] {
        ["date": date, "from": from, "to": to, "total": amounts.reduce(0, +),
         "lines": zip(Self.lineNames, amounts).map { ["name": $0.0, "amount": $0.1] }]
    }

    func setUpArgs(_ extra: [String: Any] = ["frequency": "yearly", "paymentDate": "2026-09-15"]) -> [String: Any] {
        var a: [String: Any] = ["name": "Prairie Shield Auto", "account": "Everyday Chequing", "category": "Irregular › Insurance",
                                "matchText": ["prairie shield"],
                                "lines": Self.lineNames.map { ["name": $0, "charged": "fixed"] },
                                "firstBill": bill("2026-07-20", from: "2026-09-15", to: "2027-09-15", [390, 146, 84, 16])]
        a.merge(extra) { _, b in b }
        return a
    }

    func household() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeReads = true
        return d
    }

    func insurer(_ d: AppData) -> RecurringRule? { d.rules.first { $0.name == "Prairie Shield Auto" } }

    func cal() -> BusinessCalendar { BusinessCalendar(years: 2025...2030) }

    /// Set up from its first bill: a yearly schedule on 15 Sep, the bill paying the 15 Sep 2026 payment, each line's
    /// fixed amount the term's, and get_finance_context saying how often and when next.
    func yearlyBillerFromAFirstBill() throws {
        var d = household()
        let r = try call(&d, "set_up_biller", setUpArgs())
        guard let rule = insurer(d) else { return expect(false, "set up: \(r.text)") }
        expect(rule.schedule.recurrence == .yearly(month: 9, .day(15)), "\(rule.schedule.recurrence)")
        expect(rule.schedule.start <= Day(2026, 9, 15) && rule.categoryID == d.categoryID(fromText: "Irregular › Insurance"))
        let due = rule.billPaymentDays(calendar: cal())
        expect(due.values.first == Day(2026, 9, 15), "the first bill pays the 15 Sep 2026 payment: \(due)")
        expect(rule.bill?.lines.map(\.fixed) == [39_000, 14_600, 8_400, 1_600], "fixed for the term: \(rule.bill?.lines.map(\.fixed) ?? [])")
        expect(r.text.contains("paid from Everyday Chequing yearly (this bill is due Sep 15, 2026; the next Sep 15, 2027)") && r.text.contains("this bill is due Sep 15, 2026; the next Sep 15, 2027"), r.text)
        expect(r.text.contains("Estimate for the next bill: $636.00"), r.text)

        let context = try call(&d, "get_finance_context", [:]).text
        guard let json = try JSONSerialization.jsonObject(with: Data(context.utf8)) as? [String: Any],
              let billers = json["billers"] as? [[String: Any]], let b = billers.first(where: { $0["name"] as? String == "Prairie Shield Auto" }) else {
            return expect(false, "context lists the biller")
        }
        expect(b["frequency"] as? String == "yearly" && b["nextDue"] as? String == "2026-09-15", "\(b)")
        // Every other biller says how often too.
        expect(billers.allSatisfy { $0["frequency"] != nil }, "every biller has a frequency")

        // What's refused, with nothing changed.
        let d0 = household()
        let cases: [([String: Any], String)] = [
            (["frequency": "yearly", "paymentDay": 15], "A yearly bill takes paymentDate"),
            (["frequency": "yearly"], "A yearly bill needs paymentDate"),
            (["frequency": "quarterly", "paymentDate": "2026-09-31"], "`paymentDate` should be a date"),
            (["frequency": "monthly", "paymentDay": 15, "paymentDate": "2026-09-15"], "paymentDate is for a quarterly, semiannual or yearly bill"),
            (["frequency": "weekly", "paymentDay": 15], "frequency should be monthly, quarterly, semiannual or yearly"),
        ]
        for (extra, says) in cases {
            var a = setUpArgs([:])
            a.merge(extra) { _, b in b }
            let m = refusal(d0, "set_up_biller", a) ?? "went through"
            expect(m.hasPrefix(says), "\(extra): \(m)")
        }
    }

    /// The renewal, filed with add_bill a year on, pays the 15 Sep 2027 payment: the due date moves forward a year,
    /// and the lines take the new term's price rather than an average with last year's.
    func renewalMovesTheDueDateAYear() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", setUpArgs())
        let r = try call(&d, "add_bill", bill("2027-07-20", from: "2027-09-15", to: "2028-09-15", [410, 154, 90, 18])
                            .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2027, 7, 25))
        guard let rule = insurer(d) else { return expect(false, "still there") }
        let due = rule.billPaymentDays(calendar: cal())
        let byDate = Dictionary(uniqueKeysWithValues: (rule.bills ?? []).map { ($0.date, due[$0.id]) })
        expect(byDate[Day(2026, 7, 20)] == Day(2026, 9, 15) && byDate[Day(2027, 7, 20)] == Day(2027, 9, 15), "\(byDate)")
        expect(rule.schedule.recurrence == .yearly(month: 9, .day(15)), "same day, so the schedule stays: \(rule.schedule.recurrence)")
        expect(rule.nextPayment(onOrAfter: Day(2027, 7, 25), calendar: cal())?.due == Day(2027, 9, 15))
        expect(rule.bill?.lines.map(\.fixed) == [41_000, 15_400, 9_000, 1_800], "the latest term's price: \(rule.bill?.lines.map(\.fixed) ?? [])")
        expect(r.text.contains("It pays for the term Sep 15, 2027 to Sep 15, 2028: this bill is due Sep 15, 2027; the next Sep 15, 2028."), r.text)
        expect(r.text.contains("Estimate for the next bill: $672.00 (was $636.00)"), r.text)

        // A renewal whose term starts on 1 Oct moves the payment there, and the ones after it.
        var moved = d
        _ = try call(&moved, "add_bill", bill("2028-08-20", from: "2028-10-01", to: "2029-10-01", [410, 154, 90, 18])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2028, 8, 25))
        let m = insurer(moved)!
        expect(m.schedule.recurrence == .yearly(month: 10, .day(1)), "\(m.schedule.recurrence)")
        expect(m.nextPayment(onOrAfter: Day(2028, 8, 25), calendar: cal())?.due == Day(2028, 10, 1))
        let mdue = m.billPaymentDays(calendar: cal())
        expect((m.bills ?? []).map { mdue[$0.id] } == [Day(2026, 10, 1), Day(2027, 10, 1), Day(2028, 10, 1)],
               "each bill still pays its own year's payment: \((m.bills ?? []).map { mdue[$0.id] })")

        // A bill for half a term (a change part way through) is scaled to a whole one.
        var half = d
        _ = try call(&half, "add_bill", bill("2028-03-01", from: "2028-03-15", to: "2028-09-15", [205, 77, 45, 9])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2028, 3, 2))
        let fixed = insurer(half)?.bill?.lines.map(\.fixed) ?? []
        // 184 days covered of the 365 from 15 Mar 2028: $205.00 × 365 / 184 = $406.66.
        expect(fixed.first == 40_666, "scaled to a whole term: \(fixed)")
    }

    /// A biller set up without a frequency is monthly on its payment day, as before, and its bill pays the first payment
    /// on or after the bill's date whatever its service period.
    func monthlyBillerAsBefore() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", ["name": "Bow River Water", "account": "Everyday Chequing", "category": "Utilities", "paymentDay": 20,
                                           "lines": [["name": "Service", "charged": "fixed"]],
                                           "firstBill": ["date": "2026-07-02", "from": "2026-06-01", "to": "2026-06-30",
                                                         "lines": [["name": "Service", "amount": 40.0]], "total": 40.0]])
        guard let r = d.rules.first(where: { $0.name == "Bow River Water" }) else { return expect(false, "set up") }
        expect(r.schedule.recurrence == .monthly(.day(20)) && !r.paysForATerm, "\(r.schedule.recurrence)")
        expect(r.billPaymentDays(calendar: cal()).values.first == Day(2026, 7, 20), "first payment on or after its date")
        var later = d
        _ = try call(&later, "add_bill", ["biller": "Bow River Water", "date": "2026-08-02", "from": "2026-07-01", "to": "2026-07-31",
                                          "lines": [["name": "Service", "amount": 44.0]], "total": 44.0])
        let l = later.rules.first { $0.name == "Bow River Water" }!
        expect(l.schedule.recurrence == .monthly(.day(20)), "a monthly bill's period doesn't move its payment")
        expect(l.bill?.lines.first?.fixed == 4_200, "a monthly fixed line is still the average: \(l.bill?.lines.first?.fixed ?? 0)")
        expect(d.termPayments(from: today).allSatisfy { $0.name != "Bow River Water" }, "not a term bill")
    }

    /// The forecast takes the whole $636.00 on 15 Sep each year and nothing in the other months; the budget lists it with
    /// $53.00 a month set aside.
    func forecastOnlyOnTheDueDate() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", setUpArgs())
        guard let id = insurer(d)?.id else { return expect(false, "set up") }
        let p = ProjectionEngine.project(d, today: today, months: 26)
        let its = p.items.filter { if case .rule(let r) = $0.source { return r == id }; return false }
        expect(its.map(\.date) == [Day(2026, 9, 15), Day(2027, 9, 15), Day(2028, 9, 15)], "\(its.map(\.date))")
        expect(its.first?.amount == -63_600 && its.dropFirst().allSatisfy { $0.amount == -63_600 }, "\(its.map(\.amount))")

        let budget = try call(&d, "get_budget", ["month": "2026-08"]).text
        guard let json = try JSONSerialization.jsonObject(with: Data(budget.utf8)) as? [String: Any],
              let terms = json["termBills"] as? [[String: Any]], let t = terms.first(where: { $0["name"] as? String == "Prairie Shield Auto" }) else {
            return expect(false, "get_budget lists term bills")
        }
        expect(t["due"] as? String == "2026-09-15" && (t["amount"] as? NSNumber)?.doubleValue == 636 && t["monthsInTerm"] as? Int == 12
               && (t["monthlySetAside"] as? NSNumber)?.doubleValue == 53 && t["frequency"] as? String == "yearly", "\(t)")
    }

    /// Every few months counts from its anchor, so the 31st stays the 31st after a shorter month; and a quarterly
    /// schedule round-trips through the data file, which says version 5.
    func everyFewMonths() throws {
        let s = Schedule(.everyMonths(months: 3, anchor: Day(2026, 1, 31)), start: Day(2026, 1, 1))
        let dates = s.occurrences(from: Day(2026, 1, 1), through: Day(2027, 1, 31), calendar: cal()).map(\.nominal)
        expect(dates == [Day(2026, 1, 31), Day(2026, 4, 30), Day(2026, 7, 31), Day(2026, 10, 31), Day(2027, 1, 31)], "\(dates)")
        let late = Schedule(.everyMonths(months: 6, anchor: Day(2020, 3, 15)), start: Day(2026, 1, 1))
        expect(late.occurrences(from: Day(2026, 1, 1), through: Day(2026, 12, 31), calendar: cal()).map(\.nominal) == [Day(2026, 3, 15), Day(2026, 9, 15)])
        expect(HowOften.quarterly.recurrence(from: Day(2026, 2, 1)).perYear == 4 && HowOften.semiannual.recurrence(from: Day(2026, 2, 1)).perYear == 2)
        expect(HowOften(.everyMonths(months: 3, anchor: today)) == .quarterly && HowOften(.twiceMonthly(.day(1), .day(15))) == nil)

        var d = household()
        _ = try call(&d, "set_up_biller", setUpArgs(["frequency": "quarterly", "paymentDate": "2026-09-15"]))
        expect(insurer(d)?.schedule.recurrence == .everyMonths(months: 3, anchor: Day(2026, 9, 15)))
        let data = try JSONEncoder().encode(d)
        let back = try JSONDecoder().decode(AppData.self, from: data)
        expect(back == d && back.version == 5, "round trip, version \(back.version)")
    }
}
