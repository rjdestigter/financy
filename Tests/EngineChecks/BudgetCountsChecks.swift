import Foundation
import FinanceCore

/// Which money the Budget counts. A category's figure, the list under it, its past months, its pot and the spending
/// with no category all have to leave out the same things: the mortgage account's own side of a payment, and money a
/// scheduled transfer moves into savings.
struct BudgetCountsChecks {
    let today = Day(2026, 12, 9)
    let nov = Day(2026, 11, 1)

    private func project(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today) }
    private func pot(_ d: AppData, _ id: UUID) -> BudgetPot? {
        BudgetEngine.pots(d, projection: project(d), month: today).first { $0.id == id }
    }
    private func node(_ b: BudgetMonth, _ id: UUID) -> BudgetNode? { b.allNodes.first { $0.id == id } }

    /// What's on the mortgage account is the other side of a payment that already counted where the money left.
    func mortgageSideIsLeftOut() {
        var h = BudgetPlanChecks().household()
        let before = h.data
        let loan = Account(name: "Mortgage", kind: .mortgage, balance: -30_000_000, balanceDate: today)
        h.data.accounts.append(loan)
        func t(_ d: Day, _ amount: Cents, _ c: UUID?) -> Transaction {
            Transaction(accountID: loan.id, date: d, payee: "Loan", amount: amount, categoryID: c)
        }
        h.data.transactions += [t(Day(2026, 8, 4), -70_000, h.insurance), t(Day(2026, 11, 4), -70_000, h.insurance),
                                t(Day(2026, 12, 4), -70_000, h.insurance), t(Day(2026, 12, 4), -20_000, nil)]
        let p = project(h.data)
        let b = BudgetEngine.month(h.data, projection: p, month: today)
        expect(node(b, h.insurance)?.ownSpent == 0, "\(String(describing: node(b, h.insurance)?.ownSpent))")
        expect(b.uncategorizedSpent == 3_000, "\(b.uncategorizedSpent)")
        for m in [nov, today] {
            expect(BudgetEngine.entries(h.data, projection: p, month: m, categories: [h.insurance]).isEmpty, "\(m)")
        }
        // Not spent from the pot, and August doesn't start it any earlier.
        expect(pot(h.data, h.insurance)?.balance == 40_000 && pot(before, h.insurance)?.balance == 40_000,
               "\(String(describing: pot(h.data, h.insurance)?.balance))")
        let past = BudgetEngine.history(h.data, categories: [h.insurance], before: today).months
        expect(past.map(\.month) == [Day(2026, 9, 1), Day(2026, 10, 1), nov] && past.allSatisfy { $0.spent == 0 }, "\(past)")
        expect(BudgetEngine.unfiled(h.data, month: today).map(\.transaction.id)
               == BudgetEngine.unfiled(before, month: today).map(\.transaction.id))
    }

    /// Money a scheduled transfer moves into savings is set aside, whatever it's filed under: one line, once it's
    /// moved or while it's still to come, and never spending.
    func savingsTransferIsSetAside() {
        var h = BudgetPlanChecks().household()
        guard let i = h.data.rules.firstIndex(where: { $0.name == "To savings" }) else { return expect(false, "no transfer") }
        h.data.rules[i].categoryID = h.insurance
        let rule = h.data.rules[i], due = Day(2026, 12, 21)
        func listed(_ d: AppData) -> [BudgetEntry] {
            BudgetEngine.entries(d, projection: project(d), month: today, categories: [h.insurance])
        }
        // Still to come.
        var b = BudgetEngine.month(h.data, projection: project(h.data), month: today)
        expect(b.savings.count == 1 && b.savings.first?.done == false && b.savingsTotal == 50_000, "\(b.savings)")
        expect(node(b, h.insurance)?.ownScheduled == 0 && listed(h.data).isEmpty, "\(listed(h.data))")

        // Moved: one line, with only the side it left recorded or with both.
        func moved(_ category: UUID?, bothSides: Bool) -> AppData {
            var d = h.data
            for (account, amount) in [(h.chequing, -50_000), (h.savings, 50_000)].prefix(bothSides ? 2 : 1) {
                d.transactions.append(Transaction(accountID: account, date: Day(2026, 12, 8), payee: "To savings", amount: amount,
                                                  categoryID: category, ruleID: rule.id, fulfills: due))
            }
            return d
        }
        for bothSides in [false, true] {
            let filed = moved(h.insurance, bothSides: bothSides)
            b = BudgetEngine.month(filed, projection: project(filed), month: today)
            expect(b.savings.count == 1 && b.savings.first?.done == true && b.savingsTotal == 50_000, "\(b.savings)")
            expect(node(b, h.insurance)?.ownSpent == 0 && node(b, h.insurance)?.ownScheduled == 0)
            expect(listed(filed).isEmpty, "\(listed(filed))")
            expect(pot(filed, h.insurance)?.balance == 40_000 && pot(filed, h.insurance)?.spentThisMonth == 0)
        }

        // With no category, it isn't spending waiting for one.
        let open = moved(nil, bothSides: true)
        b = BudgetEngine.month(open, projection: project(open), month: today)
        expect(b.uncategorizedSpent == 3_000, "\(b.uncategorizedSpent)")
        let unfiled = BudgetEngine.unfiled(open, month: today)
        expect(unfiled.count == 1 && unfiled.first?.amount == 3_000, "\(unfiled.map(\.transaction.payee))")
    }

    /// Past months, and a pot with no start of its own, go back to the first transaction there is, even one that
    /// isn't spending or is too long ago to show.
    func historyStartsAtFirstTransaction() {
        var h = BudgetPlanChecks().household()
        guard let rule = h.data.rules.first(where: { $0.name == "To savings" }) else { return expect(false, "no transfer") }
        var early = h.data
        early.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 8, 21), payee: "To savings", amount: -50_000,
                                              categoryID: h.groceries, ruleID: rule.id, fulfills: Day(2026, 8, 21)))
        let past = BudgetEngine.history(early, categories: [h.groceries], before: today).months
        expect(past.first?.month == Day(2026, 8, 1) && past.map(\.spent) == [0, 58_000, 62_000, 55_000], "\(past)")
        // August through December at $100.
        expect(pot(early, h.insurance)?.balance == 50_000, "\(String(describing: pot(early, h.insurance)?.balance))")

        // Something from before the months shown: every one of them is there, the empty ones too.
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2025, 6, 3), payee: "Corner Market", amount: -9_000,
                                               categoryID: h.groceries))
        let year = BudgetEngine.history(h.data, categories: [h.groceries], before: today).months
        expect(year.count == 12 && year.first?.month == Day(2025, 12, 1) && year.reduce(0) { $0 + $1.spent } == 175_000, "\(year)")
        // Nothing at all: no months.
        h.data.transactions = []
        expect(BudgetEngine.history(h.data, categories: [h.groceries], before: today).months.isEmpty)
    }

    /// A pot nobody funds is listed once something is spent from it, not for what comes in a later month.
    func potsStopAtTheMonth() {
        var h = BudgetPlanChecks().household()
        guard let gifts = h.data.addCategory(name: "Gifts", under: nil) else { return expect(false, "no category") }
        h.data.setKind(gifts, .irregular)
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Toy shop", amount: -6_000,
                                               categoryID: gifts))
        expect(pot(h.data, gifts)?.balance == -6_000 && pot(h.data, gifts)?.spentThisMonth == 6_000)
        let november = BudgetEngine.pots(h.data, projection: project(h.data), month: nov)
        expect(!november.contains { $0.id == gifts } && november.contains { $0.id == h.insurance }, "\(november.map(\.path))")
    }

    /// The list under a category adds up to its figure, for every category of the demo's budget.
    func entriesMatchTheRow() {
        let d = Demo.make(today: today)
        let p = project(d)
        for m in [nov, today, Day(2027, 1, 1)] {
            let nodes = BudgetEngine.month(d, projection: p, month: m).allNodes
            expect(nodes.contains { $0.ownSpent != 0 || $0.ownScheduled != 0 }, "nothing to compare in \(m)")
            for n in nodes {
                let listed = BudgetEngine.entries(d, projection: p, month: m, categories: [n.id])
                let spent = listed.filter { !$0.isScheduled }.reduce(0) { $0 + $1.spent }
                let scheduled = listed.filter(\.isScheduled).reduce(0) { $0 + $1.spent }
                expect(spent == n.ownSpent && scheduled == n.ownScheduled,
                       "\(m) \(n.category.name): listed \(spent) and \(scheduled), not \(n.ownSpent) and \(n.ownScheduled)")
            }
        }
    }
}
