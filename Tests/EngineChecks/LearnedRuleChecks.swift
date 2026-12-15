import Foundation
import FinanceCore

/// Rules learned from filing (`LearnedRules.swift`): picking a category for an imported transaction makes a rule for
/// its payee, in the To review queue, the transaction sheet and the assistant's categorize_transaction. Made-up payees.
struct LearnedRuleChecks {
    let groceries = UUID(), hardware = UUID()
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 5))
    let visa = Account(name: "Visa", kind: .creditCard, balance: -5_000, balanceDate: Day(2026, 12, 5))

    func bought(_ payee: String, on account: Account? = nil, cents: Cents = -2_000) -> FinanceCore.Transaction {
        FinanceCore.Transaction(accountID: (account ?? chequing).id, date: Day(2026, 12, 5), payee: payee, amount: cents,
                                needsReview: true, importHash: "made-up|\(payee)|\(cents)")
    }
    func household(_ rules: [PayeeRule], _ transactions: [FinanceCore.Transaction]) -> AppData {
        var d = AppData(accounts: [chequing, visa], payeeRules: rules)
        d.transactions = transactions
        return d
    }

    /// Filing one in the queue adds a rule for its payee, last in the list, and files the others waiting from that
    /// payee; amounts don't change.
    func queueFilingLearns() {
        let typed = PayeeRule(contains: ["corner"], categoryID: hardware)
        let first = bought("MAPLE GROCER 12"), again = bought("Maple Grocer 12", on: visa, cents: -1_250), other = bought("BRAMBLE BOOKS")
        var d = household([typed], [first, again, other])
        let total = d.transactions.reduce(0) { $0 + $1.amount }
        let (taken, learned) = d.review([first.id], as: .category(groceries), learning: true)
        expect(taken == 1 && learned.rules.count == 1 && learned.filed == 1, "\(taken) \(learned)")
        guard d.payeeRules.count == 2, let rule = d.payeeRules.last else { expect(false, "\(d.payeeRules)"); return }
        expect(d.payeeRules[0] == typed, "the typed rule stays first")
        expect(rule.contains == ["maple grocer 12"] && rule.categoryID == groceries && !rule.isTransfer
               && rule.accountID == nil && rule.renameTo == nil, "\(rule)")
        expect(d.transactions[1].categoryID == groceries && !d.transactions[1].needsReview, "the other one waiting from that payee")
        expect(d.transactions[2].needsReview && d.transactions[2].categoryID == nil, "another payee is left waiting")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == total, "no money moves")
    }

    /// What else is waiting is filed only when its bank words are exactly the rule's, and no rule ahead of it files it.
    func filesOnlyExactMatches() {
        let onVisa = PayeeRule(contains: ["maple"], categoryID: hardware, accountID: visa.id)
        let picked = bought("INDIGO"), longer = bought("INDIGO PARKING"), card = bought("Indigo", on: visa)
        var d = household([onVisa], [picked, longer, card, bought("MAPLE GROCER", on: visa)])
        let learned = d.review([picked.id], as: .category(groceries), learning: true).learned
        expect(learned.rules.map(\.contains) == [["indigo"]] && learned.filed == 1, "\(learned)")
        expect(d.transactions[1].needsReview, "a longer description waits to be picked")
        expect(d.transactions[2].categoryID == groceries && !d.transactions[2].needsReview, "the same words on the Visa")
        var e = household([onVisa], [bought("MAPLE GROCER"), bought("MAPLE GROCER", on: visa)])
        _ = e.review([e.transactions[0].id], as: .category(groceries), learning: true)
        expect(e.payeeRules.count == 2 && e.transactions[1].needsReview, "the Visa's own rule comes first: left for it")
        var split = bought("INDIGO", on: visa)
        split.lines = [LineItem(name: "Book", amount: 1_000, categoryID: hardware)]
        var f = household([], [bought("INDIGO"), split])
        _ = f.review([f.transactions[0].id], as: .category(groceries), learning: true)
        expect(f.transactions[1].needsReview && f.transactions[1].categoryID == nil, "a split one waits to be picked")
    }

    /// No second rule: not for a payee learned already, one with a rule of the same text, or two picked at once.
    func noDuplicateRule() {
        var d = household([], [bought("MAPLE GROCER"), bought("MAPLE GROCER", on: visa, cents: -900)])
        let ids = Set(d.transactions.map(\.id))
        expect(d.review(ids, as: .category(groceries), learning: true).learned.rules.count == 1, "two picked at once")
        expect(d.learnRules(from: ids).isEmpty && d.payeeRules.count == 1, "learned already")
        // A whole rule with the same text that only names the payee isn't doubled: it gets the category, so one rule does
        // both. Being whole, it can't shadow a filing rule with longer words in it.
        let renaming = PayeeRule(contains: ["bramble books"], renameTo: "Bramble Books", whole: true)
        let longer = PayeeRule(contains: ["bramble books cafe"], categoryID: hardware)
        var e = household([renaming, longer], [bought("BRAMBLE BOOKS")])
        e.transactions[0].categoryID = groceries
        expect(e.learnRules(from: [e.transactions[0].id]).rules.count == 1 && e.payeeRules.count == 2
               && e.payeeRules[0].categoryID == groceries && e.payeeRules[0].renameTo == "Bramble Books"
               && e.payeeRules[1] == longer, "\(e.payeeRules)")
        // One that matches part of a description keeps doing only that: the learned rule is its own, and whole.
        let part = PayeeRule(contains: ["bramble books"], renameTo: "Bramble Books")
        var f = household([part], [bought("BRAMBLE BOOKS")])
        f.transactions[0].categoryID = groceries
        expect(f.learnRules(from: [f.transactions[0].id]).rules.count == 1 && f.payeeRules.count == 2 && f.payeeRules[0] == part
               && f.payeeRules[1].isWhole && f.payeeRules[1].categoryID == groceries, "\(f.payeeRules)")
    }

    /// A rule the person made that files this payee wins: no rule is learned, and theirs is left as it was.
    func typedRuleWins() {
        let typed = PayeeRule(contains: ["maple"], categoryID: hardware)
        let t = bought("MAPLE GROCER 12")
        var d = household([typed], [t])
        let (taken, learned) = d.review([t.id], as: .category(groceries), learning: true)
        expect(taken == 1 && learned.isEmpty && d.payeeRules == [typed], "\(d.payeeRules)")
        expect(d.transactions[0].categoryID == groceries, "the transaction is still filed as picked")
        // One for another account doesn't fit, so a rule is learned.
        var onVisa = household([PayeeRule(contains: ["maple"], categoryID: hardware, accountID: visa.id)], [t])
        expect(onVisa.review([t.id], as: .category(groceries), learning: true).learned.rules.count == 1)
    }

    /// Undo puts back the data from before the choice: the transaction waits again, and the learned rule is gone.
    func undoRemovesBoth() {
        let t = bought("MAPLE GROCER 12"), twin = bought("MAPLE GROCER 12", on: visa)
        let before = household([], [t, twin])
        var d = before
        _ = d.review([t.id], as: .category(groceries), learning: true)
        let undo = DataUndo(before: before, after: d)
        expect(undo.isSafe(on: d) && d.payeeRules.count == 1, "safe to undo right away")
        d = undo.before
        expect(d.payeeRules.isEmpty && d.transactions.allSatisfy { $0.needsReview && $0.categoryID == nil }, "both back")
    }

    /// Transfers, split transactions, ones typed in by hand and very short payees make no rule; nor does anything
    /// when the setting is off, or a queue choice other than a category.
    func leftAlone() {
        var d = household([], [bought("CARD PAYMENT"), bought("COSTCO WHOLESALE"), bought("Farmers market"), bought("AB")])
        let ids = d.transactions.map(\.id)
        expect(d.review([ids[0]], as: .transfer, learning: true).learned.isEmpty, "a transfer")
        d.transactions[1].lines = [LineItem(name: "Food", amount: 1_500, categoryID: groceries)]
        d.transactions[1].categoryID = hardware
        d.transactions[2].importHash = nil
        d.transactions[2].categoryID = groceries
        d.transactions[3].categoryID = groceries
        expect(d.learnRules(from: Set(ids)).isEmpty, "split, typed in, too short")
        var off = household([], [bought("MAPLE GROCER")])
        expect(off.review([off.transactions[0].id], as: .category(groceries), learning: false).learned.isEmpty && off.payeeRules.isEmpty)
        var left = household([], [bought("MAPLE GROCER")])
        expect(left.review([left.transactions[0].id], as: .leaveAsIs, learning: true).learned.isEmpty && left.payeeRules.isEmpty)
    }

    /// A payee a rule renamed on import is learned from the bank's words, kept in the memo, which the next import sees.
    func renamedPayee() {
        let renaming = PayeeRule(contains: ["sq *bramble"], renameTo: "Bramble Books")
        var t = bought("Bramble Books")
        t.memo = "SQ *BRAMBLE 4471"
        var d = household([renaming], [t])
        let learned = d.review([t.id], as: .category(groceries), learning: true).learned
        expect(learned.rules.map(\.contains) == [["sq *bramble 4471"]], "\(learned.rules.map(\.contains))")
        // With that rule gone, the memo alone doesn't say what the bank wrote: nothing is learned.
        var gone = household([], [t])
        expect(gone.review([t.id], as: .category(groceries), learning: true).learned.isEmpty && gone.payeeRules.isEmpty)
    }

    /// The sheet: a new category on an imported transaction makes a rule; saving it unchanged doesn't.
    func sheetLearns() {
        let t = bought("MAPLE GROCER 12")
        var d = household([], [t])
        d.transactions[0].needsReview = false
        d.transactions[0].categoryID = hardware
        guard let opened = Manual.opened(t.id, in: d) else { expect(false, "it opens"); return }
        Manual.save(opened.entry, from: opened, in: &d)
        expect(Manual.learn(from: opened, in: &d).isEmpty && d.payeeRules.isEmpty, "saved as it was")
        var e = opened.entry
        e.categoryID = groceries
        Manual.save(e, from: opened, in: &d)
        let learned = Manual.learn(from: opened, in: &d)
        expect(learned.rules.count == 1 && d.payeeRules.first?.categoryID == groceries, "\(d.payeeRules)")
        // A new name saved with the new category learns from the bank's words it was opened with.
        var f = household([], [t])
        f.transactions[0].needsReview = false
        guard let o = Manual.opened(t.id, in: f) else { return }
        var renamed = o.entry
        renamed.payee = "Maple Grocer"
        renamed.categoryID = groceries
        Manual.save(renamed, from: o, in: &f)
        expect(Manual.learn(from: o, in: &f).rules.map(\.contains) == [["maple grocer 12"]], "\(f.payeeRules)")
        // A new note too leaves the bank's words unclear: nothing is learned.
        var g = household([], [t])
        g.transactions[0].needsReview = false
        guard let og = Manual.opened(t.id, in: g) else { return }
        var noted = og.entry
        noted.payee = "Maple Grocer"
        noted.memo = "for the party"
        noted.categoryID = groceries
        Manual.save(noted, from: og, in: &g)
        expect(Manual.learn(from: og, in: &g).isEmpty && g.payeeRules.isEmpty, "\(g.payeeRules)")
    }

    /// categorize_transaction learns when the app's switch is on, says so, and files the twin waiting on the Visa.
    func assistantLearns() {
        let today = Day(2026, 12, 10)
        func demo() -> AppData {
            var d = Demo.make(today: today)
            d.settings.claudeActs = true
            let chequing = d.accounts.first { $0.name == "Everyday Chequing" }!.id, visa = d.accounts.first { $0.name == "Rewards Visa" }!.id
            for (account, cents) in [(chequing, -4_210), (visa, -1_875)] {
                d.transactions.append(FinanceCore.Transaction(accountID: account, date: Day(2026, 12, 8), payee: "NORTHSIDE MARKET 12",
                                                              amount: cents, needsReview: true, importHash: "made-up|\(cents)"))
            }
            return d
        }
        let args: [String: Any] = ["payee": "Northside", "date": "2026-12-08", "amount": 42.10, "category": "Groceries"]
        var on = demo()
        let rules = on.payeeRules
        do {
            let r = try on.runAssistantTool("categorize_transaction", args, today: today, documents: nil, learnRules: true)
            expect(on.payeeRules.count == rules.count + 1 && on.payeeRules.last?.contains == ["northside market 12"], "\(on.payeeRules.last.map(\.contains) ?? [])")
            expect(on.transactions.suffix(2).allSatisfy { !$0.needsReview && $0.categoryID == on.payeeRules.last?.categoryID }, "both filed")
            expect(r.text.contains("added a rule") && r.text.contains("1 more"), r.text)
            expect(!r.text.contains("northside market 12"), "the bank's words only when reading is on: \(r.text)")
            var reads = demo()
            reads.settings.claudeReads = true
            let shown = try reads.runAssistantTool("categorize_transaction", args, today: today, documents: nil, learnRules: true)
            expect(shown.text.contains("“northside market 12”"), shown.text)
            var off = demo()
            let quiet = try off.runAssistantTool("categorize_transaction", args, today: today, documents: nil)
            expect(off.payeeRules.count == rules.count && off.transactions.last!.needsReview && quiet.text.contains("Only this transaction"), quiet.text)
        } catch { expect(false, "\(error)") }
    }
}

extension LearnedRuleChecks: CheckList {
    static var checks: [Check] {
        [
            ("queueFilingLearns", { LearnedRuleChecks().queueFilingLearns() }),
            ("filesOnlyExactMatches", { LearnedRuleChecks().filesOnlyExactMatches() }),
            ("noDuplicateRule", { LearnedRuleChecks().noDuplicateRule() }),
            ("typedRuleWins", { LearnedRuleChecks().typedRuleWins() }),
            ("undoRemovesBoth", { LearnedRuleChecks().undoRemovesBoth() }),
            ("leftAlone", { LearnedRuleChecks().leftAlone() }),
            ("renamedPayee", { LearnedRuleChecks().renamedPayee() }),
            ("sheetLearns", { LearnedRuleChecks().sheetLearns() }),
            ("assistantLearns", { LearnedRuleChecks().assistantLearns() }),
        ]
    }
}
