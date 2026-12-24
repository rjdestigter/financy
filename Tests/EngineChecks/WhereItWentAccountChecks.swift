import Foundation
import FinanceCore

/// Where it went for one account or card (`WhereItWentAccounts.swift`): the same count as for every account, kept to
/// one account's transactions. Made-up household and amounts.
struct WhereItWentAccountChecks {
    let base = WhereItWentChecks()
    var december: SpendingPeriod { base.december }

    func went(_ d: AppData, _ a: Account?, _ p: SpendingPeriod? = nil) -> WhereItWent {
        WhereItWent(d, period: p ?? december, comparedWith: nil, accounts: AccountFilter(a?.id))
    }

    /// The card shows what was bought on it, less its refund; chequing shows the pay and deposit in and nothing out.
    func oneAccountsFigures() {
        let d = base.household()
        let visa = went(d, base.visa), chequing = went(d, base.chequing)
        expect(visa.moneyOut.amount == 12_000 + 9_000 + 4_500 - 1_000 + 700 && visa.moneyIn.amount == 0,
               "visa \(visa.moneyOut) \(visa.moneyIn)")
        expect(chequing.moneyOut.amount == 0 && chequing.moneyIn.amount == 300_000 + 5_000,
               "chequing \(chequing.moneyOut) \(chequing.moneyIn)")
        expect(went(d, base.savings).out.isEmpty && went(d, base.savings).in.isEmpty)
    }

    /// A card paid from chequing counts once: the purchases under the card, and the payment under neither account.
    func cardPaymentCountedOnce() {
        let d = base.household()
        let all = went(d, nil).moneyOut.amount
        expect(went(d, base.visa).moneyOut.amount == all, "\(went(d, base.visa).moneyOut.amount) vs \(all)")
        let rows = went(d, nil).out
        let paid = (rows + rows.flatMap(\.children)).flatMap {
            WhereItWent.entries(d, period: december, row: $0, moneyIn: false, accounts: AccountFilter(base.chequing.id))
        }
        expect(paid.isEmpty, "\(paid.map(\.payee))")
        let payees = went(d, base.chequing).payees(d, moneyIn: false) + went(d, base.visa).payees(d, moneyIn: true)
        expect(!payees.contains { $0.name == "Card payment" }, "\(payees.map(\.name))")
    }

    /// A move from chequing to savings, scheduled or not, is spending under neither account, and neither is the money
    /// arriving in savings.
    func transfersAreNotSpending() {
        var d = base.household()
        let rule = RecurringRule(name: "To savings", direction: .transfer, amount: .fixed(10_000),
                                 schedule: Schedule(.monthly(.day(6)), start: Day(2026, 1, 6)), accountID: base.chequing.id,
                                 toAccountID: base.savings.id)
        d.rules = [rule]
        d.transactions += [
            FinanceCore.Transaction(accountID: base.chequing.id, date: Day(2026, 12, 6), payee: "To savings", amount: -10_000,
                                    categoryID: base.home.id, ruleID: rule.id, importHash: "made-up|to-savings"),
            base.tx(Day(2026, 12, 6), "To savings", 10_000, on: base.savings, transfer: true),
            base.tx(Day(2026, 12, 9), "Top-up", -3_000, on: base.chequing, transfer: true),
            base.tx(Day(2026, 12, 9), "Top-up", 3_000, on: base.savings, transfer: true),
        ]
        for a in [base.chequing, base.savings] {
            let w = went(d, a)
            expect(w.moneyOut.amount == 0, "\(a.name) out \(w.moneyOut.amount)")
            expect(w.moneyIn.amount == (a.id == base.chequing.id ? 305_000 : 0), "\(a.name) in \(w.moneyIn.amount)")
        }
        let listed = WhereItWent.accounts(d, in: [december], order: AccountGroup.allCases)
        expect(listed.map(\.name) == ["Chequing", "Visa"], "\(listed.map(\.name))")
    }

    /// A refund on a card comes off that card's category, and the list behind the row shows both.
    func refundsLowerTheAccountsTotal() {
        var d = base.household()
        d.transactions += [
            base.tx(Day(2026, 12, 10), "Shoe Shop", -6_000, base.home, on: base.chequing),
            base.tx(Day(2026, 12, 12), "Shoe Shop", 2_000, base.home, on: base.chequing),
        ]
        let w = went(d, base.chequing)
        guard let home = w.out.first(where: { $0.name == "Home" }) else { expect(false, "\(w.out.map(\.name))"); return }
        expect(home.amount == 4_000 && w.moneyOut.amount == 4_000, "\(home.amount) \(w.moneyOut.amount)")
        let list = WhereItWent.entries(d, period: december, row: home, moneyIn: false, accounts: w.accounts)
        expect(list.map(\.amount) == [2_000, -6_000], "\(list.map(\.amount))")
    }

    /// The trend behind a row follows the account: November's groceries on chequing don't show under the card.
    func trendFollowsTheAccount() {
        var d = base.household()
        d.transactions.append(base.tx(Day(2026, 11, 20), "Market", -2_500, base.groceries, on: base.chequing))
        let ids: Set<UUID> = [base.groceries.id]
        func november(_ a: AccountFilter) -> Cents? {
            CategoryTrend(d, categories: ids, endingIn: Day(2026, 12, 7), today: Day(2026, 12, 7), accounts: a)
                .months.first { $0.month == Day(2026, 11, 1) }?.spent
        }
        expect(november(.all) == 15_000 + 2_500, "\(String(describing: november(.all)))")
        expect(november(AccountFilter(base.visa.id)) == 15_000, "\(String(describing: november(AccountFilter(base.visa.id))))")
        expect(november(AccountFilter(base.chequing.id)) == 2_500, "\(String(describing: november(AccountFilter(base.chequing.id))))")
    }

