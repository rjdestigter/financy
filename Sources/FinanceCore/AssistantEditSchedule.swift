import Foundation

// edit_scheduled_item: changes a scheduled item the person names ("rent goes up to $1,650 from March", "pause the
// gym"), field by field, as the Scheduled screen's editor does. New dates go through `changeSchedule`, so payments
// already dealt with keep up. Behind the same switch as the other chores, with Undo in the banner.

extension AssistantTools {
    /// How far ahead edit_scheduled_item looks for an item's next payment: a yearly one's, and a month to spare.
    static let nextLookMonths = 13

    nonisolated(unsafe) static let editScheduleTool: [String: Any] = [
        "name": "edit_scheduled_item",
        "description": "Changes a scheduled item on the app's Scheduled list, as its editor does: its name, amount (outright, or from a "
            + "date with `amountFrom`), how often and when (twice a month too), what's done with a date on a weekend or holiday, the "
            + "account, where a transfer goes, the category, whether it's a spending "
            + "estimate, whether it's active (false pauses it), and the words that match its bank transactions. Give `name` and only what "
            + "changes. New dates keep payments already made this period as paid. Card payments, the mortgage and the retirement plan's "
            + "moves are worked out by the app and can't be changed here; neither can a job's pay amount (that's a raise) or an amount "
            + "worked out from its bills; nor can a payment become a transfer or income here. Nothing is deleted. With `moveOne` "
            + "(and only `name`), moves one payment to another day, just that once: the app's \"Move this one\". \(undoAndSwitch)",
        "inputSchema": ["type": "object", "required": ["name"],
                        "properties": [
                            "name": ["type": "string", "description": "The item's name as the Scheduled list has it, e.g. \"Rent\"."],
                            "newName": ["type": "string", "description": "A new name for it."],
                            "amount": ["type": "number", "description": "Dollars each time, positive."],
                            "amountFrom": ["type": "string", "description": "yyyy-mm-dd the new amount starts. Leave out to change the "
                                + "amount outright."],
                            "frequency": ["type": "string", "enum": frequencyWords,
                                          "description": "How often it repeats, from `startDate`, which it needs too; "
                                              + "twiceMonthly needs `secondDay` as well."],
                            "startDate": ["type": "string", "description": "yyyy-mm-dd of the first payment on the new dates. It repeats "
                                + "on that weekday or day of the month."],
                            "endDate": ["type": "string",
                                        "description": "yyyy-mm-dd after which it stops, or \"none\" to let it carry on."],
                            "account": ["type": "string",
                                        "description": "The account it's paid from or into (a transfer's from), by name."],
                            "toAccount": ["type": "string", "description": "Where a transfer goes, by name."],
                            "category": ["type": "string", "description": "A category path; an income category for income."],
                            "estimate": ["type": "boolean", "description": "true: a spending estimate (an allowance, not a bill)."],
                            "active": ["type": "boolean", "description": "false pauses it (off the forecast); true starts it again."],
                            "matchText": ["type": "array", "items": ["type": "string"],
                                          "description": "Words in the bank statement's description that mark it. "
                                              + "Replaces the ones it has."],
                            "moveOne": ["type": "object", "required": ["due", "to"],
                                        "description": "Moves one payment, just that once: not into the past, and not past the "
                                            + "item's payment before or after it. Not a pay, an estimate or a transfer worked out on its "
                                            + "day. `to` set to its planned day puts it back.",
                                        "properties": ["due": ["type": "string", "description": "yyyy-mm-dd it's due now."],
                                                       "to": ["type": "string", "description": "yyyy-mm-dd it goes out instead."]]]]
                            .merging(whenProperties) { a, _ in a }]
    ]
}

