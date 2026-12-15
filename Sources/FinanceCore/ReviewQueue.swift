import Foundation

// The To review queue on Import: what an import couldn't file (`Transaction.needsReview`), then what a payee rule
// filed as it came in (`Transaction.awaitingReview`), cleared a batch at a time, by keyboard or mouse.

/// What the queue does with a transaction it takes off.
public enum ReviewChoice: Sendable, Equatable {
    case category(UUID)
    /// One side of a move between your own accounts.
    case transfer
    /// Off the queue with no category, the way a transaction typed in by hand can be.
    case leaveAsIs
    /// Split by the receipt that fits it (`receiptToSplit`), each line under its own category. It stays waiting when
    /// none of the receipt's lines has a category; one without a receipt is left alone.
    case splitWithReceipt

    var isCategory: Bool { if case .category = self { true } else { false } }
}

public enum ReviewQueue {
    /// How many the queue shows at once. The next ones come up as these are cleared.
    public static let batchSize = 25

    /// What's waiting, in words for someone new to it: what needs a category, then what the rules filed.
    public static func summary(needCategory: Int, filedByRules: Int) -> String? {
        guard needCategory + filedByRules > 0 else { return nil }
        var text = "New from your imports."
        if needCategory > 0 { text += " \(needCategory) \(needCategory == 1 ? "needs" : "need") a category." }
        if filedByRules > 0 {
            text += " \(filedByRules) \(filedByRules == 1 ? "was" : "were") filed by your rules: check "
                + "\(filedByRules == 1 ? "it's" : "they're") right."
        }
        return text
    }
}

extension Transaction {
    /// On the To review queue: it needs a category, or a payee rule filed it and nobody has looked yet.
    public var isToReview: Bool { needsReview || isFiledByRuleToReview }
    /// Filed by a payee rule on import and waiting for a look.
    public var isFiledByRuleToReview: Bool { awaitingReview == true && !needsReview }
}

extension AppData {
    /// Waiting for a look: what needs a category first, then what a rule filed; each newest first, and on one day in
    /// the order they were imported.
    public var toReview: [Transaction] {
        transactions.enumerated().filter { $0.element.isToReview }
            .sorted { a, b in
                let (x, y) = (a.element.needsReview, b.element.needsReview)
                if x != y { return x }
                return a.element.date != b.element.date ? a.element.date > b.element.date : a.offset < b.offset
            }
            .map(\.element)
    }

    public var toReviewCount: Int { transactions.reduce(0) { $0 + ($1.isToReview ? 1 : 0) } }

    /// How many on the queue a payee rule filed.
    public var filedByRulesToReview: Int { transactions.reduce(0) { $0 + ($1.isFiledByRuleToReview ? 1 : 0) } }

    /// The queue in words, for Overview's card and the queue's heading.
    public var toReviewSummary: String? {
        let rules = filedByRulesToReview
        return ReviewQueue.summary(needCategory: toReviewCount - rules, filedByRules: rules)
    }

    /// The part of the queue shown now.
    public var reviewBatch: [Transaction] { Array(toReview.prefix(ReviewQueue.batchSize)) }

    /// Takes these off the queue as chosen; ones not waiting are left alone. It's the one place the queue changes a
    /// transaction, so anything learned from a choice belongs here. Leaving one a rule filed as it is keeps the
    /// rule's category. Returns how many it took off.
    @discardableResult
    public mutating func review(_ ids: Set<UUID>, as choice: ReviewChoice) -> Int {
        if choice == .splitWithReceipt {
            var count = 0
            for (t, r) in receiptSplits(ids) {
                guard let i = receipts?.firstIndex(where: { $0.id == r.id }) else { continue }
                receipts![i].transactionID = t
                apply(receipts![i], to: t)
                guard let k = transactions.firstIndex(where: { $0.id == t }) else { continue }
                transactions[k].markReviewed()
                if !transactions[k].isToReview { count += 1 }
            }
            return count
        }
        var count = 0
        for i in transactions.indices where transactions[i].isToReview && ids.contains(transactions[i].id) {
            // A rule-filed split's categories are on its lines, which a category picked here wouldn't change.
            if transactions[i].isFiledByRuleToReview, transactions[i].isSplit, choice == .transfer || choice.isCategory { continue }
            switch choice {
            case .category(let id): transactions[i].categoryID = id; transactions[i].isTransfer = false
            case .transfer: transactions[i].categoryID = nil; transactions[i].isTransfer = true
            case .leaveAsIs, .splitWithReceipt: break
            }
            transactions[i].needsReview = false
            transactions[i].markReviewed()
            count += 1
        }
        return count
    }
}

extension AppData {
    /// Which receipt each of these waiting transactions would be split by, so two never share one: the likeliest pairs
    /// first (`receiptRank`), then in queue order. Returned in queue order.
    public func receiptSplits(_ ids: Set<UUID>) -> [(transaction: UUID, receipt: StoredReceipt)] {
        let waiting = waitingReceipts
        guard !waiting.isEmpty else { return [] }
        let taken = receiptLinked, receiptIDs = Set((receipts ?? []).map(\.id))
        let rows = toReview.filter { ids.contains($0.id) && !taken.contains($0.id) }
        let cards = Dictionary(uniqueKeysWithValues: waiting.map { ($0.id, receiptCard($0.receipt)) })
        var pairs: [(row: Int, t: Transaction, r: StoredReceipt)] = []
        for (i, t) in rows.enumerated() {
            for r in waiting where receiptCanTake(r.receipt, t, card: cards[r.id]!, receiptIDs: receiptIDs, linked: taken) { pairs.append((i, t, r)) }
        }
        pairs.sort { a, b in
            let (x, y) = (receiptRank(a.r.receipt, a.t), receiptRank(b.r.receipt, b.t))
            return x != y ? x < y : a.row != b.row ? a.row < b.row : a.r.added < b.r.added
        }
        var usedRows = Set<Int>(), usedReceipts = Set<UUID>()
        var out: [(row: Int, transaction: UUID, receipt: StoredReceipt)] = []
        for p in pairs where !usedRows.contains(p.row) && !usedReceipts.contains(p.r.id) {
            usedRows.insert(p.row); usedReceipts.insert(p.r.id)
            out.append((p.row, p.t.id, p.r))
        }
        return out.sorted { $0.row < $1.row }.map { ($0.transaction, $0.receipt) }
    }
}

