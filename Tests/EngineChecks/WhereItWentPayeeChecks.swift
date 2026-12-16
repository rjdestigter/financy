import Foundation
import FinanceCore

/// Where it went by payee (`WhereItWentPayees.swift`): the same money out as the categories, one row for each payee
/// as the app names it. Made-up household and amounts.
struct WhereItWentPayeeChecks {
    let base = WhereItWentChecks()
    var december: SpendingPeriod { base.december }

    func rows(_ d: AppData, _ p: SpendingPeriod? = nil, comparedWith other: SpendingPeriod? = nil) -> [WhereItWent.Row] {
        WhereItWent(d, period: p ?? december, comparedWith: other).payees(d, moneyIn: false)
    }

    func amount(_ rows: [WhereItWent.Row], _ name: String) -> Cents? { rows.first { $0.name == name }?.amount }

    /// Two charges whose bank text differs only by a code after the merchant's name land in one row, and so do two
    /// spellings a payee rule names, and one renamed by hand with the bank's words kept.
    func bankSpellingsAddUp() {
        var d = base.household()
        d.payeeRules = [PayeeRule(contains: ["costco"], renameTo: "Costco")]
        d.transactions += [
            base.tx(Day(2026, 12, 8), "STREAMBOX*K7Q2WZ4R1", -1_299, base.home),
            base.tx(Day(2026, 12, 9), "STREAMBOX*Z9P1XC3V8", -1_299, base.home),
            base.tx(Day(2026, 12, 10), "COSTCO WHOLESALE W123", -8_000, base.groceries),
            base.tx(Day(2026, 12, 11), "COSTCO GAS W456", -6_000, base.groceries),
            FinanceCore.Transaction(accountID: base.visa.id, date: Day(2026, 12, 12), payee: "Costco", amount: -2_000,
                                    categoryID: base.groceries.id, importHash: "made-up|costco|renamed",
                                    bankDescription: "COSTCO WHOLESALE W789"),
        ]
        let r = rows(d)
        expect(amount(r, "Streambox") == 2_598, "\(r.map { "\($0.name) \($0.amount)" })")
        expect(amount(r, "Costco") == 16_000, "\(r.map { "\($0.name) \($0.amount)" })")
        expect(r.filter { $0.name.lowercased().contains("costco") || $0.name.lowercased().contains("streambox") }.count == 2,
               "\(r.map(\.name))")
    }

    /// A refund filed under spending comes off its payee, and a payee that got everything back shows $0.
    func refundsLowerTheTotal() {
        var d = base.household()
        d.transactions += [
            base.tx(Day(2026, 12, 13), "Shoe Shop", -6_000, base.home),
            base.tx(Day(2026, 12, 14), "Shoe Shop", 6_000, base.home),
        ]
        let r = rows(d)
        expect(amount(r, "Corner Grocer") == 12_000 - 1_000, "\(r.map { "\($0.name) \($0.amount)" })")
        expect(amount(r, "Shoe Shop") == 0, "\(r.map { "\($0.name) \($0.amount)" })")
    }

    /// Moves between your own accounts aren't spending: card payments and a scheduled move to savings have no row.
    func transfersAreNotSpending() {
        var d = base.household()
        let rule = RecurringRule(name: "To savings", direction: .transfer, amount: .fixed(10_000),
                                 schedule: Schedule(.monthly(.day(6)), start: Day(2026, 1, 6)), accountID: base.chequing.id,
                                 toAccountID: base.savings.id)
        d.rules = [rule]
        // Filed under a category, so only its being a move to savings keeps it out.
        d.transactions.append(FinanceCore.Transaction(accountID: base.chequing.id, date: Day(2026, 12, 6), payee: "To savings",
                                                      amount: -10_000, categoryID: base.home.id, ruleID: rule.id,
                                                      importHash: "made-up|to-savings"))
        let r = rows(d)
        expect(!r.contains { $0.name == "Card payment" || $0.name == "To savings" }, "\(r.map(\.name))")
        expect(r.reduce(0) { $0 + $1.amount } == WhereItWent(d, period: december, comparedWith: nil).moneyOut.amount)
    }

    /// A split receipt counts once toward its payee: every line, in one transaction.
    func splitCountsOnce() {
        let d = base.household()
        guard let big = rows(d).first(where: { $0.name == "Big Box" }) else { expect(false, "no Big Box"); return }
        let entries = WhereItWent.entries(d, period: december, row: big, moneyIn: false)
        expect(big.amount == 9_000 && entries.count == 2 && WhereItWent.transactionCount(entries) == 1,
               "\(big.amount) \(entries.count)")
    }

    /// Money is conserved: on the demo, for months and a year with what they're set against, the payee rows add up
    /// to the category view's Money out, and each row's list adds up to its row.
    func addsUpToMoneyOut() {
        let d = Demo.make(today: Day(2026, 12, 7))
        for p in [SpendingPeriod(.month, containing: Day(2026, 10, 1)), december, SpendingPeriod(.year, containing: Day(2026, 6, 1))] {
            let w = WhereItWent(d, period: p, comparedWith: p.moved(by: -1))
            let r = w.payees(d, moneyIn: false)
            expect(!r.isEmpty && Set(r.map(\.id)).count == r.count, p.name)
            expect(r.reduce(0) { $0 + $1.amount } == w.moneyOut.amount, "\(p.name): \(r.reduce(0) { $0 + $1.amount }) vs \(w.moneyOut.amount)")
            expect(r.reduce(0) { $0 + ($1.compared ?? 0) } == w.moneyOut.compared, "\(p.name) compared")
            for row in r {
                let sum = WhereItWent.entries(d, period: p, row: row, moneyIn: false).reduce(0) { $0 + $1.amount }
                expect(sum == -row.amount, "\(p.name) \(row.name): \(sum) vs \(row.amount)")
            }
        }
    }

    /// Largest first, set against the other period: a payee only in the other period still has a row, at $0.
    func comparesPeriods() {
        let d = base.household()
        let r = rows(d, comparedWith: december.moved(by: -1))
        expect(r.map(\.amount) == r.map(\.amount).sorted(by: >), "\(r.map(\.amount))")
        let noodles = r.first { $0.name == "Noodle Bar" }
        expect(noodles?.amount == 4_500 && noodles?.compared == 4_500, "\(String(describing: noodles))")
        let grocer = r.first { $0.name == "Corner Grocer" }
        expect(grocer?.compared == 15_000, "\(String(describing: grocer))")
        expect(rows(AppData()).isEmpty)
    }
}

extension WhereItWentPayeeChecks: CheckList {
    static var checks: [Check] {
        [
            ("bankSpellingsAddUp", { WhereItWentPayeeChecks().bankSpellingsAddUp() }),
            ("refundsLowerTheTotal", { WhereItWentPayeeChecks().refundsLowerTheTotal() }),
            ("transfersAreNotSpending", { WhereItWentPayeeChecks().transfersAreNotSpending() }),
            ("splitCountsOnce", { WhereItWentPayeeChecks().splitCountsOnce() }),
            ("addsUpToMoneyOut", { WhereItWentPayeeChecks().addsUpToMoneyOut() }),
            ("comparesPeriods", { WhereItWentPayeeChecks().comparesPeriods() }),
        ]
    }
}