extension AppData {
    /// The scheduled item a name means: the one called that (any case), or the one name it's part of.
    func assistantRule(_ value: Any?, _ f: AssistantForecast) throws -> Int {
        guard let asked = (value as? String)?.trimmingCharacters(in: .whitespaces), !asked.isEmpty else {
            throw AssistantError("It needs the item's `name`. Nothing was changed.")
        }
        let key = Catalog.key(asked)
        var found = rules.indices.filter { Catalog.key(rules[$0].name) == key }
        if found.isEmpty { found = rules.indices.filter { Catalog.key(rules[$0].name).contains(key) } }
        if found.count == 1 { return found[0] }
        if found.count > 1 {
            let names = found.prefix(8).map { rules[$0].name }.joined(separator: ", ")
            throw AssistantError("More than one item matches: \(names). Use the full name. Nothing was changed.")
        }
        // What the app works out itself is on the forecast without an item of its own.
        if let it = f.near.items.first(where: { Catalog.key($0.name).contains(key) }) {
            if let card = cardPaymentName(it, startingSentence: true) {
                throw AssistantError("\(card) is worked out by the app from what's on the card, not a "
                    + "scheduled item, so it can't be changed here. \(AppData.cardMoveHint) Nothing was changed.")
            }
            if case .rule = it.source {} else {
                throw AssistantError("\(it.name) is worked out by the app (a card payment, the mortgage or the retirement plan), not a "
                    + "scheduled item, so it can't be changed here. Nothing was changed.")
            }
        }
        throw AssistantError("Nothing scheduled is called \"\(asked)\". Use the name as it is in the app's Scheduled list. "
            + "Nothing was changed.")
    }

