import Foundation
import FinanceCore

/// Import's "File all like this" and "Re-apply to uncategorized": what's waiting for a category gets filed by rule.
struct PayeeRuleChecks {
    let groceries = UUID(), hardware = UUID()
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 5))
    let visa = Account(name: "Visa", kind: .creditCard, balance: -5_000, balanceDate: Day(2026, 12, 5))

    func bought(_ payee: String, on account: Account? = nil, waiting: Bool = true) -> FinanceCore.Transaction {
        FinanceCore.Transaction(accountID: (account ?? chequing).id, date: Day(2026, 12, 5), payee: payee, amount: -2_000,
                                needsReview: waiting)
    }
    func household(_ rules: [PayeeRule], _ transactions: [FinanceCore.Transaction]) -> AppData {
        var d = AppData(accounts: [chequing, visa], payeeRules: rules)
        d.transactions = transactions
        return d
    }

    /// A rule for payees like this one looks for its first two words, which Import's banner shows.
    func ruleFromAPayee() {
        let rule = PayeeRule(like: "MAPLE GROCER 123 CALGARY", categoryID: groceries, isTransfer: false)
        expect(rule.contains == ["maple grocer"], "\(rule.contains)")
        expect(rule.categoryID == groceries && !rule.isTransfer && rule.accountID == nil && rule.renameTo == nil)
        expect(PayeeRule(like: "Bakery", categoryID: groceries, isTransfer: false).contains == ["bakery"], "one word")
        expect(PayeeRule(like: "MAPLE   GROCER", categoryID: groceries, isTransfer: false).contains == ["maple grocer"], "extra spaces")
        let move = PayeeRule(like: "CARD PAYMENT", categoryID: nil, isTransfer: true)
        expect(move.isTransfer && move.categoryID == nil)
    }

    /// A new rule goes first and files what's waiting that it fits, leaving the rest alone.
    func newRuleFilesItsMatches() {
        let older = [PayeeRule(contains: ["maple"], categoryID: hardware), PayeeRule(contains: ["corner"], categoryID: hardware)]
        var d = household(older, [bought("MAPLE GROCER 123"), bought("Maple Grocer 456", on: visa), bought("CORNER HARDWARE"),
                                  bought("MAPLE GROCER 789", waiting: false)])
        let before = d.transactions
        let rule = PayeeRule(like: "MAPLE GROCER 123", categoryID: groceries, isTransfer: false)
        let filed = d.addPayeeRule(rule)
        expect(filed == 2, "\(filed)")
        expect(d.payeeRules == [rule] + older, "ahead of the others, which keep their order")
        expect(d.transactions.prefix(2).allSatisfy { $0.categoryID == groceries && !$0.needsReview }, "on either account")
        expect(d.transactions[2] == before[2], "an older rule fits it, but only the new one is used")
        expect(d.transactions[3] == before[3], "it wasn't waiting")
    }

    /// A new rule that fits nothing waiting is still added, for the next import.
    func newRuleWithNoMatches() {
        var d = household([], [bought("MAPLE GROCER 123")])
        let before = d.transactions
        let rule = PayeeRule(like: "BAKERY", categoryID: groceries, isTransfer: false)
        let filed = d.addPayeeRule(rule)
        expect(filed == 0 && d.payeeRules == [rule] && d.transactions == before)
    }

    /// Filed as a transfer, a transaction has no category.
    func newRuleForATransfer() {
        var t = bought("CARD PAYMENT")
        t.categoryID = groceries
        var d = household([], [t])
        let filed = d.addPayeeRule(PayeeRule(like: t.payee, categoryID: nil, isTransfer: true))
        expect(filed == 1)
        expect(d.transactions[0].isTransfer && d.transactions[0].categoryID == nil && !d.transactions[0].needsReview)
    }

    /// The first rule that fits and says where things go wins. One with nothing chosen yet is passed over.
    func reapplyInOrder() {
        let rules = [PayeeRule(contains: ["corner"]), PayeeRule(contains: ["corner store"], categoryID: groceries),
                     PayeeRule(contains: ["corner", "lumber"], categoryID: hardware), PayeeRule(contains: ["card payment"], isTransfer: true)]
        var d = household(rules, [bought("CORNER STORE 12"), bought("CORNER HARDWARE"), bought("CARD PAYMENT"), bought("BAKERY")])
        let bakery = d.transactions[3]
        let filed = d.fileWaiting()
        expect(filed == 3, "\(filed)")
        expect(d.transactions.map(\.categoryID) == [groceries, hardware, nil, nil])
        expect(d.transactions.map(\.isTransfer) == [false, false, true, false])
        expect(d.transactions.map(\.needsReview) == [false, false, false, true])
        expect(d.transactions[3] == bakery && d.payeeRules == rules)
    }

    /// A rule kept to one account leaves the others alone.
    func reapplyToOneAccount() {
        var d = household([PayeeRule(contains: ["bakery"], categoryID: groceries, accountID: visa.id)],
                          [bought("BAKERY"), bought("BAKERY", on: visa)])
        let filed = d.fileWaiting()
        expect(filed == 1, "\(filed)")
        expect(d.transactions.map(\.categoryID) == [nil, groceries])
        expect(d.transactions.map(\.needsReview) == [true, false])
    }

    /// With nothing to file, nothing changes.
    func reapplyWithNoMatches() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var d = household([PayeeRule(contains: ["bakery"], categoryID: groceries), PayeeRule(contains: ["corner"])],
                          [bought("BAKERY", waiting: false), bought("CORNER STORE"), bought("MAPLE GROCER")])
        let before = try encoder.encode(d)
        let filed = d.fileWaiting()
        let after = try encoder.encode(d)
        expect(filed == 0 && after == before)
    }

    /// Filing sets the category and the transfer mark, and that it's no longer waiting. The rest stays, even when the
    /// rule has a new name for the payee: only an import uses that.
    func filingChangesNothingElse() {
        var t = bought("BAKERY 12")
        t.memo = "cake"; t.settle(.init(key: UUID(), nominal: Day(2026, 12, 4))); t.bankBalance = 50_000; t.importHash = "a|1"
        t.lines = [LineItem(name: "Cake", amount: 1_500, categoryID: hardware)]
        var d = household([PayeeRule(contains: ["bakery"], categoryID: groceries, renameTo: "The bakery")], [t])
        let filed = d.fileWaiting()
        t.categoryID = groceries
        t.needsReview = false
        expect(filed == 1 && d.transactions == [t])
    }
}

extension PayeeRuleChecks: CheckList {
    static var checks: [Check] {
        [
            ("ruleFromAPayee", { PayeeRuleChecks().ruleFromAPayee() }),
            ("newRuleFilesItsMatches", { PayeeRuleChecks().newRuleFilesItsMatches() }),
            ("newRuleWithNoMatches", { PayeeRuleChecks().newRuleWithNoMatches() }),
            ("newRuleForATransfer", { PayeeRuleChecks().newRuleForATransfer() }),
            ("reapplyInOrder", { PayeeRuleChecks().reapplyInOrder() }),
            ("reapplyToOneAccount", { PayeeRuleChecks().reapplyToOneAccount() }),
            ("reapplyWithNoMatches", { try PayeeRuleChecks().reapplyWithNoMatches() }),
            ("filingChangesNothingElse", { PayeeRuleChecks().filingChangesNothingElse() }),
        ]
    }
}
