import Foundation

// What's set up and what isn't: for someone getting started, and for an assistant helping them (`get_setup_status`).
// It's structure only: names, counts, dates and yes or no. No balance or amount is in it, so an assistant is
// given it whether or not the reading tools are turned on.

public struct SetupStatus: Sendable, Equatable {
    public enum State: String, Sendable {
        case done = "set up", partly, notYet = "not yet"
    }

    public struct Part: Identifiable, Sendable, Equatable {
        /// "accounts", "pay": what an assistant calls it.
        public var id: String
        public var title: String
        public var state: State
        /// One of the four that come first: the forecast is made from them. The rest add detail, and can wait.
        public var needed: Bool
        /// What's there, in a line.
        public var summary: String
        /// How what's missing gets added: a tool, or a screen in the app. Nil when nothing is missing.
        public var how: String?
    }

    public var parts: [Part]
    /// The first-run setup is still on screen in the app.
    public var setupOpen: Bool

    public func part(_ id: String) -> Part? { parts.first { $0.id == id } }

    /// Enough for a forecast: an account, and something that repeats. Statements are how most people get both,
    /// but someone who typed theirs in has a forecast too.
    public var isUsable: Bool { part("accounts")?.state != .notYet && part("regularItems")?.state != .notYet }

    /// What's left to do, what a forecast needs first.
    public var remaining: [Part] {
        let left = parts.filter { $0.state != .done }
        return left.filter(\.needed) + left.filter { !$0.needed }
    }
}

extension AppData {
    /// The accounts that are someone's own. While the first-run setup is open that leaves out the empty one a new
    /// profile starts with (`isUnusedStarter`), which the setup replaces with the accounts their statements make.
    /// Once it's finished every account is theirs, an empty one they've added and named included.
    var accountsInUse: [Account] {
        guard settings.setupPending == true else { return accounts }
        let used = Set(transactions.map(\.accountID))
        return accounts.filter { used.contains($0.id) || !isUnusedStarter($0.id) }
    }

    /// The scheduled items that still repeat: switched on, on a repeating schedule, with a date still to come. A
    /// one-time item, or one whose last date has passed, puts nothing regular in the forecast.
    func rulesStillRepeating(today: Day) -> [RecurringRule] {
        let through = today.adding(months: 13)
        let calendar = BusinessCalendar(years: today.year...through.year, settings: settings)
        return rules.filter { rule in
            guard rule.isActive, rule.schedule.recurrence.perYear != nil else { return false }
            return rule.schedule.nominalDates(through: through, calendar: calendar).contains { $0 >= today }
        }
    }

    /// How many categories have a plan this month, by where the Budget screen shows them: day to day, or set aside.
    /// Categories planned from bills, the mortgage or pay aren't counted: nobody plans those.
    public func budgetPlanned(today: Day) -> (dayToDay: Int, setAside: Int) {
        let month = today.firstOfMonth
        let auto = billCategories.union(mortgageCategories).union(payrollCategories)
        let regular = regularMonthly(around: month)
        var dayToDay = 0, setAside = 0
        for c in categories where !c.isArchived && !c.isIncome && !auto.contains(c.id) && basePlan(c, in: month) > 0 {
            switch budgetKind(c, auto: false, regularMonthly: regular[c.id] ?? 0) {
            case .dayToDay: dayToDay += 1
            case .setAside: setAside += 1
            case .fixed: break
            }
        }
        return (dayToDay, setAside)
    }

    public func setupStatus(today: Day) -> SetupStatus {
        func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }
        func list(_ names: [String]) -> String { names.joined(separator: ", ") }
        var parts: [SetupStatus.Part] = []

        // Where they live. A new profile starts on the province its Mac's time zone suggests, and the setup shows it
        // with the forecast, where it can be changed.
        let home = settings.home, open = settings.setupPending == true
        // A file from before the app asked has no province written in it: it was made when the app knew only
        // Alberta, and that's what it is. Only the setup's own guess waits to be confirmed.
        let assumed = open
        var lives = assumed ? "\(home.name), which is the app's guess until the person confirms it." : "\(home.name)."
        if let notice = home.notices { lives += " " + notice }
        parts.append(.init(id: "province", title: "Province", state: assumed ? .partly : .done, needed: true, summary: lives,
                           how: !assumed ? nil : "The setup that's on screen shows it with the forecast, where the person can change it. No tool sets it."))

