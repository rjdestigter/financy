import Foundation

// Receipt files: what was bought, line by line, in a small JSON format (docs/receipt-format.md) that you, a
// script or Claude can write from a photo or an emailed receipt. A receipt is matched to the card or bank
// transaction it was paid with, and becomes that transaction's lines. Until the statement with that
// transaction is imported, it waits and is matched on import.

/// A receipt file. Amounts are in dollars, as printed.
public struct Receipt: Codable, Hashable, Sendable {
    public static let formatName = "finances-receipt"
    /// Always "finances-receipt".
    public var format: String
    public var version: Int
    /// Where, as printed, e.g. "Costco Wholesale #548".
    public var store: String
    public var date: Day
    /// "14:32", when printed.
    public var time: String?
    public var lines: [ReceiptLine]
    /// Taxes, e.g. GST.
    public var taxes: [ReceiptTax]?
    public var subtotal: Double?
    /// What was paid. Negative for a refund.
    public var total: Double
    public var payment: ReceiptPayment?
    /// Where it came from, e.g. "Photo IMG_2041.jpg".
    public var source: String?
    public var note: String?

    public init(store: String, date: Day, lines: [ReceiptLine], taxes: [ReceiptTax]? = nil, total: Double,
                time: String? = nil, subtotal: Double? = nil, payment: ReceiptPayment? = nil, source: String? = nil,
                note: String? = nil) {
        format = Receipt.formatName; version = 1
        self.store = store; self.date = date; self.time = time; self.lines = lines; self.taxes = taxes
        self.subtotal = subtotal; self.total = total; self.payment = payment; self.source = source; self.note = note
    }

    public var totalCents: Cents { Receipts.cents(total) }
    /// Store, date and total: a purchase read twice has the same key, and so can two alike on one day.
    public var key: String { "\(Catalog.key(store))|\(date)|\(totalCents)" }

    /// Whether this is `other` read again: the same key, and the same time when both print one, else the same lines
    /// as printed (a corrected amount still counts). Two purchases alike in all of that can't be told apart.
    public func isSameReceipt(as other: Receipt) -> Bool {
        guard key == other.key else { return false }
        if let a = time, let b = other.time { return a == b }
        return printedLines == other.printedLines
    }

    var printedLines: [String] { lines.map { Catalog.key($0.text) }.sorted() }
}

public struct ReceiptLine: Codable, Hashable, Sendable {
    /// As printed, e.g. "KS MLK 2% 4L".
    public var text: String
    /// What it is in plain words, e.g. "Milk 2% 4L". Becomes (or finds) the catalogue item.
    public var name: String?
    public var quantity: Double?
    /// e.g. "jug", "kg".
    public var unit: String?
    public var unitPrice: Double?
    /// The line's total; negative for a discount or coupon.
    public var amount: Double
    /// A category name or path, e.g. "Groceries" or "Food › Groceries".
    public var category: String?

    public init(text: String, name: String? = nil, quantity: Double? = nil, unit: String? = nil, unitPrice: Double? = nil,
                amount: Double, category: String? = nil) {
        self.text = text; self.name = name; self.quantity = quantity; self.unit = unit; self.unitPrice = unitPrice
        self.amount = amount; self.category = category
    }
}

public struct ReceiptTax: Codable, Hashable, Sendable {
    public var name: String
    public var amount: Double
    public init(name: String, amount: Double) { self.name = name; self.amount = amount }
}

public struct ReceiptPayment: Codable, Hashable, Sendable {
    /// e.g. "Visa", "Debit", "Cash".
    public var method: String?
    /// Last four digits of the card, which can pick the account.
    public var last4: String?
    public init(method: String? = nil, last4: String? = nil) { self.method = method; self.last4 = last4 }
}

/// A receipt the app has read.
public struct StoredReceipt: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var receipt: Receipt
    public var fileName: String
    public var added: Date
    /// The transaction it's matched to; nil while it waits for the statement.
    public var transactionID: UUID?

    public init(id: UUID = UUID(), receipt: Receipt, fileName: String, added: Date = Date(), transactionID: UUID? = nil) {
        self.id = id; self.receipt = receipt; self.fileName = fileName; self.added = added; self.transactionID = transactionID
    }
}

