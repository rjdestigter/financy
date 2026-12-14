import Foundation
import FinanceCore

/// Receipts and the item catalogue, worked out by hand: when a receipt adds up, which transaction it matches, waiting
/// for the statement, the lines and categories it splits a transaction into, refunds, coupons, taxes, what Items says
/// about each thing bought, a receipt read twice against another purchase alike, and the card printed on a receipt
/// (`Receipts.swift`, `Catalog.swift`). These write down the engine as
/// it is, so the next change here can tell what it moved. Made-up households only.
///
/// Where `docs/receipt-format.md` and the engine differ, these pin what the engine does and say so: the engine takes a
/// transaction from the day before the receipt; the doc says from the receipt's own day.
///
/// Rules already pinned elsewhere, so not copied here: reading `docs/example-receipt.json` and matching it
/// (`CatalogTests.readsAndChecksReceipts`, `.matchesAndSplits`), matching on import (`CatalogTests.waitsForTheStatement`),
/// linking, merging and recording a cash receipt (`CatalogTests.linksMergesAndRecordsCash`), returns not being purchases
/// and the even swap (`CatalogTests.returnsAreNotPurchases`), and the assistant adding and removing a receipt
/// (`BillFileTests.setsUpABillerAndFilesBills`).
struct ReceiptChecks {
    struct Household {
        var data: AppData
        var visa, mastercard: UUID
        var groceries, household: UUID
    }

