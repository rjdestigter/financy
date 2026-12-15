import Foundation
import FinanceCore

/// Rules suggested from renaming (`SuggestedRules.swift`): renaming an imported payee in the transaction sheet offers a
/// rule that names its bank words on every import, listing what it would rename now. Made-up payees.
struct SuggestedRuleChecks {
    let groceries = UUID()
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 5))
    let visa = Account(name: "Visa", kind: .creditCard, balance: -5_000, balanceDate: Day(2026, 12, 5))

    func bought(_ payee: String, on account: Account? = nil, day: Int = 5, cents: Cents = -2_000) -> FinanceCore.Transaction {
        FinanceCore.Transaction(accountID: (account ?? chequing).id, date: Day(2026, 12, day), payee: payee, amount: cents,
                                categoryID: groceries, importHash: "made-up|\(payee)|\(day)|\(cents)")
    }
    func household(_ rules: [PayeeRule], _ transactions: [FinanceCore.Transaction]) -> AppData {
        var d = AppData(accounts: [chequing, visa], payeeRules: rules)
        d.transactions = transactions
        return d
    }
    /// Renames a transaction in the sheet, as the app saves it, and returns the suggestion that follows.
    func rename(_ id: UUID, to name: String, in d: inout AppData) -> RenameSuggestion? {
        guard let o = Manual.opened(id, in: d) else { return nil }
        var e = o.entry
        e.payee = name
        Manual.save(e, from: o, in: &d)
        return Manual.suggestion(from: o, in: d)
    }

    /// Renaming suggests a rule for the bank's words, listing the other imported ones with just those words, newest
    /// first: not one with more words after them.
    func renameSuggests() {
        let renamed = bought("SQ *BRAMBLE 4471", day: 3), card = bought("sq *bramble 4471", on: visa, day: 4)
        let tip = bought("SQ *BRAMBLE 4471 TIP", day: 2), named = bought("Bramble Bakery", day: 1)
        var typed = bought("SQ *BRAMBLE 4471", day: 6)
        typed.importHash = nil
        var d = household([], [renamed, card, tip, named, typed, bought("BRAMBLE BOOKS")])
        guard let s = rename(renamed.id, to: "Bramble Bakery", in: &d) else { expect(false, "no suggestion"); return }
        expect(s.bankWords == "SQ *BRAMBLE 4471" && s.text == "sq *bramble 4471" && s.name == "Bramble Bakery", "\(s)")
        expect(d.renames(for: s).map(\.id) == [card.id] && s.rule.isWhole, "\(d.renames(for: s).map(\.payee))")
        expect(d.payeeRules.isEmpty, "nothing changes until it's made")
    }

    /// Making it puts the rule first, renames only those left ticked, keeps the bank's words as the note, and moves
    /// no money; the next import gives the name too, and files as before.
    func applyRenamesPicked() {
        let filing = PayeeRule(contains: ["bramble"], categoryID: groceries)
        let renamed = bought("SQ *BRAMBLE 4471", day: 3), card = bought("SQ *BRAMBLE 4471", on: visa, day: 4)
        let left = bought("SQ *BRAMBLE 4471", day: 2)
        var d = household([filing], [renamed, card, left])
        let total = d.transactions.reduce(0) { $0 + $1.amount }
        guard let s = rename(renamed.id, to: "Bramble Bakery", in: &d) else { expect(false, "no suggestion"); return }
        expect(d.apply(s, renaming: [card.id]) == 1)
        expect(d.payeeRules.count == 2 && d.payeeRules[0].contains == ["sq *bramble 4471"]
               && d.payeeRules[0].renameTo == "Bramble Bakery" && !d.payeeRules[0].files && d.payeeRules[1] == filing, "\(d.payeeRules)")
        let by = Dictionary(uniqueKeysWithValues: d.transactions.map { ($0.id, $0) })
        expect(by[card.id]?.payee == "Bramble Bakery" && by[card.id]?.memo == "SQ *BRAMBLE 4471", "ticked")
        expect(by[left.id]?.payee == "SQ *BRAMBLE 4471" && by[left.id]?.memo == "", "unticked keeps its name")
        expect(by[renamed.id]?.memo == "SQ *BRAMBLE 4471", "the renamed one keeps the bank's words")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == total && d.transactions.allSatisfy { $0.categoryID == groceries },
               "no money moves and filing stays")
        var row = ParsedRow(accountText: "", date: Day(2026, 12, 8), description: "SQ *BRAMBLE 4471", amount: -1_150)
        row.accountID = chequing.id
        _ = Importer.apply([row], fileName: "made-up.csv", to: &d, today: Day(2026, 12, 9))
        let next = d.transactions.last
        expect(next?.payee == "Bramble Bakery" && next?.memo == "SQ *BRAMBLE 4471" && next?.categoryID == groceries, "\(String(describing: next))")
    }

    /// A rule that already files those words, and names nothing, gets the name instead of a second rule. What a rule
    /// ahead of it fits first isn't listed, as an import wouldn't give it the name.
    func namesTheRuleThatFilesThem() {
        let tip = PayeeRule(contains: ["tip"], renameTo: "Tips")
        let learned = PayeeRule(contains: ["sq *bramble 4471"], categoryID: groceries, whole: true)
        let renamed = bought("SQ *BRAMBLE 4471", day: 3), again = bought("SQ *BRAMBLE 4471", day: 2)
        let tipped = bought("SQ *BRAMBLE 4471 TIP", day: 1)
        var d = household([tip, learned], [renamed, again, tipped])
        guard let s = rename(renamed.id, to: "Bramble Bakery", in: &d) else { expect(false, "no suggestion"); return }
        expect(d.ruleToName(s)?.id == learned.id)
        expect(d.renames(for: s).map(\.id) == [again.id], "\(d.renames(for: s).map(\.payee))")
        expect(d.apply(s, renaming: [again.id, tipped.id]) == 1 && d.transactions[2].payee == "SQ *BRAMBLE 4471 TIP")
        d.payeeRules.removeFirst()
        expect(d.payeeRules.count == 1 && d.payeeRules[0].id == learned.id && d.payeeRules[0].renameTo == "Bramble Bakery"
               && d.payeeRules[0].categoryID == groceries, "\(d.payeeRules)")
    }

    /// Renaming and picking a category in one save, then making the suggestion: one rule names and files the bank's
    /// words, and the next import gets both. Making a rename-only rule and picking a category later does the same.
    func renameThenFile() {
        let renamed = bought("SQ *BRAMBLE 4471")
        var d = household([], [renamed])
        d.transactions[0].categoryID = nil
        guard let o = Manual.opened(renamed.id, in: d) else { return }
        var e = o.entry
        e.payee = "Bramble Bakery"
        e.categoryID = groceries
        Manual.save(e, from: o, in: &d)
        expect(Manual.learn(from: o, in: &d).rules.count == 1)
        guard let s = Manual.suggestion(from: o, in: d) else { expect(false, "no suggestion"); return }
        d.apply(s, renaming: [])
        expect(d.payeeRules.count == 1 && d.payeeRules[0].renameTo == "Bramble Bakery" && d.payeeRules[0].categoryID == groceries,
               "\(d.payeeRules)")
        var later = household([], [bought("SQ *BRAMBLE 4471", day: 3), bought("SQ *BRAMBLE 4471", day: 4)])
        guard let s2 = rename(later.transactions[0].id, to: "Bramble Bakery", in: &later) else { expect(false, "no suggestion"); return }
        later.apply(s2, renaming: [])
        later.transactions[1].categoryID = nil
        later.transactions[1].needsReview = true
        _ = later.review([later.transactions[1].id], as: .category(groceries), learning: true)
        expect(later.payeeRules.count == 1 && later.payeeRules[0].categoryID == groceries, "\(later.payeeRules)")
        for var x in [d, later] {
            var row = ParsedRow(accountText: "", date: Day(2026, 12, 8), description: "SQ *BRAMBLE 4471", amount: -1_150)
            row.accountID = chequing.id
            _ = Importer.apply([row], fileName: "made-up.csv", to: &x, today: Day(2026, 12, 9))
            expect(x.transactions.last?.payee == "Bramble Bakery" && x.transactions.last?.categoryID == groceries
                   && x.transactions.last?.needsReview == false, "\(String(describing: x.transactions.last))")
        }
    }

    /// No suggestion for one typed in, words too short, a new name that's only the words in other capitals, words a
    /// rule names already (the typed rule wins), or a same-text rule behind another that fits first.
    func noSuggestion() {
        var typed = bought("SQ *BRAMBLE 4471")
        typed.importHash = nil
        var a = household([], [typed])
        expect(rename(typed.id, to: "Bramble Bakery", in: &a) == nil, "typed in")
        let short = bought("AB")
        var b = household([], [short])
        expect(rename(short.id, to: "Abbey", in: &b) == nil, "too short")
        let caps = bought("BRAMBLE BAKERY")
        var c = household([], [caps])
        expect(rename(caps.id, to: "Bramble bakery", in: &c) == nil, "only capitals")
        let named = bought("SQ *BRAMBLE 4471")
        var e = household([PayeeRule(contains: ["bramble"], renameTo: "Bramble")], [named])
        expect(rename(named.id, to: "Bramble Bakery", in: &e) == nil, "a rule names them already")
        var f = household([PayeeRule(contains: ["sq *"], categoryID: groceries),
                           PayeeRule(contains: ["sq *bramble 4471"], categoryID: groceries, whole: true)], [bought("SQ *BRAMBLE 4471")])
        expect(rename(f.transactions[0].id, to: "Bramble Bakery", in: &f) == nil, "a same-text rule another one shadows")
    }

    /// Undo puts everything back; once made, or once renamed back, the suggestion no longer fits and does nothing.
    func undoAndStale() {
        let renamed = bought("SQ *BRAMBLE 4471", day: 3), card = bought("SQ *BRAMBLE 4471", on: visa, day: 4)
        var d = household([], [renamed, card])
        guard let s = rename(renamed.id, to: "Bramble Bakery", in: &d) else { expect(false, "no suggestion"); return }
        let before = d
        d.apply(s, renaming: [card.id])
        let undo = DataUndo(before: before, after: d)
        expect(undo.isSafe(on: d) && undo.before == before && before.stillFits(s), "Undo goes back to before, where it fits")
        expect(!d.stillFits(s) && d.apply(s, renaming: [card.id]) == nil && d.payeeRules.count == 1, "made once")
        var back = before
        _ = rename(renamed.id, to: "SQ *BRAMBLE 4471", in: &back)
        expect(!back.stillFits(s), "renamed back")
    }
}

extension SuggestedRuleChecks: CheckList {
    static var checks: [Check] {
        [
            ("renameSuggests", { SuggestedRuleChecks().renameSuggests() }),
            ("applyRenamesPicked", { SuggestedRuleChecks().applyRenamesPicked() }),
            ("namesTheRuleThatFilesThem", { SuggestedRuleChecks().namesTheRuleThatFilesThem() }),
            ("renameThenFile", { SuggestedRuleChecks().renameThenFile() }),
            ("noSuggestion", { SuggestedRuleChecks().noSuggestion() }),
            ("undoAndStale", { SuggestedRuleChecks().undoAndStale() }),
        ]
    }
}
