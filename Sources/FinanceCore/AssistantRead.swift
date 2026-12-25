import Foundation

// The reading tools: what an AI assistant can see of your money once you've allowed it (Settings → AI assistants,
// `Settings.claudeReads`). They answer from the app's own forecast and the same engines as its screens (Overview,
// Calendar, Budget), so the assistant's figures are the ones you see. They change nothing.

/// The forecasts the reading tools answer from.
public struct AssistantForecast {
    /// The app's usual forecast (a year or so).
    public var near: Projection
    /// The long one, worked out only when a question reaches past the usual one.
    public var far: () -> Projection
    /// The forecast the Retirement screen reads a plan from, in a scenario: the app's own, so it's worked out once.
    public var retirement: ((RetirementPlan, RateScenario) -> Projection)?

    public init(near: Projection, far: @escaping () -> Projection, retirement: ((RetirementPlan, RateScenario) -> Projection)? = nil) {
        self.near = near; self.far = far; self.retirement = retirement
    }

    func covering(_ day: Day) -> Projection { day <= near.through ? near : far() }
}

extension AssistantTools {
    /// Tools that show an assistant balances, transactions, the budget, the retirement plan, investments, the
    /// mortgage, pay, spending or bills. Refused unless `Settings.claudeReads` is on.
    public static let reading: Set<String> = ["get_balances", "get_calendar", "get_budget", "get_transaction", "get_retirement",
                                              "get_investments", "get_mortgage", "get_pay", "get_spending", "get_bills"]

    /// Where the two switches are, as the refusals and the app's Settings name it.
    public static let settingsSection = SettingsGroup.assistants.title
    public static let readingSwitch = "Let assistants see balances, transactions and the budget"
    /// Where the first-run setup offers the same two switches, on its assistant screen and in "Make it sharper".
    public static let allowHeading = "What your assistant may do"
    /// Where the person finds the switches now: on the setup's screens while it's open (Settings can't be reached
    /// until it's finished), otherwise in Settings.
    static func whereSwitches(_ settings: Settings) -> String {
        settings.setupPending == true
            ? "on Financy's setup screen, under “\(allowHeading)” (the setup is still open, so Settings can't be reached yet)"
            : "in the Financy app, under Settings → \(settingsSection)"
    }
    static func readingOff(_ settings: Settings) -> String {
        "Reading is turned off, so nothing was shown. To allow it, the user turns on \"\(readingSwitch)\" \(whereSwitches(settings))."
    }
    static let needsSwitch = "Works only when the user has turned on \"\(readingSwitch)\" in the app; otherwise it says so, and where the switch is, and Financy asks the user in its own window whether to turn it on."

    /// The most days get_calendar gives at once.
    public static let calendarDays = 93
    /// How far the long forecast reaches, in months.
    public static let longRangeMonths = 240

    nonisolated(unsafe) static let readingTools: [[String: Any]] = [
        ["name": "get_balances",
         "description": "Every account's balance today (a debt is negative, with `owed` as the positive figure), cash on hand, what's owed on cards and net worth. For each chequing, savings and cash account: its alert, its lowest point in the app's look-ahead window and whether that's below the alert or below zero. \(needsSwitch)",
         "inputSchema": ["type": "object", "properties": [String: Any]()],
         "annotations": ["readOnlyHint": true]],
        ["name": "get_calendar",
         "description": "A day, a week or any stretch up to \(calendarDays) days, past or future, as the app's Calendar screen shows it: each account's balance going in and coming out, everything recorded or expected in between (its id for the tools that act on one, account, amount, category, and whether it's an estimate, late or skipped), money in and out, spending by category, cash at the end of each day, and any day a cash account drops below its alert. Days after today come from the app's forecast, up to 20 years out. Use it for \"what's going out next week?\" or \"what will chequing be on the 15th?\". \(needsSwitch)",
         "inputSchema": ["type": "object",
                         "properties": [
                            "from": ["type": "string", "description": "yyyy-mm-dd, the first day. Today when left out."],
                            "through": ["type": "string", "description": "yyyy-mm-dd, the last day. The same day as `from` when left out."]]],
         "annotations": ["readOnlyHint": true]],
        ["name": "get_budget",
         "description": "A month's budget as the app's Budget screen shows it: what's coming in, less bills and fixed costs and what's set aside (savings transfers and pots for irregular costs), is yours to spend day to day; how much of that is left, how spending is pacing, and for each category what's planned, spent so far, still to come this month (scheduled bills and payments) and left. Bills paid once a quarter, half year or year are listed in termBills with their next due date, full amount, and that amount spread over the months of the term (monthlySetAside); the forecast takes the full amount on the due date. \(needsSwitch)",
         "inputSchema": ["type": "object",
                         "properties": ["month": ["type": "string", "description": "yyyy-mm. This month when left out."]]],
         "annotations": ["readOnlyHint": true]],
        retirementTool,
        investmentsTool,
        getMortgageTool,
        getPayTool,
        getSpendingTool,
        getBillsTool
    ]
}