        // Accounts.
        let own = accountsInUse
        parts.append(.init(id: "accounts", title: "Accounts", state: own.isEmpty ? .notYet : .done, needed: true,
                           summary: own.isEmpty ? "None yet, apart from the empty one a new profile starts with."
                                                : "\(count(own.count, "account")): \(list(own.map { "\($0.name) (\($0.kind.label.lowercased()))" })).",
                           how: own.isEmpty ? "The person drops a statement from their bank's website (CSV, OFX or QFX) on the app, which makes the account and fills it in, or adds one by hand there. For a statement they have only as a PDF or on paper, add_statement makes the account from it. For an account with no statement to hand (a card seen only as its payments from chequing), add_account makes it empty, and its statements go in later." : nil))

        // Statements: what the bank says happened, which everything else is found in.
        let imported = transactions.filter { $0.importHash != nil }
        let banked = own.filter { $0.kind.isCash && $0.kind != .cash || $0.kind == .creditCard }
        // Each account by its own newest: one statement from today doesn't make a card's from the summer current.
        let latest = Dictionary(grouping: imported, by: \.accountID).compactMapValues { $0.map(\.date).max() }
        let without = banked.filter { latest[$0.id] == nil }
        let behind = banked.filter { a in latest[a.id].map { $0.days(until: today) > 45 } ?? false }
        var statements: String
        if let newest = imported.map(\.date).max(), let oldest = imported.map(\.date).min() {
            statements = "\(count(imported.count, "transaction")) from statements, \(oldest.medium) to \(newest.medium)."
            if !behind.isEmpty {
                statements += " More than six weeks old: \(list(behind.map { "\($0.name) (to \(latest[$0.id]?.medium ?? "?"))" })). A newer statement brings \(behind.count == 1 ? "it" : "each") up to today."
            }
            if !without.isEmpty { statements += " No statement yet for: \(list(without.map(\.name)))." }
        } else {
            statements = "No statement has been imported."
        }
        let statementsState: SetupStatus.State = imported.isEmpty ? .notYet : (!behind.isEmpty || !without.isEmpty ? .partly : .done)
        parts.append(.init(id: "statements", title: "Bank statements", state: statementsState, needed: true, summary: statements,
                           how: statementsState == .done ? nil : "The person downloads each account's transactions from their bank's website as CSV, OFX or QFX (a few months is enough) and drops the files on the app window. For a statement they have only as a PDF or on paper, read it and use add_statement."))

        // What repeats, and still will.
        let regular = rulesStillRepeating(today: today)
        let spent = rules.filter { rule in rule.isActive && !regular.contains { $0.id == rule.id } }
        let incomes = regular.filter { $0.direction == .income }, bills = regular.filter { $0.direction == .expense }
        let moves = regular.filter { $0.direction == .transfer }
        let regularState: SetupStatus.State = regular.isEmpty ? .notYet : (incomes.isEmpty || bills.isEmpty ? .partly : .done)
        var repeats = regular.isEmpty ? "Nothing is scheduled."
            : [incomes.isEmpty ? nil : count(incomes.count, "income"),
               bills.isEmpty ? nil : count(bills.count, "bill or payment", "bills and payments"),
               moves.isEmpty ? nil : count(moves.count, "transfer")].compactMap { $0 }.joined(separator: ", ") + " scheduled."
        if !regular.isEmpty, incomes.isEmpty { repeats += " No income is scheduled, so the forecast only goes down." }
        if !regular.isEmpty, bills.isEmpty { repeats += " No bill or payment is scheduled." }
        if !spent.isEmpty { repeats += " Not counted, being one-time or past their last date: \(list(spent.map(\.name)))." }
        parts.append(.init(id: "regularItems", title: "Regular income and bills", state: regularState, needed: true, summary: repeats,
                           how: regularState == .done ? nil : "find_regular_items lists what repeats in the statements, and schedule_regular_items schedules the ones the person keeps (the first-run setup's “What repeats” step does the same on screen). set_up_biller adds a utility bill and add_pay_statement links pay to its income. Anything the statements don't show, the person adds on the app's Scheduled screen."))