public enum ReceiptError: LocalizedError {
    case notAReceipt
    case unsupportedVersion(Int)
    case problems([String])
    public var errorDescription: String? {
        switch self {
        case .notAReceipt: "It isn't a receipt file."
        case .unsupportedVersion(let v): "It's receipt format version \(v); this app reads version 1."
        case .problems(let p): p.joined(separator: " ")
        }
    }
}

public enum Receipts {
    static func cents(_ dollars: Double) -> Cents { Int((dollars * 100).rounded()) }

    /// Days a card can post a purchase before and after the receipt's date.
    public static let daysBefore = 1
    public static let daysAfter = 5

    /// Whether a transaction could be the one a receipt was paid with: the same amount, from the day before the
    /// receipt to five days after (cards post late), not a transfer and not already split.
    public static func fits(_ r: Receipt, _ t: Transaction) -> Bool {
        let days = r.date.days(until: t.date)
        return !t.isTransfer && !t.isSplit && t.amount == -r.totalCents && days >= -daysBefore && days <= daysAfter
    }

    /// Whether the transaction's description or note names the receipt's store.
    static func names(_ r: Receipt, _ t: Transaction) -> Bool {
        let words = Catalog.key(r.store).split(separator: " ").filter { $0.count >= 3 && !$0.allSatisfy(\.isNumber) }
        let p = Catalog.key(t.payee + " " + t.memo)
        return words.contains { p.contains($0) }
    }

    /// The refusal for a receipt's or bill's figures when one is past what the app can hold (`Money.largestDollars`),
    /// which would stop it when turned into cents; nil when they all fit.
    static func pastLargest(_ amounts: [Double]) -> String? {
        guard amounts.contains(where: { Money.cents(checking: $0) == nil }) else { return nil }
        return "It couldn't be read: an amount is past \(Money.format(Money.cents(Money.largestDollars), decimals: false))."
    }

    /// Whether these bytes look like a receipt file rather than a statement.
    public static func isReceipt(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return obj["format"] as? String == Receipt.formatName
    }

    /// Reads and checks a receipt file: its lines and taxes must add up to the total, to the cent.
    public static func read(_ data: Data) throws -> Receipt {
        guard isReceipt(data) else { throw ReceiptError.notAReceipt }
        let r: Receipt
        do { r = try JSONDecoder().decode(Receipt.self, from: data) }
        catch { throw ReceiptError.problems(["It couldn't be read: \(describe(error))"]) }
        guard r.version == 1 else { throw ReceiptError.unsupportedVersion(r.version) }
        let amounts = [r.total] + (r.subtotal.map { [$0] } ?? []) + r.lines.map(\.amount) + (r.taxes ?? []).map(\.amount)
        if let past = pastLargest(amounts) { throw ReceiptError.problems([past]) }
        var problems: [String] = []
        if r.store.trimmingCharacters(in: .whitespaces).isEmpty { problems.append("It has no store.") }
        if r.lines.isEmpty { problems.append("It has no lines.") }
        let sum = r.lines.reduce(0) { $0 + cents($1.amount) } + (r.taxes ?? []).reduce(0) { $0 + cents($1.amount) }
        if sum != r.totalCents {
            problems.append("Its lines and taxes add up to \(Money.format(sum)), not the total of \(Money.format(r.totalCents)).")
        }
        if !problems.isEmpty { throw ReceiptError.problems(problems) }
        return r
    }

    /// A file that couldn't be decoded, in words: which field is missing or has the wrong kind of value.
    public static func describe(_ error: Error) -> String {
        if case DecodingError.keyNotFound(let k, _) = error { return "“\(k.stringValue)” is missing." }
        if case DecodingError.typeMismatch(_, let c) = error { return "“\(c.codingPath.map(\.stringValue).joined(separator: "."))” has the wrong kind of value." }
        if case DecodingError.dataCorrupted(let c) = error { return c.debugDescription }
        return error.localizedDescription
    }

    /// The category most of a receipt is under: each line counted with its sign on the transaction, so a coupon takes
    /// off its category's share. Only a share above nothing counts; a tie goes to the line listed first.
    static func mainCategory(of lines: [LineItem]) -> UUID? {
        var share: [UUID: Cents] = [:], order: [UUID] = []
        for l in lines {
            guard let c = l.categoryID else { continue }
            if share[c] == nil { order.append(c) }
            share[c, default: 0] += l.amount
        }
        return order.reduce(nil as UUID?) { best, c in
            share[c]! > (best.flatMap { share[$0] } ?? 0) ? c : best
        }
    }

