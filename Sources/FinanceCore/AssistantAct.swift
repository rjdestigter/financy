import Foundation

// The everyday chores an AI assistant can do for you, once you've allowed it (Settings → AI assistants, `Settings.claudeActs`):
// mark something expected as paid, skip one occurrence, file a transaction under a category, and update a
// balance. Each does what the app's own button does (`Manual`), and shows in the banner with Undo. They work
// whether or not reading is on: you name the thing ("I paid Telus"), and the answer says only what happened to
// it. With reading on, get_calendar's ids pick it out exactly.

extension AssistantTools {
    public static let actingSwitch = "Let assistants make changes you ask for"
    static func actingOff(_ settings: Settings) -> String {
        "Making changes is turned off, so nothing was changed. To allow it, the user turns on \"\(actingSwitch)\" \(whereSwitches(settings))."
    }
    static let undoAndSwitch = "The user can undo it from the app's banner. Works only when the user has turned on \"\(actingSwitch)\" in the app; otherwise it changes nothing, says so and where the switch is, and Financy asks the user in its own window whether to turn it on."

    static let byIDOrName = "Pick it out with `id` (from get_calendar), or with `name` and, when it isn't the next one, `due`."

    nonisolated(unsafe) static let actionTools: [[String: Any]] = [
        ["name": "mark_paid",
         "description": "Records something the app expects (a bill, a payment, a transfer, pay coming in) as having happened, so it counts in the balance and comes off the forecast: the app's \"Mark as paid\". \(byIDOrName) Give `amount` only if it differed from what was expected, and `date` only if it wasn't today. Interest and growth can't be marked. \(undoAndSwitch)",
         "inputSchema": ["type": "object",
                         "properties": [
                            "id": ["type": "string", "description": "The movement's id from get_calendar (status expected)."],
                            "name": ["type": "string", "description": "The scheduled item's name as the app has it, e.g. \"Telus\". Without `due`, its next occurrence (an overdue one first)."],
                            "due": ["type": "string", "description": "yyyy-mm-dd, the date it's expected, to pick another occurrence."],
                            "amount": ["type": "number", "description": "Dollars actually paid or received, positive. Leave out to use the expected amount."],
                            "date": ["type": "string", "description": "yyyy-mm-dd it happened, today or earlier. Leave out for today (or its due date, if overdue)."]]]],
        ["name": "skip_occurrence",
         "description": "Skips one occurrence of a scheduled item (this month's payment isn't happening), taking it off the forecast: the app's \"Skip this one\". \(byIDOrName) With `restore` true, puts a skipped one back. Only scheduled items, and not one that's overdue. \(undoAndSwitch)",
         "inputSchema": ["type": "object",
                         "properties": [
                            "id": ["type": "string", "description": "The movement's id from get_calendar."],
                            "name": ["type": "string", "description": "The scheduled item's name as the app has it."],
                            "due": ["type": "string", "description": "yyyy-mm-dd, the date it's expected, to pick another occurrence than the next."],
                            "restore": ["type": "boolean", "description": "Put a skipped occurrence back."]]]],
        ["name": "categorize_transaction",
         "description": "Files a transaction that's already in the app under a category. Pick it out with `id` (from get_calendar, status recorded), or with `payee`, `date` and, if there's more than one that day, `amount`. `category` is a name or path from get_finance_context. A transaction split into lines (a receipt, a bill, a pay statement) or a move between accounts is left alone. Unless the user turned it off on Import, an imported one's payee also gets a rule, so the next import files it the same way, and others waiting for a category with exactly the same description are filed with it; the answer says when, and how many. \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["category"],
                         "properties": [
                            "id": ["type": "string", "description": "The movement's id from get_calendar."],
                            "payee": ["type": "string", "description": "The description, or part of it, e.g. \"Amazon\"."],
                            "date": ["type": "string", "description": "yyyy-mm-dd of the transaction."],
                            "amount": ["type": "number", "description": "Dollars, positive, to tell it from others that day."],
                            "category": ["type": "string", "description": "e.g. \"Groceries\" or \"Food › Groceries\"."]]]],
        ["name": "set_balance",
         "description": "Sets what an account shows right now: an investment's or a home's value, or a bank or card balance the user reads out. Everything up to now is taken as included, like the app's \"Update balance\". `balance` is in dollars; for a credit card, loan or mortgage it's the amount owed, as a positive number. \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["account", "balance"],
                         "properties": [
                            "account": ["type": "string", "description": "The account's name, as get_finance_context lists it."],
                            "balance": ["type": "number", "description": "Dollars. For a debt, what's owed (positive)."]]]]
    ]

    /// Tools that change something with one of the app's own actions.
    public static let actions: Set<String> = ["mark_paid", "skip_occurrence", "categorize_transaction", "set_balance", "add_scheduled_item",
                                                 "set_budget_plan", "cover_overspending", "record_raise", "edit_scheduled_item",
                                                 "record_transaction", "edit_transaction", "update_mortgage", "close_budget_month",
                                                 "add_payee_rule", "manage_category", "update_transaction", "delete_transaction",
                                                 "rename_item", "merge_items", "delete_item", "add_written_as", "remove_written_as"]
}