    /// A chosen run of days follows the account: Dec 2 to 5 on the card is its purchases less the refund, chequing's
    /// pay on Dec 1 is outside it, and over the last 30 days and the year to date on the demo the accounts add up.
    func chosenRangeFollowsTheAccount() {
        let d = base.household()
        let days = SpendingPeriod(from: Day(2026, 12, 2), through: Day(2026, 12, 5))
        let visa = went(d, base.visa, days), chequing = went(d, base.chequing, days)
        expect(visa.moneyOut.amount == 12_000 + 9_000 + 4_500 - 1_000 && visa.moneyIn.amount == 0, "visa \(visa.moneyOut)")
        expect(chequing.moneyOut.amount == 0 && chequing.moneyIn.amount == 0, "chequing \(chequing.moneyIn)")
        expect(WhereItWent.accounts(d, in: [days], order: AccountGroup.allCases).map(\.name) == ["Visa"])
        let demo = Demo.make(today: Day(2026, 12, 7)), today = Day(2026, 12, 7)
        for p in [SpendingPeriod(from: today.adding(days: -29), through: today), SpendingPeriod(from: Day(2026, 1, 1), through: today)] {
            let all = WhereItWent(demo, period: p, comparedWith: p.moved(by: -1))
            let each = demo.accounts.map { WhereItWent(demo, period: p, comparedWith: p.moved(by: -1), accounts: AccountFilter($0.id)) }
            expect(all.moneyOut.amount > 0 && each.reduce(0) { $0 + $1.moneyOut.amount } == all.moneyOut.amount, "\(p.name) out")
            expect(each.reduce(0) { $0 + $1.moneyIn.amount } == all.moneyIn.amount, "\(p.name) in")
            expect(each.reduce(0) { $0 + ($1.moneyOut.compared ?? 0) } == all.moneyOut.compared, "\(p.name) out then")
        }
    }

    /// Money is conserved on the demo: for months and a year, with what they're set against, each account's in, out,
    /// rows and payees add up to every account's, and each account's lists add up to its rows.
    func accountsAddUpToTheWhole() {
        let d = Demo.make(today: Day(2026, 12, 7))
        for p in [SpendingPeriod(.month, containing: Day(2026, 10, 1)), december, SpendingPeriod(.year, containing: Day(2026, 6, 1))] {
            let other = p.moved(by: -1)
            let all = WhereItWent(d, period: p, comparedWith: other)
            let each = d.accounts.map { WhereItWent(d, period: p, comparedWith: other, accounts: AccountFilter($0.id)) }
            expect(each.reduce(0) { $0 + $1.moneyOut.amount } == all.moneyOut.amount, "\(p.name) out")
            expect(each.reduce(0) { $0 + $1.moneyIn.amount } == all.moneyIn.amount, "\(p.name) in")
            expect(each.reduce(0) { $0 + ($1.moneyOut.compared ?? 0) } == all.moneyOut.compared, "\(p.name) out then")
            let listed = Set(WhereItWent.accounts(d, in: [p, other], order: AccountGroup.allCases).map(\.id))
            expect(listed.count > 1 && !listed.contains { id in d.account(id)?.kind == .mortgage }, "\(p.name) \(listed.count)")
            for (a, w) in zip(d.accounts, each) {
                expect(listed.contains(a.id) || (w.out.isEmpty && w.in.isEmpty), "\(p.name) \(a.name) not listed")
                let payees = w.payees(d, moneyIn: false).reduce(0) { $0 + $1.amount }
                expect(payees == w.moneyOut.amount, "\(p.name) \(a.name) payees \(payees) vs \(w.moneyOut.amount)")
                for r in w.out {
                    let sum = WhereItWent.entries(d, period: p, row: r, moneyIn: false, accounts: w.accounts).reduce(0) { $0 + $1.amount }
                    expect(sum == -r.amount, "\(p.name) \(a.name) \(r.name): \(sum) vs \(r.amount)")
                }
            }
        }
    }
}

extension WhereItWentAccountChecks: CheckList {
    static var checks: [Check] {
        [
            ("oneAccountsFigures", { WhereItWentAccountChecks().oneAccountsFigures() }),
            ("cardPaymentCountedOnce", { WhereItWentAccountChecks().cardPaymentCountedOnce() }),
            ("transfersAreNotSpending", { WhereItWentAccountChecks().transfersAreNotSpending() }),
            ("refundsLowerTheAccountsTotal", { WhereItWentAccountChecks().refundsLowerTheAccountsTotal() }),
            ("trendFollowsTheAccount", { WhereItWentAccountChecks().trendFollowsTheAccount() }),
            ("chosenRangeFollowsTheAccount", { WhereItWentAccountChecks().chosenRangeFollowsTheAccount() }),
            ("accountsAddUpToTheWhole", { WhereItWentAccountChecks().accountsAddUpToTheWhole() }),
        ]
    }
}
