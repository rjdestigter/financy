import Foundation
import FinanceCore

/// add_scheduled_item and edit_scheduled_item with what the Scheduled screen offers beyond a plain payment: a transfer
/// between two accounts, twice a month, and a date moved off a weekend or holiday by bank or payroll holidays. Made-up
/// items on the demo household (Alberta), with acting allowed.
struct ScheduleTransferChecks {
    let today = Day(2026, 12, 7)

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any], tool: String = "add_scheduled_item") throws -> AssistantResult {
        try d.runAssistantTool(tool, args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any], tool: String = "add_scheduled_item") -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool(tool, args, today: today, documents: nil); return nil } catch {
            expect(copy == d, "refused but changed something: \(tool) \(args)")
            return error.localizedDescription
        }
    }
    func account(_ d: AppData, _ name: String) -> UUID { d.accounts.first { $0.name == name }!.id }
    func items(_ d: AppData, _ id: UUID, months: Int = 4) -> [ProjectedItem] {
        ProjectionEngine.project(d, today: today, months: months).items.filter { if case .rule(id) = $0.source { return true }; return false }
    }

    /// The issue's example: $750 from Everyday Chequing to High-Interest Savings on the 1st and the 15th, moved to the
    /// business day before by payroll holidays.
    var topUp: [String: Any] {
        ["name": "Savings top-up", "kind": "transfer", "amount": 750, "account": "Everyday Chequing", "toAccount": "High-Interest Savings",
         "frequency": "twiceMonthly", "startDate": "2027-01-01", "secondDay": 15, "shift": "before", "calendar": "payroll"]
    }

    /// The transfer is scheduled with no category; New Year's Day moves the first one to Dec 31 and Family Day the 15 Feb
    /// one to Feb 12; the answer gives the next date with the move, and only the two accounts change, by $750 a time.
    func issueExample() throws {
        let before = allowed()
        var d = before
        let r = try call(&d, topUp)
        guard let rule = d.rules.first(where: { $0.name == "Savings top-up" }) else { return expect(false, r.text) }
        let chq = account(d, "Everyday Chequing"), sav = account(d, "High-Interest Savings")
        expect(rule.direction == .transfer && rule.amount == .fixed(75_000) && rule.accountID == chq && rule.toAccountID == sav
               && rule.categoryID == nil && rule.matchText == ["savings top-up"]
               && rule.schedule == Schedule(.twiceMonthly(.day(1), .day(15)), shift: .before, calendar: .payroll, start: Day(2027, 1, 1)),
               "\(rule)")
        let its = Array(items(d, rule.id).prefix(6))
        expect(its.map(\.date) == [Day(2026, 12, 31), Day(2027, 1, 15), Day(2027, 2, 1), Day(2027, 2, 12), Day(2027, 3, 1), Day(2027, 3, 15)]
               && its.map(\.nominal) == [Day(2027, 1, 1), Day(2027, 1, 15), Day(2027, 2, 1), Day(2027, 2, 15), Day(2027, 3, 1), Day(2027, 3, 15)]
               && its.allSatisfy { $0.amount == -75_000 && $0.accountID == chq && $0.toAccountID == sav && $0.isTransfer },
               "\(its.map { ($0.date, $0.nominal, $0.amount) })")
        expect(r.text.hasPrefix("Scheduled Savings top-up: −$750.00 from Everyday Chequing to High-Interest Savings, twice a month, the 1st "
                                + "and the 15th from Jan 1, 2027. When a date lands on a weekend or a payroll holiday, it moves to the "
                                + "business day before. Next: Dec 31, 2026 (moved from"), r.text)
        expect(r.banner(by: "Claude")
               == "Claude scheduled Savings top-up (−$750.00 from Everyday Chequing to High-Interest Savings, twice a month).", r.banner ?? "")

        // Money only moves between the two: chequing is $750 lower and savings $750 higher by each date, give or take
        // the interest savings earns on it; no other account changes.
        let was = ProjectionEngine.project(before, today: today, months: 4), now = ProjectionEngine.project(d, today: today, months: 4)
        for day in stride(from: 0, through: 110, by: 1).map({ today.adding(days: $0) }) {
            let moved = its.filter { $0.date <= day }.count * 75_000
            let c = (now.balance(chq, on: day) ?? 0) - (was.balance(chq, on: day) ?? 0)
            let s = (now.balance(sav, on: day) ?? 0) - (was.balance(sav, on: day) ?? 0)
            expect(c == -moved && s >= moved && s - moved <= moved / 100, "\(day): chequing \(c), savings \(s), moved \(moved)")
        }
        for a in d.accounts where a.id != chq && a.id != sav {
            expect(was.daily[a.id]?.map(\.balance) == now.daily[a.id]?.map(\.balance), "\(a.name) changed")
        }
        // Undo takes it away.
        let undo = DataUndo(before: before, after: d)
        expect(undo.isSafe(on: d) && undo.before == before, "Undo")
    }

    /// Every mix of kind, frequency, second day, shift and calendar makes the rule the screen's own parts make
    /// (`HowOften.recurrence(from:)`, `Recurrence.twiceMonthly`, `Schedule`'s defaults), and every date it puts on the
    /// forecast is where its shift puts it: the date itself when kept, else the nearest business day that way. The
    /// same dates given to edit_scheduled_item make the same schedule.
    func sameRuleAsTheScreen() throws {
        let base = allowed()
        let cal = BusinessCalendar(years: 2026...2029, settings: base.settings)
        let chq = account(base, "Everyday Chequing"), sav = account(base, "High-Interest Savings")
        let spending = base.categoryID(fromText: "Irregular › Home & yard")!
        let income = base.categories.first { $0.isIncome && !$0.isArchived }!.id
        let frequencies: [(String, Any?)] = HowOften.allCases.map { ($0.rawValue, nil) }
            + [("twiceMonthly", 15), ("twiceMonthly", "last"), ("twiceMonthly", 3), ("twiceMonthly", 31)]
        let shifts: [(String?, String?)] = [(nil, nil), ("keep", nil), ("before", nil), ("after", nil), ("before", "bank"),
                                            ("before", "payroll"), ("after", "bank"), ("after", "payroll")]
        // A Friday that's a holiday, a Saturday, the last day of a month, and a day before a 31st.
        let starts = [Day(2027, 1, 1), Day(2027, 5, 1), Day(2027, 4, 30), Day(2027, 3, 30)]
        var tried = 0
        for kind in ["payment", "income", "transfer"] {
            for (word, second) in frequencies {
                for (shift, calendar) in shifts {
                    for start in starts {
                        var args: [String: Any] = ["name": "Mix \(tried)", "kind": kind, "amount": 40, "account": "Everyday Chequing",
                                                   "frequency": word, "startDate": start.description]
                        if kind == "transfer" { args["toAccount"] = "High-Interest Savings" }
                        else { args["category"] = base.path(of: kind == "income" ? income : spending) }
                        if let second { args["secondDay"] = second }
                        if let shift { args["shift"] = shift }
                        if let calendar { args["calendar"] = calendar }
                        var d = base
                        _ = try call(&d, args)
                        tried += 1
                        guard let rule = d.rules.last else { return expect(false, "no rule") }

                        // What the screen builds from the same picks.
                        let recurrence: Recurrence
                        if let how = HowOften(rawValue: word) { recurrence = how.recurrence(from: start) }
                        else {
                            let other: MonthDay = (second as? Int).map { .day($0) } ?? .last
                            let first = MonthDay.day(start.day)
                            let late = { (m: MonthDay) -> Int in if case .day(let x) = m { x } else { 31 } }
                            recurrence = late(first) < late(other) ? .twiceMonthly(first, other) : .twiceMonthly(other, first)
                        }
                        var screen = RecurringRule(name: "Mix \(tried - 1)", direction: kind == "income" ? .income : kind == "transfer" ? .transfer : .expense,
                                                   amount: .fixed(4_000),
                                                   schedule: Schedule(recurrence, shift: Shift(rawValue: shift ?? "keep")!,
                                                                      calendar: CalendarKind(rawValue: calendar ?? "bank")!, start: start),
                                                   accountID: chq, categoryID: kind == "transfer" ? nil : kind == "income" ? income : spending,
                                                   matchText: ["mix \(tried - 1)"])
                        screen.toAccountID = kind == "transfer" ? sav : nil
                        screen.id = rule.id
                        expect(rule == screen, "\(args): \(rule.schedule) vs \(screen.schedule)")

                        // Each date is where the shift puts it.
                        for o in rule.schedule.occurrences(from: today, through: Day(2028, 6, 30), calendar: cal) {
                            let s = rule.schedule
                            switch s.shift {
                            case .keep: expect(o.actual == o.nominal, "\(args): kept \(o)")
                            case .before, .after:
                                let step = s.shift == .before ? -1 : 1
                                var x = o.nominal
                                while !cal.isBusinessDay(x, s.calendar) { x = x.adding(days: step) }
                                expect(o.actual == x && cal.isBusinessDay(o.actual, s.calendar), "\(args): \(o)")
                            }
                        }

                        // The same dates, given to edit_scheduled_item on an item that had others, make the same schedule.
                        if kind == "payment" {
                            var e = base
                            var change: [String: Any] = ["name": "Gym membership", "frequency": word, "startDate": start.description]
                            for k in ["secondDay", "shift", "calendar"] { if let v = args[k] { change[k] = v } }
                            if shift == nil, calendar == nil { change["shift"] = "keep" }
                            _ = try call(&e, change, tool: "edit_scheduled_item")
                            let gym = e.rules.first { $0.name == "Gym membership" }!.schedule
                            expect(gym.recurrence == rule.schedule.recurrence && gym.shift == rule.schedule.shift
                                   && gym.calendar == rule.schedule.calendar && gym.start == start, "edit \(change): \(gym)")
                        }
                    }
                }
            }
        }
        expect(tried > 300, "tried \(tried)")
    }

    /// An item already twice a month takes a new second day alone, or a shift alone, through edit_scheduled_item; the
    /// first day and start stay, and the answer says the new rhythm or move.
    func editTwiceAMonth() throws {
        var d = allowed()
        _ = try call(&d, topUp)
        var r = try call(&d, ["name": "Savings top-up", "secondDay": "last"], tool: "edit_scheduled_item")
        var s = d.rules.first { $0.name == "Savings top-up" }!.schedule
        expect(s.recurrence == .twiceMonthly(.day(1), .last) && s.start == Day(2027, 1, 1) && s.shift == .before && s.calendar == .payroll, "\(s)")
        expect(r.text.contains("It repeats twice a month, the 1st and the last day of the month."), r.text)
        // The 15th gives way to the last day. Jan 31, 2027 is a Sunday: the business day before is Friday the 29th.
        let dates = items(d, d.rules.last!.id, months: 2).map(\.date)
        expect(dates == [Day(2026, 12, 31), Day(2027, 1, 29), Day(2027, 2, 1)], "\(dates)")
        r = try call(&d, ["name": "Savings top-up", "shift": "after", "calendar": "bank"], tool: "edit_scheduled_item")
        s = d.rules.first { $0.name == "Savings top-up" }!.schedule
        expect(s.shift == .after && s.calendar == .bank && s.recurrence == .twiceMonthly(.day(1), .last), "\(s)")
        expect(r.text.contains("When a date lands on a weekend or a bank holiday, it moves to the business day after.")
               && r.text.contains("Next: Jan 4, 2027"), r.text)
        r = try call(&d, ["name": "Savings top-up", "shift": "keep"], tool: "edit_scheduled_item")
        expect(d.rules.first { $0.name == "Savings top-up" }!.schedule.shift == .keep
               && r.text.contains("A date on a weekend or holiday stays where it is.") && r.text.contains("Next: Jan 1, 2027"), r.text)
        // A monthly item becomes twice a month.
        r = try call(&d, ["name": "Gym membership", "frequency": "twiceMonthly", "startDate": "2027-01-20", "secondDay": 5], tool: "edit_scheduled_item")
        expect(d.rules.first { $0.name == "Gym membership" }!.schedule.recurrence == .twiceMonthly(.day(5), .day(20)), r.text)
        // Its start is on the 20th, which stays when the other day changes, though it's listed second.
        _ = try call(&d, ["name": "Gym membership", "secondDay": 10], tool: "edit_scheduled_item")
        expect(d.rules.first { $0.name == "Gym membership" }!.schedule.recurrence == .twiceMonthly(.day(10), .day(20)),
               "\(d.rules.first { $0.name == "Gym membership" }!.schedule)")
        // A last business day goes by its holidays even when dates are kept, so `calendar` changes it then.
        let pay = "Prairie Ridge Engineering"
        _ = try call(&d, ["name": pay, "shift": "keep", "calendar": "bank"], tool: "edit_scheduled_item")
        let ps = d.rules.first { $0.name == pay }!.schedule
        expect(ps.shift == .keep && ps.calendar == .bank && ps.recurrence == .twiceMonthly(.day(15), .lastBusinessDay), "\(ps)")
        _ = try call(&d, ["name": pay, "calendar": "payroll"], tool: "edit_scheduled_item")
        expect(d.rules.first { $0.name == pay }!.schedule.calendar == .payroll, "calendar alone on a last business day")
    }

    /// Refused, with nothing changed: a transfer without somewhere to go, to its own account or with a category; a
    /// payment with `toAccount`; twice a month without a second day or with the same day twice; a second day that isn't
    /// one; `secondDay` on another frequency, or alone when neither day is the start's; an unknown shift or calendar; holidays for dates that are kept.
    func refusals() throws {
        var d = allowed()
        _ = try call(&d, topUp)
        func with(_ change: [String: Any], dropping: [String] = []) -> [String: Any] {
            var a = topUp.merging(change) { _, b in b }
            a["name"] = "Another top-up"
            for k in dropping { a[k] = nil }
            return a
        }
        let add: [([String: Any], String)] = [
            (with([:], dropping: ["toAccount"]), "A transfer needs `toAccount`"),
            (with(["toAccount": "everyday chequing"]), "A transfer can't go to the account it comes from"),
            (with(["category": "Irregular › Insurance"]), "A transfer moves money between accounts, so it takes no `category`"),
            (with(["kind": "payment", "category": "Irregular › Insurance"]), "`toAccount` is only for a transfer"),
            (with(["kind": "loan"]), "`kind` should be payment, income or transfer"),
            (with(["kind": "payment"], dropping: ["toAccount"]), "It needs a `category`"),
            (with([:], dropping: ["secondDay"]), "Twice a month needs `secondDay`"),
            (with(["secondDay": 1]), "`secondDay` is the same day of the month as the other one"),
            (with(["startDate": "2027-01-31", "secondDay": "last"]), "`secondDay` is the same day of the month as the other one"),
            (with(["secondDay": 32]), "`secondDay` should be a day of the month, 1 to 31, or \"last\""),
            (with(["secondDay": 0]), "`secondDay` should be a day of the month"),
            (with(["secondDay": 15.5]), "`secondDay` should be a day of the month"),
            (with(["secondDay": true]), "`secondDay` should be a day of the month"),
            (with(["secondDay": "lastBusinessDay"]), "`secondDay` should be a day of the month"),
            (with(["frequency": "monthly"]), "`secondDay` is only for twiceMonthly"),
            (with(["frequency": "daily"]), "`frequency` should be weekly, biweekly, monthly, quarterly, semiannual, yearly or twiceMonthly"),
            (with(["shift": "nearest"]), "`shift` should be keep, before, after"),
            (with(["calendar": "federal"]), "`calendar` should be bank or payroll"),
            (with(["shift": "keep"]), "`calendar` says whose holidays move a date"),
            (with([:], dropping: ["shift"]), "`calendar` says whose holidays move a date"),
        ]
        for (args, says) in add {
            let m = refusal(d, args) ?? "went through"
            expect(m.hasPrefix(says) && m.hasSuffix("Nothing was changed."), "\(args): \(m)")
        }
        let edit: [([String: Any], String)] = [
            (["name": "Gym membership", "secondDay": 15], "`secondDay` is for an item paid twice a month"),
            (["name": "Gym membership", "frequency": "twiceMonthly", "startDate": "2027-01-01"], "Twice a month needs `secondDay`"),
            (["name": "Gym membership", "frequency": "monthly", "startDate": "2027-01-01", "secondDay": 15], "`secondDay` is only for twiceMonthly"),
            (["name": "Gym membership", "calendar": "payroll"], "`calendar` says whose holidays move a date"),
            (["name": "Gym membership", "shift": "sideways"], "`shift` should be keep, before, after"),
            (["name": "Savings top-up", "secondDay": 1], "`secondDay` is the same day of the month as the other one"),
            (["name": "Savings top-up", "calendar": "federal"], "`calendar` should be bank or payroll"),
            // Neither of its days is the one it started on (Jan 1, 2025), so which to keep isn't known.
            (["name": "Prairie Ridge Engineering", "secondDay": 20], "Prairie Ridge Engineering is paid the 15th and the last business day"),
        ]
        for (args, says) in edit {
            let m = refusal(d, args, tool: "edit_scheduled_item") ?? "went through"
            expect(m.hasPrefix(says) && m.hasSuffix("Nothing was changed."), "\(args): \(m)")
        }
    }
}