extension AppData {
    func requireActing() throws {
        guard settings.allows(.acting) else { throw AssistantSwitchOff(which: .acting, message: AssistantTools.actingOff(settings)) }
    }

    // MARK: Finding what's meant

    /// An expected occurrence, from its id or its name and due date. `skipped` looks among the skipped ones.
    func assistantExpected(_ args: [String: Any], _ f: AssistantForecast, skipped: Bool = false) throws -> ProjectedItem {
        let due = try AppData.assistantDay(args["due"], "due")
        func pool(_ p: Projection) -> [ProjectedItem] { skipped ? p.skipped : p.items }

        if let raw = (args["id"] as? String)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
            let id = ProjectedItem.movementID(raw.hasPrefix("skip|") ? String(raw.dropFirst(5)) : raw)
            if let it = pool(f.near).first(where: { $0.id == id }) ?? pool(f.far()).first(where: { $0.id == id }) { return it }
            if let u = UUID(uuidString: id), transactions.contains(where: { $0.id == u }) {
                throw AssistantError("That id is a transaction that's already recorded, not something expected.")
            }
            if !skipped, f.near.skipped.contains(where: { $0.id == id }) {
                throw AssistantError("That occurrence is skipped. Put it back first (skip_occurrence with restore).")
            }
            throw AssistantError("Nothing \(skipped ? "skipped" : "expected") has that id. It may have been recorded or changed since; look again with get_calendar.")
        }

        guard let want = (args["name"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), !want.isEmpty else {
            throw AssistantError("It needs an `id` from get_calendar, or the item's `name`.")
        }
        let p = due.map { f.covering($0) } ?? f.near
        let all = pool(p).filter(Manual.canConfirm)
        var matches = all.filter { $0.name.lowercased() == want }
        if matches.isEmpty { matches = all.filter { $0.name.lowercased().contains(want) } }
        let names = Set(matches.map(\.name)).sorted()
        guard !names.isEmpty else {
            throw AssistantError("Nothing \(skipped ? "skipped" : "expected") is called \"\(args["name"] as? String ?? "")\". Use the name as it is in the app's Scheduled list.")
        }
        guard names.count == 1 else {
            throw AssistantError("More than one item matches: \(names.prefix(8).joined(separator: ", ")). Use the full name.")
        }
        if let due {
            guard let it = matches.first(where: { $0.nominal == due || $0.date == due }) else {
                let next = matches.sorted { $0.date < $1.date }.prefix(3).map(\.date.medium).joined(separator: "; ")
                throw AssistantError("\(names[0]) isn't \(skipped ? "skipped" : "expected") on \(due.medium). Next: \(next).")
            }
            return it
        }
        return matches.min { $0.date < $1.date }!
    }

    /// A recorded transaction, from its id or its payee, date and amount. Returns its index.
    func assistantTransaction(_ args: [String: Any]) throws -> Int {
        // Every way of picking it out is read first, so one of the wrong type is refused rather than passed over.
        let id = try AppData.assistantText(args["id"], "id")
        let given = try AppData.assistantText(args["payee"], "payee")
        let day = try AppData.assistantDay(args["date"], "date")
        let amount = try AppData.optionalCents(args["amount"], "amount").map(abs)
        if let raw = id {
            guard let u = UUID(uuidString: raw), let i = transactions.firstIndex(where: { $0.id == u }) else {
                throw AssistantError("No recorded transaction has that id. Something still expected has to be marked as paid first.")
            }
            return i
        }
        guard let payee = given?.lowercased(), let date = day else {
            throw AssistantError("It needs an `id` from get_calendar, or the transaction's `payee` and `date`.")
        }
        let found = transactions.indices.filter { i in
            let t = transactions[i]
            // The side a transfer arrives on isn't filed.
            if t.pairID != nil && t.isTransfer && t.amount > 0 { return false }
            return t.date == date && t.payee.lowercased().contains(payee) && (amount == nil || abs(t.amount) == amount)
        }
        guard !found.isEmpty else {
            throw AssistantError("No transaction on \(date.medium) matches \"\(given ?? "")\"\(amount.map { " for \(Money.format($0))" } ?? ""). It may not be imported yet.")
        }
        guard found.count == 1 else {
            throw AssistantError("\(found.count) transactions on \(date.medium) match. \(amount == nil ? "Give the `amount` too." : "Use the `id` from get_calendar.")")
        }
        return found[0]
    }

