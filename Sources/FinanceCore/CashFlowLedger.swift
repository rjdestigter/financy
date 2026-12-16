import Foundation

/// One account on Cash flow: its rows, and the totals at the top and for each month. `AppData.ledgerPast` lists what's
/// recorded and `AppData.ledgerAhead` what the forecast expects.
public enum CashFlowLedger {
    /// What a transaction that isn't from a statement says on Cash flow: typed in, recorded by an assistant you asked,
    /// or recorded by the app on its day. True of all three (#329).
    public static let addedInFinancy = "Added in Financy"

    public enum Status: Sendable { case cleared, needsCategory, scheduled, estimate }

    public struct Row: Identifiable, Sendable {
        public var id: String
        public var date: Day
        public var name: String
        public var detail: String
        public var amount: Cents
        public var balance: Cents?
        public var status: Status
        public var categoryID: UUID?
        /// Left out of a month's money in and out. A recorded transfer always is; an expected one only when it has no
        /// category.
        public var isTransfer: Bool
        public var transactionID: UUID?
        public var source: ProjectedItem.Source?
        public var warnDetail = false
        /// The scheduled item behind a future row.
        public var item: ProjectedItem? = nil
        public var skipped = false
        public var isManual = false
        /// The parts of a split transaction.
        public var lines: [LineItem] = []
        /// Signed like `amount`: what the lines don't cover.
        public var unassigned: Cents = 0
    }

    /// What a month's rows add up to, for its header. A skipped row stays in the list, crossed out, but isn't money in or
    /// out, or counted.
    public struct MonthTotals: Sendable {
        public var moneyIn, moneyOut: Cents
        public var net: Cents
        public var count: Int

        public init(_ rows: [Row]) {
            let counted = rows.filter { !$0.skipped }
            moneyIn = counted.filter { $0.amount > 0 && !$0.isTransfer }.reduce(0) { $0 + $1.amount }
            moneyOut = counted.filter { $0.amount < 0 && !$0.isTransfer }.reduce(0) { $0 - $1.amount }
            net = counted.reduce(0) { $0 + $1.amount }
            count = counted.count
        }
    }

    /// What the forecast moves in and out of one account, for the top of the page.
    public struct AheadTotals: Sendable {
        /// Every transfer is left out of these two, filed or not.
        public var moneyIn, moneyOut: Cents
        /// Money in other than growth, transfers included.
        public var contributions: Cents
        /// Interest, an investment's growth, or an asset's change in value, which can be a loss.
        public var growth: Cents

        public init(_ p: Projection, account: UUID, through end: Day) {
            let ahead = p.items(for: account).filter { $0.date <= end }
            let isGrowth = { (it: ProjectedItem) in if case .interest = it.source { true } else { false } }
            moneyIn = ahead.filter { $0.amount > 0 && !$0.isTransfer }.reduce(0) { $0 + $1.amount }
            moneyOut = ahead.filter { $0.amount < 0 && !$0.isTransfer }.reduce(0) { $0 - $1.amount }
            contributions = ahead.filter { $0.amount > 0 && !isGrowth($0) }.reduce(0) { $0 + $1.amount }
            growth = ahead.filter(isGrowth).reduce(0) { $0 + $1.amount }
        }
    }
}