    public static func encode(_ r: Receipt) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(r)
    }
}

public enum ReceiptOutcome: Equatable, Sendable {
    case matched(UUID)
    case waiting
    /// Read before; the copy here was updated.
    case updated(UUID?)
}

/// What a receipt's card says about the account it was paid from (`AppData.receiptCard`).
public enum ReceiptCard: Equatable, Sendable {
    /// It names no card, or a kind of card no account is named for: any account can have it.
    case any
    /// Only these accounts can have it. `byNumber`: they carry the card's last four digits, so a row there is on the
    /// card; otherwise they're named for its kind of card (an "Amex" for American Express) or are bank accounts for
    /// debit.
    case accounts(Set<UUID>, byNumber: Bool)
    /// It gives a card's last four digits that no account carries: it waits until one does.
    case unknownNumber(String)
    /// Paid in cash: no statement has it, so it waits to be recorded.
    case cash
}

/// What happens to the catalogue when a receipt line's name isn't the name of the item its printed text is linked to.
public enum ReceiptNames: String, Sendable, CaseIterable {
    /// Rename the item when no other transaction's line uses it, otherwise make a new item for the name.
    case auto
    /// Rename the item, wherever it's used.
    case rename
    /// Make a new item for the name, and leave the old one as it is.
    case newItem
}

/// What adding a receipt did, in full, for the assistant's answer.
public struct ReceiptAdded: Sendable {
    public var outcome: ReceiptOutcome
    /// The stored receipt's id.
    public var receiptID: UUID
    /// What happened to catalogue items whose name differs from the one given for a line.
    public var catalogue: [String] = []
    /// For a receipt read again: how its transaction's lines changed, line by line, or that they were already so.
    public var lineChanges: [String] = []
    /// Why it's waiting, when its card or payment is the reason.
    public var waitingBecause: String?
    /// For a receipt read again that had been matched in an account its card isn't on: what it let go of.
    public var released: String?
    /// The transaction it was let go from, when it was.
    public var releasedFrom: UUID?
}

extension Account {
    /// The last four digits of each card that pays from this account: those in `cardNumbers`, and the last four of
    /// each run of four or more digits in its import key.
    public var cardEndings: Set<String> {
        var s = Set((cardNumbers ?? []).compactMap(Receipts.lastFour))
        for run in (importKey ?? "").split(whereSeparator: { !$0.isNumber }) where run.count >= 4 { s.insert(String(run.suffix(4))) }
        return s
    }
}

extension Receipts {
    /// The last four digits in text ("•••• 1004", "371449635391004"), or nil with fewer than four.
    public static func lastFour(_ text: String) -> String? {
        let digits = text.filter(\.isNumber)
        return digits.count >= 4 ? String(digits.suffix(4)) : nil
    }

    /// Words in an account's name that mark the card a receipt names by its kind ("American Express", "MC").
    static let cardBrands: [[String]] = [["american express", "amex"], ["visa"], ["mastercard", "master card", "mc"],
                                         ["discover"]]

    /// The brand words a payment method names, or nil.
    static func brand(_ method: String) -> [String]? {
        let k = " \(Catalog.key(method)) "
        return cardBrands.first { $0.contains { k.contains(" \($0) ") } }
    }
}

extension AppData {
    /// The accounts a receipt's payment can be in. Its card's last four digits pick the accounts that carry them (one
    /// card can be on several numbers: a second card, the number a phone wallet reports); a number no account carries
    /// makes it wait. Without digits, a card's kind picks the accounts named for it, debit picks bank accounts, and cash
    /// matches no statement.
    public func receiptCard(_ r: Receipt) -> ReceiptCard {
        if let l4 = r.payment?.last4.flatMap(Receipts.lastFour) {
            let ids = Set(accounts.filter { $0.cardEndings.contains(l4) }.map(\.id))
            return ids.isEmpty ? .unknownNumber(l4) : .accounts(ids, byNumber: true)
        }
        guard let method = r.payment?.method, !Catalog.key(method).isEmpty else { return .any }
        let k = " \(Catalog.key(method)) "
        if k.contains(" cash ") { return .cash }
        if k.contains(" debit ") || k.contains(" interac ") {
            // With no bank account, a debit purchase has nowhere to match: it waits.
            return .accounts(Set(accounts.filter { $0.kind == .chequing || $0.kind == .savings }.map(\.id)), byNumber: false)
        }
        if let words = Receipts.brand(method) {
            let ids = Set(accounts.filter { a in
                let n = " \(Catalog.key(a.name)) "
                return words.contains { n.contains(" \($0) ") }
            }.map(\.id))
            return ids.isEmpty ? .any : .accounts(ids, byNumber: false)
        }
        return .any
    }