    func assistantAccount(_ value: Any?) throws -> Account {
        guard let want = (value as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), !want.isEmpty else {
            throw AssistantError("It needs the `account`'s name.")
        }
        if let a = accounts.first(where: { $0.name.lowercased() == want }) { return a }
        let close = accounts.filter { $0.name.lowercased().contains(want) }
        guard close.count == 1 else {
            throw AssistantError("\(close.isEmpty ? "No account is" : "More than one account is") called \"\(value as? String ?? "")\". The accounts: \(accounts.map(\.name).joined(separator: ", ")).")
        }
        return close[0]
    }

    /// "−$243.50 from Rewards Visa" or "+$1,182.35 into Everyday Chequing", with where a transfer goes.
    func assistantMove(_ amount: Cents, _ account: UUID, to: UUID? = nil) -> String {
        let name = self.account(account)?.name ?? "?"
        let s = "\(Money.format(amount, sign: true)) \(amount > 0 ? "into" : "from") \(name)"
        return to.flatMap { self.account($0)?.name }.map { "\(s) to \($0)" } ?? s
    }

    // MARK: Mark as paid

    /// What comes off a pay into the group RRSP is shown as its own item, but it stands for the pay: marking or
    /// skipping it would mark or skip the whole pay.
    func refusePayrollRRSP(_ it: ProjectedItem) throws {
        guard it.comesWithPay else { return }
        throw payrollRRSPRefusal(it)
    }

    func payrollRRSPRefusal(_ it: ProjectedItem) -> AssistantError {
        let pay: String = { if case .rule(let id) = it.source, let r = rule(id) { return " (\(r.name))" }; return "" }()
        return AssistantError("The payroll RRSP contribution comes with the pay\(pay): mark or skip the pay itself. Nothing was changed.")
    }

    static let amountNotPositive = "`amount` should be dollars, more than zero."

    mutating func assistantMarkPaid(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        let it = try assistantExpected(args, f)
        try refusePayrollRRSP(it)
        var amount: Cents?
        if let raw = args["amount"], !(raw is NSNull) {
            guard let a = AppData.cents(raw) else { throw AssistantError(Self.amountNotPositive) }
            amount = a
        }
        let date = try AppData.assistantDay(args["date"], "date")
        let expected: Manual.Entry, e: Manual.Entry
        do { (expected, e) = try Manual.marked(it, amount: amount, date: date, in: self, today: today) } catch {
            switch error {
            case .comesWithPay: throw payrollRRSPRefusal(it)
            case .notMarkable: throw AssistantError("\(it.name) is interest or growth: it arrives with the statement and can't be marked.")
            case .amountNotPositive: throw AssistantError(Self.amountNotPositive)
            case .dateAfterToday: throw AssistantError("`date` is after today. Something that hasn't happened yet can't be marked.")
            }
        }
        let verb = Manual.verb(for: it, in: self)
        Manual.save(e, from: .init(entry: expected), in: &self)
        let signed = e.kind == .income ? e.amount : -e.amount
        let what = "\(it.name) as \(verb): \(assistantMove(signed, e.accountID, to: e.toAccountID))"
        var text = "Marked \(what), dated \(e.date.medium). It was expected \(it.isLate ? it.expectedOn.medium + " and was overdue" : it.date.medium)."
        if abs(it.amount) != e.amount { text += " The expected amount was \(Money.format(abs(it.amount)))." }
        text += " It now counts in the balance and is off the forecast."
        return AssistantResult(text: text, banner: "marked \(what).")
    }

    // MARK: Skip

