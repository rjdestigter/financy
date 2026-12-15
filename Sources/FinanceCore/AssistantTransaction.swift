import Foundation

// get_transaction, update_transaction and delete_transaction: one recorded transaction, by its id, in full. Reading it
// needs the reading switch, as get_calendar does; changing it the acting switch, with Undo in the banner. Deleting is
// never done by the tool: Financy asks the person in its own window (`AssistantConfirm`), and deletes it only when
// they say so.

extension AssistantTools {
    nonisolated(unsafe) static let lineFields: [String: Any] = [
        "name": ["type": "string"],
        "amount": ["type": "number", "description": "Dollars, positive in the transaction's direction; negative for a discount."],
        "category": ["type": "string", "description": "A category path from get_finance_context; leave out to file it under the transaction's."],
        "quantity": ["type": "number"],
        "unit": ["type": "string", "description": "e.g. jug, kg"],
        "item": ["type": "string", "description": "The catalogue item to link it to, by name; an empty string unlinks it. Left out: the item named like the line, if there is one."]
    ]

    nonisolated(unsafe) static let transactionTools: [[String: Any]] = [
        ["name": "get_transaction",
         "description": "One recorded transaction in full, by its id (from get_calendar, list_receipts, get_finance_context's matched receipts, add_receipt or record_transaction): its account, amount, date, description, note, category, where it came from (a statement or typed in), every line (number, name, category, quantity, unit, amount, catalogue item) and the receipt linked to it, if any. Works only when the user has turned on \"\(readingSwitch)\" in the app.",
         "inputSchema": ["type": "object", "required": ["id"],
                         "properties": ["id": ["type": "string", "description": "The transaction's id."]]],
         "annotations": ["readOnlyHint": true]],
        ["name": "update_transaction",
         "description": "Changes a recorded transaction by its id: its description, note, category, and its lines (replace them all with `lines`, or change some with `editLines`: rename, recategorize, change quantity, unit or amount, relink to a catalogue item). The lines must add up to the transaction's amount to the cent, or nothing changes. Its account and date can change only for one typed in (one from a statement keeps what the bank reported); that records it again, so it gets a new id, which the answer gives. The answer says what changed, line by line. \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["id"],
                         "properties": [
                            "id": ["type": "string", "description": "The transaction's id from get_transaction or get_calendar."],
                            "description": ["type": "string", "description": "A new description."],
                            "note": ["type": "string", "description": "A new note; an empty string clears it."],
                            "category": ["type": "string", "description": "A category path; what its lines don't file goes under it."],
                            "account": ["type": "string", "description": "Typed-in only: the account it was really in, by name."],
                            "date": ["type": "string", "description": "Typed-in only: yyyy-mm-dd it happened, today or earlier."],
                            "lines": ["type": "array", "description": "Every line, replacing the ones there. An empty list takes the lines off.",
                                      "items": ["type": "object", "required": ["name", "amount"], "properties": lineFields]],
                            "editLines": ["type": "array", "description": "Changes to some lines, by number as get_transaction gives it.",
                                          "items": ["type": "object", "required": ["line"],
                                                    "properties": lineFields.merging(["line": ["type": "integer", "description": "The line's number from get_transaction, from 1."]]) { a, _ in a }]]]]],
        ["name": "delete_transaction",
         "description": "Asks the user to delete a recorded transaction, by its id. It isn't deleted by this call: Financy asks the user in its own window, and deletes it only if they choose Delete (and they can undo it from the banner). A receipt matched to it goes back to waiting. Tell the user to look at Financy. \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["id"],
                         "properties": ["id": ["type": "string", "description": "The transaction's id from get_transaction or get_calendar."]]]]
    ]
}

/// The app's question before an assistant's delete: who asked, and which transaction, as the app describes it.
public struct AssistantConfirm: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var transactionID: UUID
    /// The transaction as the app shows it, e.g. "“Costco” on Dec 10, 2026, −$52.85 from Visa".
    public var what: String
    /// The assistant's name as its app gave it, nil when it gave none.
    public var who: String?
    public var date: Date

    public init(transactionID: UUID, what: String, who: String?, date: Date) {
        id = UUID(); self.transactionID = transactionID; self.what = what; self.who = who; self.date = date
    }

    /// "Claude asked to delete “Costco” on Dec 10, 2026, −$52.85 from Visa."
    public var line: String { "\(AssistantClient.subject(who)) asked to delete \(what)." }

    /// An unanswered question goes after this long, as the switch questions do.
    public static let lapse: TimeInterval = AssistantAsking.lapse
}