    /// Whether a receipt can be in this account, by its card.
    func receiptCard(_ card: ReceiptCard, allows account: UUID) -> Bool {
        switch card {
        case .any: true
        case .accounts(let ids, _): ids.contains(account)
        case .unknownNumber, .cash: false
        }
    }

    /// Why a receipt waits, when its payment is the reason; nil when it's only that no row fits yet.
    public func receiptWaitReason(_ r: Receipt) -> String? {
        switch receiptCard(r) {
        case .unknownNumber(let l4):
            return "No account has a card ending \(l4), so it isn't matched to any account's transactions. Once the user adds \(l4) to the right account's card numbers (Settings › Accounts), it matches there."
        case .cash:
            return "It was paid in cash, so no statement will have it. The user can record it from Items › Receipts."
        case .accounts(let ids, _) where ids.isEmpty:
            return "It was paid by debit, and there's no chequing or savings account for it to match in."
        case .any, .accounts: return nil
        }
    }

    /// Transactions whose lines came from a receipt that has since been removed: a receipt can split them again.
    /// Those from before the app kept which receipt it was are known by the note a receipt gives them.
    func freedFromReceipt(_ t: Transaction, receiptIDs: Set<UUID>, linked: Set<UUID>) -> Bool {
        guard t.isSplit, !linked.contains(t.id) else { return false }
        if let id = t.receiptID { return !receiptIDs.contains(id) }
        return t.memo.hasPrefix("Receipt from ") && t.lines?.contains { $0.billLineID != nil } == false
    }

    /// Whether a transaction could be the one this receipt was paid with: it fits (`Receipts.fits`), or would but for
    /// lines a removed receipt left; its account can have the receipt's card; and no other receipt has it.
    func receiptCanTake(_ r: Receipt, _ t: Transaction, card: ReceiptCard, receiptIDs: Set<UUID>, linked: Set<UUID>) -> Bool {
        guard !linked.contains(t.id), receiptCard(card, allows: t.accountID) else { return false }
        if Receipts.fits(r, t) { return true }
        guard freedFromReceipt(t, receiptIDs: receiptIDs, linked: linked) else { return false }
        let days = r.date.days(until: t.date)
        return !t.isTransfer && t.amount == -r.totalCents && days >= -Receipts.daysBefore && days <= Receipts.daysAfter
    }

    /// The receipt's lines as transaction lines: each linked to a catalogue item (added when the receipt names one
    /// that isn't there yet) and filed under the receipt's category or the item's. Taxes come last, unfiled, so they
    /// count under the transaction's category.
    public mutating func lineItems(for r: Receipt) -> [LineItem] { receiptLines(for: r).lines }

