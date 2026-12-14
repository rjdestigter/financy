import Foundation

// set_budget_plan: a category's monthly plan on the Budget ("plan $600 a month for groceries", "just this December,
// make gifts $300"), and where the Budget shows it. It does what the Budget's plan editor does (`setPlan`,
// `setBudgetKind`), behind the same switch as the other chores, with Undo in the banner.

extension AssistantTools {
    /// `showUnder`'s values: a part of the Budget screen, or `auto` for where Financy puts it.
    static let showUnderPlaces: [String: BudgetKind?] = ["dayToDay": .dayToDay, "setAside": .setAside, "fixed": .fixed, "auto": nil]
    static let showUnderOrder = ["dayToDay", "setAside", "fixed", "auto"]

    nonisolated(unsafe) static let budgetPlanTool: [String: Any] = [
        "name": "set_budget_plan",
        "description": "Sets a spending category's plan on the app's Budget screen, as its plan editor does: an amount a month from `month` on (the months before keep theirs), or with `onlyThisMonth` for that month alone. `showUnder` moves the category to another part of the Budget. Give `amount`, `showUnder`, or both. `category` is a name or path from get_finance_context. Refused for income categories, categories planned by pay, the mortgage or bills, and months that are closed or already past. \(undoAndSwitch)",
        "inputSchema": ["type": "object", "required": ["category"],
                        "properties": [
                            "category": ["type": "string", "description": "e.g. \"Groceries\" or \"Food › Groceries\"."],
                            "amount": ["type": "number", "description": "Dollars a month, zero or more."],
                            "month": ["type": "string", "description": "yyyy-mm the plan starts (or is for, with onlyThisMonth). This month when left out."],
                            "onlyThisMonth": ["type": "boolean", "description": "true: the plan is for `month` alone. Default false: from `month` on."],
                            "showUnder": ["type": "string", "enum": showUnderOrder,
                                          "description": "Where the Budget shows it: dayToDay, setAside (saved for a little each month), fixed (Bills and fixed), or auto (where Financy puts it)."]]]
    ]
}

extension AppData {
    mutating func assistantSetBudgetPlan(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        let asked = (args["category"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let id = categoryID(fromText: asked), let c = category(id) else {
            let archived = categories.contains { $0.isArchived && ($0.name.lowercased() == asked.lowercased() || path(of: $0.id).lowercased() == asked.lowercased()) }
            throw AssistantError(archived ? "\(asked) is archived, so it has no plan. The user can bring it back in Settings › Categories. Nothing was changed."
                                 : "\"\(asked)\" isn't a category the app has. get_finance_context lists them; use the path when two share a name. Nothing was changed.")
        }
        let name = path(of: id)
        guard !c.isIncome else { throw AssistantError("\(name) is an income category. The Budget plans spending only. Nothing was changed.") }
        if let auto = autoPlan(of: id) {
            let by = switch auto { case .payroll: "what comes off the pay"; case .mortgage: "the mortgage's payments"; case .bills: "its bills" }
            throw AssistantError("\(name)'s plan comes from \(by), not a budget you set, so it can't be changed here. Nothing was changed.")
        }
        let amount = try AppData.optionalCents(args["amount"], "amount")
        if let amount, amount < 0 { throw AssistantError("`amount` should be zero or more. Nothing was changed.") }
        var place: BudgetKind?? = nil
        if let raw = args["showUnder"], !(raw is NSNull) {
            guard let s = raw as? String, let k = AssistantTools.showUnderPlaces[s] else {
                throw AssistantError("`showUnder` should be one of \(AssistantTools.showUnderOrder.joined(separator: ", ")). Nothing was changed.")
            }
            place = .some(k)
        }
        guard amount != nil || place != nil else { throw AssistantError("It needs an `amount`, a `showUnder`, or both. Nothing was changed.") }
        let month: Day
        do { month = try AppData.assistantMonth(args["month"], today: today) } catch {
            throw AssistantError("\(error.localizedDescription) Nothing was changed.")
        }
        let only = args["onlyThisMonth"] as? Bool == true
        if amount != nil {
            guard month >= today.firstOfMonth else {
                throw AssistantError("\(month.monthYear) is over: a past month keeps the plan it had. Nothing was changed.")
            }
            guard !isClosed(month) else { throw AssistantError("\(month.monthYear) is closed on the Budget. Nothing was changed.") }
            guard today.firstOfMonth.days(until: month) <= AssistantTools.farthestStartYears * 366 else {
                throw AssistantError("`month` is more than \(AssistantTools.farthestStartYears) years ahead. Nothing was changed.")
            }
        }

        var done: [String] = [], banner: [String] = []
        if let k = place {
            if c.budgetKind == k {
                done.append(k.map { "\(name) is already under \($0.label)." } ?? "\(name) is already where Financy puts it.")
            } else {
                setBudgetKind(id, k)
                done.append(k.map { "Moved \(name) to \($0.label) on the Budget." } ?? "\(name) is back where Financy puts it on the Budget.")
                banner.append(k.map { "moved \(c.name) to \($0.label)" } ?? "put \(c.name) back where Financy puts it")
            }
        }
        if let amount {
            // What the screen would say, worked out before the change: the plans it's held against are this month's.
            let p = f.covering(month.lastOfMonth)
            let before = BudgetEngine.month(self, projection: p, month: month)
            let node = before.allNodes.first { $0.id == id }
            // `showUnder` has moved it already, so this is where it shows after the change.
            let estimate = node?.kind == .dayToDay
                ? BudgetEngine.estimateStillSpent(self, projection: p, budget: before, today: today, category: id,
                                                  from: node?.ownPlanned ?? 0, to: amount, onlyThisMonth: only)
                : nil
            let was = categories
            setPlan(id, to: amount, month: month, onlyThisMonth: only)
            let now = planned(category(id)!, in: month)
            let scope = only ? "for \(month.monthYear) only" : "a month from \(month.monthYear) on"
            if categories == was {
                done.append("\(name) already has \(Money.format(amount)) planned for \(month.monthYear).")
            } else {
                var s = "Planned \(Money.format(amount)) for \(name) \(scope)."
                s += only ? " The months around it keep their plans." : " The months before keep the plans they had."
                if !only {
                    let key = AppData.monthKey(month)
                    let own = (category(id)?.monthPlans ?? [:]).keys.filter { $0 > key }.sorted()
                    if !own.isEmpty { s += " \(own.count == 1 ? "One later month keeps its" : "\(own.count) later months keep their") own plan (\(own.prefix(6).joined(separator: ", ")))." }
                }
                if now != amount {
                    // Covering moved more into it this month than the plan: it stays on top.
                    s += settings.claudeReads == true
                        ? " Covering overspending moved \(Money.format(now)) into it for \(month.monthYear), so that month's plan is \(Money.format(now))."
                        : " Covering overspending moved more than that into it for \(month.monthYear), and that stays on top."
                }
                if let estimate {
                    s += settings.claudeReads == true
                        ? " Cash flow still spends the \(Money.format(estimate))-a-month spending estimate until the plans add up to it."
                        : " Cash flow still spends the spending estimate until the plans add up to it."
                }
                done.append(s)
                banner.append(only ? "planned \(Money.format(amount)) for \(c.name) for \(month.monthYear)"
                              : "planned \(Money.format(amount)) a month for \(c.name) from \(month.monthYear)")
            }
        }
        guard !banner.isEmpty else { return AssistantResult(text: done.joined(separator: " ") + " Nothing changed.") }
        return AssistantResult(text: done.joined(separator: " "), banner: banner.joined(separator: " and ") + ".")
    }
}