        // Pay.
        let jobs = ([payroll].compactMap { $0 } + (otherJobs ?? []))
        let slips = jobs.reduce(0) { $0 + $1.statements.count }
        var pay = "No pay statements."
        if !jobs.isEmpty {
            pay = jobs.map { job in
                let last = job.statements.map(\.payDate).max()
                return "\(job.employer): \(count(job.statements.count, "pay statement"))" + (last.map { ", the latest \($0.medium)" } ?? "")
            }.joined(separator: "; ") + "."
        }
        parts.append(.init(id: "pay", title: "Pay statements", state: slips > 0 ? .done : (jobs.isEmpty ? .notYet : .partly), needed: false,
                           summary: pay,
                           how: slips > 0 ? nil : "add_pay_statement, once for each pay statement the person hands over (two or three recent ones are enough); then set_tax_details if they have other income or RRSP contributions outside payroll."))

        // Bills with a template.
        let billers = rules.filter(\.hasBill)
        parts.append(.init(id: "bills", title: "Utility bills", state: billers.isEmpty ? .notYet : .done, needed: false,
                           summary: billers.isEmpty ? "No bill is broken into its lines."
                                                    : "\(count(billers.count, "biller")) with a bill template: \(list(billers.map(\.name))).",
                           how: billers.isEmpty ? "set_up_biller with a recent bill from each utility, phone or internet provider; add_bill for later ones." : nil))

        // Mortgage or loan.
        let debts = own.filter { $0.kind == .mortgage || $0.kind == .loan }
        parts.append(.init(id: "mortgage", title: "Mortgage or loan", state: mortgage != nil ? .done : .notYet, needed: false,
                           summary: mortgage != nil ? "A mortgage is set up."
                                                    : "None is set up" + (debts.isEmpty ? "." : ", though there's an account for one: \(list(debts.map(\.name)))."),
                           how: mortgage != nil ? nil : "set_up_mortgage, from the mortgage statement the person hands over: what's owed, the rate, the payment and when it's made. Nothing to do for someone without one. A car loan or line of credit is an account like any other: add_statement, and find_regular_items finds its payment."))

        // Budget: whether day-to-day spending has a plan this month. Bills and fixed costs plan themselves from the
        // schedule, so they don't count.
        let planned = budgetPlanned(today: today)
        let unfiled = transactions.filter { !$0.isTransfer && $0.categoryID == nil }.count
        var budget = planned.dayToDay == 0 ? "Nothing is planned for day-to-day spending yet."
            : "Day-to-day spending is planned in \(count(planned.dayToDay, "category", "categories"))."
        if planned.setAside > 0 { budget += " \(count(planned.setAside, "category has", "categories have")) money set aside each month." }
        if !transactions.isEmpty { budget += " \(unfiled) of \(count(transactions.count, "transaction")) \(unfiled == 1 ? "has" : "have") no category." }
        let fromStatements = imported.isEmpty ? ""
            : regular.isEmpty ? "Once the regular items are scheduled, Build my budget plans it from the last three months of statements. "
            : "Build my budget plans it from the last three months of statements: the first-run setup offers it on its last step, and the app's Budget screen has it as “Build from what you spend”. The person checks the amounts and keeps them; no tool does this. "
        parts.append(.init(id: "budget", title: "Budget", state: planned.dayToDay > 0 ? .done : .notYet, needed: false, summary: budget,
                           how: planned.dayToDay > 0 ? nil : fromStatements + (fromStatements.isEmpty ? "By hand" : "Or by hand") + " on the app's Budget screen. When the person has turned on \"\(AssistantTools.actingSwitch)\" (\(AssistantTools.whereSwitches(settings))), categorize_transaction files a transaction they name, so it counts toward the plan."))