    /// `lineItems(for:)`, saying what happened to the catalogue. A line's name is always the one given: when its
    /// printed text is linked to an item of another name, the line links to the item of the name given if there is
    /// one, otherwise `names` says whether that item is renamed or a new item is made (and the printed text moves to
    /// it). `on` is the transaction the lines are for, whose own lines don't count as the item being used.
    public mutating func receiptLines(for r: Receipt, on target: UUID? = nil, names: ReceiptNames = .auto)
        -> (lines: [LineItem], catalogue: [String]) {
        let sign = r.totalCents < 0 ? -1 : 1
        var out: [LineItem] = [], notes: [String] = []
        for l in r.lines {
            let cat = categoryID(fromText: l.category)
            let given = l.name.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
            // Discounts and deposits back (negative lines) don't become items of their own.
            let buys = sign < 0 ? l.amount < 0 : l.amount > 0
            var itemID = item(matching: l.text)?.id ?? given.flatMap { item(matching: $0)?.id }
            if buys, let n = given, let id = itemID, let old = item(id), Catalog.key(old.name) != Catalog.key(n) {
                if let other = item(matching: n) {
                    moveAlias(l.text, from: id, to: other.id)
                    itemID = other.id
                    notes.append("“\(l.text)” now links to the catalogue item “\(other.name)” instead of “\(old.name)”.")
                } else {
                    // This receipt's own earlier lines count: two lines printed alike but named apart aren't one item.
                    let used = itemUses(id, except: target) + out.filter { $0.itemID == id }.count
                    if names == .rename || (names == .auto && used == 0) {
                        updateItem(id) { $0.name = n }
                        // The printed text was the item's name: it stays a way the item is written.
                        if Catalog.key(old.name) == Catalog.key(l.text) { addAlias(l.text, to: id) }
                        let lines: String = used == 1 ? "1 past line links" : "\(used) past lines link"
                        let rest: String = used == 0 ? " (no other transaction's line used it)."
                            : "; \(lines) to it and keep their own names (rename_item with renameLines renames them)."
                        notes.append("Renamed the catalogue item “\(old.name)” to “\(n)”" + rest)
                    } else {
                        removeAlias(l.text, from: id)
                        let new = CatalogItem(name: n, categoryID: cat ?? old.categoryID, unit: l.unit.flatMap { $0.isEmpty ? nil : $0 } ?? old.unit,
                                              aliases: Catalog.key(l.text) == Catalog.key(n) ? [] : [l.text])
                        items = catalog + [new]
                        // Lines already named like it link to it, as `addItem` links them.
                        linkLines()
                        itemID = new.id
                        let keeps: String = used == 0 ? "" : used == 1 ? " and keeps its past line" : " and keeps its \(used) past lines"
                        let end: String = Catalog.key(old.name) == Catalog.key(l.text) ? "." : ", and no longer matches “\(l.text)”."
                        notes.append("Made a new catalogue item “\(n)” for “\(l.text)”. “\(old.name)” is unchanged" + keeps + end)
                    }
                }
            } else if itemID == nil, buys, let n = given {
                itemID = addItem(name: n, categoryID: cat, unit: l.unit, aliases: [l.text])
            } else if let id = itemID {
                addAlias(l.text, to: id)
            }
            let it = item(itemID)
            out.append(LineItem(name: given ?? it?.name ?? l.text, amount: sign * Receipts.cents(l.amount),
                                categoryID: cat ?? activeCategory(it?.categoryID), quantity: l.quantity, unit: l.unit ?? it?.unit, itemID: itemID))
        }
        for t in r.taxes ?? [] where Receipts.cents(t.amount) != 0 {
            out.append(LineItem(name: t.name, amount: sign * Receipts.cents(t.amount)))
        }
        return (out, notes)
    }

    /// How many lines on transactions other than `except` link to an item.
    public func itemUses(_ id: UUID, except: UUID? = nil) -> Int {
        transactions.reduce(0) { n, t in t.id == except ? n : n + (t.lines ?? []).filter { $0.itemID == id }.count }
    }

    /// Takes a way of writing off one item and gives it to another. The item's own name stays its own.
    mutating func moveAlias(_ text: String, from: UUID, to: UUID) {
        removeAlias(text, from: from)
        addAlias(text, to: to)
    }

    /// Takes a way of writing off an item; its name can't be taken off.
    public mutating func removeAlias(_ text: String, from id: UUID) {
        let k = Catalog.key(text)
        guard item(id)?.aliases.contains(where: { Catalog.key($0) == k }) == true else { return }
        updateItem(id) { $0.aliases.removeAll { Catalog.key($0) == k } }
    }

    /// The transaction a receipt was paid with: the same amount, from the day before the receipt to five days after
    /// (cards post late), in an account its card can be in (`receiptCard`), not already split by another receipt. A row
    /// on the receipt's card comes first, then one naming the store, then the nearest date; with neither card nor name,
    /// only a single candidate counts. A card no account carries, or cash, matches nothing.
    public func transaction(for r: Receipt) -> Transaction? {
        let card = receiptCard(r)
        let linked = receiptLinked, ids = Set((receipts ?? []).map(\.id))
        let cands = transactions.filter { receiptCanTake(r, $0, card: card, receiptIDs: ids, linked: linked) }
        let strong = cands.filter { receiptOnCard(r, $0) || Receipts.names(r, $0) }
        let pool = strong.isEmpty ? (cands.count == 1 ? cands : []) : strong
        return pool.min { receiptRank(r, $0) < receiptRank(r, $1) }
    }

