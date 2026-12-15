import Foundation
import FinanceCore

/// A receipt's card picks the account it's matched in; a line's name is the one given; a receipt read again rewrites
/// its transaction's lines and says how; a removed receipt frees its transaction; and a receipt starting or stopping
/// waiting is said in the answer of the change that moved it (`Receipts.swift`). Made-up households only.
struct ReceiptCardChecks {
    struct Household {
        var data: AppData
        var chequing, amex, tire: UUID
        var auto, groceries: UUID
    }

    let dec10 = Day(2026, 12, 10)
    let today = Day(2026, 12, 14)

    /// Everyday Chequing; an American Express with cards ending 1004 and 7019 (the second in `cardNumbers`); a store
    /// card, "Canadian Tire", ending 5287 and paid from chequing as it's used. Auto › Maintenance and Food › Groceries.
    func household() -> Household {
        let chq = Account(name: "Everyday Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 1), importKey: "chq-4821")
        var amex = Account(name: "American Express", kind: .creditCard, balance: 0, balanceDate: Day(2026, 12, 1), importKey: "1004")
        amex.cardNumbers = ["7019"]
        let tire = Account(name: "Canadian Tire", kind: .creditCard, balance: 0, balanceDate: Day(2026, 12, 1),
                           cardHabit: .payAsYouGo(lagDays: 3), paidFrom: chq.id, importKey: "5287")
        var data = AppData(accounts: [chq, amex, tire], categories: [FinanceCore.Category(name: "Auto", group: "Auto"),
                                                                       FinanceCore.Category(name: "Food", group: "Food")])
        let (autoGroup, food) = (data.categories[0].id, data.categories[1].id)
        let auto = data.addCategory(name: "Maintenance", under: autoGroup)!
        let groceries = data.addCategory(name: "Groceries", under: food)!
        data.settings.claudeActs = true
        data.settings.claudeReads = true
        return Household(data: data, chequing: chq.id, amex: amex.id, tire: tire.id, auto: auto, groceries: groceries)
    }

    @discardableResult
    func row(_ h: inout Household, _ payee: String, _ amount: Cents, on day: Day, in account: UUID) -> UUID {
        let t = FinanceCore.Transaction(accountID: account, date: day, payee: payee, amount: amount,
                                        importHash: "\(payee)|\(day)|\(amount)|\(h.data.transactions.count)")
        h.data.transactions.append(t)
        return t.id
    }

    func tx(_ h: Household, _ id: UUID?) -> FinanceCore.Transaction? { h.data.transactions.first { $0.id == id } }

    /// An oil change at Canadian Tire #285 on 10 Dec: synthetic oil change $183.97 and GST $9.20, $193.17.
    func oilChange(method: String? = "American Express", last4: String? = "1004", time: String? = nil) -> Receipt {
        Receipt(store: "Canadian Tire #285", date: dec10,
                lines: [ReceiptLine(text: "OIL CHG SYN", name: "Synthetic oil change", amount: 183.97, category: "Auto › Maintenance")],
                taxes: [ReceiptTax(name: "GST", amount: 9.20)], total: 193.17, time: time,
                payment: method == nil && last4 == nil ? nil : ReceiptPayment(method: method, last4: last4))
    }

    func args(_ r: Receipt) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Receipts.encode(r)) as! [String: Any]
    }

    // MARK: - The card picks the account

    /// The store's name is on a Canadian Tire card row, but the receipt was paid with the Amex ending 1004: it matches
    /// the Amex row, and the Canadian Tire row is left as it was. With only the Canadian Tire row it waits, saying why
    /// nothing matched, and can't be recorded in Canadian Tire; it can in the Amex.
    func cardPicksTheAccount() throws {
        var h = household()
        let tire = row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.tire)
        let amex = row(&h, "CDN TIRE STORE 285", -19_317, on: Day(2026, 12, 11), in: h.amex)
        let r = try h.data.runAssistantTool("add_receipt", args(oilChange()), today: today, documents: nil)
        expect(h.data.receipts?.first?.transactionID == amex, r.text)
        expect(r.text.contains("Status: matched") && r.text.contains(amex.uuidString) && r.text.contains("American Express"), r.text)
        expect(tx(h, tire)?.isSplit == false && tx(h, tire)?.receiptID == nil, "the Canadian Tire row changed")
        expect(tx(h, amex)?.lines?.count == 2 && tx(h, amex)?.categoryID == h.auto)

        h = household()
        let only = row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.tire)
        let w = try h.data.runAssistantTool("add_receipt", args(oilChange()), today: today, documents: nil)
        expect(h.data.waitingReceipts.count == 1 && tx(h, only)?.isSplit == false, w.text)
        expect(w.text.contains("Status: waiting") && w.text.contains("in an account its card can be in"), w.text)
        let count = h.data.transactions.count
        expect(h.data.recordReceipt(h.data.waitingReceipts[0].id, account: h.tire) == nil, "recorded in an account the card isn't on")
        expect(h.data.transactions.count == count && h.data.waitingReceipts.count == 1)
        let made = h.data.recordReceipt(h.data.waitingReceipts[0].id, account: h.amex)
        expect(tx(h, made)?.accountID == h.amex && tx(h, made)?.receiptID == h.data.receipts?.first?.id)
    }

    /// One account, several cards: the second card (7019) and a phone wallet's number both match the Amex. A number no
    /// account has leaves it waiting, saying where to add it; once it's added, the receipt matches on the next change.
    func severalCardsPerAccount() throws {
        var h = household()
        row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.tire)
        let amex = row(&h, "CDN TIRE STORE 285", -19_317, on: dec10, in: h.amex)
        expect(h.data.addReceipt(oilChange(last4: "7019"), fileName: "oil.json") == .matched(amex), "the second card")

        h = household()
        row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.tire)
        let amex2 = row(&h, "CDN TIRE STORE 285", -19_317, on: dec10, in: h.amex)
        let r = try h.data.runAssistantTool("add_receipt", args(oilChange(last4: "8842")), today: today, documents: nil)
        expect(h.data.waitingReceipts.count == 1 && r.text.contains("No account has a card ending 8842"), r.text)
        expect(h.data.receiptCard(oilChange(last4: "8842")) == .unknownNumber("8842"))
        // The wallet's number added to the Amex: the next change matches it.
        h.data.accounts[1].cardNumbers = ["7019", "•••• 8842"]
        expect(h.data.matchWaitingReceipts() == 1 && h.data.receipts?.first?.transactionID == amex2)
        expect(h.data.accounts[1].cardEndings == ["1004", "7019", "8842"], "\(h.data.accounts[1].cardEndings)")
    }

    /// Without digits: "American Express" picks the account named for it, over a row on another card naming the store;
    /// debit picks the bank accounts; cash matches no statement. A method naming no kind of card any account is named
    /// for leaves every account open, as before.
    func methodWithoutDigits() {
        var h = household()
        row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.tire)
        let amex = row(&h, "SQ *SERVICE BAY", -19_317, on: dec10, in: h.amex)
        expect(h.data.addReceipt(oilChange(last4: nil), fileName: "oil.json") == .matched(amex))

        h = household()
        let tire = row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.tire)
        expect(h.data.addReceipt(oilChange(method: "Cash", last4: nil, time: "10:00"), fileName: "oil.json") == .waiting, "cash")
        expect(h.data.receiptWaitReason(oilChange(method: "Cash", last4: nil))?.contains("cash") == true)
        expect(h.data.addReceipt(oilChange(method: "Interac debit", last4: nil, time: "11:00"), fileName: "oil2.json") == .waiting, "debit isn't the card")
        let chq = row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.chequing)
        expect(h.data.matchWaitingReceipts() == 1 && h.data.receipts?.first { $0.receipt.payment?.method == "Interac debit" }?.transactionID == chq)
        h.data.receipts = []
        expect(h.data.addReceipt(oilChange(method: "Gift card", last4: nil, time: "12:00"), fileName: "oil3.json") == .matched(tire), "names no card")
    }

    /// A receipt an older version matched in an account its card isn't on is let go when it's read again: that row's
    /// lines from it come off, it matches the Amex row, and the answer says both.
    func readAgainLeavesTheWrongAccount() throws {
        var h = household()
        let tire = row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.tire)
        let r = oilChange()
        h.data.receipts = [StoredReceipt(receipt: r, fileName: "old.json", transactionID: tire)]
        h.data.transactions[0].lines = h.data.lineItems(for: r)
        h.data.transactions[0].memo = "Receipt from \(r.store)"
        let amex = row(&h, "CDN TIRE STORE 285", -19_317, on: dec10, in: h.amex)
        let out = try h.data.runAssistantTool("add_receipt", args(r), today: today, documents: nil)
        expect(h.data.receipts?.count == 1 && h.data.receipts?.first?.transactionID == amex, out.text)
        expect(tx(h, tire)?.isSplit == false && tx(h, tire)?.memo == "", "the wrong row kept its lines")
        expect(out.text.contains("which its card isn't on") && out.text.contains(tire.uuidString), out.text)
        expect(out.text.contains("Status: matched") && out.text.contains(amex.uuidString), out.text)
    }

    // MARK: - Names and reading again

    /// "So Nice" is how the catalogue's "So Nice soy milk" is written, and soy milk is on an earlier transaction. A
    /// receipt naming the line "Earth's Own So Nice Organic Almond…" gets that name: a new item, the printed text moves
    /// to it, and soy milk keeps its line. Unused, an item is renamed instead; `rename` renames a used one; a name
    /// another item has links to that item.
    func suppliedNameIsHonoured() throws {
        let almond = "Earth's Own So Nice Organic Almond, Unsweetened Original 1.75 L"
        func receipt(_ name: String?, total: Double = 5.49, store: String = "Prairie Grocer #12") -> Receipt {
            Receipt(store: store, date: dec10, lines: [ReceiptLine(text: "So Nice", name: name, amount: total, category: "Food › Groceries")], total: total)
        }
        func withSoyMilk(used: Bool) -> Household {
            var h = household()
            let soy = h.data.addItem(name: "So Nice soy milk", categoryID: h.groceries, aliases: ["So Nice"])
            if used {
                var old = FinanceCore.Transaction(accountID: h.amex, date: Day(2026, 11, 2), payee: "PRAIRIE GROCER", amount: -449, importHash: "o")
                old.lines = [LineItem(name: "So Nice soy milk", amount: 449, itemID: soy)]
                h.data.transactions.append(old)
            }
            return h
        }

        var h = withSoyMilk(used: true)
        let id = row(&h, "PRAIRIE GROCER #12", -549, on: dec10, in: h.amex)
        var a = try args(receipt(almond))
        let out = try h.data.runAssistantTool("add_receipt", a, today: today, documents: nil)
        expect(tx(h, id)?.lines?.first?.name == almond, "\(tx(h, id)?.lines?.first?.name ?? "")")
        expect(out.text.contains("Made a new catalogue item “\(almond)”"), out.text)
        expect(h.data.item(matching: "So Nice")?.name == almond && h.data.item(matching: "So Nice soy milk")?.aliases == [])
        expect(h.data.transactions[0].lines?.first?.itemID == h.data.item(matching: "So Nice soy milk")?.id, "soy milk lost its line")

        h = withSoyMilk(used: false)
        row(&h, "PRAIRIE GROCER #12", -549, on: dec10, in: h.amex)
        let renamed = try h.data.runAssistantTool("add_receipt", args(receipt(almond)), today: today, documents: nil)
        expect(renamed.text.contains("Renamed the catalogue item “So Nice soy milk” to “\(almond)”") && h.data.catalog.count == 1, renamed.text)

        h = withSoyMilk(used: true)
        a = try args(receipt(almond))
        a["itemNames"] = "rename"
        let forced = try h.data.runAssistantTool("add_receipt", a, today: today, documents: nil)
        expect(forced.text.contains("Renamed") && h.data.catalog.count == 1 && h.data.catalog[0].name == almond, forced.text)

        h = withSoyMilk(used: true)
        h.data.addItem(name: almond, categoryID: h.groceries)
        let linked = try h.data.runAssistantTool("add_receipt", args(receipt(almond)), today: today, documents: nil)
        expect(linked.text.contains("now links to the catalogue item “\(almond)” instead of “So Nice soy milk”"), linked.text)
        expect(h.data.item(matching: "So Nice")?.name == almond && h.data.catalog.count == 2)

        // Without a name, the item's name is used, as before.
        h = withSoyMilk(used: true)
        let plain = row(&h, "PRAIRIE GROCER #12", -549, on: dec10, in: h.amex)
        h.data.addReceipt(receipt(nil), fileName: "plain.json")
        expect(tx(h, plain)?.lines?.first?.name == "So Nice soy milk")
        a = try args(receipt(almond))
        a["itemNames"] = "sometimes"
        do { _ = try h.data.runAssistantTool("add_receipt", a, today: today, documents: nil); expect(false, "a bad itemNames was taken") }
        catch { expect(error.localizedDescription.contains("`itemNames`"), error.localizedDescription) }
    }

    /// The same receipt read again with a line renamed: its transaction's line takes the new name, and the answer
    /// says that line by line. Read again unchanged, it says nothing changed on the transaction.
    func readAgainRewritesTheLines() throws {
        var h = household()
        let id = row(&h, "PRAIRIE GROCER #12", -549, on: dec10, in: h.amex)
        let first = Receipt(store: "Prairie Grocer #12", date: dec10, lines: [ReceiptLine(text: "So Nice", name: "So Nice soy milk", amount: 5.49)],
                            total: 5.49, payment: ReceiptPayment(method: "Amex", last4: "1004"))
        _ = try h.data.runAssistantTool("add_receipt", args(first), today: today, documents: nil)
        var again = first
        again.lines[0].name = "Earth's Own So Nice Almond 1.75 L"
        let out = try h.data.runAssistantTool("add_receipt", args(again), today: today, documents: nil)
        expect(tx(h, id)?.lines?.first?.name == "Earth's Own So Nice Almond 1.75 L", "the line kept its old name")
        expect(out.text.contains("renamed “So Nice soy milk” → “Earth's Own So Nice Almond 1.75 L”"), out.text)
        expect(h.data.receipts?.count == 1)
        let same = try h.data.runAssistantTool("add_receipt", args(again), today: today, documents: nil)
        expect(same.text.contains("already as this copy has them"), same.text)
    }

    // MARK: - Removing

    /// A receipt removed: its transaction keeps its lines but can be matched again, so the same receipt read again
    /// matches it. Removed with clear_lines, the lines and the receipt's note come off, it stays under the category the
    /// receipt gave it, and it matches again too. Lines from before the app kept which receipt they came from count by
    /// the receipt's note.
    func removedReceiptFreesItsTransaction() throws {
        var h = household()
        let id = row(&h, "PRAIRIE GROCER #12", -5_285, on: dec10, in: h.amex)
        let r = Receipt(store: "Prairie Grocer #12", date: dec10,
                        lines: [ReceiptLine(text: "TURKEY", name: "Turkey", amount: 50.33, category: "Food › Groceries")],
                        taxes: [ReceiptTax(name: "GST", amount: 2.52)], total: 52.85, payment: ReceiptPayment(last4: "1004"))
        let rArgs = try args(r)
        let remove: [String: Any] = ["store": "Prairie Grocer", "date": "2026-12-10", "total": 52.85]
        _ = try h.data.runAssistantTool("add_receipt", rArgs, today: today, documents: nil)
        let kept = try h.data.runAssistantTool("remove_receipt", remove, today: today, documents: nil)
        expect(tx(h, id)?.lines?.count == 2 && kept.text.contains(id.uuidString) && kept.text.contains("keeps its lines"), kept.text)
        expect(h.data.addReceipt(r, fileName: "again.json") == .matched(id), "not matched again after removal")

        var cleared = remove
        cleared["clear_lines"] = true
        let gone = try h.data.runAssistantTool("remove_receipt", cleared, today: today, documents: nil)
        let t = tx(h, id)
        expect(t?.lines == nil && t?.categoryID == h.groceries && t?.memo == "" && t?.receiptID == nil, gone.text)
        expect(gone.text.contains("no longer has its lines") && gone.text.contains(id.uuidString), gone.text)
        let back = try h.data.runAssistantTool("add_receipt", rArgs, today: today, documents: nil)
        expect(back.text.contains("Status: matched") && h.data.receipts?.first?.transactionID == id, back.text)

        // Split by a receipt before the app kept which: its note says so.
        var o = household()
        var old = FinanceCore.Transaction(accountID: o.amex, date: dec10, payee: "PRAIRIE GROCER #12", amount: -5_285,
                                          memo: "Receipt from Prairie Grocer #12", importHash: "old")
        old.lines = [LineItem(name: "Old turkey", amount: 5_285)]
        o.data.transactions = [old]
        expect(o.data.addReceipt(r, fileName: "again.json") == .matched(old.id) && tx(o, old.id)?.lines?.first?.name == "Turkey")
        // Lines typed in by hand, from no receipt, aren't taken.
        var typed = household()
        var mine = old
        mine.memo = ""
        typed.data.transactions = [mine]
        expect(typed.data.addReceipt(r, fileName: "again.json") == .waiting)
    }

    /// Review fixes: debit with no bank account waits; a cash receipt recorded and read again keeps its transaction; an
    /// item renamed from its printed name keeps that writing; with reading off, a receipt read again says only that
    /// the lines are now the receipt's, not what they were.
    func reviewEdgeCases() throws {
        var h = household()
        h.data.accounts.removeAll { $0.kind == .chequing }
        row(&h, "CANADIAN TIRE #285", -19_317, on: dec10, in: h.tire)
        let debit = oilChange(method: "Debit", last4: nil)
        expect(h.data.addReceipt(debit, fileName: "d.json") == .waiting && h.data.receiptWaitReason(debit)?.contains("debit") == true)

        h = household()
        let cash = oilChange(method: "Cash", last4: nil)
        h.data.addReceipt(cash, fileName: "cash.json")
        let paid = h.data.recordReceipt(h.data.waitingReceipts[0].id, account: h.chequing)
        expect(h.data.addReceipt(cash, fileName: "cash.json") == .updated(paid), "the recorded cash receipt was let go")
        expect(tx(h, paid)?.lines?.count == 2 && h.data.waitingReceipts.isEmpty)

        h = household()
        h.data.addItem(name: "MILK")
        h.data.addReceipt(Receipt(store: "Corner Store", date: dec10, lines: [ReceiptLine(text: "MILK", name: "Organic milk 2 L", amount: 6.00)], total: 6.00),
                          fileName: "milk.json")
        expect(h.data.catalog.count == 1 && h.data.catalog[0].name == "Organic milk 2 L" && h.data.item(matching: "MILK")?.id == h.data.catalog[0].id,
               "\(h.data.catalog)")

        h = household()
        h.data.settings.claudeReads = nil
        row(&h, "PRAIRIE GROCER #12", -549, on: dec10, in: h.amex)
        var r = Receipt(store: "Prairie Grocer #12", date: dec10, lines: [ReceiptLine(text: "So Nice", name: "So Nice soy milk", amount: 5.49)], total: 5.49)
        _ = try h.data.runAssistantTool("add_receipt", args(r), today: today, documents: nil)
        r.lines[0].name = "Almond milk"
        let again = try h.data.runAssistantTool("add_receipt", args(r), today: today, documents: nil)
        expect(!again.text.contains("So Nice soy milk”") || again.text.contains("Catalogue:"), again.text)
        expect(again.text.contains("now has this receipt's 1 line") && !again.text.contains("→"), again.text)
    }

    // MARK: - Status changes

    /// The oil change waits; a transaction recorded on the Canadian Tire card for that amount doesn't take it, and its
    /// answer says nothing about the receipt. One recorded on the Amex does, and its answer says the receipt went from
    /// waiting to matched, with the transaction's id. Deleting that transaction sends it back to waiting, and that's
    /// said too. The same steps always give the same result.
    func statusChangesAreSaid() throws {
        for _ in 0..<3 {
            var h = household()
            _ = try h.data.runAssistantTool("add_receipt", args(oilChange()), today: today, documents: nil)
            let onTire = try h.data.runAssistantTool("record_transaction", ["amount": 193.17, "account": "Canadian Tire", "date": "2026-12-10",
                                                                            "payee": "Canadian Tire", "category": "Auto › Maintenance"],
                                                     today: today, documents: nil)
            expect(h.data.waitingReceipts.count == 1 && !onTire.text.contains("Receipt Canadian Tire"), onTire.text)
            let onAmex = try h.data.runAssistantTool("record_transaction", ["amount": 193.17, "account": "American Express", "date": "2026-12-10",
                                                                            "payee": "Canadian Tire"],
                                                     today: today, documents: nil)
            let matched = h.data.receipts?.first?.transactionID
            expect(matched != nil && tx(h, matched)?.accountID == h.amex, onAmex.text)
            expect(onAmex.text.contains("was waiting, now matched to") && onAmex.text.contains(matched!.uuidString), onAmex.text)
            h.data.transactions.removeAll { $0.id == matched }
            let moved = h.data.receiptMoves(since: [h.data.receipts![0].id: matched])
            expect(moved?.contains("now waiting again") == true, moved ?? "")
        }
    }
}

extension ReceiptCardChecks: CheckList {
    static var checks: [Check] {
        [
            ("cardPicksTheAccount", { try ReceiptCardChecks().cardPicksTheAccount() }),
            ("severalCardsPerAccount", { try ReceiptCardChecks().severalCardsPerAccount() }),
            ("methodWithoutDigits", { ReceiptCardChecks().methodWithoutDigits() }),
            ("readAgainLeavesTheWrongAccount", { try ReceiptCardChecks().readAgainLeavesTheWrongAccount() }),
            ("suppliedNameIsHonoured", { try ReceiptCardChecks().suppliedNameIsHonoured() }),
            ("readAgainRewritesTheLines", { try ReceiptCardChecks().readAgainRewritesTheLines() }),
            ("removedReceiptFreesItsTransaction", { try ReceiptCardChecks().removedReceiptFreesItsTransaction() }),
            ("statusChangesAreSaid", { try ReceiptCardChecks().statusChangesAreSaid() }),
            ("reviewEdgeCases", { try ReceiptCardChecks().reviewEdgeCases() }),
        ]
    }
}