        // Investments.
        let invested = own.filter { $0.kind == .investment }
        parts.append(.init(id: "investments", title: "Investments", state: invested.isEmpty ? .notYet : .done, needed: false,
                           summary: (invested.isEmpty ? "No investment account."
                                                      : "\(count(invested.count, "investment account")): \(list(invested.map(\.name))).")
                                    + (wealthsimple != nil ? " Linked to Wealthsimple." : ""),
                           how: invested.isEmpty ? "By hand on the app's Investments screen. No tool does this yet." : nil))

        // Retirement plan.
        parts.append(.init(id: "retirement", title: "Retirement plan", state: retirement != nil ? .done : .notYet, needed: false,
                           summary: retirement != nil ? "A retirement plan is set up." : "No retirement plan.",
                           how: retirement != nil ? nil : "By hand on the app's Plan screen. No tool does this yet."))

        return SetupStatus(parts: parts, setupOpen: settings.setupPending == true)
    }

    /// `get_setup_status`: the status as an assistant gets it, with the accounts and regular items by name.
    func assistantSetupStatus(today: Day) -> String {
        let status = setupStatus(today: today)
        let own = accountsInUse
        let accounts: [[String: Any]] = own.map { a in
            let mine = transactions.filter { $0.accountID == a.id }
            var o: [String: Any] = ["name": a.name, "kind": a.kind.label, "transactions": mine.count]
            if let first = mine.map(\.date).min() { o["from"] = first.description }
            if let last = mine.map(\.date).max() { o["through"] = last.description }
            return o
        }
        let regular = rulesStillRepeating(today: today)
        func named(_ direction: Direction) -> [String] { regular.filter { $0.direction == direction }.map(\.name).sorted() }
        let spent = rules.filter { rule in rule.isActive && !regular.contains { $0.id == rule.id } }.map(\.name).sorted()
        var notes = ["Names, counts and dates only: no balance or amount is in this, whether or not reading is turned on."]
        if status.setupOpen {
            notes.append("The first-run setup is on screen in the app. What the person does there (statements dropped in, regular items ticked) isn't in this status until they press Open Financy. Anything added with these tools is kept either way.")
        }
        if !transactions.isEmpty {
            notes.append("find_regular_items says whether anything else repeats in the statements that isn't scheduled yet.")
        }
        if !status.isUsable {
            notes.append("The parts marked needed come first: the forecast is made from them. Each is something the person does in the app; say what to do and wait for them.")
        }
        return AppData.json([
            "today": today.description,
            "province": settings.home.name,
            "firstRunSetupOpen": status.setupOpen,
            "enoughForAForecast": status.isUsable,
            "parts": status.parts.map { p -> [String: Any] in
                var o: [String: Any] = ["part": p.id, "title": p.title, "state": p.state.rawValue, "needed": p.needed, "summary": p.summary]
                if let how = p.how { o["how"] = how }
                return o
            },
            "next": status.remaining.map { "\($0.title): \($0.how ?? $0.summary)" },
            "accounts": accounts,
            "regularItems": ["income": named(.income), "billsAndPayments": named(.expense), "transfers": named(.transfer),
                             "oneTimeOrEnded": spent],
            "assistantsMay": ["seeMoney": settings.claudeReads == true, "makeChanges": settings.claudeActs == true],
            "notes": notes
        ] as [String: Any])
    }
}

extension AssistantTools {
    nonisolated(unsafe) static let setupTool: [String: Any] = [
        "name": "get_setup_status",
        "description": "What's set up in the Financy app and what's missing: the province, accounts, bank statements, regular income and bills (the four a forecast needs), then pay statements, utility bills, a mortgage, the budget, investments and the retirement plan. Each part says where it stands and how what's missing gets added: a tool here, or something the person does in the app. Names, counts and dates only, no balances or amounts, so it works whether or not reading is turned on. Call it when the user asks to set up Financy or what's left to do, and work down `next`.",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
        "annotations": ["readOnlyHint": true]
    ]
}