    /// The receipt was paid on this transaction's card: its last four digits are one of the account's cards.
    func receiptOnCard(_ r: Receipt, _ t: Transaction) -> Bool {
        guard let l4 = r.payment?.last4.flatMap(Receipts.lastFour), let a = account(t.accountID) else { return false }
        return a.cardEndings.contains(l4)
    }

    /// How likely a receipt and a transaction that fit are the same purchase, best first: on its card, naming the
    /// store, then the nearest date, then the earlier in the list, so the same data always picks the same one.
    func receiptRank(_ r: Receipt, _ t: Transaction) -> (Int, Int, Int) {
        (receiptOnCard(r, t) ? 0 : 1, Receipts.names(r, t) ? 0 : 1, abs(r.date.days(until: t.date)))
    }

    /// The waiting receipt to split a transaction by: the best that fits it, the earlier added on a tie; nil when none
    /// fits.
    public func receiptToSplit(_ t: Transaction) -> StoredReceipt? { receiptsToSplit([t])[t.id] }

    /// `receiptToSplit` for each of these rows at once, looking up what's waiting only once.
    public func receiptsToSplit(_ rows: [Transaction]) -> [UUID: StoredReceipt] {
        let waiting = waitingReceipts
        guard !waiting.isEmpty else { return [:] }
        let linked = receiptLinked, ids = Set((receipts ?? []).map(\.id))
        let cards = Dictionary(uniqueKeysWithValues: waiting.map { ($0.id, receiptCard($0.receipt)) })
        var out: [UUID: StoredReceipt] = [:]
        for t in rows where !linked.contains(t.id) {
            out[t.id] = waiting.filter { receiptCanTake($0.receipt, t, card: cards[$0.id]!, receiptIDs: ids, linked: linked) }.min { a, b in
                let (x, y) = (receiptRank(a.receipt, t), receiptRank(b.receipt, t))
                return x != y ? x < y : a.added < b.added
            }
        }
        return out
    }

    /// Gives a transaction a receipt's lines, and a category when it has none: the one most of the receipt is under.
    mutating func apply(_ s: StoredReceipt, to id: UUID) {
        let lines = receiptLines(for: s.receipt, on: id).lines
        apply(lines, from: s, to: id)
    }

    mutating func apply(_ lines: [LineItem], from s: StoredReceipt, to id: UUID) {
        guard let i = transactions.firstIndex(where: { $0.id == id }) else { return }
        transactions[i].lines = lines
        transactions[i].receiptID = s.id
        if transactions[i].categoryID == nil { transactions[i].categoryID = Receipts.mainCategory(of: lines) }
        if transactions[i].memo.isEmpty { transactions[i].memo = "Receipt from \(s.receipt.store)" }
        transactions[i].needsReview = !transactions[i].isFiled
    }

    /// Adds a receipt: matches it now if its transaction is here, otherwise keeps it waiting.
    /// The same receipt read again (`isSameReceipt`) replaces the earlier copy.
    @discardableResult
    public mutating func addReceipt(_ r: Receipt, fileName: String, now: Date = Date()) -> ReceiptOutcome {
        addReceiptSaying(r, fileName: fileName, now: now).outcome
    }

