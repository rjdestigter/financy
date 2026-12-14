import Foundation
import FinanceCore

/// add_payee_rule (`AssistantPayeeRule.swift`): the rule Import's "File all like this" makes, put ahead of the others,
/// filing what's waiting for a category. What's unclear or already there is refused with nothing changed. Made-up
/// payees on the demo household on Thu 10 Dec 2026.
struct AssistantPayeeRuleChecks {
    let today = Day(2026, 12, 10)

    /// The demo with three imported rows waiting for a category: two from Northside Market (chequing and the Visa) and
    /// one from Bramble Books.
    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        let chequing = d.accounts.first { $0.name == "Everyday Chequing" }!.id, visa = d.accounts.first { $0.name == "Rewards Visa" }!.id
        for (payee, account, cents) in [("NORTHSIDE MARKET #12", chequing, -4_210), ("Northside Market", visa, -1_875), ("BRAMBLE BOOKS", visa, -2_299)] {
            d.transactions.append(FinanceCore.Transaction(accountID: account, date: Day(2026, 12, 8), payee: payee, amount: cents,
                                                          needsReview: true, importHash: "made-up|\(payee)"))
        }
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("add_payee_rule", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try call(&copy, args); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }
    func waiting(_ d: AppData) -> [FinanceCore.Transaction] { d.transactions.filter(\.needsReview) }

    /// "Always file Northside Market under Groceries": the rule goes first, both Northside rows are filed, Bramble Books
    /// still waits, and nothing else changes. The answer gives the count and no payee it wasn't sent.
    func filesWhatsWaiting() throws {
        var d = allowed()
        let before = d
        let r = try call(&d, ["contains": ["Northside Market"], "category": "Food › Groceries"])
        let groceries = d.categoryID(fromText: "Food › Groceries")
        expect(d.payeeRules.first?.contains == ["northside market"] && d.payeeRules.first?.categoryID == groceries
               && d.payeeRules.count == before.payeeRules.count + 1, "\(d.payeeRules.first.map { "\($0)" } ?? "none")")
        let filed = d.transactions.filter { $0.payee.lowercased().contains("northside") }
        expect(filed.count == 2 && filed.allSatisfy { $0.categoryID == groceries && !$0.needsReview }, "\(filed)")
        expect(waiting(d).map(\.payee) == ["BRAMBLE BOOKS"], "\(waiting(d).map(\.payee))")
        expect(d.transactions.map(\.amount) == before.transactions.map(\.amount), "amounts unchanged")
        expect(r.text.contains("filed under Food › Groceries") && r.text.contains("It filed 2 transactions") && !r.text.contains("NORTHSIDE MARKET #12")
               && !r.text.contains("BRAMBLE") && r.banner != nil, r.text)
    }

    /// On one account only: the Visa's Northside row is filed, chequing's isn't. As transfers: no category.
    func accountAndTransfer() throws {
        var d = allowed()
        _ = try call(&d, ["contains": "northside", "category": "Food › Groceries", "account": "Rewards Visa"])
        expect(waiting(d).map(\.payee).sorted() == ["BRAMBLE BOOKS", "NORTHSIDE MARKET #12"], "\(waiting(d).map(\.payee))")
        var t = allowed()
        let r = try call(&t, ["contains": ["bramble"], "transfer": true])
        let b = t.transactions.first { $0.payee == "BRAMBLE BOOKS" }!
        expect(b.isTransfer && b.categoryID == nil && !b.needsReview && t.payeeRules.first?.isTransfer == true, "\(b)")
        expect(r.text.contains("moves between the user's own accounts"), r.text)
    }

    /// A rule that fits nothing waiting is still added, and says so. Undo takes the rule and its filing back.
    func nothingWaitingAndUndo() throws {
        var d = allowed()
        let r = try call(&d, ["contains": ["quiet harbour"], "category": "Food › Takeout"])
        expect(r.text.contains("Nothing waiting for a category fits it now") && waiting(d).count == 3, r.text)
        let before = allowed()
        var u = before
        _ = try call(&u, ["contains": ["northside"], "category": "Food › Groceries"])
        let undo = DataUndo(before: before, after: u)
        expect(undo.isSafe(on: u) && undo.before == before, "Undo takes it back")
    }

    /// Each refusal says why and changes nothing; the same rule twice is refused, saying where it files.
    func refusals() throws {
        var d = allowed()
        _ = try call(&d, ["contains": ["northside"], "category": "Food › Groceries"])
        if let coffee = d.categoryID(fromText: "Food › Coffee") { d.setArchived(coffee, true) }
        let cases: [([String: Any], String)] = [
            (["contains": ["ab"], "category": "Food › Groceries"], "at least 3 letters"),
            (["contains": ["   "], "category": "Food › Groceries"], "at least 3 letters"),
            (["contains": [String](), "category": "Food › Groceries"], "at least 3 letters"),
            (["contains": ["bramble"]], "needs a `category`"),
            (["contains": ["bramble", 5], "category": "Food › Groceries"], "should be text, or a list of text"),
            (["contains": 42, "category": "Food › Groceries"], "should be text, or a list of text"),
            (["contains": ["bramble"], "transfer": "yes"], "should be true or false"),
            (["contains": ["bramble"], "transfer": 1], "should be true or false"),
            (["contains": ["bramble"], "category": "Food › Groceries", "transfer": true], "not both"),
            (["contains": ["bramble"], "category": "Nothing like it"], "isn't a category the app has"),
            (["contains": ["bramble"], "category": "Food › Coffee"], "isn't a category the app has"),
            (["contains": ["bramble"], "category": "Food › Groceries", "account": "Nowhere"], "No account is called"),
            (["contains": ["Northside"], "category": "Food › Takeout"], "already there: what it fits is filed under Food › Groceries")
        ]
        for (args, says) in cases {
            let m = refusal(d, args) ?? "went through"
            expect(m.contains(says) && m.contains("Nothing was changed"), "\(args): \(m)")
        }
        // The same text on one account is another rule.
        expect(refusal(d, ["contains": ["northside"], "category": "Food › Takeout", "account": "Rewards Visa"]) == nil, "on one account")
    }
}

extension AssistantPayeeRuleChecks: CheckList {
    static var checks: [Check] {
        [
            ("filesWhatsWaiting", { try AssistantPayeeRuleChecks().filesWhatsWaiting() }),
            ("accountAndTransfer", { try AssistantPayeeRuleChecks().accountAndTransfer() }),
            ("nothingWaitingAndUndo", { try AssistantPayeeRuleChecks().nothingWaitingAndUndo() }),
            ("refusals", { try AssistantPayeeRuleChecks().refusals() }),
        ]
    }
}
