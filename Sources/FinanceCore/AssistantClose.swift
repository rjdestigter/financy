import Foundation

// close_budget_month: decides where a finished month's leftover goes, or what covers its overspending, as the Budget
// screen's Close sheet does (`closeChoices`, `AppData.closeMonth`). The app works the amount out; the assistant never sends it.

extension AssistantTools {
    nonisolated(unsafe) static let closeTool: [String: Any] = [
        "name": "close_budget_month",
        "description": "Closes a finished month on the Budget, like its Close button: what was left under plan goes to a set-aside pot, next month's Cushion or next month's day-to-day money; overspending is covered from the Cushion or the day-to-day money. The app works out the amount. \"Next month\" is the first month after it that isn't closed. Without `to`, nothing changes and the answer lists the choices. \(undoAndSwitch)",
        "inputSchema": ["type": "object",
                        "properties": [
                            "month": ["type": "string", "description": "yyyy-mm. Leave out for last month."],
                            "to": ["type": "string", "description": "nextMonth, or a choice's name as the answer without `to` lists it, e.g. a pot's name or \"Cushion\"."]]]
    ]
}

extension AppData {
    mutating func assistantCloseMonth(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        do { return try closeMonth(args, f, today: today) } catch let e as AssistantError { throw e.nothingChanged }
    }

    /// A month as yyyy-mm, or last month when it's left out.
    static func assistantMonth(_ value: Any?, today: Day) throws -> Day {
        guard let value, !(value is NSNull) else { return today.firstOfMonth.adding(months: -1) }
        let parts = (value as? String)?.split(separator: "-") ?? []
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2, let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) else {
            throw AssistantError("`month` should be like 2026-11.")
        }
        return Day(y, m, 1)
    }

    private mutating func closeMonth(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        let month = try AppData.assistantMonth(args["month"], today: today)
        let to = try AppData.assistantText(args["to"], "to")
        guard month < today.firstOfMonth else {
            throw AssistantError("\(month.monthNameYear) isn't over yet; a month can be closed once it's finished.")
        }
        if let closed = budgetBook?.closing(month) {
            throw AssistantError("\(month.monthNameYear) is already closed (\(closed.destination)). The user can undo a close from the app's banner while it's up.")
        }
        let left = BudgetEngine.month(self, projection: f.near, month: month).left
        guard left != 0 else { throw AssistantError("\(month.monthNameYear) finished on plan: there's nothing to move.") }
        let reads = settings.claudeReads == true
        let how = left > 0 ? "under plan" : "over plan"
        let amount = reads ? " \(Money.format(abs(left)))" : ""
        let choices = closeChoices(month: month, left: left, projection: f.near, today: today)
        let names = choices.map { $0.kind == .nextMonth ? "nextMonth (\($0.name))" : $0.name }.joined(separator: "; ")
        guard let raw = to?.lowercased() else {
            throw AssistantError("\(month.monthNameYear) finished\(amount) \(how). Say where it goes with `to`: \(names).")
        }
        let pick = choices.first { c in
            switch c.kind {
            case .nextMonth: ["nextmonth", "next month", c.name.lowercased()].contains(raw)
            case .cushion: [Category.cushionName.lowercased(), c.name.lowercased()].contains(raw)
            case .pot: c.name.lowercased() == raw
            }
        }
        guard let pick else {
            let pot = left < 0 && BudgetEngine.pots(self, projection: f.near, month: today.firstOfMonth).contains { $0.category.name.lowercased() == raw }
            throw AssistantError((pot ? "A pot can't cover overspending. " : "“\(to ?? "")” isn't one of the choices. ") + "The choices: \(names).")
        }
        closeMonth(month, leftover: left, to: pick.destination, label: pick.name)
        let name = "\(month.monthNameYear)"
        let what = reads ? "the\(amount)" : "what"
        let text = left > 0 ? "Closed \(name): \(what) \(reads ? "" : "was ")left under plan went to \(pick.name)."
                            : "Closed \(name): \(pick.name) covers \(what) it went over plan."
        let banner = left > 0 ? "closed \(month.monthName): \(Money.format(left)) went to \(pick.name)."
                              : "closed \(month.monthName): \(pick.name) covers \(Money.format(-left))."
        return AssistantResult(text: text + " It now ends on plan.", banner: banner)
    }
}
