import Foundation

// get_spending: what the Where it went screen shows, for an assistant asked where the money went. Its figures come from
// the screen's own count (`WhereItWent`, `CategoryTrend`) and the Items screen's (`itemSpending`), and it changes nothing.

extension AssistantTools {
    /// The most payees, and the most items, get_spending lists. The rest are added up in `leftOut`. Categories are all
    /// listed, as get_budget lists them.
    public static let spendingRows = 50

    nonisolated(unsafe) static let getSpendingTool: [String: Any] = [
        "name": "get_spending",
        "description": "Where the money went, as the app's Where it went screen shows it, to answer \"where did my money go?\", \"what do I spend most on?\" or \"how much did I spend at that store?\". For a month, a year or a run of days: money in, money out and what was left over, spending by category (with the categories inside each), by payee and by catalogue item, and where money in came from, each largest first and set against an earlier period. For every account or just one. With `category`, also that category's spending month by month. It counts what's recorded, not what's expected (get_calendar and get_budget show that). \(needsSwitch)",
        "inputSchema": [
            "type": "object",
            "properties": [
                "month": ["type": "string", "description": "yyyy-mm. This month when no month, year or dates are given."],
                "year": ["type": "integer", "description": "A calendar year, e.g. 2026, instead of a month."],
                "from": ["type": "string", "description": "yyyy-mm-dd, the first day of a run of days, instead of a month or a year."],
                "through": ["type": "string", "description": "yyyy-mm-dd, the last day of the run, counted too. Today when left out."],
                "account": ["type": "string", "description": "One account or card, by name. Every account when left out."],
                "compareWith": ["type": "string", "enum": Comparison.allCases.map(\.rawValue),
                                "description": "What to set it against: previous (the month, the year or as many days just before; the default), yearEarlier (the same month or dates a year earlier; not for a year) or nothing."],
                "category": ["type": "string", "description": "A spending category, by name or path, to also get its last \(CategoryTrend.monthsShown) months."]
            ] as [String: Any]
        ] as [String: Any],
        "annotations": ["readOnlyHint": true]
    ]
}

extension AppData {
    func assistantSpending(_ args: [String: Any], today: Day) throws -> AssistantResult {
        let usd = AppData.dollars
        let period = try AppData.assistantSpendingPeriod(args, today: today)
        let how = try AppData.assistantComparison(args["compareWith"]) ?? .previous
        guard how != .yearEarlier || period.kind != .year else {
            throw AssistantError("A year is set against the year before: use `compareWith` previous, or leave it out.")
        }
        let other = how.period(for: period)
        let account = try AppData.assistantText(args["account"], "account").map { try assistantAccount($0) }
        let category = try assistantSpendingCategory(args["category"])

        let filter = AccountFilter(account?.id)
        let w = WhereItWent(self, period: period, comparedWith: other, accounts: filter)

        func total(_ amount: Cents, _ compared: Cents?) -> [String: Any] {
            var o: [String: Any] = ["amount": usd(amount)]
            if let compared { o["before"] = usd(compared); o["change"] = usd(amount - compared) }
            return o
        }
        func row(_ r: WhereItWent.Row, _ key: String) -> [String: Any] {
            var o = total(r.amount, r.compared)
            o[key] = r.name
            if !r.children.isEmpty { o["inside"] = r.children.map { row($0, key) } }
            return o
        }
        func describe(_ p: SpendingPeriod) -> [String: Any] {
            var o: [String: Any] = ["name": p.name, "from": p.first.description, "through": p.last.description, "days": p.days]
            if p.last > today { o["soFar"] = true }
            return o
        }

        let limit = AssistantTools.spendingRows
        let payees = w.payees(self, moneyIn: false)
        let items = itemSpending(in: period, accounts: filter)
        var out: [String: Any] = [
            "today": today.description, "period": describe(period), "account": account?.name ?? "every account",
            "moneyIn": total(w.moneyIn.amount, w.moneyIn.compared),
            "moneyOut": total(w.moneyOut.amount, w.moneyOut.compared),
            "leftOver": total(w.moneyIn.amount - w.moneyOut.amount, w.moneyIn.compared.flatMap { i in w.moneyOut.compared.map { i - $0 } }),
            "spendingByCategory": w.out.map { row($0, "category") },
            "spendingByPayee": payees.prefix(limit).map { row($0, "payee") },
            "spendingByItem": items.items.prefix(limit).map { i -> [String: Any] in
                var o: [String: Any] = ["item": item(i.itemID)?.name ?? "?", "amount": usd(i.spent), "timesBought": i.bought]
                if i.returned > 0 { o["timesReturned"] = i.returned }
                return o
            },
            "linesWithNoItem": usd(items.notInCatalogue),
            "moneyInByCategory": w.in.map { row($0, "category") },
            "accountsWithActivity": WhereItWent.accounts(self, in: [period] + (other.map { [$0] } ?? []), order: AccountGroup.allCases)
                .map(\.name)
        ]
        if let other { out["comparedWith"] = describe(other) }
        if let category { out["categoryByMonth"] = assistantTrend(category, w, today: today) }

        var notes = ["Only what's recorded is counted, so a stretch whose statements aren't in yet looks low. Moves between the person's own accounts, card payments included, aren't counted."]
        if other != nil {
            notes.append("`before` is the same figure for `comparedWith`, and `change` is `amount` less `before`.")
            if period.last > today && period.kind != .days {
                notes.append("\(period.name) isn't over, and it's set against the whole of \(other?.name ?? "the one before"), as on the screen.")
            }
        }
        notes.append("Money back, like a refund, comes off what was spent: a negative amount means more came back than went out.")
        if !items.items.isEmpty || items.notInCatalogue != 0 {
            notes.append("Items come from the lines on receipts and split transactions, before tax, so they don't add up to money out.")
        }
        var leftOut: [String: Any] = [:]
        if payees.count > limit {
            let rest = payees.dropFirst(limit)
            var o = total(rest.reduce(0) { $0 + $1.amount }, w.compared.map { _ in rest.reduce(0) { $0 + ($1.compared ?? 0) } })
            o["count"] = rest.count
            leftOut["payees"] = o
        }
        if items.items.count > limit {
            let rest = items.items.dropFirst(limit)
            leftOut["items"] = ["count": rest.count, "amount": usd(rest.reduce(0) { $0 + $1.spent })] as [String: Any]
        }
        if !leftOut.isEmpty {
            out["leftOut"] = leftOut
            notes.append("Only the \(limit) largest are listed by payee and by item. `leftOut` counts and adds up the rest; a shorter period or one account lists more of them.")
        }
        if w.out.isEmpty && w.in.isEmpty {
            notes.insert(transactions.isEmpty ? "No transactions are recorded yet. They come in with statements: the person drops the bank's file on the app, or an assistant adds one with add_statement."
                         : "Nothing is recorded for \(account?.name ?? "any account") in \(period.name)\(other.map { " or \($0.name)" } ?? "").", at: 0)
        }
        out["notes"] = notes
        return AssistantResult(text: AppData.json(out), looked: "where your money went")
    }

