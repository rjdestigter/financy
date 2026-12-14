import Foundation
import FinanceCore

/// Opening and saving a transaction by hand: what the sheet starts from, and what each kind of edit changes.
struct ManualEditChecks {
    typealias Entry = Manual.Entry
    let today = Day(2026, 12, 5)

    func account(_ name: String, _ d: AppData) -> UUID { d.accounts.first { $0.name == name }!.id }
    func category(_ name: String, _ d: AppData) -> UUID { d.categories.first { $0.name == name }!.id }
    func transaction(_ id: UUID?, _ d: AppData) -> FinanceCore.Transaction? { d.transactions.first { $0.id == id } }

    /// Opens a transaction, changes what's in the sheet, and saves it.
    func edit(_ id: UUID, _ d: inout AppData, _ change: (inout Entry) -> Void) -> [UUID] {
        guard let opened = Manual.opened(id, in: d) else { expect(false, "it opens"); return [] }
        var e = opened.entry
        change(&e)
        return Manual.save(e, from: opened, in: &d)
    }

    /// The sample with its loan payment marked as paid, the payment's two sides, and the category it's scheduled under.
    func paidLoan() -> (data: AppData, ids: [UUID], category: UUID?) {
        var d = Sample.make()
        guard let it = ProjectionEngine.project(d, today: today).items.first(where: { $0.name == "Home upgrade loan" }),
              let e = Manual.entry(for: it, in: d, today: today) else {
            expect(false, "the sample has a loan payment coming")
            return (d, [], nil)
        }
        let ids = Manual.save(e, from: .init(entry: e), in: &d)
        expect(ids.count == 2 && it.categoryID != nil, "both sides of a payment with a category")
        return (d, ids, it.categoryID)
    }

    /// #88: a loan payment is a transfer with a category, and the Budget counts it. The sheet doesn't show the
    /// category, so it has to stay by itself, when the payment's marked as paid and when it's edited after.
    func loanPaymentKeepsItsCategory() {
        var (d, ids, loans) = paidLoan()
        guard ids.count == 2 else { return }
        expect(transaction(ids[0], d)?.categoryID == loans && transaction(ids[1], d)?.categoryID == nil, "marked as paid: filed once, where it left")
        ids = edit(ids[0], &d) { $0.amount += 1_000; $0.date = today.adding(days: -1); $0.payee = "Loan" }
        expect(ids.count == 2 && transaction(ids.first, d)?.categoryID == loans, "edited")
        expect(transaction(ids.first, d)?.amount == -16_000 && transaction(ids.last, d)?.amount == 16_000, "both sides changed")
        expect(d.transactions.count == 2, "recorded in place of the old one")
        // Switched to spending, given another category there, and switched back.
        let groceries = category("Groceries", d)
        ids = edit(ids[0], &d) { $0.categoryID = groceries }
        expect(transaction(ids.first, d)?.categoryID == loans, "one picked on the way isn't kept")
    }

    /// Sent to another account it's another transfer, and a category picked for spending was for the spending.
    func otherTransfersHaveNone() {
        var (d, ids, _) = paidLoan()
        guard ids.count == 2 else { return }
        let savings = account("Savings", d), chequing = account("Chequing", d), groceries = category("Groceries", d)
        ids = edit(ids[0], &d) { $0.toAccountID = savings }
        expect(ids.count == 2 && ids.allSatisfy { transaction($0, d)?.categoryID == nil }, "sent to another account")

        var e = Entry(kind: .spending, accountID: chequing, amount: 2_000, date: today, payee: "Shop", categoryID: groceries)
        let bought = Manual.save(e, from: nil, in: &d)
        expect(bought.count == 1 && transaction(bought.first, d)?.categoryID == groceries, "spending keeps the one picked")
        let moved = edit(bought[0], &d) { $0.kind = .transfer; $0.toAccountID = savings }
        expect(moved.count == 2 && moved.allSatisfy { transaction($0, d)?.categoryID == nil }, "a purchase turned into a transfer")
        e.kind = .transfer; e.toAccountID = savings
        let new = Manual.save(e, from: nil, in: &d)
        expect(new.count == 2 && new.allSatisfy { transaction($0, d)?.categoryID == nil }, "a new transfer")
    }

    /// The bank's amount, date and account stay on an imported transaction, whatever's in the sheet.
    func importedChangesOnlyItsFiling() {
        var d = Sample.make()
        let groceries = category("Groceries", d), savings = account("Savings", d)
        var t = FinanceCore.Transaction(accountID: account("Chequing", d), date: Day(2026, 12, 3), payee: "SHOP 0001", amount: -2_500,
                                        bankBalance: 185_000, needsReview: true, importHash: "made-up")
        d.transactions = [t]
        let lines = [LineItem(name: "Bread", amount: 500), LineItem(name: "Apples", amount: 2_000)]
        let ids = edit(t.id, &d) {
            $0.amount = 9_900; $0.date = today; $0.accountID = savings
            $0.payee = "Corner shop"; $0.memo = "for the week"; $0.categoryID = groceries; $0.lines = lines
        }
        t.payee = "Corner shop"; t.memo = "for the week"; t.categoryID = groceries; t.lines = lines; t.needsReview = false
        expect(ids == [t.id] && d.transactions == [t], "only its filing")
        _ = edit(t.id, &d) { $0.categoryID = nil; $0.lines = [] }
        t.categoryID = nil; t.lines = nil; t.needsReview = true
        expect(d.transactions == [t], "with no category it needs one again")
        // The sheet shows an imported transfer's category, so the one picked is the one saved.
        d.transactions[0].isTransfer = true
        _ = edit(t.id, &d) { $0.categoryID = groceries }
        expect(d.transactions[0].categoryID == groceries && d.transactions[0].isTransfer, "an imported transfer keeps the one picked")
    }

