import Foundation
import FinanceCore

/// record_transaction (`AssistantRecord.swift`): money that's already moved, recorded as the "Record a transaction" sheet
/// records it. It matches a scheduled item the way the sheet does, a transfer adds both sides, Undo takes it back, and
/// what's unclear, in the future or already there is refused with nothing changed. Made-up figures on the demo household.
struct RecordTransactionChecks {
    let today = Day(2026, 12, 10)

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("record_transaction", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try call(&copy, args); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }

    /// A plumber paid $180.00 cash from chequing on 9 Dec, under Irregular › Home & yard: one transaction, the same as
    /// the sheet's `Manual.save` makes, with its id in the answer and the banner. Chequing's balance drops by $180.00.
    func spending() throws {
        var d = allowed()
        let chequing = d.accounts.first { $0.name == "Everyday Chequing" }!
        let before = d.balanceToday(chequing, ProjectionEngine.project(d, today: today), today: today)
        var sheet = d
        let args: [String: Any] = ["amount": 180.0, "account": "Everyday Chequing", "date": "2026-12-09", "payee": "Plumber",
                                   "category": "Irregular › Home & yard", "note": "Kitchen tap"]
        let r = try call(&d, args)
        let t = d.transactions.last!
        expect(d.transactions.count == sheet.transactions.count + 1 && t.amount == -18_000 && t.date == Day(2026, 12, 9)
               && t.payee == "Plumber" && t.memo == "Kitchen tap" && t.accountID == chequing.id && t.isManual
               && t.categoryID == d.categoryID(fromText: "Irregular › Home & yard") && t.ruleID == nil, "\(t)")
        expect(r.text.contains(t.id.uuidString) && r.text.contains("−$180.00 from Everyday Chequing") && r.banner != nil, r.text)
        let after = d.balanceToday(chequing, ProjectionEngine.project(d, today: today), today: today)
        expect(after == before - 18_000, "chequing down $180.00: \(before) → \(after)")
        // The sheet saving the same entry makes the same transaction.
        Manual.save(Manual.Entry(kind: .spending, accountID: chequing.id, amount: 18_000, date: Day(2026, 12, 9), payee: "Plumber",
                                 categoryID: t.categoryID, memo: "Kitchen tap"), from: nil, in: &sheet)
        let s = sheet.transactions.last!
        expect(s.amount == t.amount && s.date == t.date && s.categoryID == t.categoryID && s.ruleID == t.ruleID, "same as the sheet")
    }

    /// The gym's $64.99 paid on the Mastercard on 10 Dec, five days before it's due on the 15th: matched to Gym
    /// membership as the sheet matches it, filed under its category, and off the forecast. The answer says so, but not
    /// for a category a waiting receipt gave it.
    func matchesScheduled() throws {
        var d = allowed()
        func gymDue(_ d: AppData) -> Bool {
            ProjectionEngine.project(d, today: today).items.contains { $0.name == "Gym membership" && $0.nominal == Day(2026, 12, 15) }
        }
        expect(gymDue(d), "the gym is expected on 15 Dec")
        let r = try call(&d, ["amount": 64.99, "account": "Cashback Mastercard", "payee": "Summit Fitness"])
        let t = d.transactions.last!
        let gym = d.rules.first { $0.name == "Gym membership" }!
        expect(t.ruleID == gym.id && t.fulfills == Day(2026, 12, 15) && t.categoryID == gym.categoryID && t.date == today, "\(t)")
        expect(!gymDue(d), "off the forecast")
        expect(r.text.contains("matched to Gym membership, expected Dec 15, 2026") && r.text.contains("category came from there"), r.text)
        // Gym membership with no category, and a receipt waiting for the payment: the receipt files it, not the item.
        var other = allowed()
        guard let g = other.rules.firstIndex(where: { $0.name == "Gym membership" }) else { return expect(false, "the gym") }
        let gymCategory = other.rules[g].categoryID, gymID = other.rules[g].id
        other.rules[g].categoryID = nil
        guard let fun = other.categories.first(where: { !$0.isIncome && $0.id != gymCategory && other.children(of: $0.id).isEmpty })?.id else {
            return expect(false, "a category to file it under")
        }
        _ = other.addItem(name: "Day pass", categoryID: fun)
        let receipt = Receipt(store: "Summit Fitness", date: today, lines: [ReceiptLine(text: "DAY PASS", name: "Day pass", amount: 64.99)], total: 64.99)
        expect(other.addReceipt(receipt, fileName: "made-up.json") == .waiting, "the receipt waits")
        let r2 = try call(&other, ["amount": 64.99, "account": "Cashback Mastercard", "payee": "Summit Fitness"])
        let filed = other.transactions.last!
        expect(filed.ruleID == gymID && filed.categoryID == fun && r2.text.contains("under \(other.path(of: fun))"), "\(filed)")
        expect(!r2.text.contains("came from there"), r2.text)
    }