    /// `addReceipt`, saying what it did to the catalogue and to the transaction's lines. `names` is what happens when
    /// a line's name differs from its item's (`ReceiptNames`).
    public mutating func addReceiptSaying(_ r: Receipt, fileName: String, names: ReceiptNames = .auto, now: Date = Date()) -> ReceiptAdded {
        var list = receipts ?? []
        let live = Set(transactions.map(\.id))
        // The same printed time picks the copy first; only then the lines, which a misread can make alike.
        let sameTime = list.firstIndex { r.time != nil && $0.receipt.key == r.key && $0.receipt.time == r.time }
        if let i = sameTime ?? list.firstIndex(where: { $0.receipt.isSameReceipt(as: r) }) {
            // A copy without the time keeps the one known, so a later order alike still tells them apart.
            var copy = r
            if copy.time == nil { copy.time = list[i].receipt.time }
            list[i].receipt = copy; list[i].fileName = fileName
            receipts = list
            var s = list[i]
            var out = ReceiptAdded(outcome: .updated(nil), receiptID: s.id)
            // Matched to a transaction in an account its card isn't on (as an older version could): let go of it, taking
            // off the lines it gave, and match again.
            if let t = s.transactionID, live.contains(t), let tx = transactions.first(where: { $0.id == t }),
               !receiptBelongs(copy, in: tx) {
                _ = deleteReceipt(s.id, clearingLines: true)
                s.transactionID = nil
                receipts!.insert(s, at: i)
                out.releasedFrom = tx.id
                out.released = "It was matched to “\(tx.payee)” on \(tx.date.medium) in \(account(tx.accountID)?.name ?? "another account"), which its card isn't on, so that transaction's lines from it were taken off (id \(tx.id.uuidString))\(tx.isManual ? "; that transaction was typed in, maybe recorded from this receipt: delete_transaction can remove it if the user says so" : "")."
            }
            // Still matched: its transaction's lines are rewritten. Waiting: it's matched now if it can be.
            let target = s.transactionID.flatMap { live.contains($0) ? $0 : nil } ?? transaction(for: copy)?.id
            let made = receiptLines(for: copy, on: target, names: names)
            out.catalogue = made.catalogue
            guard let t = target else {
                out.waitingBecause = receiptWaitReason(copy)
                return out
            }
            let before = transactions.first { $0.id == t }?.lines ?? []
            receipts![i].transactionID = t
            apply(made.lines, from: receipts![i], to: t)
            out.outcome = .updated(t)
            out.lineChanges = AppData.lineChanges(before, made.lines, newlyMatched: s.transactionID != t)
            return out
        }
        var s = StoredReceipt(receipt: r, fileName: fileName, added: now)
        let match = transaction(for: r)
        // Its products join the catalogue now, so they show before the statement arrives.
        let made = receiptLines(for: r, on: match?.id, names: names)
        var out = ReceiptAdded(outcome: .waiting, receiptID: s.id, catalogue: made.catalogue)
        if let t = match {
            s.transactionID = t.id
            receipts = list + [s]
            apply(made.lines, from: s, to: t.id)
            out.outcome = .matched(t.id)
        } else {
            receipts = list + [s]
            out.waitingBecause = receiptWaitReason(r)
        }
        return out
    }

    /// How a transaction's lines changed, line by line, for the answer: renamed, refiled, another amount or quantity,
    /// and lines added or taken off. Says so when nothing changed.
    static func lineChanges(_ before: [LineItem], _ after: [LineItem], newlyMatched: Bool) -> [String] {
        if newlyMatched { return before.isEmpty ? [] : ["Its \(before.count) earlier line\(before.count == 1 ? "" : "s") were replaced by this receipt's \(after.count)."] }
        var out: [String] = []
        for (a, b) in zip(before, after) {
            var what: [String] = []
            if a.name != b.name { what.append("renamed “\(a.name)” → “\(b.name)”") }
            if a.amount != b.amount { what.append("\(Money.format(a.amount)) → \(Money.format(b.amount))") }
            if a.categoryID != b.categoryID { what.append("category changed") }
            if a.quantity != b.quantity || a.unit != b.unit { what.append("quantity \(a.quantityText ?? "none") → \(b.quantityText ?? "none")") }
            if a.itemID != b.itemID, a.name == b.name { what.append("linked to another catalogue item") }
            if !what.isEmpty { out.append("“\(b.name)”: " + what.joined(separator: ", ")) }
        }
        if after.count > before.count { out.append("added: " + after.dropFirst(before.count).map { "“\($0.name)”" }.joined(separator: ", ")) }
        if before.count > after.count { out.append("taken off: " + before.dropFirst(after.count).map { "“\($0.name)”" }.joined(separator: ", ")) }
        return out.isEmpty ? ["Its transaction's lines were already as this copy has them; nothing on it changed."] : out
    }

    /// Matches waiting receipts to transactions that have arrived since, earliest added first. Returns how many matched.
    @discardableResult
    public mutating func matchWaitingReceipts() -> Int {
        var n = 0
        for s in waitingReceipts.sorted(by: { $0.added < $1.added }) {
            guard let t = transaction(for: s.receipt), let i = receipts?.firstIndex(where: { $0.id == s.id }) else { continue }
            receipts![i].transactionID = t.id
            apply(receipts![i], to: t.id)
            n += 1
        }
        return n
    }

