import Foundation
import FinanceCore

/// Import's To review queue (#263): what's waiting, a batch at a time, taken off by a choice, and the keyboard cursor.
struct ReviewQueueChecks {
    let groceries = UUID()
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 5))

    func waiting(_ payee: String, on day: Int, cents: Cents = -2_000) -> FinanceCore.Transaction {
        FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, day), payee: payee, amount: cents, needsReview: true)
    }
    func household(_ transactions: [FinanceCore.Transaction]) -> AppData {
        var d = AppData(accounts: [chequing])
        d.transactions = transactions
        return d
    }

    /// Newest first, same-day ones in import order; filed ones aren't in it.
    func queueOrder() {
        var filed = waiting("FILED", on: 6)
        filed.needsReview = false
        filed.categoryID = groceries
        let d = household([waiting("OLD", on: 1), waiting("NEW A", on: 5), filed, waiting("NEW B", on: 5), waiting("MID", on: 3)])
        expect(d.toReview.map(\.payee) == ["NEW A", "NEW B", "MID", "OLD"], "\(d.toReview.map(\.payee))")
        expect(d.toReviewCount == 4)
    }

    /// Example: 30 waiting show 25; filing three of the batch brings the next three up, and leaves 27.
    func batchClears() {
        var d = household((1...30).map { waiting("PAYEE \($0)", on: 1 + $0 % 28) })
        expect(d.reviewBatch.count == ReviewQueue.batchSize && ReviewQueue.batchSize == 25)
        let three = Set(d.reviewBatch.prefix(3).map(\.id))
        let after = d.toReview.dropFirst(3).prefix(25).map(\.id)
        expect(d.review(three, as: .category(groceries)) == 3)
        expect(d.toReviewCount == 27 && d.reviewBatch.map(\.id) == Array(after))
        for t in d.transactions where three.contains(t.id) {
            expect(t.categoryID == groceries && !t.isTransfer && !t.needsReview)
        }
    }

    /// A transfer has no category; Leave as is keeps none either. A row that isn't waiting is left alone.
    func eachChoice() {
        var notWaiting = waiting("TYPED IN", on: 4)
        notWaiting.needsReview = false
        var d = household([waiting("CARD PAYMENT", on: 2), waiting("BAKERY", on: 3), notWaiting])
        let ids = d.transactions.map(\.id)
        expect(d.review([ids[0]], as: .transfer) == 1)
        expect(d.transactions[0].isTransfer && d.transactions[0].categoryID == nil && !d.transactions[0].needsReview)
        expect(d.review([ids[1]], as: .leaveAsIs) == 1)
        expect(!d.transactions[1].isTransfer && d.transactions[1].categoryID == nil && !d.transactions[1].needsReview)
        expect(d.review([ids[2]], as: .category(groceries)) == 0 && d.transactions[2] == notWaiting)
        expect(d.toReviewCount == 0 && d.reviewBatch.isEmpty)
    }

    /// Invariant: reviewing moves no money. Every transaction keeps its amount, date, account and payee; the queue
    /// shrinks by exactly what was taken off; only the picked rows change; balances don't move.
    func reviewMovesNoMoney() {
        let data = Demo.make(today: AppStates.today)
        guard var d = AppStates.toReview.make(AppStates.today) else { expect(false, "no data"); return }
        expect(d.toReviewCount > 0, "the state has something to review")
        let before = d
        let picked = Set(d.reviewBatch.enumerated().filter { $0.offset % 2 == 0 }.map(\.element.id))
        let taken = d.review(picked, as: .category(d.categories[0].id))
        expect(taken == picked.count && d.toReviewCount == before.toReviewCount - taken)
        expect(d.transactions.count == before.transactions.count)
        for (a, b) in zip(before.transactions, d.transactions) {
            expect(a.id == b.id && a.amount == b.amount && a.date == b.date && a.accountID == b.accountID && a.payee == b.payee)
            if !picked.contains(a.id) { expect(a == b, "\(a.payee) wasn't picked") }
        }
        let sum = { (x: AppData) in x.transactions.reduce(Cents(0)) { $0 + $1.amount } }
        expect(sum(d) == sum(before) && sum(d) == sum(data), "the queue's state and a review move no money")
        let p0 = ProjectionEngine.project(before, today: AppStates.today), p1 = ProjectionEngine.project(d, today: AppStates.today)
        for a in d.accounts where a.kind.isCash {
            expect(before.balanceToday(a, p0, today: AppStates.today) == d.balanceToday(a, p1, today: AppStates.today), a.name)
        }
    }

    /// Arrows move and pick one row; Shift adds; ⌘A picks all; the cursor stays inside the rows.
    func cursorMoves() {
        let rows = (0..<4).map { _ in UUID() }
        var c = ReviewCursor()
        c.apply(.down, in: rows)
        expect(c.current == rows[0] && c.selected == [rows[0]], "starts on the first row")
        c.apply(.down, in: rows); c.apply(.down, in: rows)
        expect(c.current == rows[2] && c.targets == [rows[2]])
        c.apply(.extendDown, in: rows); c.apply(.extendDown, in: rows)
        expect(c.current == rows[3] && c.selected == [rows[2], rows[3]], "stops at the last row")
        c.apply(.up, in: rows)
        expect(c.current == rows[2] && c.selected == [rows[2]])
        c.apply(.extendUp, in: rows)
        expect(c.selected == [rows[1], rows[2]])
        c.apply(.selectAll, in: rows)
        expect(c.targets == Set(rows) && c.current == rows[1])
        c.apply(.up, in: [])
        expect(c == ReviewCursor(), "an empty queue has no cursor")
    }

    /// After a choice, the cursor lands on the next row still there, else the one above, with only it picked.
    func cursorSettles() {
        let rows = (0..<5).map { _ in UUID() }
        var c = ReviewCursor(current: rows[1], selected: [rows[1], rows[2]])
        c.settle(from: rows, to: [rows[0], rows[3], rows[4]])
        expect(c.current == rows[3] && c.selected == [rows[3]])
        c = ReviewCursor(current: rows[4], selected: [rows[4]])
        c.settle(from: rows, to: Array(rows.prefix(4)))
        expect(c.current == rows[3], "the last row went: up one")
        c.settle(from: rows, to: [])
        expect(c.current == nil && c.targets.isEmpty, "all cleared")
        // The last row of a full batch went, and the next one waiting came up into the batch: on that one.
        let next = UUID()
        c = ReviewCursor(current: rows[4], selected: [rows[4]])
        c.settle(from: rows, to: Array(rows.prefix(4)) + [next])
        expect(c.current == next && c.selected == [next], "down to the one that came up")
        // A choice that took only some of the picked rows (a split with receipt): the rest stay picked.
        c = ReviewCursor(current: rows[1], selected: [rows[1], rows[2], rows[3]])
        c.settle(from: rows, to: [rows[0], rows[2], rows[4]])
        expect(c.current == rows[2] && c.selected == [rows[2]], "\(String(describing: c.current))")
        c = ReviewCursor(current: rows[1], selected: [rows[1], rows[2], rows[3]])
        c.settle(from: rows, to: [rows[0], rows[1], rows[3], rows[4]])
        expect(c.current == rows[1] && c.selected == [rows[1], rows[3]], "the cursor stays on a row still there")
    }

    /// The same, from the data: 26 waiting, the 25th taken off, the cursor goes on to the 26th.
    func cursorGoesOnPastTheBatch() {
        var d = household((1...26).map { waiting("PAYEE \($0)", on: 28 - $0) })
        let before = d.reviewBatch.map(\.id), last = before[24], twentySixth = d.toReview[25].id
        var c = ReviewCursor(current: last, selected: [last])
        d.review([last], as: .leaveAsIs)
        c.settle(from: before, to: d.reviewBatch.map(\.id))
        expect(c.current == twentySixth, "not back up to the 24th")
    }
}

extension ReviewQueueChecks: CheckList {
    static var checks: [Check] {
        [
            ("queueOrder", { ReviewQueueChecks().queueOrder() }),
            ("batchClears", { ReviewQueueChecks().batchClears() }),
            ("eachChoice", { ReviewQueueChecks().eachChoice() }),
            ("reviewMovesNoMoney", { ReviewQueueChecks().reviewMovesNoMoney() }),
            ("cursorMoves", { ReviewQueueChecks().cursorMoves() }),
            ("cursorSettles", { ReviewQueueChecks().cursorSettles() }),
            ("cursorGoesOnPastTheBatch", { ReviewQueueChecks().cursorGoesOnPastTheBatch() }),
        ]
    }
}
