import Foundation
import FinanceCore

/// get_transaction, update_transaction, delete_transaction and the catalogue tools (`AssistantTransaction.swift`,
/// `AssistantCatalog.swift`), and the whole round an assistant makes with a receipt: add it, read and fix the
/// transaction, remove it and add it again. Made-up households only.
struct AssistantTransactionChecks {
    let cards = ReceiptCardChecks()
    var today: Day { cards.today }

    func run(_ d: inout AppData, _ tool: String, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool(tool, args, today: today, documents: nil)
    }
    func refused(_ d: AppData, _ tool: String, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool(tool, args, today: today, documents: nil); return nil } catch { return error.localizedDescription }
    }
    func object(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }
    func lineNames(_ o: [String: Any]) -> [String] { (o["lines"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String } }

    /// A Costco run on the Amex, $52.85: almond milk $5.49 and a turkey $44.99 under Groceries, GST $2.37.
    func costco(last4: String = "7019", almond: String? = "Earth's Own So Nice Almond 1.75 L") -> Receipt {
        Receipt(store: "Costco Wholesale #548", date: cards.dec10,
                lines: [ReceiptLine(text: "So Nice", name: almond, amount: 5.49, category: "Food › Groceries"),
                        ReceiptLine(text: "TURKEY", name: "Turkey", amount: 44.99, category: "Food › Groceries")],
                taxes: [ReceiptTax(name: "GST", amount: 2.37)], total: 52.85, payment: ReceiptPayment(method: "American Express", last4: last4))
    }

    /// The household, with "So Nice soy milk" in the catalogue written "So Nice" and on a November line, a Costco row
    /// on the Canadian Tire card and one on the Amex for the same amount.
    func setUp() -> (h: ReceiptCardChecks.Household, tire: UUID, amex: UUID) {
        var h = cards.household()
        let soy = h.data.addItem(name: "So Nice soy milk", categoryID: h.groceries, aliases: ["So Nice"])
        var nov = FinanceCore.Transaction(accountID: h.amex, date: Day(2026, 11, 2), payee: "COSTCO WHOLESALE", amount: -449, importHash: "nov")
        nov.lines = [LineItem(name: "So Nice soy milk", amount: 449, itemID: soy)]
        h.data.transactions.append(nov)
        let tire = cards.row(&h, "COSTCO WHOLESALE #548", -5_285, on: cards.dec10, in: h.tire)
        let amex = cards.row(&h, "COSTCO WHOLESALE W548", -5_285, on: Day(2026, 12, 11), in: h.amex)
        return (h, tire, amex)
    }

    // MARK: - The acceptance round

    /// 1–2: paid with the Amex's second card, 7019, it matches the Amex row, not the Canadian Tire one. 3: the line has
    /// the name given, and the answer says a new item was made (soy milk is on a November line). 4: update_transaction
    /// renames the turkey, and get_transaction shows it. 5: removed with clear_lines, the transaction is one amount under
    /// Groceries; added again, the receipt matches it again.
    func acceptanceRound() throws {
        var (h, tire, amex) = setUp()
        let receipt = try cards.args(costco())
        let added = try run(&h.data, "add_receipt", receipt)
        expect(added.text.contains("Status: matched") && added.text.contains(amex.uuidString), added.text)
        expect(cards.tx(h, tire)?.isSplit == false, "the Canadian Tire row was split")
        expect(added.text.contains("Made a new catalogue item “Earth's Own So Nice Almond 1.75 L”"), added.text)

        var shown = object(try run(&h.data, "get_transaction", ["id": amex.uuidString]).text)
        expect(lineNames(shown) == ["Earth's Own So Nice Almond 1.75 L", "Turkey", "GST"], "\(lineNames(shown))")
        expect(shown["account"] as? String == "American Express" && (shown["receipt"] as? [String: Any])?["paymentLast4"] as? String == "7019", "\(shown)")

        let listed = object(try run(&h.data, "list_receipts", [:]).text)
        let first = (listed["matched"] as? [[String: Any]])?.first
        expect(first?["transactionId"] as? String == amex.uuidString && first?["account"] as? String == "American Express"
               && first?["paymentLast4"] as? String == "7019", "\(listed)")
        let context = object(try run(&h.data, "get_finance_context", [:]).text)
        expect((context["receiptsMatchedLately"] as? [[String: Any]])?.first?["transactionId"] as? String == amex.uuidString, "\(context["receiptsMatchedLately"] ?? "")")

        let renamed = try run(&h.data, "update_transaction", ["id": amex.uuidString, "editLines": [["line": 2, "name": "Butterball turkey 6 kg"]]])
        expect(renamed.text.contains("renamed “Turkey” → “Butterball turkey 6 kg”") && renamed.banner != nil, renamed.text)
        shown = object(try run(&h.data, "get_transaction", ["id": amex.uuidString]).text)
        expect(lineNames(shown) == ["Earth's Own So Nice Almond 1.75 L", "Butterball turkey 6 kg", "GST"], "\(lineNames(shown))")

        let removed = try run(&h.data, "remove_receipt", ["store": "Costco Wholesale #548", "date": "2026-12-10", "total": 52.85, "clear_lines": true])
        expect(removed.text.contains(amex.uuidString), removed.text)
        shown = object(try run(&h.data, "get_transaction", ["id": amex.uuidString]).text)
        expect(lineNames(shown).isEmpty && shown["category"] as? String == "Food › Groceries", "\(shown)")

        let again = try run(&h.data, "add_receipt", receipt)
        expect(again.text.contains("Status: matched") && again.text.contains(amex.uuidString), again.text)
        expect(h.data.receipts?.count == 1 && h.data.receipts?.first?.transactionID == amex)
    }

    // MARK: - get_transaction

    /// Needs the reading switch, and names what's missing: an id, or one that isn't a transaction.
    func getTransactionNeedsReading() throws {
        var (h, _, amex) = setUp()
        h.data.settings.claudeReads = nil
        expect(refused(h.data, "get_transaction", ["id": amex.uuidString])?.contains(AssistantTools.readingSwitch) == true)
        h.data.settings.claudeReads = true
        expect(refused(h.data, "get_transaction", [:])?.contains("`id`") == true)
        expect(refused(h.data, "get_transaction", ["id": UUID().uuidString])?.contains("No recorded transaction") == true)
        let o = object(try run(&h.data, "get_transaction", ["id": amex.uuidString]).text)
        expect(o["amount"] as? Double == -52.85 && o["from"] as? String == "statement" && o["description"] as? String == "COSTCO WHOLESALE W548", "\(o)")
    }

    // MARK: - update_transaction

    /// Lines that don't add up to the amount are refused and nothing changes; ones that do replace them. Description,
    /// note and category change in place, keeping the id. A statement row's account stays; a typed-in one moves, gets
    /// a new id, and takes its receipt with it. Making changes off: refused.
    func updateTransaction() throws {
        var (h, _, amex) = setUp()
        _ = try run(&h.data, "add_receipt", try cards.args(costco()))
        let before = h.data
        let off = refused(h.data, "update_transaction", ["id": amex.uuidString, "lines": [["name": "Groceries", "amount": 50.00]]])
        expect(off?.contains("add up to") == true && off?.contains("Nothing was changed") == true, off ?? "")
        expect(h.data.transactions == before.transactions)

        let replaced = try run(&h.data, "update_transaction", ["id": amex.uuidString, "description": "Costco", "note": "Christmas",
                                                               "category": "Food › Groceries",
                                                               "lines": [["name": "Almond milk", "amount": 5.49, "quantity": 1, "unit": "carton"],
                                                                         ["name": "Turkey", "amount": 47.36, "category": "Food › Groceries"]]])
        let t = cards.tx(h, amex)
        expect(t?.payee == "Costco" && t?.memo == "Christmas" && t?.lines?.count == 2 && t?.lines?[0].unit == "carton", replaced.text)
        expect(replaced.text.contains("Its id is still \(amex.uuidString)"), replaced.text)
        expect(refused(h.data, "update_transaction", ["id": amex.uuidString, "account": "Canadian Tire"])?.contains("came from a statement") == true)
        expect(refused(h.data, "update_transaction", ["id": amex.uuidString, "editLines": [["line": 5, "name": "x"]]])?.contains("from 1 to 2") == true)
        expect(refused(h.data, "update_transaction", ["id": amex.uuidString, "category": "Nowhere"])?.contains("isn't a category") == true)
        let same = try run(&h.data, "update_transaction", ["id": amex.uuidString, "description": "Costco"])
        expect(same.text.contains("Nothing changed") && same.banner == nil, same.text)

        // Typed in on the wrong card, then moved: a new id, and the receipt follows.
        var m = cards.household()
        _ = try run(&m.data, "add_receipt", try cards.args(cards.oilChange(last4: nil)))
        _ = try run(&m.data, "record_transaction", ["amount": 193.17, "account": "American Express", "date": "2026-12-10", "payee": "Canadian Tire"])
        let typed = m.data.receipts![0].transactionID!
        let moved = try run(&m.data, "update_transaction", ["id": typed.uuidString, "date": "2026-12-11"])
        let newID = m.data.receipts![0].transactionID
        expect(newID != nil && newID != typed && moved.text.contains(newID!.uuidString) && cards.tx(m, newID)?.date == Day(2026, 12, 11), moved.text)
        expect(cards.tx(m, newID)?.receiptID == m.data.receipts![0].id && cards.tx(m, newID)?.isSplit == true)

        h.data.settings.claudeActs = nil
        expect(refused(h.data, "update_transaction", ["id": amex.uuidString, "description": "x"])?.contains(AssistantTools.actingSwitch) == true)
    }

    /// Review fixes. With reading off, update_transaction and delete_transaction tell nothing the transaction held.
    /// A typed-in one moved to another date keeps the lines given with the move, not its receipt's. Unlinking a line
    /// named like an item is refused, as the app would link it again. merge_items renames only the lines that moved.
    func reviewFixes() throws {
        var (h, _, amex) = setUp()
        _ = try run(&h.data, "add_receipt", try cards.args(costco()))
        h.data.settings.claudeReads = nil
        let same = try run(&h.data, "update_transaction", ["id": amex.uuidString])
        expect(!same.text.contains("COSTCO") && !same.text.contains("52.85"), same.text)
        let lines = try run(&h.data, "update_transaction", ["id": amex.uuidString, "editLines": [["line": 2, "name": "Turkey 6 kg"]]])
        expect(!lines.text.contains("“Turkey” →") && !lines.text.contains("COSTCO"), lines.text)
        expect(refused(h.data, "update_transaction", ["id": amex.uuidString, "editLines": [["line": 2, "amount": 1]]])?.contains("52.85") == false)
        let asked = try run(&h.data, "delete_transaction", ["id": amex.uuidString])
        expect(!asked.text.contains("COSTCO") && asked.confirm?.what.contains("COSTCO") == true, asked.text)
        h.data.settings.claudeReads = true
        expect(refused(h.data, "update_transaction", ["id": amex.uuidString, "editLines": [["line": 1, "item": ""]]])?.contains("remove_written_as") == true)

        var m = cards.household()
        _ = try run(&m.data, "add_receipt", try cards.args(cards.oilChange(last4: nil)))
        _ = try run(&m.data, "record_transaction", ["amount": 193.17, "account": "American Express", "date": "2026-12-10", "payee": "Canadian Tire"])
        let typed = m.data.receipts![0].transactionID!
        _ = try run(&m.data, "update_transaction", ["id": typed.uuidString, "date": "2026-12-11", "editLines": [["line": 1, "name": "Full synthetic oil change"]]])
        let now = cards.tx(m, m.data.receipts![0].transactionID)
        expect(now?.lines?.first?.name == "Full synthetic oil change" && now?.date == Day(2026, 12, 11), "\(now?.lines?.map(\.name) ?? [])")

        var c = cards.household()
        let keep = c.data.addItem(name: "Almond milk"), go = c.data.addItem(name: "Oat milk")
        var t = FinanceCore.Transaction(accountID: c.amex, date: cards.dec10, payee: "SHOP", amount: -600, importHash: "s")
        t.lines = [LineItem(name: "Almond milk 1 L, on sale", amount: 300, itemID: keep), LineItem(name: "Oat", amount: 300, itemID: go)]
        c.data.transactions = [t]
        _ = try run(&c.data, "merge_items", ["item": "Oat milk", "into": "Almond milk", "renameLines": true])
        expect(c.data.transactions[0].lines?.map(\.name) == ["Almond milk 1 L, on sale", "Almond milk"], "\(c.data.transactions[0].lines?.map(\.name) ?? [])")
    }

    /// Second review. Moving a typed-in transaction with its receipt: with reading off, the receipt's status line names
    /// no description; another receipt waiting for the same amount doesn't take it, nor overwrite the lines given.
    /// rename_item to the name it has already, with renameLines, renames the lines. A new item made from a receipt
    /// links older lines already named like it.
    func secondReviewFixes() throws {
        var m = cards.household()
        _ = try run(&m.data, "add_receipt", try cards.args(cards.oilChange(last4: nil, time: "09:00")))
        _ = try run(&m.data, "record_transaction", ["amount": 193.17, "account": "American Express", "date": "2026-12-10", "payee": "Shop payee"])
        _ = try run(&m.data, "add_receipt", try cards.args(cards.oilChange(last4: nil, time: "16:00")))
        let typed = m.data.receipts![0].transactionID!
        m.data.settings.claudeReads = nil
        let moved = try run(&m.data, "update_transaction", ["id": typed.uuidString, "date": "2026-12-11",
                                                           "editLines": [["line": 1, "name": "Full synthetic oil change"]]])
        expect(!moved.text.contains("Shop payee"), moved.text)
        let now = m.data.receipts![0].transactionID
        expect(now != typed && cards.tx(m, now)?.lines?.first?.name == "Full synthetic oil change", "\(cards.tx(m, now)?.lines?.map(\.name) ?? [])")
        expect(m.data.receipts![1].transactionID == nil || m.data.receipts![1].transactionID != now, "two receipts on one transaction")

        var c = cards.household()
        let id = c.data.addItem(name: "Almond milk")
        var t = FinanceCore.Transaction(accountID: c.amex, date: cards.dec10, payee: "SHOP", amount: -300, importHash: "s")
        t.lines = [LineItem(name: "Almond", amount: 300, itemID: id)]
        c.data.transactions = [t]
        let r = try run(&c.data, "rename_item", ["item": "Almond milk", "newName": "Almond milk", "renameLines": true])
        expect(c.data.transactions[0].lines?[0].name == "Almond milk" && r.banner != nil, r.text)

        var l = cards.household()
        let soy = l.data.addItem(name: "So Nice soy milk", aliases: ["So Nice"])
        var old = FinanceCore.Transaction(accountID: l.amex, date: Day(2026, 11, 1), payee: "SHOP", amount: -900, importHash: "o")
        old.lines = [LineItem(name: "So Nice soy milk", amount: 450, itemID: soy), LineItem(name: "Almond milk 1.75 L", amount: 450)]
        l.data.transactions = [old]
        l.data.addReceipt(Receipt(store: "Shop", date: cards.dec10, lines: [ReceiptLine(text: "So Nice", name: "Almond milk 1.75 L", amount: 5.49)], total: 5.49),
                          fileName: "a.json")
        expect(l.data.transactions[0].lines?[1].itemID == l.data.item(matching: "Almond milk 1.75 L")?.id, "the older line wasn't linked")
    }

    /// Third review. A delete asked about a transaction since changed isn't done. The app's own sheet saving a
    /// typed-in transaction keeps its receipt and the lines saved. Lines cleared in place let a waiting receipt match.
    /// Two lines printed alike but named apart become two items. A receipt removed from older data, keeping its lines,
    /// leaves them replaceable. With reading off, a receipt let go from the wrong account names nothing it held.
    func thirdReviewFixes() throws {
        var (h, _, amex) = setUp()
        let asked = try run(&h.data, "delete_transaction", ["id": amex.uuidString])
        _ = try run(&h.data, "update_transaction", ["id": amex.uuidString, "description": "Renamed"])
        expect(h.data.confirmDelete(asked.confirm!) == .changed && cards.tx(h, amex) != nil)

        var m = cards.household()
        _ = try run(&m.data, "add_receipt", try cards.args(cards.oilChange(last4: nil)))
        _ = try run(&m.data, "record_transaction", ["amount": 193.17, "account": "American Express", "date": "2026-12-10", "payee": "Shop payee"])
        let typed = m.data.receipts![0].transactionID!
        var e = Manual.opened(typed, in: m.data)!.entry
        e.lines[0].name = "Edited in the sheet"
        let saved = Manual.save(e, from: Manual.opened(typed, in: m.data), in: &m.data).first!
        expect(m.data.receipts![0].transactionID == saved && cards.tx(m, saved)?.lines?.first?.name == "Edited in the sheet",
               "\(cards.tx(m, saved)?.lines?.map(\.name) ?? [])")

        var w = cards.household()
        let row = cards.row(&w, "CANADIAN TIRE #285", -19_317, on: cards.dec10, in: w.amex)
        w.data.transactions[0].lines = [LineItem(name: "A", amount: 10_000), LineItem(name: "B", amount: 9_317)]
        w.data.addReceipt(cards.oilChange(last4: nil), fileName: "o.json")
        expect(w.data.waitingReceipts.count == 1)
        let cleared = try run(&w.data, "update_transaction", ["id": row.uuidString, "lines": [Any]()])
        expect(w.data.waitingReceipts.isEmpty && cleared.text.contains("now matched"), cleared.text)

        var p = cards.household()
        p.data.addReceipt(Receipt(store: "Market", date: cards.dec10, lines: [ReceiptLine(text: "PRODUCE", name: "Apples", amount: 2),
                                                                             ReceiptLine(text: "PRODUCE", name: "Oranges", amount: 3)], total: 5),
                          fileName: "p.json")
        let names = Set(p.data.catalog.map(\.name))
        expect(names.contains("Apples") && names.contains("Oranges"), "\(names)")

        var o = cards.household()
        _ = cards.row(&o, "CANADIAN TIRE #285", -19_317, on: cards.dec10, in: o.amex)
        o.data.addReceipt(cards.oilChange(last4: nil), fileName: "o.json")
        let tid = o.data.receipts![0].transactionID!
        let n = o.data.transactions.firstIndex { $0.id == tid }!
        o.data.transactions[n].receiptID = nil
        o.data.transactions[n].memo = "My own note"
        o.data.deleteReceipt(o.data.receipts![0].id, clearingLines: false)
        expect(o.data.addReceipt(cards.oilChange(last4: nil), fileName: "o.json") != .waiting, "older lines weren't freed")

        var r = cards.household()
        _ = cards.row(&r, "CANADIAN TIRE #285", -19_317, on: cards.dec10, in: r.tire)
        r.data.transactions[0].payee = "Private payee"
        r.data.receipts = [StoredReceipt(receipt: cards.oilChange(), fileName: "o.json", added: Date(), transactionID: r.data.transactions[0].id)]
        r.data.settings.claudeReads = nil
        let again = try run(&r.data, "add_receipt", try cards.args(cards.oilChange()))
        expect(!again.text.contains("Private payee") && again.text.contains("isn't on"), again.text)
    }

    /// Fourth review. With reading off, a receipt read again names its transaction only by account and id, and an
    /// unlink refused names no line. A typed-in purchase made a transfer in the sheet lets its receipt wait. Clearing
    /// a receipt's lines leaves lines a bill gave.
    func fourthReviewFixes() throws {
        var h = cards.household()
        let row = cards.row(&h, "CANADIAN TIRE #285", -19_317, on: cards.dec10, in: h.amex)
        _ = try run(&h.data, "add_receipt", try cards.args(cards.oilChange()))
        h.data.transactions[h.data.transactions.firstIndex { $0.id == row }!].payee = "Private payee"
        h.data.settings.claudeReads = nil
        let again = try run(&h.data, "add_receipt", try cards.args(cards.oilChange()))
        expect(!again.text.contains("Private payee") && again.text.contains(row.uuidString), again.text)
        let name = h.data.transactions.first { $0.id == row }!.lines![0].name
        h.data.addItem(name: name)
        let why = refused(h.data, "update_transaction", ["id": row.uuidString, "editLines": [["line": 1, "item": ""]]])
        expect(why?.contains("remove_written_as") == true && why?.contains(name) == false, why ?? "")

        var m = cards.household()
        _ = try run(&m.data, "add_receipt", try cards.args(cards.oilChange(last4: nil)))
        _ = try run(&m.data, "record_transaction", ["amount": 193.17, "account": "American Express", "date": "2026-12-10", "payee": "Shop payee"])
        let typed = m.data.receipts![0].transactionID!
        var e = Manual.opened(typed, in: m.data)!.entry
        e.kind = .transfer; e.toAccountID = m.chequing; e.lines = []
        _ = Manual.save(e, from: Manual.opened(typed, in: m.data), in: &m.data)
        let r = m.data.receipts![0].transactionID
        expect(r == nil || m.data.transactions.first { $0.id == r }?.isTransfer == false, "a receipt stayed on a transfer")

        var b = cards.household()
        let paid = cards.row(&b, "CANADIAN TIRE #285", -19_317, on: cards.dec10, in: b.amex)
        b.data.addReceipt(cards.oilChange(), fileName: "o.json")
        let k = b.data.transactions.firstIndex { $0.id == paid }!
        b.data.transactions[k].lines = [LineItem(name: "Bill line", amount: 19_317, billLineID: UUID())]
        b.data.transactions[k].receiptID = nil
        b.data.deleteReceipt(b.data.receipts![0].id, clearingLines: true)
        expect(b.data.transactions[k].lines?.first?.name == "Bill line", "the bill's lines were taken off")
    }

    // MARK: - delete_transaction

    /// The tool deletes nothing: it hands the app a question naming the transaction. The person's Delete removes it,
    /// and its receipt waits again; one already gone deletes nothing.
    func deleteTransactionAsksFirst() throws {
        var (h, _, amex) = setUp()
        _ = try run(&h.data, "add_receipt", try cards.args(costco()))
        let before = h.data.transactions
        let r = try run(&h.data, "delete_transaction", ["id": amex.uuidString])
        expect(h.data.transactions == before && r.banner == nil && r.text.contains("asking the user"), r.text)
        guard let c = r.confirm else { return expect(false, "no question for the app") }
        expect(c.transactionID == amex && c.line.contains("asked to delete “COSTCO WHOLESALE W548”"), c.line)
        expect(h.data.confirmDelete(c) != .gone && cards.tx(h, amex) == nil && h.data.waitingReceipts.count == 1)
        expect(h.data.confirmDelete(c) == .gone, "deleted twice")
        h.data.settings.claudeActs = nil
        expect(refused(h.data, "delete_transaction", ["id": before[0].id.uuidString])?.contains(AssistantTools.actingSwitch) == true)
    }

    // MARK: - The catalogue

    /// list_items gives writtenAs and how many lines use each. rename_item renames, and with renameLines its lines too;
    /// a name another item has is refused. merge_items moves the lines and ways of writing. delete_item is refused
    /// while lines use it, unless they're reassigned first. add_written_as moves a writing from another item, and
    /// remove_written_as takes one off but not the name.
    func catalogueTools() throws {
        var (h, _, _) = setUp()
        h.data.addItem(name: "Almond milk", categoryID: h.groceries, aliases: ["ALMD MLK"])
        var items = object(try run(&h.data, "list_items", [:]).text)["items"] as? [[String: Any]] ?? []
        let soy = items.first { $0["name"] as? String == "So Nice soy milk" }
        expect(soy?["uses"] as? Int == 1 && soy?["writtenAs"] as? [String] == ["So Nice"] && soy?["category"] as? String == "Food › Groceries", "\(items)")
        items = object(try run(&h.data, "list_items", ["query": "almd"]).text)["items"] as? [[String: Any]] ?? []
        expect(items.map { $0["name"] as? String } == ["Almond milk"], "\(items)")

        expect(refused(h.data, "rename_item", ["item": "So Nice", "newName": "Almond milk"])?.contains("merge_items") == true)
        let r = try run(&h.data, "rename_item", ["item": "So Nice", "newName": "So Nice soy 1.89 L", "renameLines": true])
        expect(r.text.contains("1 past line took the new name") && h.data.transactions[0].lines?[0].name == "So Nice soy 1.89 L", r.text)

        expect(refused(h.data, "delete_item", ["item": "So Nice soy 1.89 L"])?.contains("1 line use") == true)
        let d = try run(&h.data, "delete_item", ["item": "So Nice soy 1.89 L", "reassignTo": "Almond milk"])
        let almond = h.data.item(matching: "Almond milk")!.id
        expect(h.data.transactions[0].lines?[0].itemID == almond && h.data.item(matching: "So Nice soy 1.89 L") == nil, d.text)

        h.data.addItem(name: "Oat milk", aliases: ["OAT"])
        let w = try run(&h.data, "add_written_as", ["item": "Almond milk", "text": "OAT"])
        expect(w.text.contains("It was a way “Oat milk” is written") && h.data.item(matching: "OAT")?.id == almond, w.text)
        expect(refused(h.data, "remove_written_as", ["item": "Almond milk", "text": "Almond milk"])?.contains("rename_item") == true)
        _ = try run(&h.data, "remove_written_as", ["item": "Almond milk", "text": "OAT"])
        expect(h.data.item(matching: "OAT") == nil)

        let merged = try run(&h.data, "merge_items", ["item": "Oat milk", "into": "Almond milk", "renameLines": true])
        expect(h.data.item(matching: "Oat milk")?.id == almond && merged.banner != nil, merged.text)

        h.data.settings.claudeActs = nil
        expect(refused(h.data, "rename_item", ["item": "Almond milk", "newName": "x"])?.contains(AssistantTools.actingSwitch) == true)
        expect((try? run(&h.data, "list_items", [:])) != nil, "listing needs no switch")
    }
}

extension AssistantTransactionChecks: CheckList {
    static var checks: [Check] {
        [
            ("acceptanceRound", { try AssistantTransactionChecks().acceptanceRound() }),
            ("getTransactionNeedsReading", { try AssistantTransactionChecks().getTransactionNeedsReading() }),
            ("updateTransaction", { try AssistantTransactionChecks().updateTransaction() }),
            ("deleteTransactionAsksFirst", { try AssistantTransactionChecks().deleteTransactionAsksFirst() }),
            ("catalogueTools", { try AssistantTransactionChecks().catalogueTools() }),
            ("reviewFixes", { try AssistantTransactionChecks().reviewFixes() }),
            ("secondReviewFixes", { try AssistantTransactionChecks().secondReviewFixes() }),
            ("thirdReviewFixes", { try AssistantTransactionChecks().thirdReviewFixes() }),
            ("fourthReviewFixes", { try AssistantTransactionChecks().fourthReviewFixes() }),
        ]
    }
}
