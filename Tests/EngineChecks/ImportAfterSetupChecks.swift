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

    /// A household set up from `otherBank`'s file alone: one chequing account, which keeps its layout.
    func setUpFromCSV() -> (data: AppData, chequing: UUID) {
        var empty = Seed.blank(today: today)
        empty.accounts = []
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: otherBank)]
        var data = SetupDraft.finish(draft.build(on: empty, today: today), keeping: [], starter: [])
        // Setup calls an account from a file that doesn't name it "New account"; the person names it.
        data.accounts[0].name = "Chequing"
        return (data, data.accounts[0].id)
    }

    let savingsFile = "Date,Description,Withdrawals,Deposits,Balance\n2026-11-30,INTEREST,,4.10,8204.10\n2026-12-02,TFR-FROM 1112223,,200.00,8404.10\n"

    /// #200: the same bank's savings download, with the same headings and covering the same days as Chequing but
    /// sharing none of its rows, is an account of its own, as setup takes it. Chequing keeps its rows and balance.
    func secondAccountWithTheSameHeadings() throws {
        var (data, chequing) = setUpFromCSV()
        expect(data.accounts.count == 1 && data.accounts[0].csvMapping != nil && data.accounts[0].balance == 161_313, "\(data.accounts.map(\.name))")
        let taken = try data.importStatement(savingsFile, fileName: "savings.csv", today: today)
        expect(taken.format == "CSV" && taken.made == ["Savings"] && taken.into.isEmpty && taken.outcome.record.added == 2, "\(taken.made) \(taken.into)")
        guard let savings = data.accounts.first(where: { $0.id != chequing }) else { expect(false, "no account made"); return }
        expect(savings.kind == .savings && amounts(data, savings.id) == [410, 20_000] && savings.balance == 840_410, "\(amounts(data, savings.id))")
        expect(savings.csvMapping != nil, "it keeps the layout too")
        expect(amounts(data, chequing) == [248_012, -165_000, -20_000, -1_699] && data.account(chequing)?.balance == 161_313,
               "Chequing is as it was: \(amounts(data, chequing))")

        // Each account's next file goes to its own account: it carries on from that account's balance.
        let nextSavings = "Date,Description,Withdrawals,Deposits,Balance\n2026-12-05,INTEREST BONUS,,1.00,8405.10\n"
        let more = try data.importStatement(nextSavings, fileName: "savings (1).csv", today: today)
        expect(more.into == ["Savings"] && more.made.isEmpty, "\(more.into) \(more.made)")
        let nextChequing = "Date,Description,Withdrawals,Deposits,Balance\n2026-12-05,COFFEE SHOP,4.50,,1608.63\n"
        let back = try data.importStatement(nextChequing, fileName: "chequing (1).csv", today: today)
        expect(back.into == ["Chequing"] && back.made.isEmpty && data.accounts.count == 2, "\(back.into) \(back.made)")
    }

    /// #200: with an empty Savings account already here, the savings download fills it.
    func secondAccountFillsAnEmptyOne() throws {
        var (data, chequing) = setUpFromCSV()
        let savings = Account(name: "Savings", kind: .savings, balance: 0, balanceDate: today)
        data.accounts.append(savings)
        let taken = try data.importStatement(savingsFile, fileName: "savings.csv", today: today)
        expect(taken.made.isEmpty && taken.into == ["Savings"], "\(taken.made) \(taken.into)")
        expect(amounts(data, savings.id) == [410, 20_000] && amounts(data, chequing).count == 4, "\(amounts(data, savings.id))")
    }

    /// #200: the next file of the account that keeps the layout still goes there, with the account named. One that
    /// shares rows with it is more of it; so is one that only covers later days, as setup takes it.
    func moreOfTheSameAccount() throws {
        var (data, chequing) = setUpFromCSV()
        let overlapping = otherBank + "\n2026-12-05,COFFEE SHOP,4.50,,1608.63"
        let taken = try data.importStatement(overlapping, fileName: "chequing (1).csv", today: today)
        expect(taken.into == ["Chequing"] && taken.made.isEmpty && taken.outcome.record.added == 1 && taken.outcome.record.duplicates == 4,
               "\(taken.into) \(taken.outcome.record)")
        expect(data.account(chequing)?.balance == 160_863)
    }

    /// Two accounts keep the same layout and a file shares nothing with either: it could be either, or a third
    /// account. Setup would make it a third; after setup it's refused, naming both, as it was.
    func laidOutLikeTwoAccounts() throws {
        var (data, _) = setUpFromCSV()
        _ = try data.importStatement(savingsFile, fileName: "savings.csv", today: today)
        let before = data
        let third = "Date,Description,Withdrawals,Deposits,Balance\n2026-12-01,TFSA CONTRIBUTION,,500.00,500.00\n2026-12-03,TFSA INTEREST,,0.50,500.50\n"
        var said = ""
        do { _ = try data.importStatement(third, fileName: "download.csv", today: today) } catch { said = error.localizedDescription }
        expect(said.contains("Chequing") && said.contains("Savings"), said)
        expect(data.accounts == before.accounts && data.transactions == before.transactions, "nothing changes")
    }

    /// #236: a savings download starting the day after Chequing's last row, its opening balance $8,404.10 where
    /// Chequing's is $1,613.13, doesn't carry on from Chequing, so it's an account of its own. Chequing keeps its
    /// rows and balance, and the new account has both rows and the file's last balance, $8,608.20.
    func laterFileWithAnotherBalance() throws {
        var (data, chequing) = setUpFromCSV()
        let before = amounts(data, chequing)
        let taken = try data.importStatement(laterSavings, fileName: "savings.csv", today: today)
        expect(taken.made == ["Savings"] && taken.into.isEmpty && taken.outcome.record.added == 2, "\(taken.into) \(taken.made)")
        guard let savings = data.accounts.first(where: { $0.id != chequing }) else { expect(false, "no account made"); return }
        expect(amounts(data, savings.id) == [410, 20_000] && savings.balance == 860_820 && savings.balanceDate == Day(2026, 12, 6),
               "\(amounts(data, savings.id)) \(savings.balance)")
        expect(amounts(data, chequing) == before && data.account(chequing)?.balance == 161_313, "\(amounts(data, chequing))")
    }

    /// #236, invariant: whichever account a later file goes to, every row in it lands exactly once, and no account
    /// it doesn't go to changes. Run for a balance that carries on, one that doesn't, and one after a long gap.
    func laterFileRowsLandOnce() throws {
        let files = [laterSavings, "Date,Description,Withdrawals,Deposits,Balance\n2026-12-05,COFFEE SHOP,4.50,,1608.63\n", gapFile]
        for file in files {
            var (data, chequing) = setUpFromCSV()
            let before = data.transactions
            let taken = try data.importStatement(file, fileName: "download.csv", today: today)
            let added = data.transactions.filter { t in !before.contains { $0.id == t.id } }
            let fileTotal = (try CSVMapping.guess(file)?.mapping.rows(from: file) ?? []).reduce(0) { $0 + $1.amount }
            expect(added.count == taken.outcome.record.added && added.reduce(0) { $0 + $1.amount } == fileTotal, "\(added.map(\.amount))")
            expect(Set(added.map(\.accountID)).count == 1, "one account takes the whole file")
            if added.first?.accountID != chequing {
                expect(data.transactions.filter { $0.accountID == chequing } == before, "Chequing is untouched")
            }
        }
    }

    /// #236: a file starting more than `carriesOnWithin` days after Chequing's last row may be Chequing with a
    /// stretch not downloaded in between, so a balance that doesn't carry on counts for nothing: it's still more
    /// of Chequing, the only account it could be, as before.
    func laterFileAfterAGapIsStillMoreOfIt() throws {
        var (data, chequing) = setUpFromCSV()
        let taken = try data.importStatement(gapFile, fileName: "chequing (1).csv", today: Day(2027, 1, 20))
        expect(taken.into == ["Chequing"] && taken.made.isEmpty && taken.outcome.record.added == 2, "\(taken.into) \(taken.made)")
        expect(data.account(chequing)?.balance == 152_300, "\(String(describing: data.account(chequing)?.balance))")

        // On the boundary: starting `carriesOnWithin` days after the last row, 4 Dec, it's an account of its own;
        // a day later, it's more of Chequing.
        for (start, apart) in [(Day(2026, 12, 11), true), (Day(2026, 12, 12), false)] {
            var (data, chequing) = setUpFromCSV()
            let file = "Date,Description,Withdrawals,Deposits,Balance\n\(start),INTEREST,,4.10,8408.20\n"
            let taken = try data.importStatement(file, fileName: "download.csv", today: Day(2026, 12, 14))
            expect((taken.made.count == 1) == apart && (taken.into == ["Chequing"]) == !apart, "\(start): \(taken.made) \(taken.into)")
            expect(data.account(chequing)?.balance == (apart ? 161_313 : 840_820), "\(start)")
        }
    }

    /// #236: setup gives the later savings download the same answer, an account of its own, which the person can
    /// still turn round.
    func laterFileWithAnotherBalanceAtSetup() {
        var empty = Seed.blank(today: today)
        empty.accounts = []
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: otherBank),
                       SetupDraft.Drop(fileName: "savings.csv", text: laterSavings)]
        let built = draft.build(on: empty, today: today)
        let savings = built.files.last
        expect(savings?.apart == true && built.data.accounts.count == 2,
               "\(String(describing: savings?.apart)) \(built.data.accounts.map(\.name))")
    }

    /// The same bank's savings download, starting the day after Chequing's last row with a balance of its own.
    let laterSavings = "Date,Description,Withdrawals,Deposits,Balance\n"
        + "2026-12-05,INTEREST,,4.10,8408.20\n2026-12-06,TFR-FROM 1112223,,200.00,8608.20\n"
    /// Chequing's download for mid-January, 38 days after its last row: December's file was never added.
    let gapFile = "Date,Description,Withdrawals,Deposits,Balance\n"
        + "2027-01-11,COFFEE SHOP,4.50,,1540.50\n2027-01-12,BOOK NOOK,17.50,,1523.00\n"

    /// Two accounts keep the same layout and both already have the same fee, which has no balance. A file with that
    /// fee and new rows is as much more of one as of the other, so it's refused, naming both, rather than read into
    /// whichever comes first.
    func tiedAccountsAreRefused() throws {
        var data = Seed.blank(today: today)
        let mapping = CSVMapping.guess(otherBank)?.mapping
        var chequing = Account(name: "Chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 11, 1))
        var savings = Account(name: "Savings", kind: .savings, balance: 0, balanceDate: Day(2026, 11, 1))
        chequing.csvMapping = mapping
        savings.csvMapping = mapping
        data.accounts = [chequing, savings]
        let fee = "Date,Description,Withdrawals,Deposits,Balance\n2026-12-03,MONTHLY FEE,4.00,,\n"
        for account in [chequing, savings] {
            let rows = (try mapping?.rows(from: fee) ?? []).map { var row = $0; row.accountID = account.id; return row }
            _ = Importer.apply(rows, fileName: "fee.csv", to: &data, today: today)
        }
        let before = data
        var said = ""
        do { _ = try data.importStatement(fee + "2026-12-05,COFFEE SHOP,4.50,,\n", fileName: "download.csv", today: today) } catch { said = error.localizedDescription }
        expect(said.contains("Chequing") && said.contains("Savings"), said)
        expect(data.transactions == before.transactions, "nothing changes")
    }
}

