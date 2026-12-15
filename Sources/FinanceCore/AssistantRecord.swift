import Foundation

// record_transaction: money that's already moved and isn't in a statement yet ("I paid the plumber $180 in cash"). It
// saves what the app's "Record a transaction" sheet saves (`Manual.save`), so it's matched to a scheduled item the same
// way, behind the same switch as the other chores, with Undo in the banner.

extension AssistantTools {
    nonisolated(unsafe) static let recordTool: [String: Any] = [
        "name": "record_transaction",
        "description": "Records income, spending or a transfer that has already happened and isn't in a statement yet, like the app's \"Record a transaction\": e.g. a cash payment. When it fits something scheduled (a bill, pay, a transfer), the app matches it, which takes that off the forecast, and the answer says so. For a scheduled item paid as expected, mark_paid is simpler. `account`, `toAccount` and `category` are names from get_finance_context. Refused when the same amount is already recorded on that account that day, unless `again` is true. \(undoAndSwitch)",
        "inputSchema": ["type": "object", "required": ["amount", "account"],
                        "properties": [
                            "kind": ["type": "string", "enum": Manual.Kind.allCases.map(\.rawValue),
                                     "description": "spending (the default), income, or transfer between the user's own accounts."],
                            "amount": ["type": "number", "description": "Dollars, positive."],
                            "account": ["type": "string", "description": "The account it was paid from or into; for a transfer, where the money left."],
                            "toAccount": ["type": "string", "description": "Transfers only: where the money went."],
                            "date": ["type": "string", "description": "yyyy-mm-dd it happened, today or earlier. Leave out for today."],
                            "payee": ["type": "string", "description": "Who was paid or who paid, e.g. \"Plumber\"."],
                            "note": ["type": "string"],
                            "category": ["type": "string", "description": "A category path, e.g. \"Home › Repairs\". Not for a transfer."],
                            "lines": ["type": "array", "description": "Optional split, as the sheet's: each part with its own category. They may add up to less than the amount; the rest is filed under `category`.",
                                      "items": ["type": "object", "required": ["name", "amount"],
                                                "properties": ["name": ["type": "string"],
                                                               "amount": ["type": "number", "description": "Dollars, positive."],
                                                               "category": ["type": "string", "description": "A category path; leave out for `category`."]]]],
                            "again": ["type": "boolean", "description": "true to record a second one of the same amount on the same account and day."]]]
    ]
}

extension AssistantError {
    /// The refusal, saying that nothing was changed if it doesn't already.
    var nothingChanged: AssistantError {
        message.contains("Nothing was changed") ? self : AssistantError(message + " Nothing was changed.")
    }
}

extension AppData {
    /// Text an assistant may leave out: nil when it's absent, null or blank, refused when it's given but isn't text, so a
    /// value that can't be read is never taken as one that wasn't given.
    static func assistantText(_ value: Any?, _ field: String) throws -> String? {
        guard let value, !(value is NSNull) else { return nil }
        guard let s = value as? String else { throw AssistantError("`\(field)` should be text.") }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// A yes or no an assistant may leave out: nil when absent or null, refused unless it's JSON's true or false (whose
    /// numbers carry the "c" type), so 1, 0 or "yes" are never taken for one.
    static func assistantFlag(_ value: Any?, _ field: String) throws -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        guard let n = value as? NSNumber, n.isJSONBool else { throw AssistantError("`\(field)` should be true or false.") }
        return n.boolValue
    }

    /// A note an assistant gives: the app's own note for entries it records by itself is refused, as it lets a pay
    /// statement change the amount.
    static func assistantNote(_ value: Any?) throws -> String? {
        let note = try assistantText(value, "note")
        guard note?.caseInsensitiveCompare(Manual.automaticMemo) != .orderedSame else {
            throw AssistantError("`note` “\(Manual.automaticMemo)” is kept for what the app records by itself. Use other words, or leave it out.")
        }
        return note
    }

    /// A category an assistant names, which the app has and hasn't archived.
    func assistantCategory(_ value: Any?, _ field: String) throws -> UUID? {
        guard let text = try AppData.assistantText(value, field) else { return nil }
        guard let id = categoryID(fromText: text), let c = category(id), !c.isArchived else {
            throw AssistantError("`\(field)` “\(text)” isn't a category the app has. get_finance_context lists them; use the path when two share a name. Nothing was changed.")
        }
        return id
    }

    /// An account an assistant names that a transaction can be typed into: the mortgage's is kept by its own payments.
    func assistantEntryAccount(_ value: Any?) throws -> Account {
        let a = try assistantAccount(value)
        guard a.kind != .mortgage else {
            throw AssistantError("\(a.name) is the mortgage: its payments are recorded with mark_paid on the mortgage payment. Nothing was changed.")
        }
        return a
    }

    mutating func assistantRecordTransaction(_ args: [String: Any], today: Day) throws -> AssistantResult {
        do { return try recordTransaction(args, today: today) } catch let e as AssistantError { throw e.nothingChanged }
    }

