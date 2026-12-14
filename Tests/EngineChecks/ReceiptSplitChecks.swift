import Foundation
import FinanceCore

/// "Split with receipt" in the To review queue (#387): a waiting row filed by the receipt that fits it, line by line.
/// Made-up households and receipts only.
struct ReceiptSplitChecks {
    let day = Day(2026, 12, 3)

    /// A card with two waiting rows of $123.45 (a warehouse store and a market) and one waiting receipt for that much.
    func household(lines: [ReceiptLine]? = nil) -> (data: AppData, store: UUID, market: UUID, receipt: UUID) {
        let card = Account(name: "Made-up Visa", kind: .creditCard, balance: -50_000, balanceDate: day, importKey: "visa-4242")
        var d = AppData(accounts: [card], categories: [
            FinanceCore.Category(name: "Food", group: "Food"), FinanceCore.Category(name: "Home", group: "Home")])
        func id(_ n: String) -> UUID { d.categories.first { $0.name == n }!.id }
        _ = d.addCategory(name: "Groceries", under: id("Food"))
        _ = d.addCategory(name: "Household supplies", under: id("Home"))
        let store = Transaction(accountID: card.id, date: day.adding(days: 1), payee: "MADE-UP WAREHOUSE #12", amount: -12_345,
                                needsReview: true, importHash: "made-up|1")
        let market = Transaction(accountID: card.id, date: day.adding(days: 2), payee: "MADE-UP MARKET", amount: -12_345,
                                 needsReview: true, importHash: "made-up|2")
        d.transactions = [store, market]
        let r = Receipt(store: "Made-up Warehouse", date: day, lines: lines ?? [
            ReceiptLine(text: "MILK 4L", amount: 6.49, category: "Food › Groceries"),
            ReceiptLine(text: "BREAD", amount: 4.99, category: "Food › Groceries"),
            ReceiptLine(text: "PAPER TOWEL", amount: 21.99, category: "Home › Household supplies"),
            ReceiptLine(text: "CHEESE", amount: 85.00, category: "Food › Groceries")],
            taxes: [ReceiptTax(name: "GST", amount: 4.98)], total: 123.45)
        let s = StoredReceipt(receipt: r, fileName: "made-up.json")
        d.receipts = [s]
        return (d, store.id, market.id, s.id)
    }

    /// S on the warehouse row: its lines come from the receipt, it leaves the queue, and the receipt is linked.
    func example() {
        var h = household()
        let t = h.data.transactions.first { $0.id == h.store }!
        expect(h.data.receiptToSplit(t)?.id == h.receipt)
        let summary = h.data.splitWithReceipts([h.store])
        let after = h.data.transactions.first { $0.id == h.store }!
        expect(after.needsReview == false && after.lines?.count == 5 && after.isFiled, "\(String(describing: after.lines))")
        expect(h.data.receipts?.first?.transactionID == h.store && h.data.waitingReceipts.isEmpty)
        expect(summary?.banner == "Split MADE-UP WAREHOUSE #12 using its receipt: 4 items in 2 categories.",
               "\(String(describing: summary?.banner))")
        // The market row is still waiting, and nothing fits it now.
        let market = h.data.transactions.first { $0.id == h.market }!
        expect(market.needsReview && h.data.receiptToSplit(market) == nil)
    }

    /// Splitting moves no money: the lines add up to the amount, and nothing is added or lost.
    func linesAddUp() {
        var h = household()
        let before = h.data.transactions.reduce(0) { $0 + $1.amount }
        _ = h.data.splitWithReceipts([h.store, h.market])
        let t = h.data.transactions.first { $0.id == h.store }!
        expect((t.lines ?? []).reduce(0) { $0 + t.signed($1) } == t.amount, "\(String(describing: t.lines))")
        expect(h.data.transactions.count == 2 && h.data.transactions.reduce(0) { $0 + $1.amount } == before)
        expect(h.data.receipts?.count == 1)
    }

    /// Both rows fit the one receipt: the one naming the store gets it, the other is left with "no receipt".
    func oneReceiptTwoRows() {
        var h = household()
        let market = h.data.transactions.first { $0.id == h.market }!
        expect(h.data.receiptToSplit(market)?.id == h.receipt)
        expect(h.data.receiptSplits([h.store, h.market]).map(\.transaction) == [h.store])
        let summary = h.data.splitWithReceipts([h.store, h.market])
        expect(summary?.banner == "Split 1 purchase using its receipt. 1 has no receipt and is still here.",
               "\(String(describing: summary?.banner))")
        expect(h.data.toReview.map(\.id) == [h.market])
        // On the card it was paid with beats naming the store.
        var paid = household()
        paid.data.receipts![0].receipt.payment = ReceiptPayment(method: "Visa", last4: "4242")
        paid.data.transactions[0].accountID = UUID()
        expect(paid.data.receiptSplits([paid.store, paid.market]).map(\.transaction) == [paid.market])
    }

    /// No line has a category: split, but still waiting, saying how to file it. Outside the dates, nothing fits.
    func edges() {
        var h = household(lines: [ReceiptLine(text: "THING", amount: 123.45)])
        let summary = h.data.splitWithReceipts([h.store])
        expect(summary?.splits.first?.stillWaiting == true && h.data.toReview.contains { $0.id == h.store })
        expect(summary?.banner == "Split MADE-UP WAREHOUSE #12 using its receipt. "
               + "It still needs a category, so it's still here. Press C to choose one.",
               "\(String(describing: summary?.banner))")
        expect(ReceiptSplitSummary(splits: summary!.splits + summary!.splits, noReceipt: 1).banner
               == "Split 2 purchases using their receipts. 2 still need a category, so they're still here. "
               + "1 has no receipt and is still here.")
        // A transaction another receipt is already linked to isn't split again.
        var linked = household()
        let other = StoredReceipt(receipt: linked.data.receipts![0].receipt, fileName: "made-up.jpg", transactionID: linked.store)
        linked.data.receipts!.append(other)
        expect(linked.data.receiptsToSplit(linked.data.toReview)[linked.store] == nil)
        expect(!linked.data.receiptSplits([linked.store]).contains { $0.transaction == linked.store })
        var late = household()
        late.data.transactions[0].date = day.adding(days: Receipts.daysAfter + 1)
        late.data.transactions[1].amount = -12_346
        expect(late.data.splitWithReceipts([late.store, late.market]) == nil && late.data.toReview.count == 2)
        // The day before the receipt still fits.
        var early = household()
        early.data.transactions[0].date = day.adding(days: -Receipts.daysBefore)
        expect(early.data.receiptSplits([early.store]).count == 1)
    }
}

extension ReceiptSplitChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { ReceiptSplitChecks().example() }),
            ("linesAddUp", { ReceiptSplitChecks().linesAddUp() }),
            ("oneReceiptTwoRows", { ReceiptSplitChecks().oneReceiptTwoRows() }),
            ("edges", { ReceiptSplitChecks().edges() }),
        ]
    }
}