extension ImportAfterSetupChecks: CheckList {
    static var checks: [Check] {
        [
            ("unknownHeadingsAfterSetup", { try ImportAfterSetupChecks().unknownHeadingsAfterSetup() }),
            ("unsureLayoutIsRefused", { try ImportAfterSetupChecks().unsureLayoutIsRefused() }),
            ("fileNameSaysTheKind", { try ImportAfterSetupChecks().fileNameSaysTheKind() }),
            ("secondAccountWithTheSameHeadings", { try ImportAfterSetupChecks().secondAccountWithTheSameHeadings() }),
            ("secondAccountFillsAnEmptyOne", { try ImportAfterSetupChecks().secondAccountFillsAnEmptyOne() }),
            ("moreOfTheSameAccount", { try ImportAfterSetupChecks().moreOfTheSameAccount() }),
            ("laidOutLikeTwoAccounts", { try ImportAfterSetupChecks().laidOutLikeTwoAccounts() }),
            ("laterFileWithAnotherBalance", { try ImportAfterSetupChecks().laterFileWithAnotherBalance() }),
            ("laterFileRowsLandOnce", { try ImportAfterSetupChecks().laterFileRowsLandOnce() }),
            ("laterFileAfterAGapIsStillMoreOfIt", { try ImportAfterSetupChecks().laterFileAfterAGapIsStillMoreOfIt() }),
            ("laterFileWithAnotherBalanceAtSetup", { ImportAfterSetupChecks().laterFileWithAnotherBalanceAtSetup() }),
            ("tiedAccountsAreRefused", { try ImportAfterSetupChecks().tiedAccountsAreRefused() }),
        ]
    }
}
