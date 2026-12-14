import Foundation

// set_budget_plan: a category's monthly plan on the Budget ("plan $600 a month for groceries", "just this December,
// make gifts $300"), and where the Budget shows it. It does what the Budget's plan editor does (`setPlan`,
// `setBudgetKind`), behind the same switch as the other chores, with Undo in the banner.

extension AssistantTools {
    /// `showUnder`'s values: a part of the Budget screen, or `auto` for where Financy puts it.
    static let showUnderPlaces: [String: BudgetKind?] = ["dayToDay": .dayToDay, "setAside": .setAside, "fixed": .fixed, "auto": nil]
    static let showUnderOrder = ["dayToDay", "setAside", "fixed", "auto"]
    /// The farthest month after this one a plan can be set for: the long-range forecast still covers all of it, so the
    /// answer can say what the Budget shows then.
    static let farthestPlanMonths = longRangeMonths - 1

    nonisolated(unsafe) static let budgetPlanTool: [String: Any] = [
        "name": "set_budget_plan",
        "description": "Sets a spending category's plan on the app's Budget screen, as its plan editor does: an amount a month from "
            + "`month` on (the months before keep theirs), or with `onlyThisMonth` for that month alone. `showUnder` moves the category "
            + "to another part of the Budget. Give `amount`, `showUnder`, or both. `category` is a name or path from get_finance_context. "
            + "Refused for income categories, categories planned by pay, the mortgage or bills, and months that are closed or already "
            + "past. \(undoAndSwitch)",
        "inputSchema": ["type": "object", "required": ["category"],
                        "properties": [
                            "category": ["type": "string", "description": "e.g. \"Groceries\" or \"Food › Groceries\"."],
                            "amount": ["type": "number", "description": "Dollars a month, zero or more."],
                            "month": ["type": "string", "description": "yyyy-mm the plan starts (or is for, with onlyThisMonth). This "
                                + "month when left out."],
                            "onlyThisMonth": ["type": "boolean", "description": "true: the plan is for `month` alone. Default false: from "
                                + "`month` on."],
                            "showUnder": ["type": "string", "enum": showUnderOrder,
                                          "description": "Where the Budget shows it: dayToDay, setAside (saved for a little each month), "
                                              + "fixed (Bills and fixed), or auto (where Financy puts it)."]]]
    ]
}

