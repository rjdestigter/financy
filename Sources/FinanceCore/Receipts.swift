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

extension AppData {
    /// The receipt's lines as transaction lines: each linked to a catalogue item (added when the receipt names one
    /// that isn't there yet) and filed under the receipt's category or the item's. Taxes come last, unfiled, so they
    /// count under the transaction's category.
    public mutating func lineItems(for r: Receipt) -> [LineItem] {
        let sign = r.totalCents < 0 ? -1 : 1
        var out: [LineItem] = []
        for l in r.lines {
            let cat = categoryID(fromText: l.category)
            var itemID = item(matching: l.text)?.id ?? l.name.flatMap { item(matching: $0)?.id }
            // Discounts and deposits back (negative lines) don't become items of their own.
            if itemID == nil, (sign < 0 ? l.amount < 0 : l.amount > 0), let n = l.name, !n.trimmingCharacters(in: .whitespaces).isEmpty {
                itemID = addItem(name: n, categoryID: cat, unit: l.unit, aliases: [l.text])
            } else if let id = itemID {
                addAlias(l.text, to: id)
            }
            let it = item(itemID)
            out.append(LineItem(name: it?.name ?? l.name ?? l.text, amount: sign * Receipts.cents(l.amount),
                                categoryID: cat ?? activeCategory(it?.categoryID), quantity: l.quantity, unit: l.unit ?? it?.unit, itemID: itemID))
        }
        for t in r.taxes ?? [] where Receipts.cents(t.amount) != 0 {
            out.append(LineItem(name: t.name, amount: sign * Receipts.cents(t.amount)))
        }
        return out
    }

    /// The transaction a receipt was paid with: the same amount, from the day before the receipt to five days after
    /// (cards post late), not already split. A row on the receipt's card comes first, then one naming the store, then
    /// the nearest date; with neither card nor name, only a single candidate counts.
    public func transaction(for r: Receipt) -> Transaction? {
        let taken = receiptLinked
        let cands = transactions.filter { Receipts.fits(r, $0) && !taken.contains($0.id) }
        let strong = cands.filter { receiptOnCard(r, $0) || Receipts.names(r, $0) }
        let pool = strong.isEmpty ? (cands.count == 1 ? cands : []) : strong
        return pool.min { receiptRank(r, $0) < receiptRank(r, $1) }
    }

    /// The receipt was paid on this transaction's card: its last four digits are in the account's import key.
    func receiptOnCard(_ r: Receipt, _ t: Transaction) -> Bool {
        guard let l4 = r.payment?.last4, !l4.isEmpty, let k = account(t.accountID)?.importKey else { return false }
        return k.contains(l4)
    }

    /// How likely a receipt and a transaction that fit are the same purchase, best first: on its card, naming the
    /// store, then the nearest date.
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
        let taken = receiptLinked
        var out: [UUID: StoredReceipt] = [:]
        for t in rows where !taken.contains(t.id) {
            out[t.id] = waiting.filter { Receipts.fits($0.receipt, t) }.min { a, b in
                let (x, y) = (receiptRank(a.receipt, t), receiptRank(b.receipt, t))
                return x != y ? x < y : a.added < b.added
            }
        }
        return out
    }

    /// Gives a transaction a receipt's lines, and a category when it has none: the one most of the receipt is under.
    mutating func apply(_ r: Receipt, to id: UUID) {
        guard let i = transactions.firstIndex(where: { $0.id == id }) else { return }
        let lines = lineItems(for: r)
        transactions[i].lines = lines
        if transactions[i].categoryID == nil { transactions[i].categoryID = Receipts.mainCategory(of: lines) }
        if transactions[i].memo.isEmpty { transactions[i].memo = "Receipt from \(r.store)" }
        transactions[i].needsReview = !transactions[i].isFiled
    }

    /// Adds a receipt: matches it now if its transaction is here, otherwise keeps it waiting.
    /// The same receipt read again (`isSameReceipt`) replaces the earlier copy.
    @discardableResult
    public mutating func addReceipt(_ r: Receipt, fileName: String, now: Date = Date()) -> ReceiptOutcome {
        // Its products join the catalogue now, so they show before the statement arrives.
        _ = lineItems(for: r)
        var list = receipts ?? []
        // The same printed time picks the copy first; only then the lines, which a misread can make alike.
        let sameTime = list.firstIndex { r.time != nil && $0.receipt.key == r.key && $0.receipt.time == r.time }
        if let i = sameTime ?? list.firstIndex(where: { $0.receipt.isSameReceipt(as: r) }) {
            // A copy without the time keeps the one known, so a later order alike still tells them apart.
            var copy = r
            if copy.time == nil { copy.time = list[i].receipt.time }
            list[i].receipt = copy; list[i].fileName = fileName
            receipts = list
            if let t = list[i].transactionID { apply(r, to: t) }
            return .updated(list[i].transactionID)
        }
        var s = StoredReceipt(receipt: r, fileName: fileName, added: now)
        if let t = transaction(for: r) {
            s.transactionID = t.id
            receipts = list + [s]
            apply(r, to: t.id)
            return .matched(t.id)
        }
        receipts = list + [s]
        return .waiting
    }

    /// Matches waiting receipts to transactions that have arrived since. Returns how many matched.
    @discardableResult
    public mutating func matchWaitingReceipts() -> Int {
        var n = 0
        let ids = Set(transactions.map(\.id))
        for s in receipts ?? [] where s.transactionID.map({ !ids.contains($0) }) ?? true {
            guard let t = transaction(for: s.receipt), let i = receipts?.firstIndex(where: { $0.id == s.id }) else { continue }
            receipts![i].transactionID = t.id
            apply(s.receipt, to: t.id)
            n += 1
        }
        return n
    }

    /// Records a waiting receipt as a transaction of its own, for something paid in cash or not in a statement.
    @discardableResult
    public mutating func recordReceipt(_ id: UUID, account: UUID, recordedAt: Date = Date()) -> UUID? {
        guard let s = waitingReceipts.first(where: { $0.id == id }) else { return nil }
        let r = s.receipt
        let lines = lineItems(for: r)
        let ids = Manual.record(.init(kind: r.totalCents < 0 ? .income : .spending, accountID: account, amount: abs(r.totalCents),
                                      date: r.date, payee: r.store, categoryID: Receipts.mainCategory(of: lines),
                                      memo: "Receipt from \(r.store)", lines: lines),
                                in: &self, recordedAt: recordedAt)
        if let i = receipts?.firstIndex(where: { $0.id == id }) { receipts![i].transactionID = ids.first }
        // Unfiled (no category has a share above nothing), it waits for review as a matched one does.
        if let t = transactions.firstIndex(where: { $0.id == ids.first }) { transactions[t].needsReview = !transactions[t].isFiled }
        return ids.first
    }

    public mutating func deleteReceipt(_ id: UUID) {
        receipts = (receipts ?? []).filter { $0.id != id }
    }

    /// Receipts with no transaction yet, or whose transaction was deleted.
    /// Transactions a receipt is already linked to: another receipt never splits them.
    public var receiptLinked: Set<UUID> { Set((receipts ?? []).compactMap(\.transactionID)) }

    public var waitingReceipts: [StoredReceipt] {
        let ids = Set(transactions.map(\.id))
        return (receipts ?? []).filter { $0.transactionID.map { !ids.contains($0) } ?? true }
    }
}
