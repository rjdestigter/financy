import Foundation
import FinanceCore

/// A CSV with one column of amounts that are mostly positive could be a savings account's deposits or a card's
/// charges. Its running balance settles which when its rows go to an account that's here and isn't a debt; otherwise
/// the import asks, and never guesses. Every payee, number and amount is made up.
struct MostlyDepositsChecks {
    let today = Day(2026, 12, 7)

    /// A household that has a savings account ending 4441 and a card ending 9876, both already set up.
    func household() -> (AppData, savings: Account, card: Account) {
        var d = ImportAfterSetupChecks().household()
        let savings = Account(name: "Savings", kind: .savings, balance: 100_000, balanceDate: Day(2026, 11, 1), importKey: "4441")
        let card = Account(name: "Visa", kind: .creditCard, balance: -50_000, balanceDate: Day(2026, 11, 1), importKey: "9876")
        d.accounts += [savings, card]
        return (d, savings, card)
    }

    /// Three deposits and one withdrawal, with the balance or without it.
    func savingsFile(balance: Bool) -> String {
        let rows = [("2026-11-02", "DEPOSIT PAYROLL", "500.00", "1500.00"), ("2026-11-09", "TRANSFER IN", "500.00", "2000.00"),
                    ("2026-11-16", "ATM WITHDRAWAL", "-100.00", "1900.00"), ("2026-11-23", "INTEREST", "2.10", "1902.10")]
        let head = balance ? "Date,Description,Amount,Balance,Account" : "Date,Description,Amount,Account"
        return ([head] + rows.map { r in [r.0, r.1, r.2] + (balance ? [r.3] : []) + ["000-4441"] }.map { $0.joined(separator: ",") })
            .joined(separator: "\n") + "\n"
    }

    func amounts(_ d: AppData, _ a: Account) -> [Cents] { d.transactions.filter { $0.accountID == a.id }.map(\.amount).sorted() }

    /// Going to Savings with its balance: the balance rises with the positive amounts, so they're money in. No question.
    func balanceSettlesTheSign() throws {
        var (d, savings, _) = household()
        let taken = try d.importStatement(savingsFile(balance: true), fileName: "savings.csv", today: today)
        expect(taken.into == ["Savings"], "\(taken.into)")
        expect(amounts(d, savings) == [-10_000, 210, 50_000, 50_000], "\(amounts(d, savings))")
    }

    /// Without the balance, the import asks, and nothing changes until it's answered. Each answer reads the amounts
    /// that way.
    func withoutABalanceItAsks() throws {
        let (d, savings, _) = household()
        var asked = d
        do { _ = try asked.importStatement(savingsFile(balance: false), fileName: "savings.csv", today: today); expect(false, "read") }
        catch ImportError.whichWayIn {} catch { expect(false, "\(error)") }
        expect(asked.transactions == d.transactions && asked.accounts == d.accounts, "nothing changes")
        for (answer, want) in [(true, [-10_000, 210, 50_000, 50_000]), (false, [-50_000, -50_000, -210, 10_000])] {
            var answered = d
            _ = try answered.importStatement(savingsFile(balance: false), fileName: "savings.csv", today: today, positiveIsMoneyIn: answer)
            expect(amounts(answered, savings) == want, "\(answer): \(amounts(answered, savings))")
        }
    }

    /// A card's file is mostly charges, written positive, and its balance rises with them too: for a debt that says
    /// nothing, so the import asks rather than filing every row backwards. Answered, charges are money out.
    func cardFileIsNotSettledByItsBalance() throws {
        let (d, _, card) = household()
        let text = """
        Date,Description,Amount,Balance,Account
        2026-11-02,CORNER GROCER,80.00,580.00,****9876
        2026-11-05,FUEL STOP,60.00,640.00,****9876
        2026-11-10,PAYMENT THANK YOU,-500.00,140.00,****9876

        """
        var asked = d
        do { _ = try asked.importStatement(text, fileName: "visa.csv", today: today); expect(false, "read") }
        catch ImportError.whichWayIn {} catch { expect(false, "\(error)") }
        var answered = d
        _ = try answered.importStatement(text, fileName: "visa.csv", today: today, positiveIsMoneyIn: false)
        expect(amounts(answered, card) == [-8_000, -6_000, 50_000], "\(amounts(answered, card))")
    }

