import Foundation

// add_scheduled_item: a repeating payment, income or transfer the person asks for by name ("add car insurance, $612 a
// year from chequing on 15 Sep"), without a bill to set a biller up from or statements to find it in. It makes the same
// scheduled item the app's Scheduled screen makes, behind the same switch as the other chores, with Undo in the banner.

extension AssistantTools {
    /// How far from today a first payment an assistant gives may be, either way: further is a mistake, and a calendar
    /// that far off would take a long time to work out.
    static let farthestStartYears = 50

    /// How often an item added by add_scheduled_item can repeat.
    static let scheduleFrequencies: [HowOften] = [.weekly, .biweekly, .monthly, .quarterly, .semiannual, .yearly]

    /// The kinds of item add_scheduled_item makes.
    static let scheduleKinds = ["payment", "income", "transfer"]

    nonisolated(unsafe) static let scheduleTool: [String: Any] = [
        "name": "add_scheduled_item",
        "description": "Adds a repeating scheduled payment, income or transfer between two of the person's accounts to the app's "
            + "Scheduled list, for something the person names that no bill or statement sets up (insurance paid once a year, a gym "
            + "membership, rent, $750 to savings on the 1st and the 15th): it shows in the forecast on each date, and a bank "
            + "transaction with matchText in its description is matched to it when it's imported. A bill whose lines should be "
            + "tracked is better set up with set_up_biller. `account`, `toAccount` and `category` are names from "
            + "get_finance_context. Dates on a weekend or holiday stay put unless `shift` says otherwise. Refused when an item "
            + "with that name is already scheduled. \(undoAndSwitch)",
        "inputSchema": ["type": "object", "required": ["name", "amount", "account", "frequency", "startDate"],
                        "properties": [
                            "name": ["type": "string", "description": "What to call it, e.g. \"Car insurance\""],
                            "amount": ["type": "number", "description": "Dollars each time, positive."],
                            "kind": ["type": "string", "enum": scheduleKinds,
                                     "description": "Money going out (payment, the default), coming in (income), or moved between "
                                         + "two of the person's accounts (transfer, with `toAccount`)."],
                            "account": ["type": "string", "description": "The account it's paid from or into, or a transfer comes "
                                + "from, by name."],
                            "toAccount": ["type": "string", "description": "For a transfer: the account it goes to, by name."],
                            "category": ["type": "string", "description": "A category path, e.g. \"Irregular › Insurance\"; an income "
                                + "category for income. Needed for a payment or income; a transfer takes none."],
                            "frequency": ["type": "string", "enum": frequencyWords,
                                          "description": "How often. biweekly is every two weeks; semiannual twice a year; "
                                              + "twiceMonthly on two days of each month, with `secondDay`."],
                            "startDate": ["type": "string", "description": "yyyy-mm-dd of the first one. It repeats on that weekday "
                                + "(weekly, biweekly) or day of the month."],
                            "endDate": ["type": "string", "description": "yyyy-mm-dd after which it stops. Leave out if it carries on."],
                            "matchText": ["type": "array", "items": ["type": "string"],
                                          "description": "Words in the bank statement's description that mark it, e.g. "
                                              + "[\"prairie shield\"]. Defaults to the name."]]
                            .merging(whenProperties) { a, _ in a }]
    ]
}

extension AppData {
    mutating func assistantAddScheduledItem(_ args: [String: Any], today: Day) throws -> AssistantResult {
        do { return try addScheduledItem(args, today: today) } catch let e as AssistantError {
            throw e.message.hasSuffix("Nothing was changed.") ? e : AssistantError(e.message + " Nothing was changed.")
        }
    }

