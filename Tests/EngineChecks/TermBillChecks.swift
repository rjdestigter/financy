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
            (["frequency": "yearly", "paymentDate": "9999-01-01"], "`paymentDate` is more than 50 years from today"),
            (["frequency": "yearly", "paymentDate": "100000000-01-01"], "`paymentDate` should be a date"),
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
        let back = try JSONDecoder.dataFile().decode(AppData.self, from: data)
        expect(back == d && back.version == 5, "round trip, version \(back.version)")
    }

    // MARK: From the first review (PR 296)

    /// A payment already recorded for 15 Sep stays that year's payment when a corrected term moves the date to 17 Sep:
    /// it moves with the schedule (`changeSchedule`), so the forecast doesn't expect it again.
    func recordedPaymentMovesWithTheTerm() throws {
        var d = household()
        d.settings.claudeActs = true
        _ = try call(&d, "set_up_biller", setUpArgs())
        _ = try call(&d, "mark_paid", ["name": "Prairie Shield Auto", "due": "2026-09-15", "date": "2026-09-15"], today: Day(2026, 9, 16))
        guard let id = insurer(d)?.id else { return expect(false, "set up") }
        _ = try call(&d, "add_bill", bill("2026-09-16", from: "2026-09-17", to: "2027-09-17", [390, 146, 84, 16])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2026, 9, 16))
        expect(insurer(d)?.schedule.recurrence == .yearly(month: 9, .day(17)), "\(String(describing: insurer(d)?.schedule.recurrence))")
        let paid = d.transactions.filter { $0.ruleID == id }
        expect(paid.count == 1 && paid.first?.fulfills == Day(2026, 9, 17), "the payment stands for the new date: \(paid.map(\.fulfills))")
        let p = ProjectionEngine.project(d, today: Day(2026, 9, 18), months: 13)
        let its = p.items.filter { if case .rule(let r) = $0.source { return r == id }; return false }
        expect(its.map(\.nominal) == [Day(2027, 9, 17)], "not expected again this year: \(its.map(\.nominal))")
    }

    /// A payment moved past a weekend: the next one is next year's, not the same payment found again on the Monday.
    func nextAfterAWeekendMove() throws {
        var d = household()
        guard let chq = d.accounts.first(where: { $0.name == "Everyday Chequing" }) else { return expect(false, "demo") }
        // Set up by hand, due Sunday 13 Sep 2026 and moved to the business day after; the biller is added to it.
        d.rules.append(RecurringRule(name: "Prairie Shield Auto", direction: .expense, amount: .fixed(63_600),
                                     schedule: Schedule(.yearly(month: 9, .day(13)), shift: .after, start: Day(2026, 1, 1)), accountID: chq.id,
                                     categoryID: d.categoryID(fromText: "Irregular › Insurance"), matchText: ["prairie shield"]))
        let r = try call(&d, "set_up_biller", setUpArgs([:]).merging(["firstBill": bill("2026-07-20", from: "2026-09-13", to: "2027-09-13", [390, 146, 84, 16])]) { _, b in b })
        expect(r.text.contains("this bill is due Sep 13, 2026; the next Sep 13, 2027"), r.text)
    }

    /// Moving a quarterly payment to a renewal's day keeps the payments before it, so the earlier bill keeps its own.
    func quarterlyRenewalKeepsEarlierPayments() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", setUpArgs(["frequency": "quarterly", "paymentDate": "2026-09-15"])
                        .merging(["firstBill": bill("2026-09-01", from: "2026-09-15", to: "2026-12-15", [97.5, 36.5, 21, 4])]) { _, b in b })
        _ = try call(&d, "add_bill", bill("2026-12-01", from: "2026-12-20", to: "2027-03-20", [97.5, 36.5, 21, 4])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2026, 12, 2))
        guard let rule = insurer(d) else { return expect(false, "set up") }
        expect(rule.schedule.recurrence == .everyMonths(months: 3, anchor: Day(2026, 12, 20)), "\(rule.schedule.recurrence)")
        let due = rule.billPaymentDays(calendar: cal())
        expect((rule.bills ?? []).map { due[$0.id] } == [Day(2026, 9, 20), Day(2026, 12, 20)], "each bill its own payment: \((rule.bills ?? []).map { due[$0.id] })")
    }

    /// Two monthly bills paid by one payment: the later one is that payment's bill, but both count as paid that month
    /// for seasonal use.
    func everyBillKeepsItsPaymentMonth() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", ["name": "Bow River Water", "account": "Everyday Chequing", "category": "Utilities", "paymentDay": 15,
                                           "lines": [["name": "Service", "charged": "fixed"]],
                                           "firstBill": ["date": "2026-11-16", "lines": [["name": "Service", "amount": 40.0]], "total": 40.0]])
        _ = try call(&d, "add_bill", ["biller": "Bow River Water", "date": "2026-12-01", "lines": [["name": "Service", "amount": 44.0]], "total": 44.0])
        guard let r = d.rules.first(where: { $0.name == "Bow River Water" }) else { return expect(false, "set up") }
        let all = r.billPaymentDays(calendar: cal(), laterWins: false), one = r.billPaymentDays(calendar: cal())
        expect(Set(all.values) == [Day(2026, 12, 15)] && all.count == 2, "both paid 15 Dec: \(all)")
        expect(one.count == 1 && one[r.bills!.last!.id] == Day(2026, 12, 15), "the later bill is the payment's: \(one)")
    }

    // MARK: From the second review (PR 296)

    /// The next bill's estimate is on next 15 Sep, the payment after this bill's, not a year after the bill's date: a
    /// line that ends on 31 Aug 2027 is left out, as the forecast leaves it out.
    func nextEstimateOnTheNextPayment() throws {
        var d = household()
        var a = setUpArgs()
        a["lines"] = Self.lineNames.map { n -> [String: Any] in n == "Endorsement" ? ["name": n, "charged": "fixed", "ends": "2027-08-31"] : ["name": n, "charged": "fixed"] }
        let r = try call(&d, "set_up_biller", a)
        expect(r.text.contains("Estimate for the next bill: $620.00."), r.text)
    }

    /// A quarterly renewal that moves the payment earlier, 15 Sep to 10 Dec: the first term's payment is 10 Sep and
    /// stays the first bill's.
    func earlierRenewalKeepsTheFirstPayment() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", setUpArgs(["frequency": "quarterly", "paymentDate": "2026-09-15"])
                        .merging(["firstBill": bill("2026-09-01", from: "2026-09-15", to: "2026-12-15", [97.5, 36.5, 21, 4])]) { _, b in b })
        _ = try call(&d, "add_bill", bill("2026-11-25", from: "2026-12-10", to: "2027-03-10", [97.5, 36.5, 21, 4])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2026, 11, 26))
        guard let rule = insurer(d) else { return expect(false, "set up") }
        let due = rule.billPaymentDays(calendar: cal())
        expect((rule.bills ?? []).map { due[$0.id] } == [Day(2026, 9, 10), Day(2026, 12, 10)], "\((rule.bills ?? []).map { due[$0.id] })")
        let dates = rule.schedule.occurrences(from: Day(2026, 1, 1), through: Day(2027, 3, 31), calendar: cal()).map(\.nominal)
        expect(dates == [Day(2026, 9, 10), Day(2026, 12, 10), Day(2027, 3, 10)], "no term before the first: \(dates)")
    }

    /// A quarterly item that starts more than a term from today still has its next payment: in termBills and nextDue.
    func laterStartStillHasANextPayment() throws {
        var d = household()
        d.settings.claudeActs = true
        _ = try d.runAssistantTool("add_scheduled_item", ["name": "Boat storage", "amount": 300, "account": "Everyday Chequing",
                                                          "category": "Irregular › Insurance", "frequency": "quarterly", "startDate": "2026-11-15"],
                                   today: today, documents: nil)
        let t = d.termPayments(from: today).first { $0.name == "Boat storage" }
        expect(t?.due == Day(2026, 11, 15) && t?.perMonth == 10_000, "\(String(describing: t))")
    }

    // MARK: From the third review (PR 296)

    /// A yearly renewal two weeks earlier, 15 Sep to 1 Sep: last year's bill keeps last year's payment, now 1 Sep 2026.
    func renewalTwoWeeksEarlierKeepsLastYear() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", setUpArgs())
        _ = try call(&d, "add_bill", bill("2027-07-20", from: "2027-09-01", to: "2028-09-01", [410, 154, 90, 18])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2027, 7, 25))
        guard let rule = insurer(d) else { return expect(false, "set up") }
        expect(rule.schedule.recurrence == .yearly(month: 9, .day(1)), "\(rule.schedule.recurrence)")
        let due = rule.billPaymentDays(calendar: cal())
        expect((rule.bills ?? []).map { due[$0.id] } == [Day(2026, 9, 1), Day(2027, 9, 1)], "\((rule.bills ?? []).map { due[$0.id] })")
    }

    /// Moving a quarterly item's date twice doesn't reach back a term each time: four payments from 15 Sep 2026, moved
    /// to the 20th and then the 25th, are still the four from September.
    func twoMovesDontAddATermBefore() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", setUpArgs(["frequency": "quarterly", "paymentDate": "2026-09-15"])
                        .merging(["firstBill": bill("2026-09-01", from: "2026-09-15", to: "2026-12-15", [97.5, 36.5, 21, 4])]) { _, b in b })
        guard let i = d.rules.firstIndex(where: { $0.name == "Prairie Shield Auto" }) else { return expect(false, "set up") }
        d.rules[i].schedule.end = .after(count: 4)
        _ = try call(&d, "add_bill", bill("2026-12-01", from: "2026-12-20", to: "2027-03-20", [97.5, 36.5, 21, 4])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2026, 12, 2))
        _ = try call(&d, "add_bill", bill("2027-03-01", from: "2027-03-25", to: "2027-06-25", [97.5, 36.5, 21, 4])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2027, 3, 2))
        let dates = d.rules[i].schedule.occurrences(from: Day(2026, 1, 1), through: Day(2028, 1, 1), calendar: cal()).map(\.nominal)
        expect(dates == [Day(2026, 9, 25), Day(2026, 12, 25), Day(2027, 3, 25), Day(2027, 6, 25)], "\(dates)")
    }

    /// A payment due Sunday 13 Sep and paid the Friday before: a bill for the term from 20 Sep is that payment's, and the
    /// next bill's day is 13 Sep 2027, not 2028.
    func paidDayByScheduledDate() throws {
        var d = household()
        guard let chq = d.accounts.first(where: { $0.name == "Everyday Chequing" }) else { return expect(false, "demo") }
        var r = RecurringRule(name: "Prairie Shield Auto", direction: .expense, amount: .fixed(63_600),
                              schedule: Schedule(.yearly(month: 9, .day(13)), shift: .before, start: Day(2026, 1, 1)), accountID: chq.id,
                              matchText: ["prairie shield"])
        r.setUpBill(BillTemplate(lines: [BillLine(name: "Liability", basis: .fixed)]))
        d.rules.append(r)
        let next = r.nextBillDay(after: Day(2026, 7, 20), from: Day(2026, 9, 20), wholeTerm: true, calendar: cal())
        expect(next == Day(2027, 9, 13), "\(String(describing: next))")
    }

    /// A payment recorded for 31 Dec 2026 stays that term's when a corrected term starts on 5 Jan 2027: it moves across
    /// the new year, so 5 Jan isn't expected again.
    func recordedPaymentMovesAcrossNewYear() throws {
        var d = household()
        d.settings.claudeActs = true
        _ = try call(&d, "set_up_biller", setUpArgs(["frequency": "yearly", "paymentDate": "2026-12-31"])
                        .merging(["firstBill": bill("2026-11-20", from: "2026-12-31", to: "2027-12-31", [390, 146, 84, 16])]) { _, b in b })
        _ = try call(&d, "mark_paid", ["name": "Prairie Shield Auto", "due": "2026-12-31", "date": "2026-12-31"], today: Day(2027, 1, 1))
        guard let id = insurer(d)?.id else { return expect(false, "set up") }
        _ = try call(&d, "add_bill", bill("2027-01-01", from: "2027-01-05", to: "2028-01-05", [390, 146, 84, 16])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2027, 1, 1))
        let paid = d.transactions.filter { $0.ruleID == id }
        expect(paid.map(\.fulfills) == [Day(2027, 1, 5)], "\(paid.map(\.fulfills))")
        let p = ProjectionEngine.project(d, today: Day(2027, 1, 2), months: 13)
        let its = p.items.filter { if case .rule(let r) = $0.source { return r == id }; return false }
        expect(its.map(\.nominal) == [Day(2028, 1, 5)], "\(its.map(\.nominal))")
    }

    // MARK: From the fifth review (PR 296)

    /// A renewal whose term is misread as starting in the year 9998 is filed, but moves nothing, and quickly: the
    /// schedule stays on 15 Sep. One misread as the year 100000000 isn't a date.
    func misreadFarTermMovesNothing() throws {
        var d = household()
        _ = try call(&d, "set_up_biller", setUpArgs())
        let started = Date()
        _ = try call(&d, "add_bill", bill("2027-07-20", from: "9998-10-01", to: "9999-10-01", [410, 154, 90, 18])
                        .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }, today: Day(2027, 7, 25))
        expect(insurer(d)?.schedule.recurrence == .yearly(month: 9, .day(15)), "\(String(describing: insurer(d)?.schedule.recurrence))")
        expect(Date().timeIntervalSince(started) < 5, "quick: \(Date().timeIntervalSince(started)) s")
        let far = bill("2027-07-20", from: "100000000-10-01", to: "100000001-10-01", [410, 154, 90, 18])
            .merging(["biller": "Prairie Shield Auto"]) { a, _ in a }
        do { _ = try call(&d, "add_bill", far, today: Day(2027, 7, 25)); expect(false, "the year 100000000 read as a date") }
        catch { expect("\(error)".contains("`from` should be a date like 2026-12-15."), "\(error)") }
    }
}