    /// Two equal amounts on one day whose balance falls: read oldest first they're withdrawals, newest first deposits.
    /// The balance fits both, so it settles nothing, and the import asks. The answer then says how the balance runs.
    func balanceThatFitsBothWaysAsks() throws {
        let (d, savings, _) = household()
        let text = """
        Date,Description,Amount,Balance,Account
        2026-11-02,TRANSFER,500.00,900.00,000-4441
        2026-11-02,TRANSFER,500.00,400.00,000-4441

        """
        var asked = d
        do { _ = try asked.importStatement(text, fileName: "savings.csv", today: today); expect(false, "read") }
        catch ImportError.whichWayIn {} catch { expect(false, "\(error)") }
        // Answered "money out": two withdrawals, oldest first, leaving Savings at $400.
        var answered = d
        _ = try answered.importStatement(text, fileName: "savings.csv", today: today, positiveIsMoneyIn: false)
        expect(amounts(answered, savings) == [-50_000, -50_000], "\(amounts(answered, savings))")
        expect(answered.account(savings.id)?.balance == 40_000, "\(String(describing: answered.account(savings.id)?.balance))")
    }

    /// Savings' file, read by its balance, keeps its layout with Savings. The Visa's file, laid out the same way,
    /// isn't read with it: it's still asked about, and answered, its charges are money out.
    func savingsLayoutStaysWithSavings() throws {
        var (d, savings, card) = household()
        _ = try d.importStatement(savingsFile(balance: true), fileName: "savings.csv", today: today)
        expect(d.account(savings.id)?.csvMapping?.amountFlipped == false, "kept with Savings")
        let visa = savingsFile(balance: true).replacingOccurrences(of: "000-4441", with: "****9876")
            .replacingOccurrences(of: "DEPOSIT PAYROLL", with: "CORNER GROCER")
        var asked = d
        do { _ = try asked.importStatement(visa, fileName: "visa.csv", today: today); expect(false, "read") }
        catch ImportError.whichWayIn {} catch { expect(false, "\(error)") }
        _ = try d.importStatement(visa, fileName: "visa.csv", today: today, positiveIsMoneyIn: false)
        expect(amounts(d, card) == [-50_000, -50_000, -210, 10_000], "\(amounts(d, card))")
        expect(d.account(card.id)?.csvMapping?.amountFlipped == true, "the Visa keeps its own")
    }

    /// In setup, where no account is here yet to settle it, the file asks too: nothing is read from it until it's
    /// answered, and each answer reads every amount that way, the two answers' totals each other's opposite.
    func setupAsks() {
        let base = SetupChecks().base()
        for balance in [false, true] {
            var draft = SetupDraft()
            draft.drops = [SetupDraft.Drop(fileName: "savings.csv", text: savingsFile(balance: balance))]
            let asked = draft.build(on: base, today: today)
            expect(asked.files.map(\.asksWhichWayIn) == [true] && asked.files[0].problem != nil, "\(balance): \(asked.files)")
            expect(asked.accounts.isEmpty && asked.data.transactions.isEmpty, "\(balance): nothing read before the answer")
            var totals: [Cents] = []
            for (answer, want) in [(true, [-10_000, 210, 50_000, 50_000]), (false, [-50_000, -50_000, -210, 10_000])] {
                draft.drops[0].positiveIsMoneyIn = answer
                let built = draft.build(on: base, today: today)
                guard let made = built.accounts.first, let account = built.data.account(made.id) else {
                    expect(false, "\(balance), \(answer): no account \(built.files)"); continue
                }
                expect(built.files.map(\.asksWhichWayIn) == [false] && built.files[0].problem == nil,
                       "\(balance), \(answer): \(built.files)")
                expect(amounts(built.data, account) == want, "\(balance), \(answer): \(amounts(built.data, account))")
                totals.append(amounts(built.data, account).reduce(0, +))
                if balance { expect(made.hasBalance && account.balance == (answer ? 190_210 : -190_210), "\(answer): \(account.balance)") }
            }
            expect(totals.count == 2 && totals[0] == -totals[1], "\(balance): \(totals)")
        }
    }