    /// Records a waiting receipt as a transaction of its own, for something paid in cash or not in a statement. Not in
    /// an account its card number isn't on: nil then.
    @discardableResult
    public mutating func recordReceipt(_ id: UUID, account: UUID, recordedAt: Date = Date()) -> UUID? {
        guard let s = waitingReceipts.first(where: { $0.id == id }), receiptCanBeRecorded(s.receipt, in: account) else { return nil }
        let r = s.receipt
        let lines = lineItems(for: r)
        let ids = Manual.record(.init(kind: r.totalCents < 0 ? .income : .spending, accountID: account, amount: abs(r.totalCents),
                                      date: r.date, payee: r.store, categoryID: Receipts.mainCategory(of: lines),
                                      memo: "Receipt from \(r.store)", lines: lines),
                                in: &self, recordedAt: recordedAt)
        if let i = receipts?.firstIndex(where: { $0.id == id }) { receipts![i].transactionID = ids.first }
        // Unfiled (no category has a share above nothing), it waits for review as a matched one does.
        if let t = transactions.firstIndex(where: { $0.id == ids.first }) {
            transactions[t].needsReview = !transactions[t].isFiled
            transactions[t].receiptID = id
        }
        return ids.first
    }

    /// Whether a receipt can be on this transaction: one from a statement must be in an account its card can be in
    /// (`receiptCard`); one typed in (recorded from the receipt, maybe for cash) in one it can be recorded in.
    public func receiptBelongs(_ r: Receipt, in t: Transaction) -> Bool {
        t.isManual ? receiptCanBeRecorded(r, in: t.accountID) : receiptCard(receiptCard(r), allows: t.accountID)
    }

    /// Whether a receipt can be recorded in this account: any, unless it gives a card number, which the account must carry.
    public func receiptCanBeRecorded(_ r: Receipt, in account: UUID) -> Bool {
        guard let l4 = r.payment?.last4.flatMap(Receipts.lastFour) else { return true }
        return self.account(account)?.cardEndings.contains(l4) == true
    }

    public mutating func deleteReceipt(_ id: UUID) { _ = deleteReceipt(id, clearingLines: false) }

    /// Removes a receipt. Its transaction, if it has one here, can be split by a receipt again; `clearingLines` also
    /// takes off the lines this receipt gave it (and the note it added), leaving it under its one category. Returns
    /// that transaction's id.
    @discardableResult
    public mutating func deleteReceipt(_ id: UUID, clearingLines: Bool) -> UUID? {
        let s = receipts?.first { $0.id == id }
        receipts = (receipts ?? []).filter { $0.id != id }
        guard let tid = s?.transactionID, let i = transactions.firstIndex(where: { $0.id == tid }) else { return nil }
        // Lines a bill gave (as when the bill came after the receipt) aren't the receipt's to take off.
        let fromBill = transactions[i].lines?.contains { $0.billLineID != nil } == true
        if clearingLines, !fromBill, transactions[i].receiptID == id || transactions[i].receiptID == nil {
            transactions[i].lines = nil
            transactions[i].receiptID = nil
            if let s, transactions[i].memo == "Receipt from \(s.receipt.store)" { transactions[i].memo = "" }
            transactions[i].needsReview = !transactions[i].isFiled
        } else if !clearingLines, !fromBill, transactions[i].receiptID == nil, transactions[i].isSplit {
            // Saved before lines kept where they came from: they're this receipt's, so another receipt can replace them.
            transactions[i].receiptID = id
        }
        return tid
    }

    /// Transactions a receipt is already linked to: another receipt never splits them.
    public var receiptLinked: Set<UUID> { Set((receipts ?? []).compactMap(\.transactionID)) }

    /// Receipts with no transaction yet, or whose transaction was deleted.
    public var waitingReceipts: [StoredReceipt] {
        let ids = Set(transactions.map(\.id))
        return (receipts ?? []).filter { $0.transactionID.map { !ids.contains($0) } ?? true }
    }

    /// Each receipt's transaction, nil while it waits: compared before and after a change to say what moved.
    public var receiptStatus: [UUID: UUID?] {
        let ids = Set(transactions.map(\.id))
        return Dictionary(uniqueKeysWithValues: (receipts ?? []).map { s in (s.id, s.transactionID.flatMap { ids.contains($0) ? $0 : nil }) })
    }
}