    private mutating func addScheduledItem(_ args: [String: Any], today: Day) throws -> AssistantResult {
        func text(_ k: String) -> String? {
            (args[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        func given(_ k: String) -> Bool { if let v = args[k], !(v is NSNull) { return true }; return false }
        guard let name = text("name") else { throw AssistantError("It needs a `name`.") }
        if let same = rules.first(where: { Catalog.key($0.name) == Catalog.key(name) }) {
            throw AssistantError("An item called \(same.name) is already scheduled. Give this one another name, or change that one "
                + "in the app.")
        }
        guard let amount = AppData.cents(args["amount"]), amount > 0 else {
            throw AssistantError("`amount` should be dollars each time, more than zero.")
        }
        let direction: Direction
        switch text("kind")?.lowercased() {
        case nil, "payment": direction = .expense
        case "income": direction = .income
        case "transfer": direction = .transfer
        default: throw AssistantError("`kind` should be payment, income or transfer.")
        }
        let account = try assistantAccount(args["account"])
        var to: Account?
        var category: UUID?
        if direction == .transfer {
            guard given("toAccount") else { throw AssistantError("A transfer needs `toAccount`, the account it goes to.") }
            to = try assistantAccount(args["toAccount"])
            if to?.id == account.id { throw AssistantError("A transfer can't go to the account it comes from.") }
            if given("category") { throw AssistantError("A transfer moves money between accounts, so it takes no `category`.") }
        } else {
            if given("toAccount") {
                throw AssistantError("`toAccount` is only for a transfer; give kind: transfer to move money between accounts.")
            }
            category = try assistantScheduleCategory(text("category"), income: direction == .income)
        }
        guard let start = try AppData.assistantDay(args["startDate"], "startDate") else {
            throw AssistantError("It needs `startDate`, yyyy-mm-dd of the first one.")
        }
        guard abs(today.days(until: start)) <= AssistantTools.farthestStartYears * 366 else {
            throw AssistantError("`startDate` is more than \(AssistantTools.farthestStartYears) years from today.")
        }
        let recurrence = try AppData.assistantRecurrence(text("frequency"), start: start, secondDay: args["secondDay"])
        let end = try AppData.assistantDay(args["endDate"], "endDate")
        if let end, end < start { throw AssistantError("`endDate` is before `startDate`.") }
        // The screen's new item: dates kept, bank holidays, until `shift` and `calendar` say otherwise.
        var schedule = Schedule(recurrence, start: start, end: end.map { .on($0) } ?? .never)
        try AppData.assistantShift(args, onto: &schedule)
        let match = (args["matchText"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }

        var rule = RecurringRule(name: name, direction: direction, amount: .fixed(amount), schedule: schedule,
                                 accountID: account.id, categoryID: category, matchText: match.isEmpty ? [name.lowercased()] : match)
        rule.toAccountID = to?.id
        rules.append(rule)

        // Only around where the search for the next payment begins: a calendar's holidays are worked out year by year.
        // From today, not the start: a first date moved off a holiday can come before the start.
        let from = max(today, start)
        let cal = BusinessCalendar(years: (from.year - 1)...(from.year + 2), settings: settings)
        let next = schedule.occurrences(from: today, through: from.adding(months: AssistantTools.nextLookMonths), calendar: cal).first
        let move = assistantMove(direction == .income ? amount : -amount, account.id, to: to?.id)
        let often = schedule.howOftenInWords
        var s = "Scheduled \(name): \(move), \(often) from \(start.medium)\(end.map { " until \($0.medium)" } ?? "")"
        s += category.map { ", under \(path(of: $0))." } ?? "."
        s += schedule.shiftInWords
        if let next {
            let why = next.movedReason.map { " (\($0.prefix(1).lowercased() + $0.dropFirst()))" } ?? ""
            s += " Next: \(next.actual.medium)\(why)."
        } else { s += " It has no dates left." }
        s += " Bank transactions with “\(rule.matchText.joined(separator: "” or “"))” in their description are matched to it "
            + "when they're imported."
        let short = { if case .twiceMonthly = recurrence { return "twice a month" }; return often }()
        return AssistantResult(text: s, banner: "scheduled \(name) (\(move), \(short)).")
    }

    /// The category a payment or income goes under: a path from get_finance_context, of the matching kind.
    private func assistantScheduleCategory(_ text: String?, income: Bool) throws -> UUID {
        guard let text else { throw AssistantError("It needs a `category`, a path from get_finance_context.") }
        guard let id = categoryID(fromText: text), let c = categories.first(where: { $0.id == id }) else {
            throw AssistantError("No category is called “\(text)”. Use a path from get_finance_context.")
        }
        if c.isIncome != income {
            throw AssistantError("\(path(of: id)) is \(c.isIncome ? "an income" : "a spending") category; " +
                                 (income ? "income needs an income category." : "for money coming in, give kind: income."))
        }
        return id
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