    /// A Visa ending 4021 and a Mastercard ending 7788, both with nothing on them yet, and Food › Groceries and Household.
    func household() -> Household {
        let visa = Account(name: "Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 12, 1), importKey: "4021")
        let mc = Account(name: "Mastercard", kind: .creditCard, balance: 0, balanceDate: Day(2026, 12, 1), importKey: "7788")
        var data = AppData(accounts: [visa, mc], categories: [FinanceCore.Category(name: "Food", group: "Food")])
        let groceries = data.addCategory(name: "Groceries", under: data.categories[0].id)!
        let household = data.addCategory(name: "Household", under: nil)!
        return Household(data: data, visa: visa.id, mastercard: mc.id, groceries: groceries, household: household)
    }

    /// A statement row, as an import leaves it.
    @discardableResult
    func row(_ h: inout Household, _ payee: String, _ amount: Cents, on day: Day, card: UUID? = nil) -> UUID {
        let t = FinanceCore.Transaction(accountID: card ?? h.visa, date: day, payee: payee, amount: amount,
                                        importHash: "\(payee)|\(day)|\(amount)|\(h.data.transactions.count)")
        h.data.transactions.append(t)
        return t.id
    }

    func tx(_ h: Household, _ id: UUID) -> FinanceCore.Transaction? { h.data.transactions.first { $0.id == id } }
    func seen(_ lines: [LineItem]?) -> String { (lines ?? []).map { "\($0.name) \($0.amount)" }.joined(separator: ", ") }
    /// What Items shows for a thing: how many times it was bought, and the price each time, oldest first.
    func bought(_ name: String, in h: Household) -> [Purchase] {
        h.data.item(matching: name).map { h.data.purchases(of: $0.id) } ?? []
    }
    /// Where the money went, by category: what Spending and the Budget count.
    func byCategory(_ t: FinanceCore.Transaction?) -> [UUID?: Cents] {
        var out: [UUID?: Cents] = [:]
        for a in t?.allocations ?? [] { out[a.categoryID, default: 0] += a.amount }
        return out
    }

    let dec10 = Day(2026, 12, 10)

    /// Prairie Grocer on Thu 10 Dec 2026: bread $3.49 and apples (1.20 kg) $5.27 under Groceries, dish soap $4.99 under
    /// Household, and GST $0.25 (5% of the soap, 0.2495). 3.49 + 5.27 + 4.99 + 0.25 = $14.00.
    func grocer(on day: Day? = nil, last4: String? = nil) -> Receipt {
        Receipt(store: "Prairie Grocer #12", date: day ?? dec10,
                lines: [ReceiptLine(text: "WW BREAD 675G", name: "Whole wheat bread", amount: 3.49, category: "Groceries"),
                        ReceiptLine(text: "DISH SOAP 1L", name: "Dish soap", amount: 4.99, category: "Household"),
                        ReceiptLine(text: "GALA APPLES", name: "Gala apples", quantity: 1.2, unit: "kg", unitPrice: 4.39,
                                    amount: 5.27, category: "Groceries")],
                taxes: [ReceiptTax(name: "GST", amount: 0.25)], total: 14.00,
                payment: last4.map { ReceiptPayment(method: "Visa", last4: $0) })
    }

    let dec7 = Day(2026, 12, 7)
    /// Tim Hortons #4410 on Mon 7 Dec 2026 at 08:12: a large coffee $2.39 and a bagel BLT $3.12, GST $0.27, $5.78.
    var morning: Receipt {
        Receipt(store: "Tim Hortons #4410", date: dec7,
                lines: [ReceiptLine(text: "LG COFFEE", name: "Large coffee", amount: 2.39),
                        ReceiptLine(text: "BAGEL BLT", name: "Bagel BLT", amount: 3.12)],
                taxes: [ReceiptTax(name: "GST", amount: 0.27)], total: 5.78, time: "08:12")
    }
    /// The same store and day at 15:40: ten Timbits $5.51, GST $0.27, also $5.78.
    var afternoon: Receipt {
        Receipt(store: "Tim Hortons #4410", date: dec7, lines: [ReceiptLine(text: "TIMBITS 10PK", name: "Timbits (10)", amount: 5.51)],
                taxes: [ReceiptTax(name: "GST", amount: 0.27)], total: 5.78, time: "15:40")
    }

    // MARK: - Adding up

    /// Lines plus taxes must equal the total to the cent (the rule the assistant's instructions give). Gum $1.10, mints
    /// $2.20 and GST $0.17 (5% of 3.30 = 0.165) make $3.47, though 1.10 + 2.20 + 0.17 isn't 3.47 exactly in binary: each
    /// amount is taken to the cent first. A total of $3.48 is refused, from a file and through the assistant, and the
    /// refused one adds nothing: no receipt, no catalogue items.
    func addsUpToTheCent() throws {
        let lines = [ReceiptLine(text: "GUM", name: "Gum", amount: 1.10), ReceiptLine(text: "MINTS", name: "Mints", amount: 2.20)]
        let good = Receipt(store: "Corner Store", date: dec10, lines: lines, taxes: [ReceiptTax(name: "GST", amount: 0.17)], total: 3.47)
        let read = try Receipts.read(Receipts.encode(good))
        expect(read.totalCents == 347 && read.lines.count == 2)

        var off = good
        off.total = 3.48
        // Money.format follows the Mac's locale (a decimal comma in French Canada), so the message is built the same way.
        let refusal = "Its lines and taxes add up to \(Money.format(347)), not the total of \(Money.format(348))."
        do { _ = try Receipts.read(Receipts.encode(off)); expect(false, "a receipt a cent off was read") }
        catch { expect(error.localizedDescription == refusal, error.localizedDescription) }

        var h = household()
        let args: [String: Any] = ["store": "Corner Store", "date": "2026-12-10", "total": 3.48,
                                   "lines": [["text": "GUM", "name": "Gum", "amount": 1.10], ["text": "MINTS", "name": "Mints", "amount": 2.20]],
                                   "taxes": [["name": "GST", "amount": 0.17]]]
        do {
            _ = try h.data.runAssistantTool("add_receipt", args, today: dec10, documents: nil)
            expect(false, "the assistant's receipt a cent off was added")
        } catch { expect(error.localizedDescription == refusal, error.localizedDescription) }
        expect((h.data.receipts ?? []).isEmpty && h.data.catalog.isEmpty, "a refused receipt left something behind")

        var fixed = args
        fixed["total"] = 3.47
        let r = try h.data.runAssistantTool("add_receipt", fixed, today: dec10, documents: nil)
        expect(r.text.contains("waiting") && h.data.waitingReceipts.count == 1 && h.data.catalog.count == 2, r.text)
    }

    // MARK: - Which transaction

    /// The same amount, dated from the day before the receipt to five days after. The doc says from the receipt's own
    /// day; the engine (and the assistant's answer) takes the day before too, for a card that dates a purchase late
    /// at night as the day before. Pinned as the engine does it.
    ///
    /// For the receipt of Thu 10 Dec: 8 Dec (2 days before) and 16 Dec (6 after) are too far; 9, 10 and 15 Dec match.
    /// With two on the store's name, the nearer one wins: 11 Dec over 13 Dec.
    func matchesWithinItsDays() {
        for (offset, matches) in [(-2, false), (-1, true), (0, true), (5, true), (6, false)] {
            var h = household()
            let id = row(&h, "PRAIRIE GROCER #12", -1_400, on: dec10.adding(days: offset))
            let out = h.data.addReceipt(grocer(), fileName: "grocer.json")
            expect(out == (matches ? .matched(id) : .waiting), "a row \(offset) days off: \(out)")
        }
        var h = household()
        row(&h, "PRAIRIE GROCER #12", -1_400, on: Day(2026, 12, 13))
        let near = row(&h, "PRAIRIE GROCER #12", -1_400, on: Day(2026, 12, 11))
        expect(h.data.addReceipt(grocer(), fileName: "grocer.json") == .matched(near))
    }

    /// The amount must be the same to the cent, money out for a purchase. A row with the store's name wins over one
    /// without; with no row on the store's name, a single row of that amount is taken, wherever it's from, and two
    /// aren't. Transfers and rows already split are never taken. When the row doesn't name the store (a market stall
    /// paid through Square), the card's last four digits pick the account.
    func matchesTheAmountAndStore() {
        // $14.01, a cent more, and $14.00 coming back, aren't it.
        var h = household()
        row(&h, "PRAIRIE GROCER #12", -1_401, on: dec10)
        row(&h, "PRAIRIE GROCER #12", 1_400, on: dec10)
        expect(h.data.addReceipt(grocer(), fileName: "grocer.json") == .waiting)

        // The store's name beats another row of the same amount.
        h = household()
        row(&h, "CO-OP GAS BAR", -1_400, on: dec10)
        let named = row(&h, "PRAIRIE GROCER #12", -1_400, on: Day(2026, 12, 11))
        expect(h.data.addReceipt(grocer(), fileName: "grocer.json") == .matched(named))

        // No row on its name: one of that amount is taken, even from another store; two aren't.
        h = household()
        let only = row(&h, "CO-OP GAS BAR", -1_400, on: dec10)
        expect(h.data.addReceipt(grocer(), fileName: "grocer.json") == .matched(only))
        h = household()
        row(&h, "CO-OP GAS BAR", -1_400, on: dec10)
        row(&h, "PETRO-CANADA", -1_400, on: dec10)
        expect(h.data.addReceipt(grocer(), fileName: "grocer.json") == .waiting)

        // A transfer, and a row already split, aren't taken.
        h = household()
        let transfer = FinanceCore.Transaction(accountID: h.visa, date: dec10, payee: "PRAIRIE GROCER #12", amount: -1_400,
                                               isTransfer: true, importHash: "t")
        var split = FinanceCore.Transaction(accountID: h.visa, date: dec10, payee: "PRAIRIE GROCER #12", amount: -1_400, importHash: "s")
        split.lines = [LineItem(name: "Typed in", amount: 1_400)]
        h.data.transactions = [transfer, split]
        expect(h.data.addReceipt(grocer(), fileName: "grocer.json") == .waiting)

        // Square on both cards for the same amount: the card's last four digits pick the one.
        let stall = Receipt(store: "Riverside Farmers Market", date: dec10, lines: [ReceiptLine(text: "HONEY 500G", amount: 12.00)],
                            total: 12.00, payment: ReceiptPayment(method: "Mastercard", last4: "7788"))
        h = household()
        row(&h, "SQ *STALL 14", -1_200, on: dec10, card: h.visa)
        let mc = row(&h, "SQ *STALL 14", -1_200, on: dec10, card: h.mastercard)
        expect(h.data.addReceipt(stall, fileName: "stall.json") == .matched(mc))
        var noCard = stall
        noCard.payment = nil
        h = household()
        row(&h, "SQ *STALL 14", -1_200, on: dec10, card: h.visa)
        row(&h, "SQ *STALL 14", -1_200, on: dec10, card: h.mastercard)
        expect(h.data.addReceipt(noCard, fileName: "stall.json") == .waiting, "without the card it can't tell")
    }

    /// A receipt added before its statement waits; `matchWaitingReceipts` matches it once the row is there, and only
    /// once. Two waiting receipts with one row between them: the row goes to the one it fits. A receipt whose
    /// transaction is deleted waits again, and matches the next row that fits.
    func waitsForTheStatement() {
        var h = household()
        let honey = Receipt(store: "Riverside Farmers Market", date: dec10, lines: [ReceiptLine(text: "HONEY 500G", amount: 12.00)], total: 12.00)
        expect(h.data.addReceipt(grocer(), fileName: "grocer.json") == .waiting)
        expect(h.data.addReceipt(honey, fileName: "honey.json") == .waiting)
        expect(h.data.matchWaitingReceipts() == 0 && h.data.waitingReceipts.count == 2)

        let id = row(&h, "PRAIRIE GROCER #12", -1_400, on: Day(2026, 12, 12))
        expect(h.data.matchWaitingReceipts() == 1, "one row, one receipt")
        expect(h.data.waitingReceipts.map(\.receipt.store) == ["Riverside Farmers Market"])
        expect(h.data.receipts?.first { $0.receipt.store.hasPrefix("Prairie") }?.transactionID == id)
        expect(tx(h, id)?.lines?.count == 4, seen(tx(h, id)?.lines))
        expect(h.data.matchWaitingReceipts() == 0, "matched again")

        // Its transaction deleted: it waits, and takes the next row that fits.
        h.data.transactions.removeAll { $0.id == id }
        expect(h.data.waitingReceipts.count == 2)
        let again = row(&h, "PRAIRIE GROCER #12", -1_400, on: Day(2026, 12, 14))
        expect(h.data.matchWaitingReceipts() == 1 && tx(h, again)?.isSplit == true)
    }

    // MARK: - Lines and categories

    /// The grocer's receipt splits its row into its lines, in printed order, with GST last. Each line is under the
    /// receipt's category; the row gets the category most of the receipt is under (Groceries 3.49 + 5.27 = 8.76 against
    /// Household 4.99), a memo when it has none, and no longer needs review. The lines cover the row: nothing left over.
    /// By category: Groceries 8.76 + the 0.25 GST = $9.01, Household $4.99.
    ///
    /// A line with no category takes its item's; one with a category the app doesn't have goes under the row's. A row
    /// already filed keeps its category.
    func splitsIntoLinesAndCategories() {
        var h = household()
        let id = row(&h, "PRAIRIE GROCER #12", -1_400, on: Day(2026, 12, 11))
        h.data.transactions[0].needsReview = true
        h.data.addReceipt(grocer(), fileName: "grocer.json")
        let t = tx(h, id)
        expect(seen(t?.lines) == "Whole wheat bread 349, Dish soap 499, Gala apples 527, GST 25", seen(t?.lines))
        expect(t?.lines?.map(\.categoryID) == [h.groceries, h.household, h.groceries, nil])
        expect(t?.lines?[2].quantity == 1.2 && t?.lines?[2].unit == "kg")
        expect(t?.categoryID == h.groceries && t?.unassigned == 0 && t?.needsReview == false)
        expect(t?.memo == "Receipt from Prairie Grocer #12", t?.memo ?? "")
        expect(byCategory(t) == [h.groceries: -901, h.household: -499], "\(byCategory(t))")
        // Every named line became an item, under its line's category.
        expect(h.data.catalog.map(\.name) == ["Whole wheat bread", "Dish soap", "Gala apples"], "\(h.data.catalog.map(\.name))")
        expect(h.data.item(matching: "dish soap 1l")?.categoryID == h.household)

        // Next week: dish soap with no category takes the item's, and "Garden" isn't a category, so the seed packet goes
        // under the row's: Household, the soap being most of it (4.99 against 2.50). 4.99 + 2.50 + GST 0.37 = $7.86.
        let next = Receipt(store: "Prairie Grocer #12", date: Day(2026, 12, 17),
                           lines: [ReceiptLine(text: "DISH SOAP 1L", amount: 4.99),
                                   ReceiptLine(text: "BASIL SEEDS", name: "Basil seeds", amount: 2.50, category: "Garden")],
                           taxes: [ReceiptTax(name: "GST", amount: 0.37)], total: 7.86)
        let id2 = row(&h, "PRAIRIE GROCER #12", -786, on: Day(2026, 12, 17))
        h.data.addReceipt(next, fileName: "grocer2.json")
        let t2 = tx(h, id2)
        expect(seen(t2?.lines) == "Dish soap 499, Basil seeds 250, GST 37", seen(t2?.lines))
        expect(t2?.lines?.map(\.categoryID) == [h.household, nil, nil] && t2?.categoryID == h.household)
        expect(byCategory(t2) == [h.household: -786], "\(byCategory(t2))")

        // A row filed already, under Household by a payee rule, keeps it.
        var f = household()
        let filed = row(&f, "PRAIRIE GROCER #12", -1_400, on: dec10)
        f.data.transactions[0].categoryID = f.household
        f.data.addReceipt(grocer(), fileName: "grocer.json")
        expect(tx(f, filed)?.categoryID == f.household && tx(f, filed)?.lines?.count == 4)
    }

    /// Taxes aren't spread across the lines they were charged on: each tax is one line, after the others, with no
    /// category, so it counts under the row's category (the doc says so too). Shampoo $8.00 (Household) and cheddar
    /// $9.00 (Groceries); GST $0.40 is 5% of the shampoo only, but the row is Groceries (9.00 against 8.00), so the
    /// $0.40 counts there. A tax of $0.00 is left out. Total 8.00 + 9.00 + 0.40 = $17.40.
    func taxesCountUnderTheRowsCategory() {
        var h = household()
        let id = row(&h, "PRAIRIE GROCER #12", -1_740, on: dec10)
        h.data.addReceipt(Receipt(store: "Prairie Grocer #12", date: dec10,
                                  lines: [ReceiptLine(text: "SHAMPOO", name: "Shampoo", amount: 8.00, category: "Household"),
                                          ReceiptLine(text: "AGED CHEDDAR", name: "Aged cheddar", amount: 9.00, category: "Groceries")],
                                  taxes: [ReceiptTax(name: "GST", amount: 0.40), ReceiptTax(name: "PST", amount: 0)], total: 17.40),
                          fileName: "taxes.json")
        let t = tx(h, id)
        expect(seen(t?.lines) == "Shampoo 800, Aged cheddar 900, GST 40", seen(t?.lines))
        expect(t?.lines?.last?.categoryID == nil && t?.lines?.last?.itemID == nil && t?.categoryID == h.groceries)
        expect(byCategory(t) == [h.household: -800, h.groceries: -940], "\(byCategory(t))")
        // Taxes never become items, nor lines to put in the catalogue.
        expect(h.data.catalog.count == 2 && h.data.unlinkedLines().isEmpty, "\(h.data.unlinkedLines().map(\.name))")
    }

    // MARK: - Refunds and discounts

    /// A refund receipt (total −$33.59: a heater −$31.99 and GST −$1.60) matches the $33.59 coming back onto the card,
    /// not a $33.59 charge. Its lines go the same way as the row, so they're positive, and cover it. The heater is in
    /// the catalogue and its history as money back, but it wasn't bought.
    func refund() {
        var h = household()
        let charge = row(&h, "CANADIAN TIRE #204", -3_359, on: dec10)
        let credit = row(&h, "CANADIAN TIRE #204", 3_359, on: Day(2026, 12, 11))
        let r = Receipt(store: "Canadian Tire #204", date: dec10,
                        lines: [ReceiptLine(text: "CERAMIC HTR 1500W", name: "Ceramic heater", amount: -31.99, category: "Household")],
                        taxes: [ReceiptTax(name: "GST", amount: -1.60)], total: -33.59)
        expect(h.data.addReceipt(r, fileName: "refund.json") == .matched(credit))
        let t = tx(h, credit)
        expect(seen(t?.lines) == "Ceramic heater 3199, GST 160" && t?.unassigned == 0, seen(t?.lines))
        expect(t?.categoryID == h.household && byCategory(t) == [h.household: 3_359], "\(byCategory(t))")
        expect(tx(h, charge)?.isSplit == false)
        let heater = h.data.item(matching: "Ceramic heater")
        expect(heater.map { h.data.history(of: $0.id).map(\.cost) } == [-3_199], "money back")
        expect(bought("Ceramic heater", in: h).isEmpty)
    }

    /// Returned and bought on one receipt, money back overall: the heater −$31.99 back, a desk fan $18.99 bought, GST
    /// −$0.65 (5% of the $13.00 difference). −31.99 + 18.99 − 0.65 = −$13.65, matching $13.65 back on the card. On the
    /// row (money in) the heater and GST are positive and the fan negative; they cover it. The fan is in what Items
    /// counts as not in the catalogue, at $18.99; it doesn't become an item, as the buy on a receipt that gives money
    /// back is like a discount there.
    func returnAndBuy() {
        var h = household()
        let credit = row(&h, "CANADIAN TIRE #204", 1_365, on: dec10)
        let r = Receipt(store: "Canadian Tire #204", date: dec10,
                        lines: [ReceiptLine(text: "CERAMIC HTR 1500W", name: "Ceramic heater", amount: -31.99, category: "Household"),
                                ReceiptLine(text: "DESK FAN 12IN", name: "Desk fan", amount: 18.99, category: "Household")],
                        taxes: [ReceiptTax(name: "GST", amount: -0.65)], total: -13.65)
        expect(h.data.addReceipt(r, fileName: "swap.json") == .matched(credit))
        let t = tx(h, credit)
        expect(seen(t?.lines) == "Ceramic heater 3199, Desk fan -1899, GST 65" && t?.unassigned == 0, seen(t?.lines))
        expect(byCategory(t) == [h.household: 1_365], "\(byCategory(t))")
        expect(h.data.catalog.map(\.name) == ["Ceramic heater"], "\(h.data.catalog.map(\.name))")
        let unlinked = h.data.unlinkedLines()
        expect(unlinked.map(\.name) == ["Desk fan"] && unlinked.map(\.total) == [1_899], "\(unlinked)")
    }

    /// A coupon is its own negative line after what it's for, and never becomes an item. Toilet paper $24.99, a $5.00
    /// coupon, GST $1.00 (5% of 19.99, 0.9995): $20.99. The row's lines are 2499, −500 and 100 and cover it. Items shows
    /// the toilet paper at its shelf price, $24.99: the coupon isn't taken off it.
    func couponLine() {
        var h = household()
        let id = row(&h, "PRAIRIE GROCER #12", -2_099, on: dec10)
        h.data.addReceipt(Receipt(store: "Prairie Grocer #12", date: dec10,
                                  lines: [ReceiptLine(text: "BATH TISSUE 30R", name: "Toilet paper (30 rolls)", amount: 24.99, category: "Household"),
                                          ReceiptLine(text: "COUPON 0412", name: "Coupon: toilet paper", amount: -5.00, category: "Household")],
                                  taxes: [ReceiptTax(name: "GST", amount: 1.00)], total: 20.99),
                          fileName: "coupon.json")
        let t = tx(h, id)
        expect(seen(t?.lines) == "Toilet paper (30 rolls) 2499, Coupon: toilet paper -500, GST 100" && t?.unassigned == 0, seen(t?.lines))
        expect(t?.lines?[1].itemID == nil && h.data.catalog.map(\.name) == ["Toilet paper (30 rolls)"], "\(h.data.catalog.map(\.name))")
        expect(byCategory(t) == [h.household: -2_099], "\(byCategory(t))")
        expect(bought("Toilet paper (30 rolls)", in: h).map(\.unitPrice) == [2_499])
        expect(h.data.unlinkedLines().isEmpty, "the coupon isn't something bought")
    }

    // MARK: - Items

    /// Milk bought twice at two prices: 2 jugs for $12.98 on 4 Dec ($6.49 a jug), then 1 jug for $6.79 on 18 Dec,
    /// written differently on the second receipt. One item, bought 2 times, last on 18 Dec at $6.79 a jug, 4.6% more
    /// than the first (6.79 / 6.49 − 1 = 0.04622…); $19.77 spent. Each way it was written is kept as an alias.
    /// Bananas, 1.36 kg for $2.37: the price per kilogram is worked out from the line, 237 / 1.36 = 174.26¢, not the
    /// printed $1.74. A line with no quantity is its own price.
    func itemsBoughtAndPrices() {
        var h = household()
        let first = Receipt(store: "Prairie Grocer #12", date: Day(2026, 12, 4),
                            lines: [ReceiptLine(text: "2% MLK 4L", name: "Milk 2% 4L", quantity: 2, unit: "jug", unitPrice: 6.49,
                                                amount: 12.98, category: "Groceries")], total: 12.98)
        let second = Receipt(store: "Prairie Grocer #12", date: Day(2026, 12, 18),
                             lines: [ReceiptLine(text: "MILK 2% 4L JUG", name: "Milk 2% 4L", quantity: 1, unit: "jug", amount: 6.79),
                                     ReceiptLine(text: "BANANAS", name: "Bananas", quantity: 1.36, unit: "kg", unitPrice: 1.74, amount: 2.37),
                                     ReceiptLine(text: "WW BREAD 675G", name: "Whole wheat bread", amount: 3.49)],
                             total: 12.65)
        for r in [first, second] {
            row(&h, "PRAIRIE GROCER #12", -r.totalCents, on: r.date)
            expect(h.data.addReceipt(r, fileName: "\(r.date).json") != .waiting, "\(r.date) didn't match")
        }
        let milk = bought("Milk 2% 4L", in: h)
        expect(milk.count == 2 && milk.last?.date == Day(2026, 12, 18), "\(milk.map(\.date))")
        expect(milk.map(\.unitPrice) == [649, 679], "\(milk.map(\.unitPrice))")
        let change = milk.last!.unitPrice / milk.first!.unitPrice - 1
        expect(abs(change - 0.046224) < 0.000001, "\(change)")
        let item = h.data.item(matching: "milk 2% 4l jug")
        expect(item?.aliases == ["2% MLK 4L", "MILK 2% 4L JUG"] && item?.unit == "jug" && item?.categoryID == h.groceries,
               "\(item?.aliases ?? [])")
        expect(item.map { h.data.history(of: $0.id).reduce(0) { $0 + $1.cost } } == 1_977)
        expect(h.data.catalog.count == 3, "\(h.data.catalog.map(\.name))")

        let bananas = bought("Bananas", in: h)
        expect(bananas.count == 1 && abs(bananas[0].unitPrice - 174.2647) < 0.0001, "\(bananas.map(\.unitPrice))")
        expect(bought("Whole wheat bread", in: h).map(\.unitPrice) == [349])
    }

    // MARK: - Read twice

    /// The same receipt read again isn't added again: still one receipt, the row's lines the same, nothing more in the
    /// catalogue, the bread still bought once. The same while it waits: once the row is there, it matches once. A
    /// corrected copy (same store, day and total; the apples were $5.17 and the bread $3.59) replaces the lines.
    func readTwiceIsAddedOnce() {
        var h = household()
        let id = row(&h, "PRAIRIE GROCER #12", -1_400, on: dec10)
        expect(h.data.addReceipt(grocer(), fileName: "grocer.json") == .matched(id))
        let lines = tx(h, id)?.lines?.map(\.name)
        expect(h.data.addReceipt(grocer(), fileName: "grocer copy.json") == .updated(id))
        expect(h.data.receipts?.count == 1 && h.data.receipts?.first?.fileName == "grocer copy.json")
        expect(tx(h, id)?.lines?.map(\.name) == lines && h.data.catalog.count == 3, "\(h.data.catalog.map(\.name))")
        expect(bought("Whole wheat bread", in: h).count == 1)

        var corrected = grocer()
        corrected.lines[0].amount = 3.59
        corrected.lines[2].amount = 5.17
        expect(h.data.addReceipt(corrected, fileName: "fixed.json") == .updated(id))
        expect(seen(tx(h, id)?.lines) == "Whole wheat bread 359, Dish soap 499, Gala apples 517, GST 25", seen(tx(h, id)?.lines))
        expect(h.data.receipts?.count == 1 && bought("Whole wheat bread", in: h).map(\.unitPrice) == [359])

        // Twice while it waits, then the statement.
        var w = household()
        expect(w.data.addReceipt(grocer(), fileName: "grocer.json") == .waiting)
        expect(w.data.addReceipt(grocer(), fileName: "grocer.json") == .updated(nil) && w.data.waitingReceipts.count == 1)
        row(&w, "PRAIRIE GROCER #12", -1_400, on: dec10)
        expect(w.data.matchWaitingReceipts() == 1 && w.data.receipts?.count == 1 && bought("Whole wheat bread", in: w).count == 1)
    }

    // MARK: - Alike purchases, cards and coupons

    /// A second purchase from the same store, day and total is a receipt of its own when its time or its lines differ.
    ///
    /// Tim Hortons #4410 on Mon 7 Dec 2026, two Visa rows of −$5.78. At 08:12, a large coffee $2.39 and a bagel BLT $3.12,
    /// GST $0.27; at 15:40, ten Timbits $5.51, GST $0.27. Both $5.78. Two receipts are kept: the morning one splits the
    /// first row, the afternoon one the second, and Items shows each thing bought once. The same while both wait.
    func secondPurchaseSameStoreDayAndTotal() {
        var h = household()
        let first = row(&h, "TIM HORTONS #4410", -578, on: dec7)
        let second = row(&h, "TIM HORTONS #4410", -578, on: dec7)
        expect(h.data.addReceipt(morning, fileName: "morning.json") == .matched(first))
        let out = h.data.addReceipt(afternoon, fileName: "afternoon.json")
        expect(out == .matched(second), "\(out)")
        expect(h.data.receipts?.map(\.fileName) == ["morning.json", "afternoon.json"], "\(h.data.receipts?.map(\.fileName) ?? [])")
        expect(seen(tx(h, first)?.lines) == "Large coffee 239, Bagel BLT 312, GST 27", seen(tx(h, first)?.lines))
        expect(seen(tx(h, second)?.lines) == "Timbits (10) 551, GST 27", seen(tx(h, second)?.lines))
        let counts = ["Large coffee", "Bagel BLT", "Timbits (10)"].map { bought($0, in: h).count }
        expect(counts == [1, 1, 1], "\(counts)")

        // Both before the statement: two wait, and the two rows go one each.
        var w = household()
        expect(w.data.addReceipt(morning, fileName: "morning.json") == .waiting)
        expect(w.data.addReceipt(afternoon, fileName: "afternoon.json") == .waiting && w.data.waitingReceipts.count == 2)
        let a = row(&w, "TIM HORTONS #4410", -578, on: dec7)
        let b = row(&w, "TIM HORTONS #4410", -578, on: Day(2026, 12, 8))
        expect(w.data.matchWaitingReceipts() == 2 && w.data.waitingReceipts.isEmpty)
        expect(seen(tx(w, a)?.lines) == "Large coffee 239, Bagel BLT 312, GST 27" && tx(w, b)?.isSplit == true, seen(tx(w, a)?.lines))

        // Through the assistant's add_receipt, the same: two receipts, a row each.
        var t = household()
        let r1 = row(&t, "TIM HORTONS #4410", -578, on: dec7)
        let r2 = row(&t, "TIM HORTONS #4410", -578, on: dec7)
        for (time, lines) in [("08:12", [["text": "LG COFFEE", "amount": 2.39], ["text": "BAGEL BLT", "amount": 3.12]]),
                              ("15:40", [["text": "TIMBITS 10PK", "amount": 5.51]])] {
            let args: [String: Any] = ["store": "Tim Hortons #4410", "date": "2026-12-07", "time": time, "total": 5.78,
                                       "lines": lines, "taxes": [["name": "GST", "amount": 0.27]]]
            _ = try? t.data.runAssistantTool("add_receipt", args, today: dec10, documents: nil)
        }
        expect(t.data.receipts?.count == 2 && tx(t, r1)?.lines?.count == 3 && tx(t, r2)?.lines?.count == 2,
               "\(t.data.receipts?.count ?? 0) receipts")
        // remove_receipt can't tell them apart by store, day and total; with the time, it removes just the one.
        let which: [String: Any] = ["store": "Tim Hortons #4410", "date": "2026-12-07", "total": 5.78]
        expect((try? t.data.runAssistantTool("remove_receipt", which, today: dec10, documents: nil)) == nil && t.data.receipts?.count == 2)
        var at = which
        at["time"] = "15:40"
        _ = try? t.data.runAssistantTool("remove_receipt", at, today: dec10, documents: nil)
        expect(t.data.receipts?.map(\.receipt.time) == ["08:12"], "\(t.data.receipts?.map(\.receipt.time) ?? [])")
    }

    /// When a receipt is the same one read again, and when it's another purchase. All Tim Hortons #4410, 7 Dec, $5.78.
    /// - The morning receipt again at 08:12 with the bagel corrected to $3.02 and the coffee to $2.49: replaced.
    /// - The same coffee and bagel at 15:40 (a second, identical order): its own receipt, on the second row.
    /// - Without times, the same lines in another order or case: replaced. Other lines: its own.
    /// - One with a time and one without, the same lines: replaced, as nothing tells them apart. The copy kept has the
    ///   time, so the same order at 15:40 after that is still its own.
    func sameReceiptOrAnotherPurchase() {
        var corrected = morning
        corrected.lines[0].amount = 2.49
        corrected.lines[1].amount = 3.02
        var again = morning
        again.time = "15:40"
        var untimed = morning
        untimed.time = nil
        var reordered = untimed
        reordered.lines = [ReceiptLine(text: "bagel blt", amount: 3.12), ReceiptLine(text: "Lg Coffee", amount: 2.39)]
        var timbits = afternoon
        timbits.time = nil
        expect(morning.isSameReceipt(as: corrected) && !morning.isSameReceipt(as: again) && !morning.isSameReceipt(as: afternoon))
        expect(untimed.isSameReceipt(as: reordered) && !untimed.isSameReceipt(as: timbits) && morning.isSameReceipt(as: untimed))
        var other = morning
        other.total = 5.79
        other.taxes = [ReceiptTax(name: "GST", amount: 0.28)]
        expect(!morning.isSameReceipt(as: other), "another total isn't the same receipt")

        var h = household()
        let first = row(&h, "TIM HORTONS #4410", -578, on: dec7)
        let second = row(&h, "TIM HORTONS #4410", -578, on: dec7)
        expect(h.data.addReceipt(morning, fileName: "morning.json") == .matched(first))
        expect(h.data.addReceipt(corrected, fileName: "fixed.json") == .updated(first))
        expect(seen(tx(h, first)?.lines) == "Large coffee 249, Bagel BLT 302, GST 27", seen(tx(h, first)?.lines))
        expect(h.data.addReceipt(again, fileName: "again.json") == .matched(second) && h.data.receipts?.count == 2)
        expect(bought("Large coffee", in: h).map(\.unitPrice) == [249, 239], "\(bought("Large coffee", in: h).map(\.unitPrice))")

        // 08:12, read again without a time, then the same order at 15:40: the time is kept, so 15:40 takes row 2.
        var k = household()
        let k1 = row(&k, "TIM HORTONS #4410", -578, on: dec7)
        let k2 = row(&k, "TIM HORTONS #4410", -578, on: dec7)
        expect(k.data.addReceipt(morning, fileName: "morning.json") == .matched(k1))
        expect(k.data.addReceipt(untimed, fileName: "rescan.json") == .updated(k1) && k.data.receipts?.first?.receipt.time == "08:12")
        expect(k.data.addReceipt(again, fileName: "again.json") == .matched(k2) && k.data.receipts?.count == 2)

        // An untimed coffee first, then a 15:40 one misread as "LG C0FFEE". Read again at 15:40 with the text right,
        // it fits both by its lines, and the one with the same time is replaced, not the untimed one.
        var m = household()
        let m1 = row(&m, "TIM HORTONS #4410", -578, on: dec7)
        let m2 = row(&m, "TIM HORTONS #4410", -578, on: dec7)
        var misread = again
        misread.lines[0].text = "LG C0FFEE"
        expect(m.data.addReceipt(untimed, fileName: "untimed.json") == .matched(m1))
        expect(m.data.addReceipt(misread, fileName: "misread.json") == .matched(m2))
        expect(m.data.addReceipt(again, fileName: "again.json") == .updated(m2))
        expect(m.data.receipts?.map(\.fileName) == ["untimed.json", "again.json"], "\(m.data.receipts?.map(\.fileName) ?? [])")
    }

    /// Money is conserved with two purchases alike: each row's lines cover it, and what counts by category across both
    /// rows is the $11.56 that left the card. 31 Dec into 1 Jan (a year end) with no times: the second order's lines
    /// differ, so it takes the 1 Jan row.
    func twoPurchasesConserveMoney() {
        var h = household()
        let dec31 = Day(2026, 12, 31)
        let a = row(&h, "TIM HORTONS #4410", -578, on: dec31)
        let b = row(&h, "TIM HORTONS #4410", -578, on: Day(2027, 1, 1))
        var m = morning, t = afternoon
        m.date = dec31; m.time = nil
        t.date = dec31; t.time = nil
        expect(h.data.addReceipt(m, fileName: "m.json") == .matched(a))
        expect(h.data.addReceipt(t, fileName: "t.json") == .matched(b))
        let rows = [tx(h, a), tx(h, b)]
        expect(rows.allSatisfy { $0?.unassigned == 0 }, "a row's lines don't cover it")
        let counted = rows.reduce(0) { $0 + byCategory($1).values.reduce(0, +) }
        expect(counted == -1_156 && counted == h.data.transactions.reduce(0) { $0 + $1.amount }, "\(counted)")
    }

    /// The card printed on the receipt decides between rows that both name the store, ahead of the nearer date.
    ///
    /// Tim Hortons #4410, $5.78 on Mon 7 Dec 2026, paid with the Visa ending 4021. The Mastercard has a Tim Hortons row
    /// for $5.78 that day; the Visa's is dated the 8th. The receipt takes the Visa row; the Mastercard row is left as it
    /// was. A Visa row that doesn't name the store (Square) beats a Mastercard one that does; of two Visa rows, the one
    /// naming the store wins over a nearer one that doesn't. Without the card, the nearer named row wins, as before.
    func cardDecidesANameTie() {
        let r = Receipt(store: "Tim Hortons #4410", date: dec7, lines: [ReceiptLine(text: "LG COFFEE", amount: 5.78)],
                        total: 5.78, payment: ReceiptPayment(method: "Visa", last4: "4021"))
        var h = household()
        let mc = row(&h, "TIM HORTONS #4410", -578, on: dec7, card: h.mastercard)
        let visa = row(&h, "TIM HORTONS #4410", -578, on: Day(2026, 12, 8), card: h.visa)
        let out = h.data.addReceipt(r, fileName: "coffee.json")
        expect(out == .matched(visa), "\(out)")
        expect(tx(h, visa)?.unassigned == 0 && byCategory(tx(h, visa)).values.reduce(0, +) == -578)
        expect(tx(h, mc)?.isSplit == false && tx(h, mc)?.amount == -578, "the Mastercard row changed")

        h = household()
        row(&h, "TIM HORTONS #4410", -578, on: dec7, card: h.mastercard)
        let square = row(&h, "SQ *KIOSK 22", -578, on: Day(2026, 12, 9), card: h.visa)
        expect(h.data.addReceipt(r, fileName: "coffee.json") == .matched(square))

        h = household()
        row(&h, "SQ *KIOSK 22", -578, on: dec7, card: h.visa)
        let named = row(&h, "TIM HORTONS #4410", -578, on: Day(2026, 12, 10), card: h.visa)
        expect(h.data.addReceipt(r, fileName: "coffee.json") == .matched(named))

        var noCard = r
        noCard.payment = nil
        h = household()
        let near = row(&h, "TIM HORTONS #4410", -578, on: dec7, card: h.mastercard)
        row(&h, "TIM HORTONS #4410", -578, on: Day(2026, 12, 8), card: h.visa)
        expect(h.data.addReceipt(noCard, fileName: "coffee.json") == .matched(near))
    }

    /// A coupon takes off its category's share when the row's category is picked: each line counts with its sign.
    ///
    /// Turkey $25.00 (Groceries), detergent $20.00 and a −$6.00 coupon (Household), GST $0.70: $39.70. Groceries $25.00
    /// against Household 20.00 − 6.00 = $14.00, so the row is Groceries and the GST counts there: Groceries $25.70,
    /// Household $14.00, which add up to the $39.70 that left the card. A cash receipt recorded by hand is filed the same.
    func couponTakesOffItsCategory() {
        var h = household()
        let id = row(&h, "PRAIRIE GROCER #12", -3_970, on: dec10)
        h.data.addReceipt(turkey, fileName: "turkey.json")
        let t = tx(h, id)
        expect(t?.categoryID == h.groceries)
        expect(byCategory(t) == [h.groceries: -2_570, h.household: -1_400], "\(byCategory(t))")
        expect(byCategory(t).values.reduce(0, +) == t?.amount && t?.unassigned == 0, "money not conserved")

        var cash = household()
        cash.data.addReceipt(turkey, fileName: "turkey.json")
        let paid = cash.data.recordReceipt(cash.data.waitingReceipts[0].id, account: cash.visa)
        let c = cash.data.transactions.first { $0.id == paid }
        expect(c?.categoryID == cash.groceries && byCategory(c) == [cash.groceries: -2_570, cash.household: -1_400], "\(byCategory(c))")
    }

    /// The share follows the receipt's direction. Money back overall: a heater −$20.00 back (Household), cheese −$8.00
    /// back and a roast $15.00 bought (Groceries): −$13.00, matching $13.00 back on the card. Household's share is
    /// $20.00 and Groceries' 8.00 − 15.00 = −$7.00, so the row is Household. With only a coupon under a category, and
    /// the bought line under none, no category has a share above nothing: the row stays unfiled, for review.
    func categoryShareFollowsTheReceipt() {
        var h = household()
        let id = row(&h, "PRAIRIE GROCER #12", 1_300, on: dec10)
        h.data.addReceipt(Receipt(store: "Prairie Grocer #12", date: dec10,
                                  lines: [ReceiptLine(text: "HEATER", name: "Heater", amount: -20.00, category: "Household"),
                                          ReceiptLine(text: "CHEDDAR", name: "Cheddar", amount: -8.00, category: "Groceries"),
                                          ReceiptLine(text: "ROAST", name: "Roast", amount: 15.00, category: "Groceries")],
                                  total: -13.00), fileName: "swap.json")
        let t = tx(h, id)
        expect(t?.categoryID == h.household, "should be Household")
        expect(byCategory(t) == [h.household: 2_000, h.groceries: -700] && t?.unassigned == 0, "\(byCategory(t))")

        var u = household()
        let only = row(&u, "PRAIRIE GROCER #12", -1_900, on: dec10)
        u.data.addReceipt(Receipt(store: "Prairie Grocer #12", date: dec10,
                                  lines: [ReceiptLine(text: "TURKEY", name: "Turkey", amount: 25.00),
                                          ReceiptLine(text: "COUPON 0877", amount: -6.00, category: "Household")],
                                  total: 19.00), fileName: "coupon.json")
        expect(tx(u, only)?.categoryID == nil && tx(u, only)?.needsReview == true)

        // Recorded as cash, the same: unfiled, for review. A cash receipt that is filed doesn't need it.
        var c = household()
        c.data.addReceipt(u.data.receipts![0].receipt, fileName: "coupon.json")
        let paid = c.data.recordReceipt(c.data.waitingReceipts[0].id, account: c.visa)
        let cash = c.data.transactions.first { $0.id == paid }
        expect(cash?.categoryID == nil && cash?.needsReview == true)
        c.data.addReceipt(turkey, fileName: "turkey.json")
        let paid2 = c.data.recordReceipt(c.data.waitingReceipts[0].id, account: c.visa)
        let filed = c.data.transactions.first { $0.id == paid2 }
        expect(filed?.categoryID == c.groceries && filed?.needsReview == false)
    }

    /// Turkey $25.00 (Groceries), detergent $20.00 and a −$6.00 coupon (Household), GST $0.70: $39.70.
    var turkey: Receipt {
        Receipt(store: "Prairie Grocer #12", date: dec10,
                lines: [ReceiptLine(text: "TURKEY", name: "Turkey", amount: 25.00, category: "Groceries"),
                        ReceiptLine(text: "DETERGENT 2L", name: "Laundry detergent", amount: 20.00, category: "Household"),
                        ReceiptLine(text: "COUPON 0877", amount: -6.00, category: "Household")],
                taxes: [ReceiptTax(name: "GST", amount: 0.70)], total: 39.70)
    }
}

extension ReceiptChecks: CheckList {
    static var checks: [Check] {
        [
            ("addsUpToTheCent", { try ReceiptChecks().addsUpToTheCent() }),
            ("matchesWithinItsDays", { ReceiptChecks().matchesWithinItsDays() }),
            ("matchesTheAmountAndStore", { ReceiptChecks().matchesTheAmountAndStore() }),
            ("waitsForTheStatement", { ReceiptChecks().waitsForTheStatement() }),
            ("splitsIntoLinesAndCategories", { ReceiptChecks().splitsIntoLinesAndCategories() }),
            ("taxesCountUnderTheRowsCategory", { ReceiptChecks().taxesCountUnderTheRowsCategory() }),
            ("refund", { ReceiptChecks().refund() }),
            ("returnAndBuy", { ReceiptChecks().returnAndBuy() }),
            ("couponLine", { ReceiptChecks().couponLine() }),
            ("itemsBoughtAndPrices", { ReceiptChecks().itemsBoughtAndPrices() }),
            ("readTwiceIsAddedOnce", { ReceiptChecks().readTwiceIsAddedOnce() }),
            ("secondPurchaseSameStoreDayAndTotal", { ReceiptChecks().secondPurchaseSameStoreDayAndTotal() }),
            ("sameReceiptOrAnotherPurchase", { ReceiptChecks().sameReceiptOrAnotherPurchase() }),
            ("twoPurchasesConserveMoney", { ReceiptChecks().twoPurchasesConserveMoney() }),
            ("cardDecidesANameTie", { ReceiptChecks().cardDecidesANameTie() }),
            ("couponTakesOffItsCategory", { ReceiptChecks().couponTakesOffItsCategory() }),
            ("categoryShareFollowsTheReceipt", { ReceiptChecks().categoryShareFollowsTheReceipt() }),
        ]
    }
}