extension AppData {
    static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    func requireReading() throws {
        guard settings.allows(.reading) else { throw AssistantSwitchOff(which: .reading, message: AssistantTools.readingOff(settings)) }
    }

    /// The forecasts worked out here, for when the app doesn't hand over its own.
    func assistantForecast(today: Day) -> AssistantForecast {
        let data = self
        return AssistantForecast(near: ProjectionEngine.project(self, today: today),
                                 far: { ProjectionEngine.project(data, today: today, months: AssistantTools.longRangeMonths) })
    }

    static func assistantDay(_ value: Any?, _ field: String) throws -> Day? {
        guard let value, !(value is NSNull) else { return nil }
        guard let s = value as? String, let d = Day(iso: s), (1...12).contains(d.month), (1...Day.daysIn(d.year, d.month)).contains(d.day),
              d.description == s else {
            throw AssistantError("`\(field)` should be a date like 2026-12-15.")
        }
        return d
    }

    /// The years a `month` or `year` argument can be in: anything else is a slip.
    static let assistantYears = 1900...2200

    /// A `month` argument, yyyy-mm, as its first day: this month when it's left out. A tool that changes something
    /// (`changing`) takes exactly yyyy-mm, and its refusal says nothing was changed.
    static func assistantBudgetMonth(_ value: Any?, today: Day, changing: Bool = false) throws -> Day {
        guard let value, !(value is NSNull) else { return today.firstOfMonth }
        let text = value as? String ?? ""
        let parts = text.split(separator: "-").compactMap { Int($0) }
        let exact = text.count == 7 && text.split(separator: "-").map(\.count) == [4, 2]
        guard parts.count >= 2, assistantYears.contains(parts[0]), (1...12).contains(parts[1]), exact || !changing else {
            throw AssistantError("`month` should be like 2026-12." + (changing ? " Nothing was changed." : ""))
        }
        return Day(parts[0], parts[1], 1)
    }

    // MARK: Balances

    func assistantBalances(_ f: AssistantForecast, today: Day) -> AssistantResult {
        let p = f.near
        let window = settings.lookAheadDays
        let list: [[String: Any]] = accounts.map { a in
            let bal = balanceToday(a, p, today: today)
            var o: [String: Any] = ["name": a.name, "kind": a.kind.label, "balance": AppData.dollars(bal)]
            if a.kind.isDebt { o["owed"] = AppData.dollars(max(-bal, 0)) }
            if a.kind.isValuedByHand { o["valueAsOf"] = a.balanceDate.description }
            if a.kind.isCash {
                o["countedInCashOnHand"] = a.includeInCash
                if let alert = a.lowBalanceAlert, alert > 0 { o["alert"] = AppData.dollars(alert) }
                if let low = p.lowPoint(a.id, within: window, alert: a.lowBalanceAlert) {
                    o["lowestInLookAhead"] = ["date": low.day.description, "balance": AppData.dollars(low.balance),
                                              "belowAlert": low.isBelowAlert, "belowZero": low.balance < 0] as [String: Any]
                }
                if let neg = p.firstDay(a.id, below: 0), neg.day > today { o["firstDayBelowZero"] = neg.day.description }
            }
            return o
        }
        let text = AppData.json([
            "today": today.description,
            "accounts": list,
            "cashOnHand": AppData.dollars(cashOnHand(p, today: today)),
            "owedOnCards": AppData.dollars(cardsOwed(p, today: today)),
            "netWorth": AppData.dollars(netWorth(p, today: today)),
            "lookAheadDays": window,
            "forecastRates": p.scenario.rawValue
        ] as [String: Any])
        return AssistantResult(text: text, looked: "your balances")
    }

