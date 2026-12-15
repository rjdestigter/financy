import Foundation
import FinanceCore

/// One payment of a scheduled item moved to another day, just that once (#377): it keeps its scheduled date as its
/// identity, the forecast shows it on the day picked, and the rest of its schedule stays put. Made-up households only.
struct MovedPaymentChecks {
    static let at = Date(timeIntervalSince1970: 1_796_000_000)
    let today = Day(2026, 12, 7)
    let dec15 = Day(2026, 12, 15), dec18 = Day(2026, 12, 18)

    /// Chequing with $4,000.00 as of 6 Dec 2026; Hydro $120.00 monthly on the 15th; Groceries, a $150.00 weekly estimate.
    func household() -> (data: AppData, chequing: UUID, hydro: UUID, groceries: UUID) {
        let c = Account(name: "Chequing", kind: .chequing, balance: 400_000, balanceDate: Day(2026, 12, 6))
        let h = RecurringRule(name: "Hydro", direction: .expense, amount: .fixed(12_000),
                              schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 15)), accountID: c.id)
        let g = RecurringRule(name: "Groceries", direction: .expense, amount: .fixed(15_000),
                              schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 1, 3)), start: Day(2026, 1, 3)), accountID: c.id,
                              isEstimate: true)
        var d = AppData(accounts: [c], rules: [h, g])
        d.settings.claudeActs = true
        return (d, c.id, h.id, g.id)
    }

    func forecast(_ d: AppData, _ today: Day, months: Int = 3) -> Projection { ProjectionEngine.project(d, today: today, months: months) }

    /// The item's payments in the forecast through 28 Feb 2027, as "nominal on date".
    func due(_ d: AppData, _ rule: UUID, _ today: Day) -> [String] {
        forecast(d, today).items.filter { $0.source == .rule(rule) && $0.date <= Day(2027, 2, 28) }
            .map { "\($0.nominal) on \($0.date)\($0.isLate ? " late" : "")" }
    }

    func move(_ d: inout AppData, _ rule: UUID, _ nominal: Day, to day: Day, today: Day) -> MoveRefusal? {
        if case .failure(let why) = d.movePayment(rule: rule, nominal: nominal, to: day, today: today) { return why }
        return nil
    }

    /// The issue's example: Hydro on the 15th goes out on the 18th this month. December's payment is on the 18th, still
    /// standing for the 15th; January's stays on the 15th; the balance dips three days later and ends December the same.
    func movesOneHydroPayment() {
        var (d, chequing, hydro, _) = household()
        let before = forecast(d, today)
        expect(move(&d, hydro, dec15, to: dec18, today: today) == nil)
        expect(d.rule(hydro)?.moved == [ScheduleMove(from: dec15, to: dec18)], "\(d.rule(hydro)?.moved ?? [])")
        expect(due(d, hydro, today) == ["2026-12-15 on 2026-12-18", "2027-01-15 on 2027-01-15", "2027-02-15 on 2027-02-15"],
               "\(due(d, hydro, today))")
        let p = forecast(d, today)
        let dec = p.items.first { $0.source == .rule(hydro) && $0.nominal == dec15 }
        expect(dec?.moved == MovedPayment(planned: dec15, to: dec18) && dec?.amount == -12_000, "\(String(describing: dec?.moved))")
        func gap(_ day: Day) -> Cents { (p.balance(chequing, on: day) ?? 0) - (before.balance(chequing, on: day) ?? 0) }
        expect(gap(Day(2026, 12, 14)) == 0 && gap(dec15) == 12_000 && gap(Day(2026, 12, 17)) == 12_000, "\(gap(dec15))")
        expect(gap(dec18) == 0 && gap(Day(2026, 12, 31)) == 0, "\(gap(dec18)) \(gap(Day(2026, 12, 31)))")
        // The next payment the assistant's context gives agrees: Dec 18, still December's, through the 18th.
        let cal = BusinessCalendar(years: 2026...2027, settings: d.settings)
        let next = d.rule(hydro)?.nextPayment(onOrAfter: Day(2026, 12, 16), calendar: cal)
        expect(next?.due == dec15 && next?.actual == dec18 && next?.amount == 12_000, "\(String(describing: next))")
    }

    /// Totals are kept: every payment from today through May, moved to each day it may go on that stays in that span, leaves
    /// the span's payments the same in number and in dollars, and the balance at its end the same.
    func totalsKept() {
        let (d0, chequing, hydro, _) = household()
        let end = Day(2027, 5, 31)
        func span(_ d: AppData) -> (count: Int, total: Cents, last: Cents?) {
            let p = forecast(d, today, months: 7)
            let its = p.items.filter { $0.date <= end }
            return (its.count, its.reduce(0) { $0 + $1.amount }, p.balance(chequing, on: end))
        }
        let base = span(d0)
        var tried = 0
        for nominal in [dec15, Day(2027, 1, 15), Day(2027, 2, 15), Day(2027, 3, 15), Day(2027, 4, 15), Day(2027, 5, 15)] {
            guard case .success(let r) = d0.moveRange(rule: hydro, nominal: nominal) else { expect(false, "no range for \(nominal)"); continue }
            var day = r.earliest(today: today)
            while day <= min(r.latest, end) {
                var d = d0
                if day != r.planned { expect(move(&d, hydro, nominal, to: day, today: today) == nil, "\(nominal) to \(day)") }
                let s = span(d)
                expect(s.count == base.count && s.total == base.total && s.last == base.last,
                       "\(nominal) to \(day): \(s.count) \(s.total) \(s.last ?? 0)")
                tried += 1
                day = day.adding(days: 1)
            }
        }
        expect(tried > 150, "\(tried) moves tried")
    }

    /// Refused, with nothing changed: into the past, onto or before the payment before it, onto or after the next one, a
    /// spending estimate, a recorded payment and a skipped one.
    func refusals() {
        let (d0, _, hydro, groceries) = household()
        func refused(_ d: AppData, _ rule: UUID, _ nominal: Day, _ day: Day) -> MoveRefusal? {
            var copy = d
            let why = move(&copy, rule, nominal, to: day, today: today)
            expect(why == nil || copy == d, "refused but changed: \(nominal) to \(day)")
            return why
        }
        expect(refused(d0, hydro, dec15, Day(2026, 12, 6)) == .past)
        expect(refused(d0, hydro, Day(2027, 1, 15), dec15) == .notAfter(dec15))
        expect(refused(d0, hydro, Day(2027, 1, 15), Day(2026, 12, 10)) == .notAfter(dec15))
        expect(refused(d0, hydro, dec15, Day(2027, 1, 15)) == .notBefore(Day(2027, 1, 15)))
        expect(refused(d0, hydro, dec15, Day(2027, 1, 14)) == nil, "the day before the next one is allowed")
        expect(refused(d0, hydro, dec15, today) == nil, "today is allowed")
        expect(refused(d0, hydro, Day(2026, 12, 16), dec18) == .noPayment)
        expect(refused(d0, groceries, Day(2026, 12, 12), Day(2026, 12, 13)) == .notMovable)
        // A first payment has nothing before it: it can go back one period at most, so it can still be found to put back.
        var first = d0
        first.rules[0].schedule = Schedule(.monthly(.day(15)), start: Day(2027, 3, 15))
        let mar15 = Day(2027, 3, 15)
        expect(refused(first, hydro, mar15, dec18) == .notAfter(Day(2027, 2, 11)), "\(String(describing: refused(first, hydro, mar15, dec18)))")
        expect(move(&first, hydro, mar15, to: Day(2027, 2, 20), today: today) == nil)
        expect(move(&first, hydro, mar15, to: mar15, today: today) == nil && first.rule(hydro)?.moved == nil, "put back")
        // The next one moved earlier is where the limit is.
        var d = d0
        expect(move(&d, hydro, Day(2027, 1, 15), to: Day(2027, 1, 4), today: today) == nil)
        expect(refused(d, hydro, dec15, Day(2027, 1, 4)) == .notBefore(Day(2027, 1, 4)))
        // Recorded or skipped: nothing to move.
        var paid = d0
        Manual.record(Manual.Entry(kind: .spending, accountID: d0.accounts[0].id, amount: 12_000, date: today, payee: "Hydro",
                                   fulfils: .init(key: hydro, nominal: dec15)), in: &paid, recordedAt: Self.at)
        expect(refused(paid, hydro, dec15, dec18) == .recorded)
        var skipped = d0
        Manual.skip(rule: hydro, nominal: dec15, in: &skipped)
        expect(refused(skipped, hydro, dec15, dec18) == .skipped)
    }

    /// A late payment can go on today or later, and is then no longer late; it doesn't fall out of the forecast once its
    /// planned day is more than the week of late payments ago. Put back, it's late again.
    func lateMovedForward() {
        var (d, chequing, hydro, _) = household()
        let dec20 = Day(2026, 12, 20)
        expect(due(d, hydro, dec20).first == "2026-12-15 on 2026-12-20 late", "\(due(d, hydro, dec20))")
        expect(move(&d, hydro, dec15, to: Day(2026, 12, 19), today: dec20) == .past)
        expect(move(&d, hydro, dec15, to: Day(2026, 12, 23), today: dec20) == nil)
        for t in [dec20, Day(2026, 12, 22), Day(2026, 12, 23)] {
            expect(due(d, hydro, t).first == "2026-12-15 on 2026-12-23", "\(t): \(due(d, hydro, t))")
        }
        // Still due on the 23rd, a week and more after the 15th: on the 24th it's late, from the moved day.
        let late = forecast(d, Day(2026, 12, 24)).items.first { $0.source == .rule(hydro) && $0.nominal == dec15 }
        expect(late?.isLate == true && late?.expectedOn == Day(2026, 12, 23), "\(String(describing: late))")
        // Marked paid late, it's dated the moved day.
        if let late, let e = Manual.entry(for: late, in: d, today: Day(2026, 12, 24)) { expect(e.date == Day(2026, 12, 23), "\(e.date)") }
        expect(forecast(d, dec20).balance(chequing, on: Day(2026, 12, 22)) == 400_000)
        expect(move(&d, hydro, dec15, to: dec15, today: dec20) == nil, "put back on a day that's gone")
        expect(d.rule(hydro)?.moved == nil && due(d, hydro, dec20).first == "2026-12-15 on 2026-12-20 late", "\(due(d, hydro, dec20))")
    }

    /// The day picked stays as picked, on a weekend too, even for an item that moves off weekends to the business day after.
    func weekendStays() {
        var (d, _, hydro, _) = household()
        d.rules[0].schedule.shift = .after
        let sat = Day(2026, 12, 19)
        expect(sat.isWeekend)
        expect(move(&d, hydro, dec15, to: sat, today: today) == nil)
        expect(due(d, hydro, today).first == "2026-12-15 on 2026-12-19", "\(due(d, hydro, today))")
    }

    /// Across month-end, the payment counts in the new month's bills: a bill due 30 Dec moved to 4 Jan is January's.
    func monthEndBudgetMonth() {
        var (d, _, hydro, _) = household()
        let bills = d.categories.first?.id ?? UUID()
        d.rules[0].schedule = Schedule(.monthly(.day(30)), start: Day(2026, 1, 30))
        d.rules[0].categoryID = bills
        d.rules[0].setUpBill(BillTemplate(lines: [BillLine(name: "Power", basis: .fixed, categoryID: bills, fixed: 12_000)]))
        let dec30 = Day(2026, 12, 30), jan4 = Day(2027, 1, 4)
        func month(_ first: Day) -> Cents { d.billPlan(from: first, through: first.lastOfMonth)[bills, default: 0] }
        expect(month(Day(2026, 12, 1)) == 12_000 && month(Day(2027, 1, 1)) == 12_000)
        guard case .success(let m) = d.movePayment(rule: hydro, nominal: dec30, to: jan4, today: today) else { return expect(false, "refused") }
        expect(m.newMonth && m.planned == dec30 && m.now == jan4)
        expect(month(Day(2026, 12, 1)) == 0 && month(Day(2027, 1, 1)) == 24_000, "\(month(Day(2026, 12, 1))) \(month(Day(2027, 1, 1)))")
        expect(month(Day(2026, 12, 1)) + month(Day(2027, 1, 1)) == 24_000, "the two months' total is kept")
    }

    /// A bank row matches on the nearer of the planned and moved days: a row with no matching words, the exact amount, on
    /// the planned day or near the moved day, is the moved payment, and stands for its scheduled date.
    func matchesNearerDay() {
        let (d0, chequing, hydro, _) = household()
        var moved = d0
        expect(move(&moved, hydro, dec15, to: Day(2026, 12, 28), today: today) == nil)
        for (day, matches) in [(dec15, true), (Day(2026, 12, 27), true), (Day(2026, 12, 21), false)] {
            var d = moved
            Manual.record(Manual.Entry(kind: .spending, accountID: chequing, amount: 12_000, date: day, payee: "Bank debit"),
                          in: &d, recordedAt: Self.at)
            let t = d.transactions.last
            expect((t?.ruleID == hydro && t?.fulfills == dec15) == matches,
                   "\(day): \(t?.fulfills.map { "\($0)" } ?? "unmatched")")
            if matches { expect(!due(d, hydro, day).contains { $0.hasPrefix("2026-12-15") }, "\(day): off the forecast") }
        }
    }

    /// Two payments on one date (twice a month on the 30th and the last day, in April): which one a move means can't be told,
    /// so it's refused, and a move saved there before the dates changed is left out.
    func twoOnOneDate() {
        var (d, _, hydro, _) = household()
        let apr30 = Day(2027, 4, 30), may3 = Day(2027, 5, 3), t = Day(2027, 4, 20)
        d.accounts[0].balanceDate = Day(2027, 4, 19)
        d.rules[0].schedule = Schedule(.monthly(.day(30)), start: Day(2026, 1, 30))
        expect(move(&d, hydro, apr30, to: may3, today: t) == nil)
        d.rules[0].schedule = Schedule(.twiceMonthly(.day(30), .last), start: Day(2026, 1, 30))
        func april(_ d: AppData) -> [String] {
            forecast(d, t).items.filter { $0.source == .rule(hydro) && $0.nominal == apr30 }.map { "\($0.date)" }
        }
        expect(april(d) == ["2027-04-30", "2027-04-30"], "the saved move is left out: \(april(d))")
        var copy = d
        expect(move(&copy, hydro, apr30, to: Day(2027, 5, 4), today: t) == .sharedDate && copy == d)
    }

    /// New dates carry a move along to the payment in the same period, still going out on the day picked; one the new
    /// dates leave no room for is back on its date, and both are said.
    func scheduleEditCarriesMove() {
        var (d, _, hydro, _) = household()
        expect(move(&d, hydro, dec15, to: dec18, today: today) == nil)
        let dec16 = Day(2026, 12, 16)
        let moves = d.changeSchedule(of: hydro, to: Schedule(.monthly(.day(16)), start: Day(2026, 1, 16)), today: today)
        expect(moves == [SettledMove(kind: .moved, from: dec15, to: dec16)], "\(moves)")
        expect(d.rule(hydro)?.moved == [ScheduleMove(from: dec16, to: dec18)], "\(d.rule(hydro)?.moved ?? [])")
        expect(due(d, hydro, today).first == "2026-12-16 on 2026-12-18", "\(due(d, hydro, today))")
        // Twice a month on the 1st and 17th: December's 1st takes it, and its next payment, the 17th, comes before the 18th.
        let back = d.changeSchedule(of: hydro, to: Schedule(.twiceMonthly(.day(1), .day(17)), start: Day(2026, 1, 1)), today: today)
        expect(back.contains(SettledMove(kind: .unmoved, from: Day(2026, 12, 1), to: dec18)), "\(back)")
        expect(d.rule(hydro)?.moved == nil, "\(d.rule(hydro)?.moved ?? [])")
        expect(due(d, hydro, today).prefix(2) == ["2026-12-17 on 2026-12-17", "2027-01-01 on 2027-01-01"], "\(due(d, hydro, today))")
    }

    /// Put back undoes a move, and so does a skip: a skipped payment isn't going out. Put back from the skip, it's on its
    /// planned day.
    func putBackAndSkip() {
        let (d0, _, hydro, _) = household()
        var d = d0
        expect(move(&d, hydro, dec15, to: dec18, today: today) == nil)
        expect(move(&d, hydro, dec15, to: dec15, today: today) == nil)
        expect(d == d0, "put back is as before")
        expect(move(&d, hydro, dec15, to: dec18, today: today) == nil)
        Manual.skip(rule: hydro, nominal: dec15, in: &d)
        expect(d.rule(hydro)?.moved == nil && !due(d, hydro, today).contains { $0.hasPrefix("2026-12-15") })
        Manual.unskip(rule: hydro, nominal: dec15, in: &d)
        expect(due(d, hydro, today).first == "2026-12-15 on 2026-12-15", "\(due(d, hydro, today))")
    }

    /// The saved field: kept through saving and opening, and an older app that drops it has the payment on its planned day.
    func olderAppDropsField() throws {
        var (d, _, hydro, _) = household()
        expect(move(&d, hydro, dec15, to: dec18, today: today) == nil)
        let data = try JSONEncoder().encode(d)
        let opened = try JSONDecoder.dataFile().decode(AppData.self, from: data)
        expect(opened.rule(hydro)?.moved == [ScheduleMove(from: dec15, to: dec18)])
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json["rules"] = (json["rules"] as! [[String: Any]]).map { r in r.filter { $0.key != "moved" } }
        let older = try JSONDecoder.dataFile().decode(AppData.self, from: JSONSerialization.data(withJSONObject: json))
        expect(older.rule(hydro)?.moved == nil && due(older, hydro, today).first == "2026-12-15 on 2026-12-15")
    }

    /// edit_scheduled_item's `moveOne`: moves one payment as the app does, with the banner; refuses, changing nothing, a
    /// move into the past or past the next payment, and alongside other changes; `to` its planned day puts it back.
    func assistantMoveOne() throws {
        let (d0, _, hydro, _) = household()
        var d = d0
        let r = try d.runAssistantTool("edit_scheduled_item", ["name": "hydro", "moveOne": ["due": "2026-12-15", "to": "2026-12-18"]],
                                       today: today, documents: nil)
        expect(d.rule(hydro)?.moved == [ScheduleMove(from: dec15, to: dec18)], "\(d.rule(hydro)?.moved ?? [])")
        expect(r.banner == "moved Hydro to Dec 18, 2026.", r.banner ?? "")
        for args: [String: Any] in [["name": "hydro", "moveOne": ["due": "2026-12-15", "to": "2026-12-01"]],
                                    ["name": "hydro", "moveOne": ["due": "2026-12-15", "to": "2027-01-20"]],
                                    ["name": "hydro", "amount": 130, "moveOne": ["due": "2026-12-15", "to": "2026-12-18"]],
                                    ["name": "groceries", "moveOne": ["due": "2026-12-12", "to": "2026-12-13"]]] {
            var copy = d0
            do { _ = try copy.runAssistantTool("edit_scheduled_item", args, today: today, documents: nil); expect(false, "not refused: \(args)") }
            catch { expect(copy == d0, "refused but changed: \(args)") }
        }
        // `due` is the day it's shown on before its scheduled date: Dec 15 moved to Dec 12, Jan 15 to Dec 15; "Dec 15" is January's.
        var two = d0
        _ = try two.runAssistantTool("edit_scheduled_item", ["name": "hydro", "moveOne": ["due": "2026-12-15", "to": "2026-12-12"]],
                                     today: today, documents: nil)
        _ = try two.runAssistantTool("edit_scheduled_item", ["name": "hydro", "moveOne": ["due": "2027-01-15", "to": "2026-12-15"]],
                                     today: today, documents: nil)
        _ = try two.runAssistantTool("edit_scheduled_item", ["name": "hydro", "moveOne": ["due": "2026-12-15", "to": "2026-12-14"]],
                                     today: today, documents: nil)
        expect(two.rule(hydro)?.moved == [ScheduleMove(from: dec15, to: Day(2026, 12, 12)), ScheduleMove(from: Day(2027, 1, 15), to: Day(2026, 12, 14))],
               "\(two.rule(hydro)?.moved ?? [])")
        // Named by the day it's shown on now, `to` its planned day puts it back.
        _ = try d.runAssistantTool("edit_scheduled_item", ["name": "hydro", "moveOne": ["due": "2026-12-18", "to": "2026-12-15"]],
                                   today: today, documents: nil)
        expect(d == d0, "put back")
    }

    /// What the banner and the row say.
    func wording() {
        var (d, _, hydro, _) = household()
        guard case .success(let m) = d.movePayment(rule: hydro, nominal: dec15, to: dec18, today: today) else { return expect(false) }
        expect(m.text == "Moved Hydro to Dec 18, 2026, from Dec 15, 2026.", m.text)
        let row = forecast(d, today).items.first { $0.source == .rule(hydro) && $0.nominal == dec15 }
        expect(row?.movedReason == "You moved this from Tue Dec 15", row?.movedReason ?? "")
        guard case .success(let n) = d.movePayment(rule: hydro, nominal: dec15, to: Day(2027, 1, 2), today: today) else { return expect(false) }
        expect(n.text == "Moved Hydro to Jan 2, 2027, from Dec 15, 2026. It now counts in January's budget.", n.text)
        expect(MoveRefusal.notBefore(Day(2027, 1, 15)).text == "It has to stay before the next payment, on Jan 15, 2027.")
    }
}

extension MovedPaymentChecks: CheckList {
    static var checks: [Check] {
        [
            ("movesOneHydroPayment", { MovedPaymentChecks().movesOneHydroPayment() }),
            ("totalsKept", { MovedPaymentChecks().totalsKept() }),
            ("refusals", { MovedPaymentChecks().refusals() }),
            ("lateMovedForward", { MovedPaymentChecks().lateMovedForward() }),
            ("weekendStays", { MovedPaymentChecks().weekendStays() }),
            ("monthEndBudgetMonth", { MovedPaymentChecks().monthEndBudgetMonth() }),
            ("matchesNearerDay", { MovedPaymentChecks().matchesNearerDay() }),
            ("twoOnOneDate", { MovedPaymentChecks().twoOnOneDate() }),
            ("scheduleEditCarriesMove", { MovedPaymentChecks().scheduleEditCarriesMove() }),
            ("putBackAndSkip", { MovedPaymentChecks().putBackAndSkip() }),
            ("olderAppDropsField", { try MovedPaymentChecks().olderAppDropsField() }),
            ("assistantMoveOne", { try MovedPaymentChecks().assistantMoveOne() }),
            ("wording", { MovedPaymentChecks().wording() }),
        ]
    }
}
