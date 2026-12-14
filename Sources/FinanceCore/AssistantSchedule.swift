import Foundation

// add_scheduled_item: a repeating payment or income the person asks for by name ("add car insurance, $612 a year from
// chequing on 15 Sep"), without a bill to set a biller up from or statements to find it in. It makes the same
// scheduled item the app's Scheduled screen makes, behind the same switch as the other chores, with Undo in the banner.

extension AssistantTools {
    /// How far from today a first payment an assistant gives may be, either way: further is a mistake, and a calendar
    /// that far off would take a long time to work out.
    static let farthestStartYears = 50

    /// How often an item added by add_scheduled_item can repeat.
    static let scheduleFrequencies: [HowOften] = [.weekly, .biweekly, .monthly, .quarterly, .semiannual, .yearly]

    nonisolated(unsafe) static let scheduleTool: [String: Any] = [
        "name": "add_scheduled_item",
        "description": "Adds a repeating scheduled payment or income to the app's Scheduled list, for something the person names that no bill or statement sets up (insurance paid once a year, a gym membership, rent): it shows in the forecast on each date, and a bank transaction with matchText in its description is matched to it when it's imported. A bill whose lines should be tracked is better set up with set_up_biller. `account` and `category` are names from get_finance_context. Refused when an item with that name is already scheduled. \(undoAndSwitch)",
        "inputSchema": ["type": "object", "required": ["name", "amount", "account", "category", "frequency", "startDate"],
                        "properties": [
                            "name": ["type": "string", "description": "What to call it, e.g. \"Car insurance\""],
                            "amount": ["type": "number", "description": "Dollars each time, positive."],
                            "kind": ["type": "string", "enum": ["payment", "income"], "description": "Money going out (the default) or coming in."],
                            "account": ["type": "string", "description": "The account it's paid from or into, by name."],
                            "category": ["type": "string", "description": "A category path, e.g. \"Irregular › Insurance\"; an income category for income."],
                            "frequency": ["type": "string", "enum": scheduleFrequencies.map(\.rawValue),
                                          "description": "How often. biweekly is every two weeks; semiannual twice a year."],
                            "startDate": ["type": "string", "description": "yyyy-mm-dd of the first one. It repeats on that weekday (weekly, biweekly) or day of the month."],
                            "endDate": ["type": "string", "description": "yyyy-mm-dd after which it stops. Leave out if it carries on."],
                            "matchText": ["type": "array", "items": ["type": "string"],
                                          "description": "Words in the bank statement's description that mark it, e.g. [\"prairie shield\"]. Defaults to the name."]]]
    ]
}

extension AppData {
    mutating func assistantAddScheduledItem(_ args: [String: Any], today: Day) throws -> AssistantResult {
        func text(_ k: String) -> String? {
            (args[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        guard let name = text("name") else { throw AssistantError("It needs a `name`. Nothing was changed.") }
        if let same = rules.first(where: { Catalog.key($0.name) == Catalog.key(name) }) {
            throw AssistantError("An item called \(same.name) is already scheduled. Give this one another name, or change that one in the app. Nothing was changed.")
        }
        guard let amount = AppData.cents(args["amount"]), amount > 0 else {
            throw AssistantError("`amount` should be dollars each time, more than zero. Nothing was changed.")
        }
        let income: Bool
        switch text("kind")?.lowercased() {
        case nil, "payment": income = false
        case "income": income = true
        default: throw AssistantError("`kind` should be payment or income. Nothing was changed.")
        }
        let account = try assistantAccount(args["account"])
        guard let categoryText = text("category") else { throw AssistantError("It needs a `category`, a path from get_finance_context. Nothing was changed.") }
        guard let category = categoryID(fromText: categoryText), let c = categories.first(where: { $0.id == category }) else {
            throw AssistantError("No category is called “\(categoryText)”. Use a path from get_finance_context. Nothing was changed.")
        }
        if c.isIncome != income {
            throw AssistantError("\(path(of: category)) is \(c.isIncome ? "an income" : "a spending") category; " +
                                 (income ? "income needs an income category." : "for money coming in, give kind: income.") + " Nothing was changed.")
        }
        guard let how = text("frequency").flatMap({ HowOften(rawValue: $0.lowercased()) }), AssistantTools.scheduleFrequencies.contains(how) else {
            throw AssistantError("`frequency` should be \(HowOften.list(AssistantTools.scheduleFrequencies)). Nothing was changed.")
        }
        guard let start = try AppData.assistantDay(args["startDate"], "startDate") else {
            throw AssistantError("It needs `startDate`, yyyy-mm-dd of the first one. Nothing was changed.")
        }
        guard abs(today.days(until: start)) <= AssistantTools.farthestStartYears * 366 else {
            throw AssistantError("`startDate` is more than \(AssistantTools.farthestStartYears) years from today. Nothing was changed.")
        }
        let end = try AppData.assistantDay(args["endDate"], "endDate")
        if let end, end < start { throw AssistantError("`endDate` is before `startDate`. Nothing was changed.") }
        let match = (args["matchText"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }

        let rule = RecurringRule(name: name, direction: income ? .income : .expense, amount: .fixed(amount),
                                 schedule: Schedule(how.recurrence(from: start), start: start, end: end.map { .on($0) } ?? .never),
                                 accountID: account.id, categoryID: category, matchText: match.isEmpty ? [name.lowercased()] : match)
        rules.append(rule)

        // Only around where the search for the next payment begins: a calendar's holidays are worked out year by year.
        let from = max(today, start)
        let cal = BusinessCalendar(years: (from.year - 1)...(from.year + 2), settings: settings)
        let next = rule.nextPayment(onOrAfter: from, calendar: cal)
        let move = assistantMove(income ? amount : -amount, account.id)
        let often: String = switch how {
        case .weekly: "every week"
        case .biweekly: "every two weeks"
        case .monthly: "monthly"
        case .quarterly: "quarterly"
        case .semiannual: "twice a year"
        case .yearly: "yearly"
        }
        var s = "Scheduled \(name): \(move), \(often) from \(start.medium)\(end.map { " until \($0.medium)" } ?? ""), under \(path(of: category))."
        if let next { s += " Next: \(next.actual.medium)." } else { s += " It has no dates left." }
        s += " Bank transactions with “\(rule.matchText.joined(separator: "” or “"))” in their description are matched to it when they're imported."
        return AssistantResult(text: s, banner: "scheduled \(name) (\(move), \(often)).")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