    /// $250.00 from chequing to savings: both sides, the money counted once, nothing filed, and the total across the
    /// household's accounts unchanged.
    func transferBothSides() throws {
        var d = allowed()
        let total = d.transactions.reduce(0) { $0 + $1.amount }
        let r = try call(&d, ["kind": "transfer", "amount": 250.0, "account": "Everyday Chequing", "toAccount": "High-Interest Savings",
                              "payee": "Top up savings"])
        let sides = d.transactions.suffix(2)
        expect(sides.map(\.amount) == [-25_000, 25_000] && sides.allSatisfy { $0.isTransfer && $0.pairID == sides.first?.pairID && $0.pairID != nil }
               && sides.last?.categoryID == nil, "\(Array(sides))")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == total, "a transfer moves money, it doesn't add any")
        expect(r.text.contains("−$250.00 from Everyday Chequing to High-Interest Savings"), r.text)
    }

    /// A $120.00 shop split into $80.00 of groceries and $25.00 of household supplies: the lines kept, the other $15.00
    /// left under the transaction's own category.
    func split() throws {
        var d = allowed()
        _ = try call(&d, ["amount": 120.0, "account": "Rewards Visa", "payee": "Prairie Co-op", "category": "Food › Groceries",
                          "lines": [["name": "Food", "amount": 80.0, "category": "Food › Groceries"],
                                    ["name": "Cleaning", "amount": 25.0, "category": "Home › Household supplies"]]])
        let t = d.transactions.last!
        expect(t.lines?.map(\.amount) == [8_000, 2_500] && t.lines?.last?.categoryID == d.categoryID(fromText: "Home › Household supplies")
               && t.amount == -12_000, "\(t)")
    }

    /// Pay typed in for the net of a pay statement the app has is split into that statement's lines, as the sheet splits
    /// it; the answer counts the lines saved, not the none it was sent. The amount stays what was sent (invariant).
    func payStatementSplit() throws {
        var d = allowed()
        guard let job = d.jobs.first, let s = job.statements.max(by: { $0.payDate < $1.payDate }),
              let account = d.rules.first(where: { $0.id == job.ruleID })?.accountID,
              let name = d.accounts.first(where: { $0.id == account })?.name else { return expect(false, "a job with statements") }
        let r = try call(&d, ["kind": "income", "amount": Double(s.net) / 100, "account": name, "date": s.payDate.description,
                              "payee": "Pay", "again": true])
        let t = d.transactions.first { r.text.contains($0.id.uuidString) }
        expect(t?.amount == s.net && (t?.lines?.count ?? 0) > 1, "\(String(describing: t))")
        expect(r.text.contains("The app split it into \(t?.lines?.count ?? 0) lines from what it already has"), r.text)
    }

    /// The same $180.00 on chequing on 9 Dec again is refused; with again: true it's a second one. With reading off the
    /// refusal doesn't name the first; with reading on it gives its payee and id.
    func againForASecond() throws {
        var d = allowed()
        let args: [String: Any] = ["amount": 180.0, "account": "Everyday Chequing", "date": "2026-12-09", "payee": "Plumber"]
        _ = try call(&d, args)
        let first = d.transactions.last!
        let m = refusal(d, args) ?? ""
        expect(m.contains("already recorded") && m.contains("again: true") && !m.contains("Plumber") && !m.contains(first.id.uuidString), m)
        var reading = d
        reading.settings.claudeReads = true
        expect(refusal(reading, args)?.contains(first.id.uuidString) == true, "named with reading on")
        var twice = args
        twice["again"] = true
        _ = try call(&d, twice)
        expect(d.transactions.filter { $0.payee == "Plumber" && $0.amount == -18_000 }.count == 2, "a second one")
    }

    /// Undo puts the data back as it was.
    func undoTakesItBack() throws {
        var d = allowed()
        let before = d
        let r = try call(&d, ["kind": "income", "amount": 45.0, "account": "Everyday Chequing", "payee": "Garage sale",
                              "category": "Income › Side income"])
        expect(r.banner != nil, "a banner, so Undo is offered")
        let undo = DataUndo(before: before, after: d)
        expect(undo.isSafe(on: d) && undo.before == before && d.transactions.last?.amount == 4_500, "Undo takes it back")
    }

    /// Each refusal says why and changes nothing.
    func refusals() {
        var d = allowed()
        if let coffee = d.categoryID(fromText: "Food › Coffee") { d.setArchived(coffee, true) }
        let base: [String: Any] = ["amount": 20.0, "account": "Everyday Chequing"]
        func with(_ extra: [String: Any]) -> [String: Any] { base.merging(extra) { $1 } }
        let cases: [([String: Any], String)] = [
            (with(["date": "2026-12-11"]), "after today"),
            (with(["date": "2026-11-31"]), "should be a date like"),
            (with(["amount": 0.0]), "more than zero"),
            (with(["amount": -5.0]), "more than zero"),
            (with(["account": "Nowhere"]), "No account is called"),
            (with(["account": "Mortgage"]), "is the mortgage"),
            (with(["category": "Nothing like it"]), "isn't a category the app has"),
            (with(["category": "Food › Coffee"]), "isn't a category the app has"),
            (with(["kind": "gift"]), "spending, income or transfer"),
            (with(["kind": "transfer"]), "needs `toAccount`"),
            (with(["kind": "transfer", "toAccount": "Everyday Chequing"]), "same account"),
            (with(["kind": "transfer", "toAccount": "Mortgage"]), "is the mortgage"),
            (with(["kind": "transfer", "toAccount": "High-Interest Savings", "category": "Food › Groceries"]), "isn't filed"),
            (with(["toAccount": "High-Interest Savings"]), "for a transfer"),
            (with(["lines": [["name": "A", "amount": 15.0], ["name": "B", "amount": 6.0]]]), "more than the $20.00"),
            (with(["lines": [["name": "", "amount": 5.0]]]), "needs a `name`"),
            (with(["lines": [["name": "A", "amount": 5.0, "category": "Nope"]]]), "lines[1].category"),
            (with(["amount": true]), "more than zero"),
            (with(["lines": [["name": "A", "amount": true]]]), "more than zero"),
            (with(["kind": ["income"]]), "`kind` should be text"),
            (with(["category": 123]), "`category` should be text"),
            (with(["payee": ["Plumber"]]), "`payee` should be text"),
            (with(["lines": [["name": "A", "amount": 5.0, "category": ["Food"]]]]), "`lines[1].category` should be text"),
            (with(["again": 1]), "`again` should be true or false"),
            (with(["again": "yes"]), "`again` should be true or false"),
            (with(["note": "recorded automatically"]), "is kept for what the app records by itself")
        ]
        for (args, says) in cases {
            let m = refusal(d, args) ?? "went through"
            expect(m.contains(says) && m.contains("Nothing was changed"), "\(args): \(m)")
        }
    }
}

extension RecordTransactionChecks: CheckList {
    static var checks: [Check] {
        [
            ("spending", { try RecordTransactionChecks().spending() }),
            ("matchesScheduled", { try RecordTransactionChecks().matchesScheduled() }),
            ("transferBothSides", { try RecordTransactionChecks().transferBothSides() }),
            ("split", { try RecordTransactionChecks().split() }),
            ("againForASecond", { try RecordTransactionChecks().againForASecond() }),
            ("undoTakesItBack", { try RecordTransactionChecks().undoTakesItBack() }),
            ("payStatementSplit", { try RecordTransactionChecks().payStatementSplit() }),
            ("refusals", { RecordTransactionChecks().refusals() }),
        ]
    }
}
