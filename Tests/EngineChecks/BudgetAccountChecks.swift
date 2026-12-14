import Foundation
import FinanceCore

/// Which account the budget's day-to-day spending comes out of in the forecast: the one you chose on the Budget, or,
/// until you choose, the app's pick (the account on the largest spending estimate the budget replaces, otherwise the
/// first chequing account). On the made-up household in `BudgetForecastChecks`, with a Visa and a savings account.
struct BudgetAccountChecks {
    let today = Day(2026, 12, 9)
    let base = BudgetForecastChecks()

    /// The household with its weekly spending estimate on the Visa.
    func household() -> (data: AppData, chequing: UUID, visa: UUID, savings: UUID, estimate: UUID) {
        var (h, estimate) = base.household()
        let visa = Account(name: "Visa", kind: .creditCard, balance: 0, balanceDate: today)
        h.data.accounts.append(visa)
        let i = h.data.rules.firstIndex { $0.id == estimate }!
        h.data.rules[i].accountID = visa.id
        return (h.data, h.chequing, visa.id, h.savings, estimate)
    }

    func account(_ d: AppData) -> UUID? {
        let p = ProjectionEngine.project(d, today: today)
        let spentFrom = Set(p.items.filter { $0.source == .budget }.map(\.accountID))
        let s = p.budgetSpending
        expect(s == nil || spentFrom == [s!.accountID], "every budget payment comes out of \(String(describing: s?.accountID))")
        expect(s?.accountID == BudgetEngine.spendingAccount(d, projection: p), "the Budget's picker shows the forecast's account")
        return s?.accountID
    }

    /// Nil, as in every file saved before the choice existed, is the app's pick: the estimate's account, or chequing.
    func nilIsTheAppsPick() {
        let (d, chequing, visa, _, estimate) = household()
        expect(d.settings.budgetAccountID == nil)
        expect(account(d) == visa, "the estimate's account")
        var none = d
        none.rules.removeAll { $0.id == estimate }
        expect(account(none) == chequing, "with no estimate, the first chequing account")
    }

    /// A chosen account is where the spending comes from, and its balance follows.
    func usesTheChosenAccount() {
        let (d, chequing, visa, savings, _) = household()
        var c = d
        c.settings.budgetAccountID = savings
        expect(account(c) == savings, "the chosen account")
        let end = today.lastOfMonth
        let p = ProjectionEngine.project(d, today: today), q = ProjectionEngine.project(c, today: today)
        let left = q.budgetSpending?.leftThisMonth ?? 0
        expect(left > 0 && (p.balance(savings, on: end) ?? 0) - (q.balance(savings, on: end) ?? 0) == left,
               "savings pays the \(left) left this month")
        expect((q.balance(visa, on: end) ?? 0) - (p.balance(visa, on: end) ?? 0) == left, "the Visa no longer does")
        // Choosing the account the app already picks changes nothing in the forecast.
        var same = d
        same.settings.budgetAccountID = visa
        func key(_ p: Projection) -> [String] { p.items.map { "\($0.date) \($0.accountID) \($0.amount) \($0.name)" } }
        expect(key(ProjectionEngine.project(same, today: today)) == key(p), "choosing today's account changes nothing")
        // Chequing works the same way.
        c.settings.budgetAccountID = chequing
        expect(account(c) == chequing)
    }

    /// Deleting or pausing the estimate moves the app's pick, but not an account you chose.
    func estimateChangesDontMoveTheChoice() {
        let (d, chequing, visa, _, estimate) = household()
        var deleted = d, paused = d
        deleted.rules.removeAll { $0.id == estimate }
        let i = paused.rules.firstIndex { $0.id == estimate }!
        paused.rules[i].isActive = false
        expect(account(deleted) == chequing && account(paused) == chequing, "the app's pick moves to chequing")
        for var c in [deleted, paused] {
            c.settings.budgetAccountID = visa
            expect(account(c) == visa, "the chosen Visa stays")
        }
    }

    /// A chosen account that's been deleted, or one spending can't come out of (an investment, a LIRA), falls back to
    /// the app's pick.
    func goneAccountFallsBack() {
        let (d, _, visa, savings, _) = household()
        var c = d
        c.settings.budgetAccountID = savings
        c.accounts.removeAll { $0.id == savings }
        expect(account(c) == visa, "back to the estimate's account")
        let tfsa = Account(name: "TFSA", kind: .investment, balance: 0, balanceDate: today)
        c.accounts.append(tfsa)
        c.settings.budgetAccountID = tfsa.id
        expect(account(c) == visa, "an investment isn't spent from day to day")
        // A locked-in savings account refuses withdrawals.
        var lira = Account(name: "LIRA", kind: .savings, balance: 100_000, balanceDate: today)
        lira.registration = .lira
        c.accounts.append(lira)
        c.settings.budgetAccountID = lira.id
        expect(account(c) == visa, "a LIRA isn't spent from day to day")
        expect(BudgetEngine.canSpendFrom(c.account(visa)!) && !BudgetEngine.canSpendFrom(tfsa) && !BudgetEngine.canSpendFrom(lira))
    }

    /// The choice is saved with the settings, and a file without it reads as nil.
    func savedWithTheSettings() {
        let (d, _, visa, _, _) = household()
        var c = d
        c.settings.budgetAccountID = visa
        let back = try? JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(c.settings))
        expect(back?.budgetAccountID == visa, "round trip")
        let old = try? JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(Settings()))
        expect(old != nil && old?.budgetAccountID == nil, "a file from before reads as nil")
    }
}

extension BudgetAccountChecks: CheckList {
    static var checks: [Check] {
        [
            ("nilIsTheAppsPick", { BudgetAccountChecks().nilIsTheAppsPick() }),
            ("usesTheChosenAccount", { BudgetAccountChecks().usesTheChosenAccount() }),
            ("estimateChangesDontMoveTheChoice", { BudgetAccountChecks().estimateChangesDontMoveTheChoice() }),
            ("goneAccountFallsBack", { BudgetAccountChecks().goneAccountFallsBack() }),
            ("savedWithTheSettings", { BudgetAccountChecks().savedWithTheSettings() }),
        ]
    }
}
