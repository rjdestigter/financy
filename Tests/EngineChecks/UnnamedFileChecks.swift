import FinanceCore
import Foundation

/// Bank files with no headings that don't say which account they're for, added on Import.
struct UnnamedFileChecks {
    let today = Day(2026, 12, 7)
    let chequing = "2026-12-04,COFFEE SHOP,4.50,\n2026-12-01,PAYROLL NORTHWIND,,2480.12\n2026-11-28,RENT MAPLE COURT,1650.00,\n"
    let savings = "2026-12-03,INTEREST PAID,,3.10\n2026-11-30,TRANSFER IN,,200.00\n"

    /// What the app does with a bank file dropped on Import (`Store.importFile`).
    @discardableResult
    func importFile(_ text: String, _ name: String, into d: inout AppData) throws -> ImportRecord {
        try d.importStatement(text, fileName: name, today: today).outcome.record
    }

    /// A household as the setup leaves it after these files.
    func afterSetup(_ files: [String]) -> AppData {
        var empty = Seed.blank(today: today)
        empty.accounts = []
        var draft = SetupDraft()
        draft.drops = files.enumerated().map { SetupDraft.Drop(fileName: "\($0.offset).csv", text: $0.element) }
        return SetupDraft.finish(draft.build(on: empty, today: today), keeping: [], starter: [])
    }

    func counts(_ d: AppData) -> [Int] { d.accounts.map { a in d.transactions.filter { $0.accountID == a.id }.count } }
    func list(_ d: AppData) -> String { "\(zip(d.accounts, counts(d)).map { "\($0.name) (\($0.importKey ?? "no key")): \($1)" })" }

    /// A newer download of the account setup was done with goes into that account.
    func newerDownloadAfterSetup() throws {
        var d = afterSetup([chequing])
        let record = try importFile("2026-12-06,BOOK NOOK,18.40,\n" + chequing, "chequing (1).csv", into: &d)
        let rent = d.transactions.filter { $0.payee.localizedCaseInsensitiveContains("rent") }.count
        expect(d.accounts.count == 1 && d.transactions.count == 4 && record.added == 1 && record.duplicates == 3,
               "accounts \(list(d)), added \(record.added), already here \(record.duplicates), rent entered \(rent) times")
    }

    /// Two accounts' downloads don't run together into one, and each one's next download finds it.
    func twoAccountsStayApart() throws {
        var d = Seed.blank(today: today)
        try importFile(chequing, "chequing.csv", into: &d)
        try importFile(savings, "savings.csv", into: &d)
        expect(counts(d) == [3, 2] && d.accounts.allSatisfy { $0.importKey == nil }, list(d))
        let more = try importFile("2026-12-06,INTEREST PAID,,0.40\n" + savings, "savings (1).csv", into: &d)
        expect(counts(d) == [3, 3] && more.added == 1 && more.duplicates == 2, list(d))
        try importFile("2026-12-06,BOOK NOOK,18.40,\n" + chequing, "chequing (1).csv", into: &d)
        expect(counts(d) == [4, 3], list(d))
    }

    /// A download with no days in common with the one before is more of the same account when that's the only one
    /// it could be. With two it could be, it's refused, and neither gets it.
    func noDaysInCommon() throws {
        let november = "2026-11-20,PAYROLL NORTHWIND,,2480.12\n2026-11-03,CORNER GROCER,54.20,\n"
        var one = afterSetup([chequing])
        // What the app recorded itself doesn't count as a day the bank's file covered.
        one.transactions.append(Transaction(accountID: one.accounts[0].id, date: Day(2026, 11, 10), payee: "Gym", amount: -4_000))
        try importFile(november, "november.csv", into: &one)
        expect(counts(one) == [6], list(one))

        var two = afterSetup([chequing, savings])
        two.accounts[0].name = "Everyday"; two.accounts[1].name = "Rainy day"
        var said = ""
        do { try importFile(november, "november.csv", into: &two) } catch { said = error.localizedDescription }
        expect(said.contains("Everyday or Rainy day") && counts(two) == [3, 2], "\(said) \(list(two))")
        // Covering days the first has, with nothing in common, it can only be the second's.
        try importFile("2026-12-04,INTEREST PAID,,0.40\n", "savings (1).csv", into: &two)
        expect(counts(two) == [3, 3], list(two))
    }