/// What splitting by receipts did, for the banner.
public struct ReceiptSplitSummary: Sendable, Equatable {
    /// One split: the transaction's description, how many items the receipt has, and the categories its lines are under.
    public struct Split: Sendable, Equatable {
        public var payee: String
        public var items: Int
        public var categories: [String]
        public var stillWaiting: Bool
    }
    public var splits: [Split]
    /// Rows picked that had no receipt.
    public var noReceipt: Int

    public init(splits: [Split], noReceipt: Int) { self.splits = splits; self.noReceipt = noReceipt }

    public var banner: String {
        func n(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }
        if splits.count == 1, noReceipt == 0, let s = splits.first {
            let items = n(s.items, "item", "items")
            if s.stillWaiting {
                return "Split \(s.payee) using its receipt. It still needs a category, so it's still here. Press C to choose one."
            }
            if s.categories.count == 1 { return "Split \(s.payee) using its receipt: \(items), all in \(s.categories[0])." }
            return "Split \(s.payee) using its receipt: \(items) in \(n(s.categories.count, "category", "categories"))."
        }
        var text = "Split \(n(splits.count, "purchase", "purchases")) using \(splits.count == 1 ? "its receipt" : "their receipts")."
        let waiting = splits.filter(\.stillWaiting).count
        if waiting > 0 {
            text += " \(n(waiting, "still needs", "still need")) a category, so \(waiting == 1 ? "it's" : "they're") still here."
        }
        if noReceipt > 0 {
            text += " \(n(noReceipt, "has", "have")) no receipt and \(noReceipt == 1 ? "is" : "are") still here."
        }
        return text
    }
}

extension AppData {
    /// Splits these by their receipts through `review`, and says what that did.
    public mutating func splitWithReceipts(_ ids: Set<UUID>) -> ReceiptSplitSummary? {
        let plan = receiptSplits(ids)
        guard !plan.isEmpty else { return nil }
        let waiting = Set(toReview.map(\.id)).intersection(ids)
        review(ids, as: .splitWithReceipt)
        let splits = plan.compactMap { t, r -> ReceiptSplitSummary.Split? in
            guard let tx = transactions.first(where: { $0.id == t }) else { return nil }
            let names = Set((tx.lines ?? []).compactMap(\.categoryID)).compactMap { category($0)?.name }.sorted()
            return .init(payee: tx.payee, items: r.receipt.lines.count, categories: names, stillWaiting: tx.isToReview)
        }
        return ReceiptSplitSummary(splits: splits, noReceipt: waiting.count - plan.count)
    }
}

/// Where the keyboard is in the queue: the row it's on, and the rows picked for the next choice.
public struct ReviewCursor: Sendable, Equatable {
    public var current: UUID?
    public var selected: Set<UUID>

    public enum Move: Sendable { case down, up, extendDown, extendUp, selectAll }

    public init(current: UUID? = nil, selected: Set<UUID> = []) {
        self.current = current
        self.selected = selected
    }

    /// What a choice applies to: the picked rows, or the row it's on.
    public var targets: Set<UUID> { selected.isEmpty ? Set([current].compactMap { $0 }) : selected }

    /// Arrows move to the next row and pick only it; with Shift they add it to what's picked. Select all picks every row.
    public mutating func apply(_ move: Move, in rows: [UUID]) {
        guard !rows.isEmpty else { self = ReviewCursor(); return }
        let at = current.flatMap { rows.firstIndex(of: $0) }
        switch move {
        case .selectAll:
            if at == nil { current = rows[0] }
            selected = Set(rows)
        case .down, .up, .extendDown, .extendUp:
            let step = (move == .down || move == .extendDown) ? 1 : -1
            let next = at.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
            current = rows[next]
            if move == .down || move == .up { selected = [rows[next]] } else { selected.formUnion([rows[at ?? next], rows[next]]) }
        }
    }

    /// After a choice took rows off: on the next row that's still there below where it was, else the first that's
    /// come up from the rest of the queue, else the one above; only it picked. Picked rows a choice left stay picked.
    public mutating func settle(from before: [UUID], to rows: [UUID]) {
        let still = Set(rows), was = Set(before)
        let kept = rows.filter(selected.contains)
        if let first = kept.first {
            if !(current.map(still.contains) ?? false) { current = first }
            selected = Set(kept)
            return
        }
        var landing: UUID?
        if let c = current, let at = before.firstIndex(of: c) {
            landing = before[at...].first(where: still.contains) ?? rows.first { !was.contains($0) }
                ?? before[..<at].last(where: still.contains)
        }
        current = landing ?? rows.first
        selected = Set([current].compactMap { $0 })
    }
}