    mutating func assistantSkip(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        let restore = args["restore"] as? Bool == true
        let it = try assistantExpected(args, f, skipped: restore)
        try refusePayrollRRSP(it)
        if let card = cardPaymentName(it, startingSentence: true) {
            throw AssistantError("Only scheduled items can be skipped. \(card) is worked out by the app from what's on the card. "
                + AppData.cardMoveHint)
        }
        guard case .rule(let rule) = it.source else {
            throw AssistantError("Only scheduled items can be skipped. \(it.name) is worked out by the app (the mortgage or the "
                + "retirement plan).")
        }
        let what = "\(it.name) on \(it.date.medium) (\(assistantMove(it.amount, it.accountID, to: it.toAccountID)))"
        if restore {
            Manual.unskip(rule: rule, nominal: it.nominal, in: &self)
            return AssistantResult(text: "Put back \(what). It's on the forecast again.", banner: "put back \(it.name) on \(it.date.medium).")
        }
        guard !it.isLate else {
            throw AssistantError("\(it.name) was due \(it.expectedOn.medium) and is overdue, so it can't be skipped here. If it was paid, mark it as paid; otherwise the user can change it in the app.")
        }
        Manual.skip(rule: rule, nominal: it.nominal, in: &self)
        return AssistantResult(text: "Skipped \(what). It's off the forecast; the rest of its schedule is unchanged. skip_occurrence with restore puts it back.",
                               banner: "skipped \(it.name) on \(it.date.medium).")
    }

    // MARK: Categorize

    mutating func assistantCategorize(_ args: [String: Any], learning: Bool) throws -> AssistantResult {
        let i = try assistantTransaction(args)
        let t = transactions[i]
        let asked = args["category"] as? String ?? ""
        guard let cat = categoryID(fromText: asked), let c = category(cat), !c.isArchived else {
            throw AssistantError("\"\(asked)\" isn't a category the app has. get_finance_context lists them; use the path when two share a name.")
        }
        let what = "\(t.payee) on \(t.date.medium) (\(assistantMove(t.amount, t.accountID)))"
        guard !t.isSplit else {
            throw AssistantError("\(what) is split into \(t.lines?.count ?? 0) lines, each with its own category (a receipt, a bill or a pay statement). The user can change the lines in the app.")
        }
        guard !t.isTransfer else {
            throw AssistantError("\(what) is a move between the user's own accounts, which isn't filed under a category. The user can change that in the app.")
        }
        let was = t.categoryID.map { path(of: $0) }
        guard t.categoryID != cat else {
            // Already there by a payee rule and waiting for a look: saying so is the look.
            guard t.awaitingReview == true else {
                return AssistantResult(text: "\(what) is already under \(path(of: cat)). Nothing changed.")
            }
            transactions[i].markReviewed()
            return AssistantResult(text: "\(what) stays under \(path(of: cat)), as a payee rule filed it. It's off the list to review.",
                                   banner: "checked \(t.payee) (\(t.date.medium)) is right under \(c.name).")
        }
        transactions[i].categoryID = cat
        transactions[i].needsReview = !transactions[i].isFiled
        transactions[i].markReviewed()
        let learned = learning ? learnRules(from: [t.id]) : LearnedRules()
        var text = "Filed \(what) under \(path(of: cat)). \(was.map { "It was under \($0)." } ?? "It had no category.")"
        guard let rule = learned.rules.first else {
            return AssistantResult(text: text + " Only this transaction changed.", banner: "filed \(t.payee) (\(t.date.medium)) under \(c.name).")
        }
        // The bank's words can carry more than the payee's name: they're shown only when reading is on.
        let words = settings.claudeReads == true ? "descriptions with “\(rule.contains[0])”" : "this payee's transactions"
        text += " It also added a rule, last in the list: \(words) are filed there from now on."
        if learned.filed > 0 { text += " It filed \(learned.filed) more waiting for a category." }
        return AssistantResult(text: text, banner: "filed \(t.payee) (\(t.date.medium)) under \(c.name), and made a rule to file it there from now on.")
    }

    // MARK: Balance

    mutating func assistantSetBalance(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        let a = try assistantAccount(args["account"])
        guard let raw = args["balance"], !(raw is NSNull), let value = AppData.cents(raw) else {
            throw AssistantError("It needs the `balance`, in dollars.")
        }
        let debt = a.kind.isDebt
        let stored = debt ? -value : value
        let old = balanceToday(a, f.near, today: today)
        func shown(_ c: Cents) -> String { debt ? "\(Money.format(-c)) owed" : Money.format(c) }
        // An account waiting for its first balance shows zero without holding it: zero, said, is a balance.
        guard stored != old || a.waitingForBalance == true else {
            return AssistantResult(text: "\(a.name) already shows \(shown(stored)). Nothing changed.")
        }
        Manual.setBalance(a.id, to: stored, today: today, in: &self)
        var text = "\(a.name) now shows \(shown(stored)), as of today (\(today.medium))."
        // What it was is a balance the assistant hasn't been shown unless reading is on.
        if settings.claudeReads == true { text += " It showed \(shown(old))." }
        if a.wealthsimpleID != nil { text += " It's linked to Wealthsimple, so the next sync will replace this." }
        return AssistantResult(text: text, banner: "set \(a.name) to \(shown(stored)).")
    }
}