    /// Setup settles a file by its balance only for an account whose kind is known. One made from an earlier file
    /// as a chequing account only by guess says nothing, so the next file for it asks.
    func setupAsksForAGuessedKind() {
        let first = """
        Date,Description,Debit,Credit,Balance,Account
        2026-10-05,DEPOSIT,,100.00,1000.00,000-4441

        """
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "download.csv", text: first),
                       SetupDraft.Drop(fileName: "more.csv", text: savingsFile(balance: true))]
        let built = draft.build(on: SetupChecks().base(), today: today)
        expect(built.accounts.count == 1 && built.accounts[0].kind == .chequing && !built.accounts[0].kindKnown, "\(built.accounts)")
        expect(built.files.map(\.asksWhichWayIn) == [false, true], "\(built.files.map { $0.problem ?? "read" })")
        expect(built.data.transactions.count == 1, "only the first file read: \(built.data.transactions.count)")
    }

    /// Answered "money out" in setup, then made a savings account: the two withdrawals, oldest first, leave it at
    /// $400.00, as they do for a savings account that's already here.
    func setupKindSettlesTheBalance() {
        let text = """
        Date,Description,Amount,Balance,Account
        2026-11-02,TRANSFER,500.00,900.00,000-4441
        2026-11-02,TRANSFER,500.00,400.00,000-4441

        """
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "savings.csv", text: text, positiveIsMoneyIn: false)]
        let base = SetupChecks().base()
        guard let made = draft.build(on: base, today: today).accounts.first else { return expect(false, "an account") }
        draft.edits[made.key] = SetupDraft.Edit(kind: .savings)
        let built = draft.build(on: base, today: today)
        guard let account = built.data.account(made.id) else { return expect(false, "the same account") }
        expect(account.kind == .savings && amounts(built.data, account) == [-50_000, -50_000], "\(amounts(built.data, account))")
        expect(account.balance == 40_000, "\(account.balance)")
    }

    /// A file with rows for the Visa that's here and for a new savings account: the savings account's kind says
    /// nothing of the Visa's rows, so it asks, and nothing is read until it's answered.
    func setupAsksForAFileOfTwoAccounts() {
        var base = SetupChecks().base()
        base.accounts = [Account(name: "Visa", kind: .creditCard, balance: -50_000, balanceDate: Day(2026, 11, 1), importKey: "9876")]
        let text = savingsFile(balance: true) + "2026-11-24,COFFEE,4.50,54.50,9876\n"
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "both.csv", text: text, positiveIsMoneyIn: true)]
        guard let made = draft.build(on: base, today: today).accounts.first else { return expect(false, "an account") }
        draft.edits[made.key] = SetupDraft.Edit(kind: .savings)
        draft.drops[0].positiveIsMoneyIn = nil
        let built = draft.build(on: base, today: today)
        expect(built.files.map(\.asksWhichWayIn) == [true], "\(built.files.map { $0.problem ?? "read" })")
        expect(built.data.transactions.isEmpty, "nothing read: \(built.data.transactions.map(\.amount))")
    }
}

extension MostlyDepositsChecks: CheckList {
    static var checks: [Check] {
        [
            ("balanceSettlesTheSign", { try MostlyDepositsChecks().balanceSettlesTheSign() }),
            ("withoutABalanceItAsks", { try MostlyDepositsChecks().withoutABalanceItAsks() }),
            ("cardFileIsNotSettledByItsBalance", { try MostlyDepositsChecks().cardFileIsNotSettledByItsBalance() }),
            ("balanceThatFitsBothWaysAsks", { try MostlyDepositsChecks().balanceThatFitsBothWaysAsks() }),
            ("savingsLayoutStaysWithSavings", { try MostlyDepositsChecks().savingsLayoutStaysWithSavings() }),
            ("setupAsks", { MostlyDepositsChecks().setupAsks() }),
            ("setupAsksForAGuessedKind", { MostlyDepositsChecks().setupAsksForAGuessedKind() }),
            ("setupKindSettlesTheBalance", { MostlyDepositsChecks().setupKindSettlesTheBalance() }),
            ("setupAsksForAFileOfTwoAccounts", { MostlyDepositsChecks().setupAsksForAFileOfTwoAccounts() }),
        ]
    }
}