    /// The month, year or run of days asked for, one of them only: this month when there's none. One that's still to
    /// come is refused, as nothing is recorded in it.
    static func assistantSpendingPeriod(_ args: [String: Any], today: Day) throws -> SpendingPeriod {
        func given(_ key: String) -> Bool { args[key].map { !($0 is NSNull) } ?? false }
        let kinds = [given("month"), given("year"), given("from") || given("through")].filter { $0 }.count
        guard kinds <= 1 else { throw AssistantError("Give a `month`, a `year`, or `from` and `through`: only one of them.") }
        let period: SpendingPeriod
        if given("year") {
            period = SpendingPeriod(.year, containing: Day(try assistantYear(args["year"]), 1, 1))
        } else if given("from") || given("through") {
            guard let from = try assistantDay(args["from"], "from") else {
                throw AssistantError("`through` needs `from`, the first day to count.")
            }
            let through = try assistantDay(args["through"], "through")
            if let through, through < from { throw AssistantError("`through` (\(through)) is before `from` (\(from)).") }
            period = SpendingPeriod(from: from, through: through ?? max(from, today))
        } else {
            period = SpendingPeriod(.month, containing: try assistantBudgetMonth(args["month"], today: today))
        }
        guard period.first <= today else {
            throw AssistantError("\(period.name) hasn't come yet (today is \(today.medium)), and this shows what's recorded. get_calendar and get_budget show what's expected.")
        }
        return period
    }

    private static func assistantYear(_ value: Any?) throws -> Int {
        let year = (value as? String).flatMap { Int($0) }
            ?? (value as? NSNumber).flatMap { $0.isJSONBool ? nil : Int(exactly: $0.doubleValue) }
        guard let year, assistantYears.contains(year) else { throw AssistantError("`year` should be like 2026.") }
        return year
    }

    private static func assistantComparison(_ value: Any?) throws -> Comparison? {
        guard let text = try assistantText(value, "compareWith") else { return nil }
        guard let how = Comparison(rawValue: text) else {
            throw AssistantError("`compareWith` should be one of \(Comparison.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return how
    }

    /// The spending category asked about, an archived one too: it still has past spending.
    private func assistantSpendingCategory(_ value: Any?) throws -> Category? {
        guard let text = try AppData.assistantText(value, "category") else { return nil }
        guard let c = categoryID(fromText: text, orArchived: true).flatMap({ category($0) }) else {
            throw AssistantError("`category` “\(text)” isn't a category the app has. get_finance_context lists them; use the path when two share a name.")
        }
        guard !c.isIncome else {
            throw AssistantError("“\(path(of: c.id))” is an income category, and `category` is for spending. Money in is in `moneyInByCategory`.")
        }
        return c
    }

    /// The months the screen's chart shows for a category, with everything inside it.
    private func assistantTrend(_ c: Category, _ w: WhereItWent, today: Day) -> [String: Any] {
        let t = CategoryTrend(self, categories: CategoryTrend.categories(under: c.id, in: self), endingIn: w.period.last, today: today,
                              accounts: w.accounts)
        var o: [String: Any] = ["category": path(of: c.id), "months": t.months.map { m -> [String: Any] in
            var x: [String: Any] = ["month": AppData.monthKey(m.month), "amount": AppData.dollars(m.spent)]
            if m.isUnfinished { x["soFar"] = true }
            return x
        }]
        if let a = t.average { o["averageOfFinishedMonths"] = AppData.dollars(a) }
        if let y = t.yearEarlier { o["sameMonthAYearEarlier"] = ["month": AppData.monthKey(y.month), "amount": AppData.dollars(y.spent)] as [String: Any] }
        return o
    }
}