extension AppData {
    /// "“Costco” on Dec 10, 2026, −$52.85 from Visa", what the app's question names.
    public func describe(_ t: Transaction) -> String {
        "“\(t.payee)” on \(t.date.medium), \(assistantMove(t.amount, t.accountID))"
    }

    /// What choosing Delete did.
    public enum ConfirmedDelete: Equatable, Sendable {
        /// Deleted; what it was, for the banner.
        case deleted(String)
        /// It isn't there any more.
        case gone
        /// It changed after the question was asked (its description, date, amount or account), so it wasn't deleted:
        /// the person said yes to what it was, not to what it is now.
        case changed
    }

    /// The person chose Delete: deletes the transaction (and the other side of a transfer typed in), if it's still
    /// here and still what the question named.
    public mutating func confirmDelete(_ c: AssistantConfirm) -> ConfirmedDelete {
        guard let t = transactions.first(where: { $0.id == c.transactionID }) else { return .gone }
        let what = describe(t)
        guard what == c.what else { return .changed }
        Manual.delete(t.id, in: &self)
        return .deleted(what)
    }

    func transactionByID(_ args: [String: Any]) throws -> Int {
        guard let raw = try AppData.assistantText(args["id"], "id") else { throw AssistantError("It needs the transaction's `id`.") }
        guard let u = UUID(uuidString: raw), let i = transactions.firstIndex(where: { $0.id == u }) else {
            throw AssistantError("No recorded transaction has the id \(raw). get_calendar or list_receipts give the ids.")
        }
        return i
    }

    // MARK: get_transaction

    func assistantGetTransaction(_ args: [String: Any]) throws -> AssistantResult {
        let t = transactions[try transactionByID(args)]
        func dollars(_ c: Cents) -> NSDecimalNumber { AppData.dollars(c) }
        var o: [String: Any] = [
            "id": t.id.uuidString, "account": account(t.accountID)?.name ?? "?", "amount": dollars(t.amount),
            "date": t.date.description, "description": t.payee, "note": t.memo,
            "from": t.isManual ? "typed in" : "statement", "isTransfer": t.isTransfer
        ]
        if let c = t.categoryID { o["category"] = path(of: c) }
        if let p = Manual.partner(of: t, in: self) { o["otherSide"] = ["id": p.id.uuidString, "account": account(p.accountID)?.name ?? "?"] }
        let lines = t.lines ?? []
        o["lines"] = lines.enumerated().map { i, l -> [String: Any] in
            var x: [String: Any] = ["line": i + 1, "name": l.name, "amount": dollars(l.amount)]
            if let c = l.categoryID { x["category"] = path(of: c) }
            if let q = l.quantity { x["quantity"] = q }
            if let u = l.unit, !u.isEmpty { x["unit"] = u }
            if let it = item(l.itemID) { x["item"] = it.name }
            if l.billLineID != nil { x["billLine"] = true }
            return x
        }
        if !lines.isEmpty { o["notCoveredByLines"] = dollars(abs(t.unassigned)) }
        if let s = (receipts ?? []).first(where: { $0.transactionID == t.id }) {
            var r: [String: Any] = ["store": s.receipt.store, "date": s.receipt.date.description, "total": dollars(s.receipt.totalCents)]
            if let tm = s.receipt.time { r["time"] = tm }
            r.merge(receiptPayment(s.receipt)) { a, _ in a }
            o["receipt"] = r
        }
        return AssistantResult(text: AppData.json(o), looked: "a transaction")
    }

    // MARK: update_transaction

    mutating func assistantUpdateTransaction(_ args: [String: Any], today: Day) throws -> AssistantResult {
        do { return try updateTransaction(args, today: today) } catch let e as AssistantError { throw e.nothingChanged }
    }