    private mutating func recordTransaction(_ args: [String: Any], today: Day) throws -> AssistantResult {
        func text(_ k: String) throws -> String { try AppData.assistantText(args[k], k) ?? "" }
        let kindText = try text("kind").lowercased()
        guard let kind = kindText.isEmpty ? .spending : Manual.Kind(rawValue: kindText) else {
            throw AssistantError("`kind` should be spending, income or transfer. Nothing was changed.")
        }
        guard let amount = AppData.cents(args["amount"]), amount > 0 else {
            throw AssistantError("`amount` should be dollars, more than zero. Nothing was changed.")
        }
        let account = try assistantEntryAccount(args["account"])
        let date = try AppData.assistantDay(args["date"], "date") ?? today
        guard date <= today else {
            throw AssistantError("`date` is after today. Something that hasn't happened yet belongs in Scheduled (add_scheduled_item). Nothing was changed.")
        }
        var to: Account?
        if kind == .transfer {
            guard args["toAccount"] != nil else { throw AssistantError("A transfer needs `toAccount`, where the money went. Nothing was changed.") }
            to = try assistantEntryAccount(args["toAccount"])
            guard to?.id != account.id else { throw AssistantError("`toAccount` is the same account the money left. Nothing was changed.") }
            guard args["category"] == nil, args["lines"] == nil else {
                throw AssistantError("A transfer between the user's own accounts isn't filed under a category or split into lines. Nothing was changed.")
            }
        } else if args["toAccount"] != nil {
            throw AssistantError("`toAccount` is for a transfer; give kind: transfer. Nothing was changed.")
        }
        let category = try assistantCategory(args["category"], "category")
        let lines = try assistantLines(args["lines"])
        let split = lines.reduce(0) { $0 + $1.amount }
        guard split <= amount else {
            throw AssistantError("The lines add up to \(Money.format(split)), more than the \(Money.format(amount)) amount. Nothing was changed.")
        }
        let signed = kind == .income ? amount : -amount
        if try AppData.assistantFlag(args["again"], "again") != true,
           let same = transactions.first(where: { $0.accountID == account.id && $0.date == date && $0.amount == signed }) {
            // Which one it is, only to an assistant that may read the user's transactions.
            let which = settings.claudeReads == true ? " (“\(same.payee)”, id \(same.id.uuidString))" : ""
            throw AssistantError("\(Money.format(amount)) is already recorded on \(account.name) on \(date.medium)\(which). If this is another one, send it again with again: true. Nothing was changed.")
        }

        let entry = Manual.Entry(kind: kind, accountID: account.id, toAccountID: to?.id, amount: amount, date: date,
                                 payee: try text("payee"), categoryID: category, memo: try AppData.assistantNote(args["note"]) ?? "", lines: lines)
        let ids = Manual.save(entry, from: nil, in: &self)
        guard let t = transactions.first(where: { $0.id == ids.first }) else { throw AssistantError("It couldn't be recorded. Nothing was changed.") }
        let move = assistantMove(signed, account.id, to: to?.id)
        var s = "Recorded “\(t.payee)”: \(move), dated \(date.medium)"
        if let c = t.categoryID, !t.isTransfer { s += ", under \(path(of: c))" }
        s += ". Its id is \(t.id.uuidString)."
        if let rule = t.ruleID, let nominal = t.fulfills, let name = Manual.fulfilsName(Manual.Fulfilment(key: rule, nominal: nominal), in: self) {
            s += " It was matched to \(name), expected \(nominal.medium), which is now off the forecast."
            // Only when it's the scheduled item's: a waiting receipt can file one whose item has no category.
            if category == nil, let c = t.categoryID, rules.first(where: { $0.id == rule })?.categoryID == c { s += " Its category came from there." }
        }
        // Counted as saved: the sheet's save splits one the app has lines for (a pay statement, a bill, a receipt).
        if let saved = t.lines, !saved.isEmpty {
            let n = "\(saved.count) line\(saved.count == 1 ? "" : "s")"
            s += lines.isEmpty ? " The app split it into \(n) from what it already has for it." : " It's split into \(n)."
        }
        return AssistantResult(text: s, banner: "recorded \(t.payee) (\(move)).")
    }

    /// A split as the sheet takes it: each part named, positive, filed under its own category or the transaction's.
    func assistantLines(_ value: Any?) throws -> [LineItem] {
        guard let value, !(value is NSNull) else { return [] }
        guard let raw = value as? [[String: Any]] else { throw AssistantError("`lines` should be a list of {name, amount, category}. Nothing was changed.") }
        return try raw.enumerated().map { i, l in
            guard let name = try AppData.assistantText(l["name"], "lines[\(i + 1)].name") else {
                throw AssistantError("Line \(i + 1) needs a `name`. Nothing was changed.")
            }
            guard let amount = AppData.cents(l["amount"]), amount > 0 else {
                throw AssistantError("Line \(i + 1)'s `amount` should be dollars, more than zero. Nothing was changed.")
            }
            return LineItem(name: name, amount: amount, categoryID: try assistantCategory(l["category"], "lines[\(i + 1)].category"))
        }
    }
}

extension NSNumber {
    /// Whether this is JSON's true or false: JSONSerialization gives those as numbers too, of C's char type ("c") on the
    /// Mac and off it, so an assistant's true is never taken for 1, nor 1 for true.
    var isJSONBool: Bool { String(cString: objCType) == "c" }
}