    /// A balance you set includes what was recorded before it. Editing one of those doesn't count it again.
    func editingKeepsItsTime() {
        var d = Sample.make()
        let chequing = account("Chequing", d), first = Date()
        let ids = Manual.save(Entry(kind: .spending, accountID: chequing, amount: 2_000, date: today, payee: "Shop"), from: nil, in: &d, now: first)
        expect(transaction(ids.first, d)?.recordedAt == first, "a new one is recorded now")
        Manual.setBalance(chequing, to: 150_000, today: today, in: &d, now: first.addingTimeInterval(60))
        guard let opened = Manual.opened(ids[0], in: d) else { return expect(false, "it opens") }
        var e = opened.entry
        e.memo = "with a note"
        let saved = transaction(Manual.save(e, from: opened, in: &d, now: first.addingTimeInterval(120)).first, d)
        expect(saved?.recordedAt == first && saved?.memo == "with a note", "an edited one keeps its time")
        expect(ProjectionEngine.project(d, today: today).balance(chequing, on: today) == 150_000, "the balance stays as it was set")
    }

    /// Either side of a transfer opens the same: from the account the money left.
    func transferOpensFromWhereItLeft() {
        let (d, ids, loans) = paidLoan()
        for id in ids {
            let o = Manual.opened(id, in: d)
            expect(o?.transaction?.id == ids.first && o?.entry.kind == .transfer && o?.entry.amount == 15_000, "the side it left")
            expect(o?.entry.accountID == account("Chequing", d) && o?.entry.toAccountID == account("Home Upgrade Loan", d), "from and to")
            expect(o?.entry.categoryID == loans && o?.entry.fulfils != nil, "its category, and the payment it stands for")
        }
        expect(Manual.opened(UUID(), in: d) == nil, "one that's gone doesn't open")
    }

    /// Left without a description: an imported one keeps the one it had, and one typed in gets a plain one.
    func withoutADescription() {
        var d = Sample.make()
        let chequing = account("Chequing", d)
        let t = FinanceCore.Transaction(accountID: chequing, date: today, payee: "SHOP 0001", amount: -2_500, importHash: "made-up")
        d.transactions = [t]
        _ = edit(t.id, &d) { $0.payee = "" }
        expect(d.transactions[0].payee == "SHOP 0001", "imported")
        let ids = Manual.save(Entry(kind: .spending, accountID: chequing, amount: 700, date: today, payee: "Shop",
                                    categoryID: category("Groceries", d)), from: nil, in: &d)
        for blank in ["", "   "] {
            var copy = d
            let saved = edit(ids[0], &copy) { $0.payee = blank }
            expect(transaction(saved.first, copy)?.payee == "Groceries", "typed in: its category's name")
        }
    }

    /// A line named like something in the catalogue links to it, and a receipt that was waiting finds its purchase.
    func linksLinesAndFindsReceipts() {
        var d = Sample.make()
        let chequing = account("Chequing", d), bread = d.addItem(name: "Bread", categoryID: category("Groceries", d))
        let ids = Manual.save(Entry(kind: .spending, accountID: chequing, amount: 900, date: today, payee: "Shop",
                                    lines: [LineItem(name: "bread", amount: 500)]), from: nil, in: &d)
        expect(transaction(ids.first, d)?.lines?.first?.itemID == bread, "linked")

        let receipt = Receipt(store: "Corner Shop", date: today, lines: [ReceiptLine(text: "BRD", name: "Bread", amount: 12.34)], total: 12.34)
        expect(d.addReceipt(receipt, fileName: "made-up.json") == .waiting, "nothing to match it to yet")
        let shop = Manual.save(Entry(kind: .spending, accountID: chequing, amount: 1_234, date: today, payee: "Corner shop"), from: nil, in: &d)
        expect(d.waitingReceipts.isEmpty && d.receipts?.first?.transactionID == shop.first, "matched")
        expect(transaction(shop.first, d)?.lines?.map(\.itemID) == [bread], "and split into its lines")
    }
}

extension ManualEditChecks: CheckList {
    static var checks: [Check] {
        [
            ("loanPaymentKeepsItsCategory", { ManualEditChecks().loanPaymentKeepsItsCategory() }),
            ("otherTransfersHaveNone", { ManualEditChecks().otherTransfersHaveNone() }),
            ("importedChangesOnlyItsFiling", { ManualEditChecks().importedChangesOnlyItsFiling() }),
            ("editingKeepsItsTime", { ManualEditChecks().editingKeepsItsTime() }),
            ("transferOpensFromWhereItLeft", { ManualEditChecks().transferOpensFromWhereItLeft() }),
            ("withoutADescription", { ManualEditChecks().withoutADescription() }),
            ("linksLinesAndFindsReceipts", { ManualEditChecks().linksLinesAndFindsReceipts() }),
        ]
    }
}
