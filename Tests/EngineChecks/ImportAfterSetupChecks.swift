import Foundation
import FinanceCore

/// Bank files added after setup: dropped on the window, chosen on Import, or left in the Inbox folder. Each goes
/// through `importStatement`, as `Store.importFile` sends it. Every payee and amount here is made up.
struct ImportAfterSetupChecks {
    let today = Day(2026, 12, 7)

    /// A household set up from a chequing account's QFX and a Visa's OFX: neither keeps a CSV layout.
    func household() -> AppData {
        var empty = Seed.blank(today: today)
        empty.accounts = []
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.qfx", text: StatementChecks().chequingQFX),
                       SetupDraft.Drop(fileName: "visa.ofx", text: StatementChecks().cardOFX)]
        return SetupDraft.finish(draft.build(on: empty, today: today), keeping: [], starter: [])
    }

    /// A chequing account at another bank, whose download has headings no ready-made reader knows.
    let otherBank = """
    Date,Description,Withdrawals,Deposits,Balance
    2026-11-13,PAYROLL NORTHWIND,,2480.12,3480.12
    2026-12-01,RENT MAPLE COURT,1650.00,,1830.12
    2026-12-02,TFR-TO 9990001,200.00,,1630.12
    2026-12-04,STREAMING CO,16.99,,1613.13
    """

    func amounts(_ data: AppData, _ account: UUID?) -> [Cents] {
        data.transactions.filter { $0.accountID == account }.sorted { ($0.date, $0.amount) < ($1.date, $1.amount) }.map(\.amount)
    }

    /// #199: a CSV setup would read is read after setup the same way, by working out its columns. It makes an
    /// account of its own, which keeps the layout, so the bank's next file reads without guessing and goes there.
    func unknownHeadingsAfterSetup() throws {
        var data = household()
        let before = data.accounts.map(\.id)
        expect(before.count == 2 && data.accounts.allSatisfy { $0.csvMapping == nil }, "\(data.accounts.map(\.name))")

        let taken = try data.importStatement(otherBank, fileName: "other-bank.csv", today: today)
        expect(taken.format == "CSV" && taken.made == ["New account"] && taken.into.isEmpty, "\(taken.format) \(taken.made) \(taken.into)")
        expect(taken.outcome.record.added == 4 && taken.outcome.unknownAccounts.isEmpty, "\(taken.outcome.record)")
        guard let made = data.accounts.first(where: { !before.contains($0.id) }) else { expect(false, "no account made"); return }
        // Pay +$2,480.12, rent −$1,650.00, transfer −$200.00, streaming −$16.99, and the file's last balance.
        expect(amounts(data, made.id) == [248_012, -165_000, -20_000, -1_699], "\(amounts(data, made.id))")
        expect(made.kind == .chequing && made.balance == 161_313 && made.balanceDate == Day(2026, 12, 4), "\(made.kind) \(made.balance) \(made.balanceDate)")
        expect(made.csvMapping == CSVMapping.guess(otherBank)?.mapping, "the layout is kept")

        // The next download reads by that layout, into that account.
        let next = "Date,Description,Withdrawals,Deposits,Balance\n2026-12-05,COFFEE SHOP,4.50,,1608.63\n2026-12-06,BOOK NOOK,18.40,,1590.23\n"
        let more = try data.importStatement(next, fileName: "other-bank (1).csv", today: today)
        expect(more.made.isEmpty && more.into == ["New account"] && more.outcome.record.added == 2, "\(more.made) \(more.into)")
        expect(data.accounts.count == 3 && data.account(made.id)?.balance == 159_023, "\(data.accounts.map(\.name))")
    }

    /// #199: a CSV whose layout can't be worked out for certain is refused with setup's words, and nothing in the
    /// household changes. Every amount here is positive, so which way they go is a guess.
    func unsureLayoutIsRefused() throws {
        var data = household()
        let unsure = "Date,Description,Amount\n2026-12-01,RENT MAPLE COURT,1650.00\n2026-12-02,COFFEE SHOP,4.50\n2026-12-03,PAYROLL NORTHWIND,2480.12\n"
        let before = data
        var said = ""
        do { _ = try data.importStatement(unsure, fileName: "download.csv", today: today) } catch { said = error.localizedDescription }
        expect(said == "Financy can't be sure which amounts are money in and which are money out, so it hasn't read this file. "
               + "If your bank offers an OFX or QFX download, that one reads without guessing.", said)
        expect(data.accounts == before.accounts && data.transactions == before.transactions, "nothing changes")
    }

    /// #199: when the file doesn't say what kind of account it's for, its name may. A savings download fills the
    /// household's one empty Savings account, which keeps the layout.
    func fileNameSaysTheKind() throws {
        var data = household()
        let savings = Account(name: "Savings", kind: .savings, balance: 0, balanceDate: today)
        data.accounts.append(savings)
        let text = "Date,Description,Withdrawals,Deposits,Balance\n2026-11-30,INTEREST,,4.10,8204.10\n2026-12-02,TFR-FROM 1112223,,200.00,8404.10\n"
        let taken = try data.importStatement(text, fileName: "savings.csv", today: today)
        expect(taken.made.isEmpty && taken.into == ["Savings"] && taken.outcome.record.added == 2, "\(taken.made) \(taken.into)")
        expect(amounts(data, savings.id) == [410, 20_000] && data.account(savings.id)?.balance == 840_410, "\(amounts(data, savings.id))")
        expect(data.account(savings.id)?.csvMapping == CSVMapping.guess(text)?.mapping, "the layout is kept")

        // With no empty one, it's an account of its own, named for its kind.
        var other = household()
        let made = try other.importStatement(text, fileName: "savings.csv", today: today)
        expect(made.made == ["Savings"] && other.accounts.last?.kind == .savings, "\(made.made)")
    }
}