extension TermBillChecks: CheckList {
    static var checks: [Check] {
        [
            ("yearlyBillerFromAFirstBill", { try TermBillChecks().yearlyBillerFromAFirstBill() }),
            ("renewalMovesTheDueDateAYear", { try TermBillChecks().renewalMovesTheDueDateAYear() }),
            ("monthlyBillerAsBefore", { try TermBillChecks().monthlyBillerAsBefore() }),
            ("forecastOnlyOnTheDueDate", { try TermBillChecks().forecastOnlyOnTheDueDate() }),
            ("everyFewMonths", { try TermBillChecks().everyFewMonths() }),
            ("recordedPaymentMovesWithTheTerm", { try TermBillChecks().recordedPaymentMovesWithTheTerm() }),
            ("nextAfterAWeekendMove", { try TermBillChecks().nextAfterAWeekendMove() }),
            ("quarterlyRenewalKeepsEarlierPayments", { try TermBillChecks().quarterlyRenewalKeepsEarlierPayments() }),
            ("everyBillKeepsItsPaymentMonth", { try TermBillChecks().everyBillKeepsItsPaymentMonth() }),
            ("nextEstimateOnTheNextPayment", { try TermBillChecks().nextEstimateOnTheNextPayment() }),
            ("earlierRenewalKeepsTheFirstPayment", { try TermBillChecks().earlierRenewalKeepsTheFirstPayment() }),
            ("laterStartStillHasANextPayment", { try TermBillChecks().laterStartStillHasANextPayment() }),
            ("renewalTwoWeeksEarlierKeepsLastYear", { try TermBillChecks().renewalTwoWeeksEarlierKeepsLastYear() }),
            ("twoMovesDontAddATermBefore", { try TermBillChecks().twoMovesDontAddATermBefore() }),
            ("paidDayByScheduledDate", { try TermBillChecks().paidDayByScheduledDate() }),
            ("recordedPaymentMovesAcrossNewYear", { try TermBillChecks().recordedPaymentMovesAcrossNewYear() }),
            ("misreadFarTermMovesNothing", { try TermBillChecks().misreadFarTermMovesNothing() }),
        ]
    }
}