    // MARK: A day, a week or a stretch

    func assistantCalendar(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        let from = try AppData.assistantDay(args["from"], "from") ?? today
        let through = try AppData.assistantDay(args["through"], "through") ?? from
        guard through >= from else { throw AssistantError("`through` (\(through)) is before `from` (\(from)).") }
        let count = from.days(until: through) + 1
        guard count <= AssistantTools.calendarDays else {
            throw AssistantError("That's \(count) days. Ask for \(AssistantTools.calendarDays) or fewer at a time.")
        }
        let p = f.covering(through)
        let s = SnapshotEngine.snapshot(self, p, from: from, through: through)
        func name(_ id: UUID?) -> String { account(id)?.name ?? "?" }
        func weekday(_ d: Day) -> String { AppData.weekdays[d.weekday - 1] }

        let balances: [[String: Any]] = s.balances.compactMap { b in
            guard let a = account(b.accountID) else { return nil }
            var o: [String: Any] = ["account": a.name, "kind": a.kind.label]
            if let v = b.opening { o["start"] = AppData.dollars(v) }
            if let v = b.closing { o["end"] = AppData.dollars(v) }
            if let v = b.change { o["change"] = AppData.dollars(v) }
            if b.opening == nil || b.closing == nil { o["unknown"] = true }
            if b.approximate { o["approximate"] = true }
            return o
        }
        let movements: [[String: Any]] = s.entries.map { e in
            var o: [String: Any] = ["id": e.id, "date": e.date.description, "weekday": weekday(e.date), "name": e.name,
                                    "account": name(e.accountID), "amount": AppData.dollars(e.amount)]
            o["status"] = switch e.kind { case .recorded: "recorded"; case .expected: "expected"; case .skipped: "skipped" }
            if !e.detail.isEmpty { o["detail"] = e.detail }
            if let to = e.toAccountID { o["toAccount"] = name(to) }
            if e.isTransfer { o["betweenOwnAccounts"] = true }
            if e.isGrowth { o["growth"] = true }
            if e.isPay { o["pay"] = true }
            if e.isEstimate { o["estimate"] = true }
            if e.isLate { o["late"] = true }
            // Lines filed under one category are one figure; under several, a split with a figure for each.
            var filed: [(id: UUID, amount: Cents)] = []
            for a in e.allocations {
                guard let c = a.categoryID else { continue }
                if let i = filed.firstIndex(where: { $0.id == c }) { filed[i].amount += a.amount } else { filed.append((c, a.amount)) }
            }
            if filed.count > 1 {
                o["split"] = filed.map { ["category": path(of: $0.id), "amount": AppData.dollars($0.amount)] as [String: Any] }
            } else if let c = e.categoryID ?? filed.first?.id {
                o["category"] = path(of: c)
            }
            return o
        }
        var out: [String: Any] = [
            "from": from.description, "through": through.description, "today": today.description,
            "fromWeekday": weekday(from),
            "when": s.isPast ? "past" : s.isFuture ? "future" : "includes today",
            "moneyIn": AppData.dollars(s.moneyIn), "moneyOut": AppData.dollars(s.moneyOut), "net": AppData.dollars(s.net),
            "balances": balances,
            "movements": movements,
            "spending": s.spending.map { ["category": $0.group, "amount": AppData.dollars($0.amount)] as [String: Any] },
            "lowPoints": s.lows.map { l -> [String: Any] in
                var o: [String: Any] = ["account": name(l.accountID), "date": l.day.description, "balance": AppData.dollars(l.balance)]
                if let a = l.alert { o["alert"] = AppData.dollars(a) }
                return o
            }
        ]
        var cash: [String: Any] = [:]
        if let v = s.cashOpening { cash["start"] = AppData.dollars(v) }
        if let v = s.cashClosing { cash["end"] = AppData.dollars(v) }
        if !cash.isEmpty { out["cashOnHand"] = cash }
        if count > 1 {
            out["days"] = s.days.map { d -> [String: Any] in
                var o: [String: Any] = ["date": d.day.description, "weekday": weekday(d.day),
                                        "moneyIn": AppData.dollars(d.moneyIn), "moneyOut": AppData.dollars(d.moneyOut)]
                if let c = d.cash { o["cashAtEndOfDay"] = AppData.dollars(c) }
                if d.low { o["low"] = true }
                if d.hasPay { o["payday"] = true }
                return o
            }
        }
        var notes: [String] = []
        if !s.isPast { notes.append("Expected items and balances after today are the app's forecast (\(p.scenario.label.lowercased()) rates), not certain.") }
        if s.beyondForecast { notes.append("The forecast ends on \(p.through); days after that aren't included.") }
        if s.balances.contains(where: \.approximate) {
            notes.append("A balance marked approximate is worked back from the account's last update and leaves out changes in its value in between.")
        }
        if movements.contains(where: { $0["betweenOwnAccounts"] != nil || $0["growth"] != nil }) {
            notes.append("Moves between the user's own accounts and growth aren't counted in money in, money out or spending.")
        }
        if !notes.isEmpty { out["notes"] = notes }
        let range = from == through ? from.medium : "\(from.medium) to \(through.medium)"
        return AssistantResult(text: AppData.json(out), looked: range)
    }