extension AppData {
    /// What's recorded in an account from `start` through `today`, oldest first.
    public func ledgerPast(_ account: UUID, from start: Day, through today: Day, showTransfers: Bool) -> [CashFlowLedger.Row] {
        transactions
            .filter { $0.accountID == account && $0.date >= start && $0.date <= today && (showTransfers || !$0.isTransfer) }
            .sorted { $0.date < $1.date }
            .map { t in
                let cat = t.isTransfer ? "Transfer" : t.isSplit ? splitSummary(t) : category(t.categoryID)?.name
                return CashFlowLedger.Row(
                    id: t.id.uuidString, date: t.date, name: t.payee,
                    detail: [t.isManual ? CashFlowLedger.addedInFinancy : nil, cat ?? (t.needsReview ? "Needs a category" : nil),
                             t.ruleID != nil ? "Matched to a scheduled item" : nil, t.foreignAmount,
                             t.memo.isEmpty || !t.isManual ? nil : t.memo].compactMap { $0 }.joined(separator: " · "),
                    amount: t.amount, balance: t.bankBalance, status: t.needsReview ? .needsCategory : .cleared,
                    categoryID: t.categoryID, isTransfer: t.isTransfer, transactionID: t.id,
                    warnDetail: t.needsReview && cat == nil, isManual: t.isManual,
                    lines: t.lines ?? [], unassigned: t.isSplit ? t.unassigned : 0)
            }
    }

    /// What the forecast expects in an account through `end`: each day's scheduled items, then the ones you skipped.
    public func ledgerAhead(_ account: UUID, _ p: Projection, through end: Day, showTransfers: Bool) -> [CashFlowLedger.Row] {
        let skipped = p.skipped
            .filter { ($0.accountID == account || $0.toAccountID == account) && $0.date <= end && (showTransfers || !$0.isTransfer) }
            .map { it in
                CashFlowLedger.Row(
                    id: "skip|" + it.id, date: it.date, name: it.name,
                    detail: ["Skipped", it.detail].filter { !$0.isEmpty }.joined(separator: " · "),
                    amount: it.accountID == account ? it.amount : -it.amount, balance: nil, status: .scheduled,
                    categoryID: it.categoryID, isTransfer: it.isTransfer && it.categoryID == nil, transactionID: nil,
                    source: it.source, item: it, skipped: true)
            }
        let scheduled = p.items(for: account)
            .filter { $0.date <= end && (showTransfers || !$0.isTransfer) }
            .map { it in
                CashFlowLedger.Row(
                    id: it.id, date: it.date, name: it.name,
                    detail: [it.detail, billNote(it), it.isLate ? "Expected \(it.expectedOn.short), not in your statements yet" : nil,
                             it.movedReason]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                    amount: it.amount, balance: p.balance(account, on: it.date),
                    status: it.isEstimate ? .estimate : .scheduled, categoryID: it.categoryID,
                    isTransfer: it.isTransfer && it.categoryID == nil, transactionID: nil, source: it.source,
                    warnDetail: it.isLate, item: it, lines: it.accountID == account ? (it.lines ?? []) : [])
            }
        return (scheduled + skipped).sorted { ($0.date, $0.skipped ? 1 : 0) < ($1.date, $1.skipped ? 1 : 0) }
    }

    /// e.g. "Split 3 ways: Groceries, Household"
    public func splitSummary(_ t: Transaction) -> String {
        var names: [String] = []
        for a in t.allocations {
            let n = category(a.categoryID)?.name ?? "No category"
            if !names.contains(n) { names.append(n) }
        }
        return "Split \((t.lines ?? []).count) ways: " + names.prefix(3).joined(separator: ", ") + (names.count > 3 ? "…" : "")
    }

    /// "Bill of Nov 27, 2026" once it's arrived, otherwise what the estimate assumes, e.g. "Estimate · 244 kWh, 4 GJ".
    func billNote(_ it: ProjectedItem) -> String? {
        guard case .rule(let id) = it.source, let r = rule(id), r.hasBill, let t = r.bill else { return nil }
        if let b = it.billID.flatMap({ bid in r.bills?.first { $0.id == bid } }) { return "Bill of \(b.date.medium)" }
        let use = t.meters.map { m in
            "\(m.usage(month: it.nominal.month).formatted(.number.precision(.fractionLength(0...1)))) \(m.unit)"
        }
        return (["Estimate"] + (use.isEmpty ? [] : [use.joined(separator: ", ")])).joined(separator: " · ")
    }
}