extension ScheduleTransferChecks {
    /// A second day as an AI app sends it, through JSON: true is refused, as on the Mac (NSNumber.isJSONBool), and
    /// 15 is the 15th.
    func jsonSecondDay() throws {
        var d = allowed()
        func json(_ secondDay: Any) throws -> [String: Any] {
            let a = topUp.merging(["secondDay": secondDay]) { _, b in b }
            return try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: a)) as? [String: Any] ?? [:]
        }
        let m = refusal(d, try json(true)) ?? "went through"
        expect(m.hasPrefix("`secondDay` should be a day of the month") && m.hasSuffix("Nothing was changed."), m)
        let r = try call(&d, try json(15))
        let rule = d.rules.first { $0.name == topUp["name"] as? String }
        expect(rule?.schedule.recurrence == .twiceMonthly(.day(1), .day(15)), "\(r.text) \(String(describing: rule?.schedule))")
    }
}

extension ScheduleTransferChecks: CheckList {
    static var checks: [Check] {
        [
            ("issueExample", { try ScheduleTransferChecks().issueExample() }),
            ("sameRuleAsTheScreen", { try ScheduleTransferChecks().sameRuleAsTheScreen() }),
            ("editTwiceAMonth", { try ScheduleTransferChecks().editTwiceAMonth() }),
            ("refusals", { try ScheduleTransferChecks().refusals() }),
            ("jsonSecondDay", { try ScheduleTransferChecks().jsonSecondDay() }),
        ]
    }
}