    /// Beside an account with an import key: a newer download still finds its account, and one that's nobody's is
    /// left for Settings, as any other statement is.
    func besideANamedAccount() throws {
        var d = afterSetup([chequing, "2026-12-04,HARDWARE STORE,30.00,,4500********5560\n"])
        expect(d.accounts.map(\.importKey) == [nil, "5560"], list(d))
        let record = try importFile("2026-12-06,BOOK NOOK,18.40,\n" + chequing, "chequing (1).csv", into: &d)
        expect(counts(d) == [4, 1] && record.added == 1 && record.duplicates == 3, list(d))
        let other = try importFile(savings, "savings.csv", into: &d)
        expect(counts(d) == [4, 1] && other.added == 0 && other.problem != nil, list(d))

        // Told so, the person makes the account and gives it the name the app had for the file. It gets its own
        // files, and the first account's still go to the first.
        d.accounts.append(Account(name: "Savings", kind: .savings, balance: 0, balanceDate: today, importKey: "Bank download"))
        try importFile(savings, "savings.csv", into: &d)
        try importFile("2026-12-07,CORNER GROCER,54.20,\n2026-12-06,BOOK NOOK,18.40,\n" + chequing, "chequing (2).csv", into: &d)
        expect(counts(d) == [5, 1, 2], list(d))
    }

    /// An account with the reader's stand-in as its import key, typed in or kept by an older version, still gets
    /// these files: the ones that overlap what it has and the ones that don't.
    func standInAsAnImportKey() throws {
        // Typed in after the setup.
        var typed = afterSetup([chequing])
        typed.accounts[0].importKey = "Bank download"
        let record = try importFile("2026-12-06,BOOK NOOK,18.40,\n" + chequing, "chequing (1).csv", into: &typed)
        expect(counts(typed) == [4] && record.added == 1 && record.duplicates == 3, list(typed))
        try importFile("2026-12-07,CORNER GROCER,54.20,\n", "chequing (2).csv", into: &typed)
        expect(counts(typed) == [5], list(typed))

        // Left by the older version beside the account from the setup, with the same transactions in both.
        var left = afterSetup([chequing])
        left.accounts.append(Account(name: "Bank download", kind: .chequing, balance: 0, balanceDate: today, importKey: "Bank download"))
        let rows = try BankFormats.read("2026-12-06,BOOK NOOK,18.40,\n" + chequing, accounts: left.accounts).rows
        _ = Importer.apply(rows, fileName: "chequing (1).csv", to: &left, today: today)
        expect(counts(left) == [3, 4], list(left))
        let newer = "2026-12-07,CORNER GROCER,54.20,\n2026-12-06,BOOK NOOK,18.40,\n" + chequing
        try importFile(newer, "chequing (2).csv", into: &left)
        expect(counts(left) == [3, 5], list(left))
        // The key moved to the account from the setup: that one gets them from then on.
        left.accounts[0].importKey = "Bank download"; left.accounts[1].importKey = nil
        try importFile(newer, "chequing (2).csv", into: &left)
        expect(counts(left) == [5, 5], list(left))
    }

    /// An account column that's there and empty says no more than one that isn't.
    func emptyAccountColumn() throws {
        let blank = "2026-12-04,COFFEE SHOP,4.50,,\n2026-12-01,PAYROLL NORTHWIND,,2480.12,\n"
        var d = afterSetup([blank])
        let record = try importFile("2026-12-05,BOOK NOOK,18.40,,\n" + blank, "b.csv", into: &d)
        expect(counts(d) == [3] && record.added == 1 && record.duplicates == 2, list(d))
    }

    /// A file where only some rows name their account: the rest are another account's, whichever come first.
    func partlyNamed() throws {
        let unnamed = "2026-12-03,INTEREST PAID,,3.10\n", named = "2026-12-04,COFFEE SHOP,4.50,,Checking 1234\n"
        for file in [unnamed + named, named + unnamed] {
            var d = Seed.blank(today: today)
            try importFile(file, "both.csv", into: &d)
            expect(counts(d) == [1, 1], list(d))
        }
    }
}

extension UnnamedFileChecks: CheckList {
    static var checks: [Check] {
        [
            ("newerDownloadAfterSetup", { try UnnamedFileChecks().newerDownloadAfterSetup() }),
            ("twoAccountsStayApart", { try UnnamedFileChecks().twoAccountsStayApart() }),
            ("noDaysInCommon", { try UnnamedFileChecks().noDaysInCommon() }),
            ("besideANamedAccount", { try UnnamedFileChecks().besideANamedAccount() }),
            ("standInAsAnImportKey", { try UnnamedFileChecks().standInAsAnImportKey() }),
            ("emptyAccountColumn", { try UnnamedFileChecks().emptyAccountColumn() }),
            ("partlyNamed", { try UnnamedFileChecks().partlyNamed() }),
        ]
    }
}