    mutating func assistantEditScheduledItem(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        func given(_ k: String) -> Bool { if let v = args[k], !(v is NSNull) { return true }; return false }
        func text(_ k: String) -> String? { (args[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        func refuse(_ s: String) -> AssistantError { AssistantError(s + " Nothing was changed.") }
        let i = try assistantRule(args["name"], f)
        let old = rules[i]
        var r = old
        var changed: [String] = [], said: [String] = []
        let reads = settings.claudeReads == true
        let job = job(forRule: old.id)
        if given("moveOne") {
            let others = args.keys.filter { $0 != "name" && $0 != "moveOne" && given($0) }.sorted()
            guard others.isEmpty else { throw refuse("`moveOne` goes on its own, with only `name`; this had \(others.joined(separator: ", ")).") }
            return try assistantMoveOne(i, args["moveOne"], today: today)
        }

        if given("newName") {
            guard let n = text("newName"), !n.isEmpty else { throw refuse("`newName` is empty.") }
            if let other = rules.first(where: { $0.id != old.id && Catalog.key($0.name) == Catalog.key(n) }) {
                throw refuse("An item called \(other.name) is already scheduled.")
            }
            if n != old.name { r.name = n; changed.append("name"); said.append("Renamed it \(n).") }
        }

        // Amount. A new start in the same call is where the amount before `amountFrom` starts from.
        let start = try AppData.assistantDay(args["startDate"], "startDate")
        var startingThen = old
        if let start { startingThen.schedule.start = start }
        /// What a payment on `day` was, with the yearly rise it had grown by.
        func was(on day: Day) -> String { Money.format(old.expectedPayment(on: day, received: [:], inflation: inflationRate).amount) }
        if given("amountFrom") && !given("amount") { throw refuse("`amountFrom` needs the `amount` that starts then.") }
        if given("amount") || given("estimate") {
            let what = "\(old.name)'s amount"
            if job != nil { throw refuse("\(what) is its pay from \(job!.employer), worked out on Pay: record a raise there instead.") }
            if old.amountFromBills { throw refuse("\(what) is worked out from its bills; add_bill updates it.") }
        }
        if given("amount") {
            if old.asNeeded == true || old.wholeBalance == true {
                throw refuse("\(old.name) moves \(old.asNeeded == true ? "what's needed" : "the whole balance") each time, which the "
                    + "forecast works out. The user can give it a fixed amount in the app.")
            }
            guard let a = AppData.cents(args["amount"]), a > 0 else {
                throw refuse("`amount` should be dollars each time, more than zero.")
            }
            if let from = try AppData.assistantDay(args["amountFrom"], "amountFrom") {
                // A yearly rise counts from one day for every amount, so the payments before `from` would change too.
                guard old.rises == nil else {
                    throw refuse("\(old.name) rises each year, so an amount from a later date would change the payments before it too. "
                        + "Change the amount outright, or the user can change it in the app.")
                }
                guard let rule = startingThen.amount(a, from: from) else {
                    throw refuse("\(old.name)'s amount differs by month of the year, so it can't change from a date here. The user can "
                        + "change it in the app.")
                }
                r.amount = rule
                said.append("It's \(Money.format(a)) each time from \(from.medium)\(reads ? " (it was \(was(on: from)))" : "").")
            } else {
                if case .fixed = old.amount {} else {
                    let how = { if case .seasonal = old.amount { "differs by month of the year" } else { "changes on set dates" } }()
                    throw refuse("\(old.name)'s amount \(how); give `amountFrom` for when the new one starts, or the user can change it "
                        + "in the app.")
                }
                r.amount = .fixed(a)
                // The amount is in today's dollars: a rise that's grown since its start counts again from today.
                r.restartRise(on: today)
                said.append("It's \(Money.format(a)) each time\(reads ? " (it was \(was(on: today)))" : "").")
            }
            if r.amount != old.amount || r.rises != old.rises { changed.append("amount") }
        }
        if let e = args["estimate"] as? Bool, e != old.isEstimate {
            r.isEstimate = e
            if e { r.amountVaries = nil }
            changed.append("estimate")
            said.append(e ? "It's a spending estimate now." : "It's no longer a spending estimate.")
        }

        // Accounts and category
        if given("account") {
            let a = try assistantAccount(args["account"])
            if a.id != old.accountID {
                r.accountID = a.id
                changed.append("account")
                let how = old.direction == .income ? "paid into" : old.direction == .transfer ? "moved from" : "paid from"
                said.append("It's \(how) \(a.name).")
            }
        }
        if given("toAccount") {
            guard old.direction == .transfer else { throw refuse("\(old.name) isn't a transfer, so it doesn't go to another account.") }
            let a = try assistantAccount(args["toAccount"])
            if a.id != old.toAccountID { r.toAccountID = a.id; changed.append("where it goes"); said.append("It goes to \(a.name).") }
        }
        if r.direction == .transfer && r.toAccountID == r.accountID { throw refuse("A transfer can't go to the account it comes from.") }
        if given("category") {
            let t = text("category") ?? ""
            guard let c = categoryID(fromText: t), let cat = category(c) else {
                throw refuse("No category is called “\(t)”. Use a path from get_finance_context.")
            }
            if old.direction != .transfer && cat.isIncome != (old.direction == .income) {
                throw refuse("\(path(of: c)) is \(cat.isIncome ? "an income" : "a spending") category, and \(old.name) is "
                    + "\(old.direction == .income ? "income" : "money going out").")
            }
            if c != old.categoryID { r.categoryID = c; changed.append("category"); said.append("It's filed under \(path(of: c)).") }
        }

        // Dates
        var schedule = old.schedule
        if let s = start, abs(today.days(until: s)) > AssistantTools.farthestStartYears * 366 {
            throw refuse("`startDate` is more than \(AssistantTools.farthestStartYears) years from today.")
        }
        do {
            if given("frequency") {
                guard let start else { throw refuse("A new `frequency` needs the `startDate` it repeats from.") }
                schedule.recurrence = try AppData.assistantRecurrence(text("frequency"), start: start, secondDay: args["secondDay"])
                schedule.start = start
            } else {
                if let start {
                    // The same rhythm from a new first date, on its day; one that isn't simply weekly, monthly and so on
                    // keeps its own days and only starts later or earlier.
                    if case .once = schedule.recurrence { schedule.recurrence = .once(start) }
                    else if let how = HowOften(schedule.recurrence) { schedule.recurrence = how.recurrence(from: start) }
                    schedule.start = start
                }
                if given("secondDay") {
                    // A new second day for an item already twice a month; the day its start falls on stays, as it was the
                    // first one given. When neither day is that one, which to keep isn't known.
                    guard case .twiceMonthly(let a, let b) = schedule.recurrence else {
                        throw refuse("`secondDay` is for an item paid twice a month; give `frequency`: twiceMonthly with `startDate` "
                            + "to make \(old.name) one.")
                    }
                    let first = MonthDay.day(schedule.start.day)
                    guard a == first || b == first else {
                        throw refuse("\(old.name) is paid the \(a.label) and the \(b.label), and neither is the day it started on, so "
                            + "which to keep isn't clear: give `frequency`: twiceMonthly with `startDate` and `secondDay`.")
                    }
                    schedule.recurrence = try AppData.twiceMonthly(first, AppData.assistantSecondDay(args["secondDay"]))
                }
            }
            try AppData.assistantShift(args, onto: &schedule)
        } catch let e as AssistantError where !e.message.hasSuffix("Nothing was changed.") { throw refuse(e.message) }
        if given("endDate") {
            if text("endDate")?.lowercased() == "none" { schedule.end = .never }
            else if let e = try AppData.assistantDay(args["endDate"], "endDate") { schedule.end = .on(e) }
        }
        if case .on(let e) = schedule.end, e < schedule.start { throw refuse("`endDate` is before the start, \(schedule.start.medium).") }
        if schedule != old.schedule { changed.append("dates") }

        // Matching and pausing
        if given("matchText") {
            // Only a list of words: anything else would read as none and clear the ones it has.
            guard let list = args["matchText"] as? [Any], let strings = list as? [String] else {
                throw refuse("`matchText` should be a list of words, e.g. [\"netflix\"]; [] takes them all away.")
            }
            let words = strings.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
            if words != old.matchText {
                r.matchText = words
                changed.append("matching words")
                said.append(words.isEmpty ? "It has no matching words now: bank transactions are matched to it by amount and date."
                            : "Bank transactions with “\(words.joined(separator: "” or “"))” in their description are matched to "
                                + "it.")
            }
        }
        if let on = args["active"] as? Bool, on != old.isActive {
            r.isActive = on
            changed.append(on ? "started again" : "paused")
            said.append(on ? "It's active again." : "It's paused: off the forecast until it's started again. Nothing about it is deleted.")
        }

        guard !changed.isEmpty else { return AssistantResult(text: "\(old.name) already is as asked. Nothing changed.") }
        r.schedule = old.schedule
        rules[i] = r
        let moves = changeSchedule(of: r.id, to: schedule, today: today)
        let now = rules[i]
        if changed.contains("dates") {
            var d = now.schedule.isOneTime ? "Once, on \(now.schedule.placedOn.medium)" : "From \(now.schedule.start.medium)"
            if case .on(let e) = now.schedule.end { d += " until \(e.medium)" }
            said.append(d + ".")
            if now.schedule.repeats && now.schedule.recurrence != old.schedule.recurrence {
                said.append("It repeats \(now.schedule.howOftenInWords).")
            }
            if now.schedule.shift != old.schedule.shift || now.schedule.calendar != old.schedule.calendar {
                said.append(now.schedule.shift == .keep ? "A date on a weekend or holiday stays where it is."
                            : String(now.schedule.shiftInWords.dropFirst()))
            }
            said += moves.map { $0.text(for: now) }
        }
        var s = "Changed \(old.name): " + said.joined(separator: " ")
        if now.isActive {
            // The forecast's next one: a payment already dealt with this period isn't expected again.
            let sent = AppData.cents(args["amount"])
            if let next = ProjectionEngine.project(self, today: today, months: AssistantTools.nextLookMonths).next(ofRule: now.id) {
                let a = abs(next.amount)
                s += " Next: \(next.date.medium)\(reads || a == sent ? ", \(Money.format(a))" : "")."
            } else { s += " Nothing is due in the next \(AssistantTools.nextLookMonths) months." }
        }
        return AssistantResult(text: s, banner: "changed \(now.name): \(changed.joined(separator: ", ")).")
    }

    /// Moves one payment of the item to another day, or puts it back, as Cash flow's "Move this one…" does.
    private mutating func assistantMoveOne(_ i: Int, _ value: Any?, today: Day) throws -> AssistantResult {
        func refuse(_ s: String) -> AssistantError { AssistantError(s + " Nothing was changed.") }
        guard let o = value as? [String: Any], let due = try AppData.assistantDay(o["due"], "moveOne.due"),
              let to = try AppData.assistantDay(o["to"], "moveOne.to") else {
            throw refuse("`moveOne` needs `due` and `to`, each yyyy-mm-dd.")
        }
        let r = rules[i]
        // `due` is the day it's shown on now; failing that, its scheduled date, or the day it was planned for before a move.
        let cal = BusinessCalendar(years: (due.year - 1)...(due.year + 1), settings: settings)
        let reach = r.schedule.periodDays + ScheduleMove.shiftReach
        let near = r.occurrences(from: due.adding(days: -reach), through: due.adding(days: reach), calendar: cal, orPlanned: true)
        guard let pay = near.first(where: { $0.actual == due }) ?? near.first(where: { $0.nominal == due || $0.planned == due }) else {
            throw refuse("\(r.name) has no payment due \(due.medium).")
        }
        switch movePayment(rule: r.id, nominal: pay.nominal, to: to, today: today) {
        case .failure(let why): throw refuse(why.text)
        case .success(let m):
            let back = m.now == m.planned ? "" : " moveOne with `to` \(m.planned) puts it back."
            return AssistantResult(text: m.text + " The rest of its schedule is unchanged." + back,
                                   banner: m.now == m.planned ? "put \(m.name) back on \(m.now.medium)." : "moved \(m.name) to \(m.now.medium).")
        }
    }
}