    /// One line from the assistant's fields, on top of `base` (for editLines) or new (for lines).
    private mutating func assistantLine(_ x: [String: Any], base: LineItem?, label: String, notes: inout [String]) throws -> LineItem {
        var l = base ?? LineItem(name: "", amount: 0)
        let name = try AppData.assistantText(x["name"], "\(label).name")
        if let n = name { l.name = n }
        guard !l.name.isEmpty else { throw AssistantError("\(label.capitalizedFirst) needs a `name`.") }
        if x["amount"] != nil {
            guard let c = AppData.cents(x["amount"]) else { throw AssistantError("`\(label).amount` should be dollars.") }
            l.amount = c
        } else if base == nil { throw AssistantError("\(label.capitalizedFirst) needs an `amount`.") }
        if x["category"] != nil {
            if let s = x["category"] as? String, s.trimmingCharacters(in: .whitespaces).isEmpty { l.categoryID = nil }
            else { l.categoryID = try assistantCategory(x["category"], "\(label).category") }
        }
        if x["quantity"] != nil {
            if x["quantity"] is NSNull { l.quantity = nil }
            else if let q = x["quantity"] as? Double ?? (x["quantity"] as? Int).map(Double.init) { l.quantity = q }
            else { throw AssistantError("`\(label).quantity` should be a number.") }
        }
        if x["unit"] != nil {
            guard x["unit"] is NSNull || x["unit"] is String else { throw AssistantError("`\(label).unit` should be text.") }
            l.unit = (x["unit"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        }
        if let raw = x["item"] {
            guard raw is NSNull || raw is String else { throw AssistantError("`\(label).item` should be a catalogue item's name.") }
            if let n = (raw as? String)?.trimmingCharacters(in: .whitespaces), !n.isEmpty {
                guard let it = item(matching: n) else {
                    throw AssistantError("“\(n)” isn't a catalogue item. list_items lists them.")
                }
                l.itemID = it.id
            } else {
                // Unlinked, a line named like an item would be linked again by the app (`linkLines`).
                if let it = item(matching: l.name) {
                    guard settings.allows(.reading) else {
                        throw AssistantError("That line's name is how a catalogue item is named or written, so the app links the line to it. Give the line another name, or take that writing off the item with remove_written_as.")
                    }
                    throw AssistantError("“\(l.name)” is how the catalogue item “\(it.name)” is named or written, so the app links the line to it. Give the line another name, or take that writing off the item with remove_written_as.")
                }
                l.itemID = nil
            }
        } else if name != nil, base == nil || Catalog.key(name!) != Catalog.key(base!.name) {
            // Renamed, or new: linked to the item of that name, if there's one.
            let was = item(l.itemID)
            l.itemID = item(matching: l.name)?.id
            if let was, l.itemID != was.id, settings.allows(.reading) {
                notes.append("“\(l.name)” is no longer linked to the catalogue item “\(was.name)”" + (item(l.itemID).map { "; it's linked to “\($0.name)”" } ?? "; no item has that name (rename_item or add_written_as can link it)") + ".")
            }
        }
        return l
    }

    private mutating func updateTransaction(_ args: [String: Any], today: Day) throws -> AssistantResult {
        let i = try transactionByID(args)
        let t = transactions[i]
        // Without the reading switch, nothing the transaction already holds is told: only what the assistant sent.
        let reads = settings.allows(.reading)
        let label = reads ? describe(t) : "the transaction"
        var changes: [String] = [], notes: [String] = []
        var updated = t

        if let d = try AppData.assistantText(args["description"], "description"), d != t.payee {
            updated.payee = d; changes.append("description “\(d)”")
        }
        if args["note"] != nil, !(args["note"] is NSNull) {
            let n = try AppData.assistantNote(args["note"]) ?? ""
            if n != t.memo { updated.memo = n; changes.append(n.isEmpty ? "note cleared" : "note “\(n)”") }
        }
        if args["category"] != nil {
            guard !t.isTransfer else { throw AssistantError("\(label.capitalizedFirst) is a move between the user's own accounts, so it isn't filed under a category.") }
            let c = try assistantCategory(args["category"], "category")
            if c != t.categoryID { updated.categoryID = c; changes.append("category \(c.map { path(of: $0) } ?? "none")") }
        }

        let before = t.lines ?? []
        var lines = before
        var amountsChanged = false
        if let raw = args["lines"] {
            guard let list = raw as? [[String: Any]] else { throw AssistantError("`lines` should be a list of lines.") }
            lines = try list.enumerated().map { k, x in try assistantLine(x, base: nil, label: "line \(k + 1)", notes: &notes) }
            amountsChanged = true
        }
        if let raw = args["editLines"] {
            guard let list = raw as? [[String: Any]] else { throw AssistantError("`editLines` should be a list of changes.") }
            for x in list {
                guard let n = x["line"] as? Int, (1...max(lines.count, 1)).contains(n), n <= lines.count else {
                    throw AssistantError("`editLines` names a line the transaction doesn't have" + (reads ? ": lines go from 1 to \(lines.count)." : "."))
                }
                let was = lines[n - 1]
                lines[n - 1] = try assistantLine(x, base: was, label: "line \(n)", notes: &notes)
                if lines[n - 1].amount != was.amount { amountsChanged = true }
            }
        }
        if lines != before, !lines.isEmpty, t.isTransfer, before.isEmpty {
            throw AssistantError("A move between the user's own accounts isn't split into lines.")
        }
        if amountsChanged, !lines.isEmpty {
            let sum = lines.reduce(0) { $0 + $1.amount }
            guard sum == abs(t.amount) else {
                throw AssistantError(reads ? "The lines add up to \(Money.format(sum)), not the transaction's \(Money.format(abs(t.amount))). They must match to the cent."
                                           : "The lines don't add up to the transaction's amount. They must match to the cent.")
            }
        }
        let lineChanges = AppData.lineChanges(before, lines, newlyMatched: false)
        if lines != before {
            updated.lines = lines.isEmpty ? nil : lines
            let edited = reads ? "lines: " + lineChanges.joined(separator: "; ") : "lines changed (\(lines.count) now)"
            changes.append(lines.isEmpty ? "lines taken off" : before.isEmpty ? "split into \(lines.count) lines" : edited)
        }

        // Account and date: only for one typed in, which is recorded again.
        let newAccount = try args["account"].flatMap { $0 is NSNull ? nil : $0 }.map { try assistantEntryAccount($0) }
        let newDate = try AppData.assistantDay(args["date"], "date")
        let moves = (newAccount.map { $0.id != t.accountID } ?? false) || (newDate.map { $0 != t.date } ?? false)
        if moves {
            guard t.isManual else {
                throw AssistantError("\(label.capitalizedFirst) came from a statement, so its account and date stay as the bank reported them.")
            }
            guard !t.isTransfer, t.pairID == nil else { throw AssistantError("A transfer's accounts are changed with edit_transaction.") }
            if let d = newDate, d > today { throw AssistantError("`date` is after today. Something that hasn't happened yet belongs in Scheduled.") }
        }
        guard !changes.isEmpty || moves else { return AssistantResult(text: "\(label.capitalizedFirst) already is as asked. Nothing changed.") }

        updated.needsReview = !updated.isFiled
        transactions[i] = updated
        var id = t.id
        if moves, let opened = Manual.opened(t.id, in: self) {
            var e = opened.entry
            if let a = newAccount, a.id != e.accountID { e.accountID = a.id; changes.append("account \(a.name)") }
            if let d = newDate, d != e.date { e.date = d; changes.append("date \(d.medium)") }
            // Its receipt goes with it to the new id before waiting ones are matched, so its lines aren't put back
            // over the ones just given (`Manual.save` does that for the app's own sheet too).
            id = Manual.save(e, from: opened, in: &self).first ?? t.id
        } else {
            // Left with no lines, a receipt waiting for it can match it now.
            matchWaitingReceipts()
        }
        linkLines()
        var text = "Changed \(label): \(changes.joined(separator: ", "))."
        text += id == t.id ? " Its id is still \(id.uuidString)." : " It was recorded again with the change; its id is now \(id.uuidString)."
        if !notes.isEmpty { text += "\n" + notes.joined(separator: "\n") }
        if let k = (receipts ?? []).first(where: { $0.transactionID == id }), let tx = transactions.first(where: { $0.id == id }),
           !receiptBelongs(k.receipt, in: tx) {
            text += "\nIts receipt (\(k.receipt.store)) was paid with a card that isn't on \(account(tx.accountID)?.name ?? "that account")."
        }
        return AssistantResult(text: text, banner: "edited \(updated.payee) (\(t.date.medium)): \(changes.joined(separator: ", ")).")
    }

    // MARK: delete_transaction

    func assistantDeleteTransaction(_ args: [String: Any], client: String?) throws -> AssistantResult {
        let t = transactions[try transactionByID(args)]
        let what = describe(t)
        // The app's question names it in full; the answer only when the assistant may read transactions.
        let told = settings.allows(.reading) ? what : "the transaction"
        var text = "Financy is asking the user, in its own window, whether to delete \(told). Nothing is deleted unless they choose Delete there; tell them to look at Financy. get_transaction says afterwards whether it's still there."
        if let s = (receipts ?? []).first(where: { $0.transactionID == t.id }) { text += " If it's deleted, the receipt from \(s.receipt.store) goes back to waiting." }
        // Only a side typed in goes with it: one from a statement stays.
        if Manual.partner(of: t, in: self)?.isManual == true { text += " The other side of this transfer goes with it." }
        var r = AssistantResult(text: text)
        r.confirm = AssistantConfirm(transactionID: t.id, what: what, who: client, date: Date())
        return r
    }
}
