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
    mutating func assistantSetBudgetPlan(_ args: [String: Any], today: Day) throws -> AssistantResult {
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
        // A month given is checked even when only `showUnder` is: it's refused the same way.
        if amount != nil || !(args["month"] == nil || args["month"] is NSNull) {
            guard month >= today.firstOfMonth else {
                throw AssistantError("\(month.monthYear) is over: a past month keeps the plan it had. Nothing was changed.")
            }
            guard !isClosed(month) else { throw AssistantError("\(month.monthYear) is closed on the Budget. Nothing was changed.") }
            guard today.firstOfMonth.days(until: month) <= AssistantTools.farthestStartYears * 366 else {
                throw AssistantError("`month` is more than \(AssistantTools.farthestStartYears) years ahead. Nothing was changed.")
            }
        }

        var done: [String] = [], banner: [String] = []
        let reads = settings.claudeReads == true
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
            let was = categories
            setPlan(id, to: amount, month: month, onlyThisMonth: only)
            // A plan can keep a category day to day (`keepDayToDay`); a place asked for in the same call stays.
            if let k = place { setBudgetKind(id, k) }
            let scope = only ? "for \(month.monthYear) only" : "a month from \(month.monthYear) on"
            if categories == was {
                done.append("\(name)'s plan \(scope) is already set that way.")
            } else {
                let saved = category(id)!
                let thisMonth = planned(saved, in: month)
                let standing = only ? amount : standingPlan(saved, in: month.adding(months: 1))
                var s = "Planned \(Money.format(amount)) for \(name) \(scope)."
                s += only ? " The months around it keep their plans." : " The months before keep the plans they had."
                if !only {
                    let key = AppData.monthKey(month)
                    let own = (saved.monthPlans ?? [:]).keys.filter { $0 > key }.sorted()
                    if !own.isEmpty { s += " \(own.count == 1 ? "One later month keeps its" : "\(own.count) later months keep their") own plan (\(own.prefix(6).joined(separator: ", ")))." }
                }
                let differs = thisMonth != amount || standing != amount
                if differs {
                    // Covering overspending moved money into or out of the month, which the plan is set around.
                    s += reads
                        ? " With what covering moved, \(month.monthYear)'s plan is \(Money.format(thisMonth))\(standing != amount ? " and later months plan \(Money.format(standing))" : "")."
                        : " Covering moved money into or out of it for \(month.monthYear), so \(standing != amount ? "that month and the months after" : "that month") plan a different amount; get_budget shows it."
                }
                if let estimate = estimateStillSpent(after: id, month: month, onlyThisMonth: only, today: today) {
                    s += reads
                        ? " Cash flow still spends the \(Money.format(estimate))-a-month spending estimate until the plans add up to it."
                        : " Cash flow still spends the spending estimate until the plans add up to it."
                }
                done.append(s)
                banner.append(differs ? "changed \(c.name)'s plan \(only ? "for" : "from") \(month.monthYear)"
                              : only ? "planned \(Money.format(amount)) for \(c.name) for \(month.monthYear)"
                              : "planned \(Money.format(amount)) a month for \(c.name) from \(month.monthYear)")
            }
        }
        guard !banner.isEmpty else { return AssistantResult(text: done.joined(separator: " ") + " Nothing changed.") }
        return AssistantResult(text: done.joined(separator: " "), banner: banner.joined(separator: " and ") + ".")
    }

    /// The spending estimate Cash flow still spends with the plans as they now are, for a day-to-day category:
    /// worked out after the change, so a category just moved, or a plan held up by covering, counts as it ends up.
    func estimateStillSpent(after category: UUID, month: Day, onlyThisMonth: Bool, today: Day) -> Cents? {
        let months = (month.year - today.year) * 12 + month.month - today.month + 1
        let p = ProjectionEngine.project(self, today: today, months: min(max(months, 1), AssistantTools.longRangeMonths))
        let b = BudgetEngine.month(self, projection: p, month: month)
        guard let node = b.allNodes.first(where: { $0.id == category }), node.kind == .dayToDay else { return nil }
        return BudgetEngine.estimateStillSpent(self, projection: p, budget: b, today: today, category: category,
                                               from: node.ownPlanned, to: node.ownPlanned, onlyThisMonth: onlyThisMonth)
    }
}