    // MARK: Budget

    func assistantBudget(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        let month = try AppData.assistantBudgetMonth(args["month"], today: today)
        let p = f.covering(month.lastOfMonth)
        let b = BudgetEngine.month(self, projection: p, month: month)
        func section(_ k: BudgetKind) -> String {
            switch k { case .fixed: "billsAndFixed"; case .dayToDay: "dayToDay"; case .setAside: "setAside" }
        }
        func node(_ n: BudgetNode) -> [String: Any]? {
            guard n.hasActivity else { return nil }
            var o: [String: Any] = ["category": n.category.name, "budgeted": AppData.dollars(n.planned), "spent": AppData.dollars(n.spent),
                                    "stillToCome": AppData.dollars(n.scheduled), "left": AppData.dollars(n.left),
                                    "section": section(n.kind)]
            switch n.auto {
            case .bills?: o["budgetedFrom"] = "the bills due this month"
            case .mortgage?: o["budgetedFrom"] = "the mortgage schedule"
            case .payroll?: o["budgetedFrom"] = "pay statements"
            case nil: break
            }
            let inside = n.children.compactMap(node)
            if !inside.isEmpty { o["inside"] = inside }
            return o
        }
        let name = "\(Day.monthNames[month.month - 1]) \(month.year)"
        let pots: [[String: Any]] = BudgetEngine.pots(self, projection: p, month: min(month, today.firstOfMonth)).map { pot in
            var o: [String: Any] = ["category": pot.path, "monthly": AppData.dollars(pot.monthly), "balance": AppData.dollars(pot.balance)]
            if let t = pot.target, let due = pot.due {
                o["next"] = ["amount": AppData.dollars(t), "due": due.description, "short": AppData.dollars(pot.short)] as [String: Any]
                if let m = pot.neededMonthly { o["monthlyToCoverIt"] = AppData.dollars(m) }
            }
            return o
        }
        var out: [String: Any] = [
            "month": String(format: "%04d-%02d", month.year, month.month), "today": today.description,
            "income": ["received": AppData.dollars(b.incomeReceived), "stillExpected": AppData.dollars(b.incomeExpected),
                       "total": AppData.dollars(b.income)] as [String: Any],
            "billsAndFixed": ["total": AppData.dollars(b.fixed), "paid": AppData.dollars(b.fixedPaid)] as [String: Any],
            "setAside": ["total": AppData.dollars(b.setAside), "forLater": AppData.dollars(b.forLater),
                         "savings": b.savings.map { ["name": $0.name, "date": $0.date.description, "amount": AppData.dollars($0.amount),
                                                     "moved": $0.done] as [String: Any] },
                         "pots": pots] as [String: Any],
            "yoursToSpend": AppData.dollars(b.yoursToSpend),
            "dayToDay": ["planned": AppData.dollars(b.dayToDayPlanned), "spent": AppData.dollars(b.dayToDaySpent),
                         "stillToCome": AppData.dollars(b.dayToDayScheduled), "left": AppData.dollars(b.left),
                         "notPlannedYet": AppData.dollars(b.unplanned)] as [String: Any],
            "budgeted": AppData.dollars(b.budgeted), "spent": AppData.dollars(b.spent), "stillToCome": AppData.dollars(b.scheduled),
            "categories": b.groups.compactMap(node)
        ]
        let terms = termPayments(from: month.firstOfMonth)
        if !terms.isEmpty {
            out["termBills"] = terms.map { t -> [String: Any] in
                var o: [String: Any] = ["name": t.name, "due": t.paid.description, "amount": AppData.dollars(t.amount),
                                        "monthsInTerm": t.monthsInTerm, "monthlySetAside": AppData.dollars(t.perMonth)]
                if let h = t.how { o["frequency"] = h.rawValue }
                return o
            }
        }
        if b.carried != 0 { out["fromOtherMonths"] = AppData.dollars(b.carried) }
        if b.uncategorizedSpent != 0 { out["spentWithNoCategory"] = AppData.dollars(b.uncategorizedSpent) }
        if b.uncategorizedScheduled != 0 { out["stillToComeWithNoCategory"] = AppData.dollars(b.uncategorizedScheduled) }
        if let c = budgetBook?.closing(month) {
            out["closed"] = ["leftover": AppData.dollars(c.leftover), "wentTo": c.destination] as [String: Any]
        }
        let pace = BudgetEngine.pace(b, today: today)
        switch pace.status {
        case .over(let by): out["pace"] = ["status": "over", "by": AppData.dollars(by)] as [String: Any]
        case .fast(let by, let mostly):
            var o: [String: Any] = ["status": "aheadOfPace", "by": AppData.dollars(by)]
            if let mostly { o["mostlyIn"] = mostly }
            out["pace"] = o
        case .slow(let by): out["pace"] = ["status": "underPace", "by": AppData.dollars(by)] as [String: Any]
        case .onPace: out["pace"] = ["status": "onPace"]
        case .nothingToSpend: out["pace"] = ["status": "nothingToSpend"]
        case .ahead, .finished: break
        }
        if case .finished = pace.status {} else if month <= today {
            out["pace"] = (out["pace"] as? [String: Any] ?? [:]).merging(
                ["spentByTodayOnPace": AppData.dollars(pace.expectedByToday), "perWeekToEndOfMonth": AppData.dollars(pace.perWeek),
                 "daysLeft": pace.daysLeft]) { a, _ in a }
        }
        // Where the forecast's day-to-day spending comes from.
        if let s = p.budgetSpending {
            var f: [String: Any] = ["follows": "budget", "leftThisMonth": AppData.dollars(s.leftThisMonth)]
            if s.notPlannedPerMonth > 0 {
                f["notPlannedYetPerMonth"] = AppData.dollars(s.notPlannedPerMonth)
                f["notPlannedYetLeftThisMonth"] = AppData.dollars(s.notPlannedThisMonth)
            }
            if let m = s.firstMonthWithoutPlans { f["estimateFrom"] = AppData.monthKey(m) }
            if s.paceExtra > 0 { f["moreAtYourPace"] = AppData.dollars(s.paceExtra) }
            out["forecastSpending"] = f
        } else {
            out["forecastSpending"] = ["follows": "spendingEstimate",
                                       "perMonth": AppData.dollars(dayToDayPerMonth(today: today))] as [String: Any]
        }
        out["notes"] = ["`forecastSpending` says what the cash flow forecast spends day to day: the budget's plans (what's left of this month's, then each month's), or the spending estimates on Scheduled when nothing is planned day to day. `notPlannedYetPerMonth` is what the plans don't cover of the estimates they replace, a month, which it still spends (`notPlannedYetLeftThisMonth` of it in the rest of this month). `estimateFrom` is the first later month with no plan of its own, which spends the estimates themselves. `moreAtYourPace` is what it adds when spending is ahead of pace.",
                        "`yoursToSpend` is income less bills and fixed costs less what's set aside, plus what came from other months. `dayToDay.left` is that less day-to-day spending and what's still scheduled, both including what has no category yet.",
                        "Each category's `section` says where the Budget screen shows it. A category's `left` is what's budgeted less spent less still to come.",
                        "Pots hold money set aside for irregular costs: `balance` is what's in one now, and `next` is the next scheduled payment from it."]
        return AssistantResult(text: AppData.json(out), looked: "the budget for \(name)")
    }
}
