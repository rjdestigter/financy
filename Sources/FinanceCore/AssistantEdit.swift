import Foundation

// edit_transaction: fixes a recorded transaction ("that was $42, not $24") or says it's a move between the user's own
// accounts. It saves what the sheet's Edit… saves (`Manual.opened`, `Manual.save`): one typed in can change anything and
// is recorded again, so it gets a new id; one from a statement keeps the bank's amount, date and account.

extension AssistantTools {
    nonisolated(unsafe) static let editTool: [String: Any] = [
        "name": "edit_transaction",
        "description": "Fixes a transaction that's already recorded, like the app's Edit…: its amount, date or account (only one typed in by hand: one from a statement keeps what the bank reported), its description or note, or whether it's a move between the user's own accounts. Pick it out with `id` (from get_calendar), or with `payee`, `date` and, if there's more than one that day, `amount`. Its category is changed with categorize_transaction. One typed in is recorded again with the change, so it gets a new id, which the answer gives. \(undoAndSwitch)",
        "inputSchema": ["type": "object",
                        "properties": [
                            "id": ["type": "string", "description": "The transaction's id from get_calendar or record_transaction."],
                            "payee": ["type": "string", "description": "The description, or part of it, to find it."],
                            "date": ["type": "string", "description": "yyyy-mm-dd of the transaction, to find it."],
                            "amount": ["type": "number", "description": "Dollars, positive, to tell it from others that day."],
                            "newAmount": ["type": "number", "description": "Typed-in only: the right amount, dollars, positive."],
                            "newDate": ["type": "string", "description": "Typed-in only: yyyy-mm-dd it happened, today or earlier."],
                            "newAccount": ["type": "string", "description": "Typed-in only: the account it was really paid from or into."],
                            "newPayee": ["type": "string", "description": "A new description."],
                            "note": ["type": "string", "description": "A new note; an empty string clears it."],
                            "transfer": ["type": "boolean", "description": "true: it's a move between the user's own accounts; false: it isn't."],
                            "toAccount": ["type": "string", "description": "Typed-in transfers only: where the money went."]]]
    ]
}

extension AppData {
    mutating func assistantEditTransaction(_ args: [String: Any], today: Day) throws -> AssistantResult {
        do { return try editTransaction(args, today: today) } catch let e as AssistantError { throw e.nothingChanged }
    }

    private mutating func editTransaction(_ args: [String: Any], today: Day) throws -> AssistantResult {
        guard args["category"] == nil, args["lines"] == nil else {
            throw AssistantError("A transaction's category is changed with categorize_transaction; its lines in the app.")
        }
        let found = transactions[try assistantTransaction(args)]
        guard let opened = Manual.opened(found.id, in: self), let t = opened.transaction else { throw AssistantError("It couldn't be opened.") }
        let reads = settings.claudeReads == true
        let label = reads ? "“\(t.payee)” on \(t.date.medium) (\(assistantMove(t.amount, t.accountID)))" : "the transaction"
        var e = opened.entry
        var changes: [String] = []

        let newAmount = try AppData.optionalCents(args["newAmount"], "newAmount")
        let newDate = try AppData.assistantDay(args["newDate"], "newDate")
        let newAccount = try args["newAccount"].map { try assistantEntryAccount($0) }
        if !t.isManual, newAmount != nil || newDate != nil || newAccount != nil {
            throw AssistantError("\(label.capitalizedFirst) came from a statement, so its amount, date and account stay as the bank reported them.")
        }
        if let a = newAmount {
            guard a > 0 else { throw AssistantError("`newAmount` should be dollars, more than zero.") }
            let split = e.lines.reduce(0) { $0 + $1.amount }
            guard split <= a else {
                // Their total only to an assistant that may read the user's transactions.
                let total = reads ? " \(Money.format(split))," : ""
                throw AssistantError("Its lines add up to\(total) more than \(Money.format(a)). The user can change the lines in the app.")
            }
            if a != e.amount { e.amount = a; changes.append("amount \(Money.format(a))") }
        }
        if let d = newDate {
            guard d <= today else { throw AssistantError("`newDate` is after today. Something that hasn't happened yet belongs in Scheduled.") }
            if d != e.date { e.date = d; changes.append("date \(d.medium)") }
        }
        if let a = newAccount, a.id != e.accountID { e.accountID = a.id; changes.append("account \(a.name)") }
        if let p = try AppData.assistantText(args["newPayee"], "newPayee"), p != e.payee {
            e.payee = p; changes.append("description “\(p)”")
        }
        // An empty note clears it, so blank isn't taken as left out here.
        if args["note"] != nil, !(args["note"] is NSNull) {
            guard let raw = args["note"] as? String else { throw AssistantError("`note` should be text.") }
            let n = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if n != e.memo { e.memo = n; changes.append(n.isEmpty ? "note cleared" : "note “\(n)”") }
        }

        if args["transfer"] != nil, !(args["transfer"] is NSNull), !(args["transfer"] is Bool) {
            throw AssistantError("`transfer` should be true or false.")
        }
        let wantsTransfer = args["transfer"] as? Bool
        if args["toAccount"] != nil, wantsTransfer == false || (wantsTransfer == nil && e.kind != .transfer) {
            throw AssistantError("`toAccount` is for a transfer; give transfer: true.")
        }
        if wantsTransfer == true || (args["toAccount"] != nil && e.kind == .transfer) {
            guard !t.isSplit else {
                throw AssistantError("\(label.capitalizedFirst) is split into lines, each with its own category, so it can't be a transfer. The user can change it in the app.")
            }
            if t.isManual {
                guard args["toAccount"] != nil || e.toAccountID != nil else {
                    throw AssistantError("A typed-in transfer needs `toAccount`, where the money went.")
                }
                if args["toAccount"] != nil { e.toAccountID = try assistantEntryAccount(args["toAccount"]).id }
                guard e.toAccountID != e.accountID else { throw AssistantError("`toAccount` is the account the money left.") }
                // Money that came in arrived from the other account: the transfer runs the other way.
                if e.kind == .income, let to = e.toAccountID { (e.accountID, e.toAccountID) = (to, e.accountID) }
            } else if args["toAccount"] != nil {
                throw AssistantError("A transfer from a statement has its other side in that account's own statement, so `toAccount` isn't needed.")
            }
            if e.kind != .transfer || e.toAccountID != opened.entry.toAccountID {
                e.kind = .transfer
                changes.append("a transfer\(self.account(e.toAccountID).map { " to \($0.name)" } ?? " between the user's own accounts")")
            }
        } else if wantsTransfer == false, e.kind == .transfer {
            e.kind = t.amount > 0 ? .income : .spending
            e.toAccountID = nil
            changes.append("not a transfer")
        }

        if e.kind == .transfer, e.toAccountID != nil, e.toAccountID == e.accountID {
            throw AssistantError("A transfer can't go to the account the money left.")
        }
        guard !changes.isEmpty else { return AssistantResult(text: "\(label.capitalizedFirst) already is as asked. Nothing changed.") }
        let ids = Manual.save(e, from: opened, in: &self)
        let id = ids.first.map(\.uuidString) ?? t.id.uuidString
        var text = "Changed \(label): \(changes.joined(separator: ", "))."
        text += t.isManual ? " It was recorded again with the change; its id is now \(id)." : " Its id is still \(id)."
        if e.kind == .transfer, ids.count == 2 { text += " Both sides of the transfer changed." }
        let banner = "edited \(e.payee.isEmpty ? t.payee : e.payee) (\(e.date.medium)): \(changes.joined(separator: ", "))."
        return AssistantResult(text: text, banner: banner)
    }
}