extension AppData {
    mutating func assistantSetBudgetPlan(_ args: [String: Any], today: Day) throws -> AssistantResult {
        let asked = (args["category"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let id = categoryID(fromText: asked), let c = category(id) else {
            let want = asked.lowercased()
            let archived = categories.contains { $0.isArchived && ($0.name.lowercased() == want || path(of: $0.id).lowercased() == want) }
            throw AssistantError(archived
                ? "\(asked) is archived, so it has no plan. The user can bring it back in Settings › Categories. Nothing was changed."
                : "\"\(asked)\" isn't a category the app has. get_finance_context lists them; use the path when two share a name. "
                    + "Nothing was changed.")
        }
        let name = path(of: id)
        guard !c.isIncome else {
            throw AssistantError("\(name) is an income category. The Budget plans spending only. Nothing was changed.")
        }
        if let auto = autoPlan(of: id) {
            let by = switch auto {
            case .payroll: "what comes off the pay"
            case .mortgage: "the mortgage's payments"
            case .bills: "its bills"
            }
            throw AssistantError("\(name)'s plan comes from \(by), not a budget you set, so it can't be changed here. Nothing was changed.")
        }
        let amount = try AppData.optionalCents(args["amount"], "amount")
        if let amount, amount < 0 { throw AssistantError("`amount` should be zero or more. Nothing was changed.") }
        var place: BudgetKind?? = nil
        if let raw = args["showUnder"], !(raw is NSNull) {
            guard let s = raw as? String, let k = AssistantTools.showUnderPlaces[s] else {
                let places = AssistantTools.showUnderOrder.joined(separator: ", ")
                throw AssistantError("`showUnder` should be one of \(places). Nothing was changed.")
            }
            place = .some(k)
        }
        guard amount != nil || place != nil else {
            throw AssistantError("It needs an `amount`, a `showUnder`, or both. Nothing was changed.")
        }
        let month = try AppData.assistantBudgetMonth(args["month"], today: today, changing: true)
        let only = args["onlyThisMonth"] as? Bool == true
        // A month given is checked even when only `showUnder` is: it's refused the same way.
        if amount != nil || !(args["month"] == nil || args["month"] is NSNull) {
            guard month >= today.firstOfMonth else {
                throw AssistantError("\(month.monthYear) is over: a past month keeps the plan it had. Nothing was changed.")
            }
            guard !isClosed(month) else { throw AssistantError("\(month.monthYear) is closed on the Budget. Nothing was changed.") }
            guard AppData.monthsAhead(of: today, to: month) <= AssistantTools.farthestPlanMonths else {
                let last = today.firstOfMonth.adding(months: AssistantTools.farthestPlanMonths)
                throw AssistantError("`month` is past how far the forecast reaches: \(last.monthYear) is the last. Nothing was changed.")
            }
        }

        var done: [String] = [], banner: [String] = []
        let reads = settings.claudeReads == true
        if let k = place {
            if c.budgetKind == k {
                done.append(k.map { "\(name) is already under \($0.label)." } ?? "\(name) is already where Financy puts it.")
            } else {
                setBudgetKind(id, k)
                done.append(k.map { "Moved \(name) to \($0.label) on the Budget." }
                            ?? "\(name) is back where Financy puts it on the Budget.")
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
                // The plan as the Budget shows it: a fixed category shows at least its scheduled payments.
                let p = ProjectionEngine.project(self, today: today, months: AppData.monthsAhead(of: today, to: month) + 1)
                let b = BudgetEngine.month(self, projection: p, month: month)
                let node = b.allNodes.first { $0.id == id }
                let shown = node?.ownPlanned ?? planned(saved, in: month)
                let covered = budgetBook?.total(.plan(id), in: month) ?? 0
                let standing = only ? amount : standingPlan(saved, in: month.adding(months: 1))
                var s = "Planned \(Money.format(amount)) for \(name) \(scope)."
                s += only ? " The months around it keep their plans." : " The months before keep the plans they had."
                if !only {
                    let key = AppData.monthKey(month)
                    let own = (saved.monthPlans ?? [:]).keys.filter { $0 > key }.sorted()
                    if !own.isEmpty {
                        let keep = own.count == 1 ? "One later month keeps its" : "\(own.count) later months keep their"
                        s += " \(keep) own plan (\(own.prefix(6).joined(separator: ", ")))."
                    }
                }
                if shown != amount {
                    let why = covered != 0 && shown == planned(saved, in: month)
                        ? "covering overspending moved money into or out of it" : "its scheduled payments come to more"
                    s += reads ? " The Budget shows \(Money.format(shown)) for \(month.monthYear): \(why)."
                        : " The Budget shows a different amount for \(month.monthYear): \(why); get_budget shows it."
                }
                if standing != amount {
                    s += reads ? " Later months plan \(Money.format(standing)): covering this month changes what they keep."
                        : " Later months plan a different amount: covering this month changes what they keep; get_budget shows it."
                }
                // Only this month: the forecast's estimates for later months aren't the ones it works out now.
                if month == today.firstOfMonth, node?.kind == .dayToDay, let node,
                   let estimate = BudgetEngine.estimateStillSpent(self, projection: p, budget: b, today: today, category: id,
                                                                  from: node.ownPlanned, to: node.ownPlanned, onlyThisMonth: only) {
                    s += reads
                        ? " Cash flow still spends the \(Money.format(estimate))-a-month spending estimate until the plans add up to it."
                        : " Cash flow still spends the spending estimate until the plans add up to it."
                }
                let differs = shown != amount || standing != amount
                done.append(s)
                banner.append(differs ? "changed \(c.name)'s plan \(only ? "for" : "from") \(month.monthYear)"
                              : only ? "planned \(Money.format(amount)) for \(c.name) for \(month.monthYear)"
                              : "planned \(Money.format(amount)) a month for \(c.name) from \(month.monthYear)")
            }
        }
        guard !banner.isEmpty else { return AssistantResult(text: done.joined(separator: " ") + " Nothing changed.") }
        return AssistantResult(text: done.joined(separator: " "), banner: banner.joined(separator: " and ") + ".")
    }

    /// How many months after today's `month` is: 0 for this month, below 0 for one that's over.
    static func monthsAhead(of today: Day, to month: Day) -> Int { (month.year - today.year) * 12 + month.month - today.month }
}
