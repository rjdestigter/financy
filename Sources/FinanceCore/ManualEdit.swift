import Foundation

/// The sheet a transaction is typed in, edited or marked as paid in: what it opens with, and what saving it does.
extension Manual {
    /// What the sheet was opened with: a transaction being edited, or a scheduled item being marked as paid.
    public struct Opened: Sendable {
        /// Nil when marking a scheduled item.
        public let transaction: Transaction?
        public let entry: Entry

        public init(transaction: Transaction? = nil, entry: Entry) {
            self.transaction = transaction; self.entry = entry
        }
    }

    /// A recorded transaction to edit. A transfer you typed in opens from the side the money left.
    public static func opened(_ id: UUID, in data: AppData) -> Opened? {
        guard var t = data.transactions.first(where: { $0.id == id }) else { return nil }
        if t.isManual, t.amount > 0, let p = partner(of: t, in: data), p.amount < 0 { t = p }
        return Opened(transaction: t, entry: Entry(
            kind: t.isTransfer ? .transfer : t.amount > 0 ? .income : .spending,
            accountID: t.accountID, toAccountID: partner(of: t, in: data)?.accountID, amount: abs(t.amount), date: t.date,
            payee: t.payee, categoryID: t.categoryID, memo: t.memo,
            fulfils: t.ruleID.flatMap { r in t.fulfills.map { Fulfilment(key: r, nominal: $0) } }, lines: t.lines ?? []))
    }

    /// Saves what's in the sheet. Only the filing of an imported transaction changes. One typed in is recorded again,
    /// keeping the time it was first recorded.
    /// - Parameter opened: what the sheet was opened with; nil for a new transaction.
    /// - Returns: the transaction's id, or both for a transfer.
    @discardableResult
    public static func save(_ e: Entry, from opened: Opened?, in data: inout AppData, now: Date = Date()) -> [UUID] {
        if let t = opened?.transaction, !t.isManual {
            refile(t, as: e, in: &data)
            data.linkLines()
            return [t.id]
        }
        if let t = opened?.transaction { delete(t.id, in: &data) }
        var e = e
        e.categoryID = category(of: e, from: opened)
        let ids = record(e, in: &data, recordedAt: opened?.transaction?.recordedAt ?? now)
        // A receipt matched to it stays matched to it, and its lines stay ones that receipt gave, so the receipt isn't
        // matched again below with its own lines put back over the ones just saved.
        // Made a transfer, it's no purchase: its receipt waits again.
        if let t = opened?.transaction {
            let to = e.kind == .transfer ? nil
                : ids.first(where: { id in data.transactions.first { $0.id == id }?.accountID == t.accountID }) ?? ids.first
            for k in (data.receipts ?? []).indices where data.receipts![k].transactionID == t.id { data.receipts![k].transactionID = to }
            if let to, let n = data.transactions.firstIndex(where: { $0.id == to }) { data.transactions[n].receiptID = t.receiptID }
        }
        // Lines named like a catalogue item link to it, and a receipt waiting for this purchase can match.
        data.linkLines()
        data.matchWaitingReceipts()
        return ids
    }

    /// The scheduled item a transaction stands for, by name, as the sheet and the assistant's answers say it.
    public static func fulfilsName(_ f: Fulfilment, in data: AppData) -> String? {
        if let r = data.rule(f.key) { return r.name }
        if let m = data.mortgage {
            if m.paymentRuleID == f.key { return "the mortgage payment" }
            if m.extras.contains(where: { $0.id == f.key }) { return "the extra mortgage payment" }
        }
        return nil
    }

    private static func refile(_ t: Transaction, as e: Entry, in data: inout AppData) {
        guard let i = data.transactions.firstIndex(where: { $0.id == t.id }) else { return }
        data.transactions[i].payee = e.payee.isEmpty ? t.payee : e.payee
        data.transactions[i].memo = e.memo
        data.transactions[i].isTransfer = e.kind == .transfer
        data.transactions[i].categoryID = e.categoryID
        data.transactions[i].lines = e.kind == .transfer || e.lines.isEmpty ? nil : e.lines
        data.transactions[i].needsReview = !data.transactions[i].isFiled
        data.transactions[i].markReviewed()
    }

    /// The category to record. The sheet doesn't show one for a transfer, so a transfer keeps the one it was opened
    /// with (a loan payment has one) while it still goes to the same account. One picked for spending that's now a
    /// transfer is left out.
    private static func category(of e: Entry, from opened: Opened?) -> UUID? {
        guard e.kind == .transfer, let to = e.toAccountID else { return e.categoryID }
        guard let was = opened?.entry, was.kind == .transfer, was.toAccountID == to else { return nil }
        return was.categoryID
    }
}
