import Foundation

// The To review queue on Import: what an import couldn't file (`Transaction.needsReview`), cleared a batch at a
// time, by keyboard or mouse. Payees with a rule never reach it: the rule files them as they come in.

/// What the queue does with a transaction it takes off.
public enum ReviewChoice: Sendable, Equatable {
    case category(UUID)
    /// One side of a move between your own accounts.
    case transfer
    /// Off the queue with no category, the way a transaction typed in by hand can be.
    case leaveAsIs
}

public enum ReviewQueue {
    /// How many the queue shows at once. The next ones come up as these are cleared.
    public static let batchSize = 25
}

extension AppData {
    /// Waiting for a category, newest first; on one day, in the order they were imported.
    public var toReview: [Transaction] {
        transactions.enumerated().filter { $0.element.needsReview }
            .sorted { $0.element.date != $1.element.date ? $0.element.date > $1.element.date : $0.offset < $1.offset }
            .map(\.element)
    }

    public var toReviewCount: Int { transactions.reduce(0) { $0 + ($1.needsReview ? 1 : 0) } }

    /// The part of the queue shown now.
    public var reviewBatch: [Transaction] { Array(toReview.prefix(ReviewQueue.batchSize)) }

    /// Takes these off the queue as chosen; ones not waiting are left alone. It's the one place the queue changes a
    /// transaction, so anything learned from a choice belongs here. Returns how many it took off.
    @discardableResult
    public mutating func review(_ ids: Set<UUID>, as choice: ReviewChoice) -> Int {
        var count = 0
        for i in transactions.indices where transactions[i].needsReview && ids.contains(transactions[i].id) {
            switch choice {
            case .category(let id): transactions[i].categoryID = id; transactions[i].isTransfer = false
            case .transfer: transactions[i].categoryID = nil; transactions[i].isTransfer = true
            case .leaveAsIs: break
            }
            transactions[i].needsReview = false
            count += 1
        }
        return count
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
    /// come up from the rest of the queue, else the one above; only it picked.
    public mutating func settle(from before: [UUID], to rows: [UUID]) {
        let still = Set(rows), was = Set(before)
        var landing: UUID?
        if let c = current, let at = before.firstIndex(of: c) {
            landing = before[at...].first(where: still.contains) ?? rows.first { !was.contains($0) }
                ?? before[..<at].last(where: still.contains)
        }
        current = landing ?? rows.first
        selected = Set([current].compactMap { $0 })
    }
}
