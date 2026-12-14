import Foundation
import FinanceCore

/// edit_transaction (`AssistantEdit.swift`): fixing a recorded transaction as the sheet's Edit… does. One typed in can
/// change anything and is recorded again; one from a statement keeps the bank's amount, date and account. What's
/// unclear or not allowed is refused with nothing changed. Made-up figures on the demo household on Thu 10 Dec 2026.
struct EditTransactionChecks {
    let today = Day(2026, 12, 10)

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("edit_transaction", args, today: today, documents: nil)
    }
    func record(_ d: inout AppData, _ args: [String: Any]) throws {
        _ = try d.runAssistantTool("record_transaction", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try call(&copy, args); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }
    /// The demo with $24.00 cash to a plumber typed in from chequing on 9 Dec, and that transaction's id.
    func withPlumber() throws -> (AppData, UUID) {
        var d = allowed()
        try record(&d, ["amount": 24.0, "account": "Everyday Chequing", "date": "2026-12-09", "payee": "Plumber",
                                                "category": "Irregular › Home & yard"])
        return (d, d.transactions.last!.id)
    }

    /// "That was $42, not $24": the typed-in one is recorded again at $42.00 under its category, with a new id in the
    /// answer, and the household's total moves by the $18.00 difference only. With reading off the answer doesn't say
    /// it was $24.00.
    func typedInAmount() throws {
        var (d, id) = try withPlumber()
        let total = d.transactions.reduce(0) { $0 + $1.amount }
        let r = try call(&d, ["payee": "plumber", "date": "2026-12-09", "newAmount": 42.0])
        let t = d.transactions.first { $0.payee == "Plumber" }!
        expect(!d.transactions.contains { $0.id == id } && t.amount == -4_200 && t.categoryID == d.categoryID(fromText: "Irregular › Home & yard")
               && t.date == Day(2026, 12, 9), "\(t)")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == total - 1_800, "only the difference moves")
        expect(r.text.contains("amount $42.00") && r.text.contains(t.id.uuidString) && !r.text.contains("$24.00") && r.banner != nil, r.text)
        var reading = try withPlumber().0
        reading.settings.claudeReads = true
        let shown = try call(&reading, ["payee": "plumber", "date": "2026-12-09", "newAmount": 42.0])
        expect(shown.text.contains("−$24.00"), "with reading on it says which: \(shown.text)")
    }

    /// The typed-in one moved to the Mastercard on 8 Dec, renamed and noted, by its id.
    func typedInDateAccountPayee() throws {
        var (d, id) = try withPlumber()
        _ = try call(&d, ["id": id.uuidString, "newDate": "2026-12-08", "newAccount": "Cashback Mastercard", "newPayee": "Riverbend Plumbing",
                          "note": "Tap"])
        let t = d.transactions.last!
        expect(t.date == Day(2026, 12, 8) && t.accountID == d.accounts.first { $0.name == "Cashback Mastercard" }?.id
               && t.payee == "Riverbend Plumbing" && t.memo == "Tap" && t.amount == -2_400, "\(t)")
    }

    /// A typed-in payment made a transfer to savings, both sides, the money counted once; and back to spending.
    func typedInTransferAndBack() throws {
        var (d, id) = try withPlumber()
        let total = d.transactions.reduce(0) { $0 + $1.amount }
        _ = try call(&d, ["id": id.uuidString, "transfer": true, "toAccount": "High-Interest Savings"])
        let sides = d.transactions.suffix(2)
        expect(sides.map(\.amount) == [-2_400, 2_400] && sides.allSatisfy(\.isTransfer) && sides.last?.categoryID == nil, "\(Array(sides))")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == total + 2_400, "the savings side arrives")
        _ = try call(&d, ["id": sides.last!.id.uuidString, "transfer": false])
        let back = d.transactions.last!
        expect(back.amount == -2_400 && !back.isTransfer && back.pairID == nil && d.transactions.reduce(0) { $0 + $1.amount } == total,
               "spending again, one side: \(back)")
    }

    /// $75.00 typed in as income to chequing, made a transfer from savings: savings sends, chequing receives, and the
    /// answer names only savings. `toAccount` on income is refused, pointing to `fromAccount`.
    func typedInIncomeFromAccount() throws {
        var d = allowed()
        try record(&d, ["kind": "income", "amount": 75.0, "account": "Everyday Chequing", "payee": "Moved back"])
        let id = d.transactions.last!.id.uuidString
        let total = d.transactions.reduce(0) { $0 + $1.amount }
        let m = refusal(d, ["id": id, "transfer": true, "toAccount": "High-Interest Savings"]) ?? ""
        expect(m.contains("give `fromAccount`") && m.contains("Nothing was changed"), m)
        let r = try call(&d, ["id": id, "transfer": true, "fromAccount": "High-Interest Savings"])
        let chequing = d.accounts.first { $0.name == "Everyday Chequing" }!.id, savings = d.accounts.first { $0.name == "High-Interest Savings" }!.id
        let sides = d.transactions.filter { $0.payee == "Moved back" }
        expect(sides.count == 2 && sides.allSatisfy(\.isTransfer)
               && sides.contains { $0.accountID == chequing && $0.amount == 7_500 } && sides.contains { $0.accountID == savings && $0.amount == -7_500 },
               "\(sides)")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == total - 7_500, "the savings side leaves")
        expect(r.text.contains("a transfer from High-Interest Savings") && !r.text.contains("Everyday Chequing"), r.text)
    }

    /// An entry the app recorded by itself, its amount corrected: the app's note goes, so no pay statement sets the
    /// amount again, and the answer says so. A note of only spaces still clears a note.
    func automaticNoteGoes() throws {
        var (d, id) = try withPlumber()
        let i = d.transactions.firstIndex { $0.id == id }!
        d.transactions[i].memo = Manual.automaticMemo
        let r = try call(&d, ["id": id.uuidString, "newAmount": 30.0])
        let t = d.transactions.first { r.text.contains($0.id.uuidString) }
        expect(t?.amount == -3_000 && t?.memo == "" && r.text.contains("no longer marked as recorded by the app"), r.text)
        var n = try withPlumber()
        let j = n.0.transactions.firstIndex { $0.id == n.1 }!
        n.0.transactions[j].memo = "Kitchen tap"
        let c = try call(&n.0, ["id": n.1.uuidString, "note": "  "])
        expect(c.text.contains("note cleared"), c.text)
    }

    /// An imported row (Indigo, $186.55 on 6 Dec) keeps the bank's amount, date, account and id: only its description,
    /// note and whether it's a transfer change.
    func importedKeepsTheBanks() throws {
        var d = allowed()
        guard let i = d.transactions.firstIndex(where: { $0.payee == "Indigo" && $0.date == Day(2026, 12, 6) }) else { return expect(false, "Indigo") }
        let was = d.transactions[i]
        let m = refusal(d, ["id": was.id.uuidString, "newAmount": 18.65]) ?? ""
        expect(m.contains("came from a statement") && m.contains("Nothing was changed"), m)
        let r = try call(&d, ["id": was.id.uuidString, "newPayee": "Indigo Books", "transfer": true])
        let t = d.transactions[i]
        expect(t.id == was.id && t.amount == was.amount && t.date == was.date && t.accountID == was.accountID
               && t.payee == "Indigo Books" && t.isTransfer, "\(t)")
        expect(r.text.contains("Its id is still \(was.id.uuidString)"), r.text)
    }

    /// The same edit twice changes nothing the second time.
    func sameTwice() throws {
        var (d, id) = try withPlumber()
        _ = try call(&d, ["id": id.uuidString, "newPayee": "Riverbend Plumbing"])
        let once = d
        let newID = d.transactions.last!.id
        let r = try call(&d, ["id": newID.uuidString, "newPayee": "Riverbend Plumbing"])
        expect(d == once && r.banner == nil && r.text.contains("Nothing changed"), r.text)
    }

    /// Undo puts the data back as it was.
    func undoTakesItBack() throws {
        var (d, id) = try withPlumber()
        let before = d
        let r = try call(&d, ["id": id.uuidString, "newAmount": 42.0])
        let undo = DataUndo(before: before, after: d)
        expect(r.banner != nil && undo.isSafe(on: d) && undo.before == before, "Undo takes it back")
    }

    /// Each refusal says why and changes nothing.
    func refusals() throws {
        var (d, id) = try withPlumber()
        try record(&d, ["amount": 30.0, "account": "Rewards Visa", "date": "2026-12-09", "payee": "Plumber"])
        try record(&d, ["amount": 50.0, "account": "Everyday Chequing", "payee": "Co-op", "category": "Food › Groceries",
                                                "lines": [["name": "Food", "amount": 40.0]]])
        let split = d.transactions.last!.id.uuidString
        let plumber = id.uuidString
        let cases: [([String: Any], String)] = [
            (["id": UUID().uuidString, "newAmount": 1.0], "No recorded transaction has that id"),
            (["payee": "Plumber", "date": "2026-12-09", "newAmount": 1.0], "2 transactions on Dec 9, 2026 match"),
            (["payee": "Nobody", "date": "2026-12-09", "newAmount": 1.0], "No transaction on Dec 9, 2026"),
            (["id": plumber, "newAmount": 0.0], "more than zero"),
            (["id": plumber, "newDate": "2026-12-11"], "after today"),
            (["id": plumber, "newAccount": "Mortgage"], "is the mortgage"),
            (["id": plumber, "transfer": true], "needs `toAccount`"),
            (["id": plumber, "transfer": true, "toAccount": "Everyday Chequing"], "the account the money left"),
            (["id": plumber, "toAccount": "High-Interest Savings"], "give transfer: true"),
            (["id": plumber, "category": "Food › Groceries"], "categorize_transaction"),
            (["id": split, "transfer": true, "toAccount": "High-Interest Savings"], "split into lines"),
            (["id": split, "newAmount": 30.0], "more than $30.00"),
            (["id": plumber, "newPayee": ["Plumber"]], "`newPayee` should be text"),
            (["id": plumber, "note": 5], "`note` should be text"),
            (["id": plumber, "note": "Recorded automatically"], "is kept for what the app records by itself"),
            (["id": plumber, "transfer": "yes"], "`transfer` should be true or false"),
            (["id": [plumber], "payee": "Co-op", "date": "2026-12-10", "newPayee": "Co-op Market"], "`id` should be text"),
            (["id": plumber, "amount": "garbage", "newAmount": 42.0], "`amount` should be in dollars")
        ]
        for (args, says) in cases {
            let m = refusal(d, args) ?? "went through"
            expect(m.contains(says) && m.contains("Nothing was changed"), "\(args): \(m)")
        }
        // The lines' total is told only with reading on.
        expect(refusal(d, ["id": split, "newAmount": 30.0])?.contains("$40.00") == false, "lines' total hidden with reading off")
        var reading = d
        reading.settings.claudeReads = true
        expect(refusal(reading, ["id": split, "newAmount": 30.0])?.contains("$40.00") == true, "lines' total told with reading on")
    }
}

extension EditTransactionChecks: CheckList {
    static var checks: [Check] {
        [
            ("typedInAmount", { try EditTransactionChecks().typedInAmount() }),
            ("typedInDateAccountPayee", { try EditTransactionChecks().typedInDateAccountPayee() }),
            ("typedInTransferAndBack", { try EditTransactionChecks().typedInTransferAndBack() }),
            ("typedInIncomeFromAccount", { try EditTransactionChecks().typedInIncomeFromAccount() }),
            ("automaticNoteGoes", { try EditTransactionChecks().automaticNoteGoes() }),
            ("importedKeepsTheBanks", { try EditTransactionChecks().importedKeepsTheBanks() }),
            ("sameTwice", { try EditTransactionChecks().sameTwice() }),
            ("undoTakesItBack", { try EditTransactionChecks().undoTakesItBack() }),
            ("refusals", { try EditTransactionChecks().refusals() }),
        ]
    }
}
