import Foundation
import FinanceCore

/// Making accounts from the statements dropped in, for a household that has none yet. Every account number,
/// payee and amount here is made up.
struct StatementAccountChecks {
    let today = Day(2026, 12, 7)

    func empty() -> AppData {
        var data = Seed.blank(today: today)
        data.accounts = []
        return data
    }

    func row(_ account: String, _ day: Day, _ amount: Cents, balance: Cents? = nil, index: Int = 0) -> ParsedRow {
        ParsedRow(accountText: account, date: day, description: "CORNER STORE", amount: amount, balance: balance, index: index)
    }

    /// A statement that says what it is: the type, the number and the closing balance are enough to make the
    /// account, and its rows then land in it.
    func fromAStatementThatSaysWhatItIs() throws {
        var data = empty()
        let chequing = try BankFormats.readOrGuess(StatementChecks().chequingQFX, accounts: data.accounts)
        expect(chequing.format == "QFX" && chequing.layout == nil && chequing.doubts.isEmpty)
        let found = StatementAccounts.unknown(in: chequing.rows, accounts: data.accounts, today: today)
        expect(found.count == 1, "\(found.count) accounts")
        guard let one = found.first else { return }
        expect(one.kind == .chequing && one.name == "Chequing ••1234", "\(one.name)")
        expect(one.importKey == "Checking 000-7781234", "\(one.importKey ?? "none")")
        expect(one.balance == 318_452 && one.balanceDate == Day(2026, 12, 4))
        expect(one.transactions == 5 && one.from == Day(2026, 11, 13) && one.to == Day(2026, 12, 4))

        let made = data.addAccount(for: one, today: today)
        expect(data.accounts.count == 1 && made.kind == .chequing && made.balance == 318_452 && made.balanceDate == Day(2026, 12, 4))
        expect(StatementAccounts.unknown(in: chequing.rows, accounts: data.accounts, today: today).isEmpty, "the account answers to its statement now")

        // A card: owed, so negative, and it goes by its last four digits.
        let card = try BankFormats.readOrGuess(StatementChecks().cardOFX, accounts: data.accounts)
        let cards = StatementAccounts.unknown(in: card.rows, accounts: data.accounts, today: today)
        expect(cards.count == 1 && cards.first?.kind == .creditCard && cards.first?.name == "Credit card ••5560", "\(cards.map(\.name))")
        expect(cards.first?.importKey == "5560" && cards.first?.balance == -128_644 && cards.first?.balanceDate == Day(2026, 12, 5))
        // The person's own name and kind win over the statement's.
        let visa = data.addAccount(for: cards[0], name: "Rewards Visa", today: today)
        expect(visa.name == "Rewards Visa" && visa.kind == .creditCard)

        let first = Importer.apply(chequing.rows, fileName: "chequing.qfx", to: &data, today: today)
        let second = Importer.apply(card.rows, fileName: "visa.ofx", to: &data, today: today)
        expect(first.record.added == 5 && second.record.added == 3 && first.unknownAccounts.isEmpty && second.unknownAccounts.isEmpty)
        expect(data.transactions.filter { $0.accountID == made.id }.count == 5 && data.transactions.filter { $0.accountID == visa.id }.count == 3)
        expect(data.account(made.id)?.balance == 318_452 && data.account(visa.id)?.balance == -128_644)

        // The same card in a file that stars out the middle of its number still finds it.
        let masked = [row("4500********5560", Day(2026, 12, 6), -1_200)]
        expect(StatementAccounts.unknown(in: masked, accounts: data.accounts, today: today).isEmpty)
        let again = Importer.apply(chequing.rows, fileName: "chequing.qfx", to: &data, today: today)
        expect(again.record.added == 0 && again.record.duplicates == 5)
    }

    /// A card's last four digits are the ones at its end, however much of the number is starred out, so the
    /// same card is found in a file that hides more or less of it.
    func starredOutCards() {
        var data = empty()
        for (text, name) in [("450000******5560", "Credit card ••5560"), ("4500********5560", "Credit card ••5560"), ("Visa 4500 00** **** 5560", "Credit card ••5560"),
                             ("Chequing Plan - 0 - 12345678-cheq-0", "Chequing ••5678"), ("Creditline 77", "Loan ••77")] {
            let found = StatementAccounts.unknown(in: [row(text, Day(2026, 12, 1), -1_000)], accounts: [], today: today)
            expect(found.first?.name == name, "\(text): \(found.first?.name ?? "none")")
        }
        let found = StatementAccounts.unknown(in: [row("450000******5560", Day(2026, 12, 1), -1_000)], accounts: data.accounts, today: today)
        expect(found.first?.importKey == "5560" && found.first?.kind == .creditCard, "\(found.first?.importKey ?? "none")")
        guard let one = found.first else { return }
        data.addAccount(for: one, today: today)
        expect(StatementAccounts.unknown(in: [row("4500********5560", Day(2026, 12, 5), -2_000)], accounts: data.accounts, today: today).isEmpty)
    }

    /// A statement can date its closing balance after today (the bank's clock, or a file from another time
    /// zone). The account is made as of today, as importing dates it, so tomorrow's file can move it on and
    /// nothing scheduled in between is hidden behind a balance from the future.
    func balanceDatedAhead() throws {
        var data = empty()
        let ahead = StatementChecks().chequingQFX.replacingOccurrences(of: "<LEDGERBAL><BALAMT>3184.52<DTASOF>20261204", with: "<LEDGERBAL><BALAMT>3184.52<DTASOF>20261207")
        let rows = try BankFormats.readOrGuess(ahead).rows
        let sixth = Day(2026, 12, 6)
        guard let one = StatementAccounts.unknown(in: rows, accounts: data.accounts, today: sixth).first else { return expect(false, "not found") }
        expect(one.balance == 318_452 && one.balanceDate == sixth, "\(String(describing: one.balanceDate))")
        let made = data.addAccount(for: one, today: sixth)
        expect(made.balanceDate == sixth)
        _ = Importer.apply(rows, fileName: "one.qfx", to: &data, today: sixth)
        expect(data.account(made.id)?.balanceDate == sixth && data.account(made.id)?.balance == 318_452)
        // The next file, with something new in it, moves the balance on: it isn't held back as older.
        let next = ahead.replacingOccurrences(of: "</BANKTRANLIST>", with: "<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261207<TRNAMT>-96.10<FITID>90006<NAME>HYDRO</STMTTRN>\n</BANKTRANLIST>")
            .replacingOccurrences(of: "<LEDGERBAL><BALAMT>3184.52<DTASOF>20261207", with: "<LEDGERBAL><BALAMT>3088.42<DTASOF>20261207")
        let later = Importer.apply(try BankFormats.readOrGuess(next, accounts: data.accounts).rows, fileName: "two.qfx", to: &data, today: Day(2026, 12, 8))
        expect(later.record.added == 1 && data.account(made.id)?.balanceDate == Day(2026, 12, 7) && data.account(made.id)?.balance == 308_842)

        // No balance, and a row dated ahead (a payment still pending): it starts at nothing as of today.
        let pending = StatementAccounts.unknown(in: [row("Visa 4500000000007788", Day(2026, 12, 9), -4_200), row("Visa 4500000000007788", Day(2026, 12, 3), -1_000)],
                                                accounts: data.accounts, today: sixth)
        expect(pending.first?.balanceDate == nil && pending.first?.to == Day(2026, 12, 9))
        guard let card = pending.first else { return }
        expect(data.addAccount(for: card, today: sixth).balanceDate == sixth)
    }

    /// The kind of account, from the words a statement uses or the shape of a card's number.
    func kinds() {
        let expected: [(String, AccountKind?)] = [
            ("Checking 000-7781234", .chequing), ("Savings 000-9990001", .savings), ("Moneymrkt 5", .savings),
            ("Creditline 77", .loan), ("Card 4500000000005560", .creditCard), ("4500********5560", .creditCard),
            ("5200000000001234", .creditCard), ("Visa", .creditCard), ("MASTERCARD 5200000000001234", .creditCard),
            ("Chequing Plan - 0 - 12345678-cheq-0", .chequing), ("Compte chèques 12345", .chequing), ("Épargne", .savings),
            ("Prêt auto 55", .loan), ("Marge de crédit 9", .loan), ("Line of Credit", .loan), ("Carte de crédit", .creditCard),
            ("Hypothèque 1", .mortgage), ("Mortgage 000-1", .mortgage),
            // What doesn't say: a bare number, a bank's name, a word that only contains one of the others.
            ("01234-5551234", nil), ("Maple Bank", nil), ("", nil), ("Sloan 123", nil), ("Client card 5560", nil),
        ]
        for (text, kind) in expected {
            expect(StatementAccounts.kind(of: text) == kind, "\(text): \(StatementAccounts.kind(of: text)?.label ?? "none")")
        }
    }

    /// Two accounts under one number, and two cards that end the same: each takes the whole of how the file
    /// names it, so a later statement for one doesn't land in the other.
    func accountsThatShareANumber() {
        var data = empty()
        let rows = [
            row("Checking 000-4440001", Day(2026, 12, 1), -5_000, balance: 120_000), row("Checking 000-4440001", Day(2026, 11, 20), 90_000, index: 1),
            row("Savings 000-4440001", Day(2026, 12, 2), 20_000, balance: 800_000),
            row("Visa 4500000000007788", Day(2026, 12, 3), -4_200), row("Mastercard 5200000000007788", Day(2026, 12, 3), -1_000),
        ]
        let found = StatementAccounts.unknown(in: rows, accounts: data.accounts, today: today)
        expect(found.map(\.accountText) == ["Checking 000-4440001", "Savings 000-4440001", "Visa 4500000000007788", "Mastercard 5200000000007788"], "in the order they appear")
        expect(found.map(\.kind) == [.chequing, .savings, .creditCard, .creditCard])
        expect(found.map(\.importKey) == found.map(\.accountText), "\(found.map(\.importKey))")
        expect(found.map(\.name) == ["Chequing ••0001", "Savings ••0001", "Credit card ••7788", "Credit card ••7788"], "\(found.map(\.name))")
        expect(found[0].transactions == 2 && found[0].balance == 120_000 && found[0].from == Day(2026, 11, 20) && found[0].to == Day(2026, 12, 1))
        // A card with no balance in its statement starts at nothing, as of its last row.
        expect(found[2].balance == nil && found[2].balanceDate == nil)

        let made = found.map { data.addAccount(for: $0, today: today) }
        expect(made[2].balance == 0 && made[2].balanceDate == Day(2026, 12, 3))
        let outcome = Importer.apply(rows, fileName: "all.qfx", to: &data, today: today)
        expect(outcome.record.added == 5 && outcome.unknownAccounts.isEmpty, "\(outcome.unknownAccounts)")
        let later = Importer.apply([row("Savings 000-4440001", Day(2026, 12, 5), 15_000, balance: 815_000)], fileName: "savings.qfx", to: &data, today: today)
        expect(later.record.added == 1 && data.account(made[1].id)?.balance == 815_000 && data.account(made[0].id)?.balance == 120_000)
        expect(data.transactions.filter { $0.accountID == made[0].id }.count == 2 && data.transactions.filter { $0.accountID == made[1].id }.count == 2)
    }

    /// An account that goes by a card's last four digits, and a file with two cards that end in them: the key
    /// can't say which is which, so neither is taken for the account and nothing lands until it's said.
    func keyThatFitsTwo() {
        var (data, _, card) = StatementChecks().household()
        data.accounts[1].importKey = "7788"
        let rows = [row("Visa 4500000000007788", Day(2026, 12, 3), -4_200), row("Mastercard 5200000000007788", Day(2026, 12, 3), -1_000),
                    row("Visa 4500000000007788", Day(2026, 12, 4), -600)]
        let found = StatementAccounts.unknown(in: rows, accounts: data.accounts, today: today)
        expect(found.map(\.accountText) == ["Visa 4500000000007788", "Mastercard 5200000000007788"], "\(found.map(\.accountText))")
        expect(found.count == 2 && found.allSatisfy { $0.mayBe == card && $0.importKey == $0.accountText }, "\(found.map(\.importKey))")
        guard found.count == 2 else { return }
        var untouched = data
        let refused = Importer.apply(rows, fileName: "cards.csv", to: &untouched, today: today)
        expect(refused.record.added == 0 && refused.unknownAccounts.count == 2 && untouched.transactions.isEmpty, "\(refused.unknownAccounts)")

        // Said: the Visa is the card that's there, the other is new. Each row then finds its own.
        var said = data
        said.attach(found[0], to: card)
        let other = said.addAccount(for: found[1], today: today)
        expect(StatementAccounts.unknown(in: rows, accounts: said.accounts, today: today).isEmpty)
        let landed = Importer.apply(rows, fileName: "cards.csv", to: &said, today: today)
        expect(landed.record.added == 3 && landed.unknownAccounts.isEmpty, "\(landed.unknownAccounts)")
        expect(said.transactions.filter { $0.accountID == card }.count == 2 && said.transactions.filter { $0.accountID == other.id }.count == 1)

        // Or both are new: each has the whole of its name to go by, which counts for more than four digits.
        var both = data
        let made = found.map { both.addAccount(for: $0, today: today) }
        let apart = Importer.apply(rows, fileName: "cards.csv", to: &both, today: today)
        expect(apart.record.added == 3 && both.transactions.filter { $0.accountID == card }.isEmpty)
        expect(both.transactions.filter { $0.accountID == made[0].id }.count == 2 && both.transactions.filter { $0.accountID == made[1].id }.count == 1)

        // One card in the file, written two ways, is still one name: the key settles it, and nothing is asked.
        let one = [row("Visa 4500000000007788", Day(2026, 12, 3), -4_200), row("VISA  4500000000007788", Day(2026, 12, 4), -600)]
        expect(StatementAccounts.unknown(in: one, accounts: data.accounts, today: today).isEmpty)
        var plain = data
        expect(Importer.apply(one, fileName: "visa.csv", to: &plain, today: today).record.added == 2 && plain.transactions.allSatisfy { $0.accountID == card })
    }

    /// A CSV nothing knows, with no column for the account: its layout is worked out, the name and kind are
    /// asked for, and the layout kept with the account reads the next file.
    func fromACSVThatNamesNoAccount() throws {
        var data = empty()
        let csv = CSVChecks().chequingNoHeader
        let read = try BankFormats.readOrGuess(csv, accounts: data.accounts)
        expect(read.format == "CSV" && read.layout != nil && read.doubts.isEmpty, "\(read.format) \(read.doubts)")
        let found = StatementAccounts.unknown(in: read.rows, accounts: data.accounts, today: today)
        expect(found.count == 1 && found.first?.accountText == "" && found.first?.kind == nil && found.first?.importKey == nil)
        expect(found.first?.name == "New account" && found.first?.balance == 160_863 && found.first?.balanceDate == Day(2026, 12, 4))
        guard let one = found.first else { return }

        let made = data.addAccount(for: one, name: "Everyday", kind: .chequing, layout: read.layout, today: today)
        expect(made.name == "Everyday" && made.kind == .chequing && made.importKey == nil && made.csvMapping == read.layout)
        // Its rows name no account, so they're given to it.
        let untouched = Importer.apply(read.rows, fileName: "one.csv", to: &data, today: today)
        expect(untouched.record.added == 0 && untouched.unknownAccounts == [""], "rows that name no account find none by themselves")
        let rows = StatementAccounts.assign(read.rows, of: one, to: made)
        let outcome = Importer.apply(rows, fileName: "one.csv", to: &data, today: today)
        expect(outcome.record.added == 5 && outcome.unknownAccounts.isEmpty && data.account(made.id)?.balance == 160_863)

        // The next file, overlapping the first, reads by the kept layout with nothing to ask.
        let next = try BankFormats.readOrGuess(csv + "\n12/08/2026,HYDRO,96.10,,1512.53", accounts: data.accounts)
        expect(next.layout == nil && next.doubts.isEmpty && next.rows.allSatisfy { $0.accountID == made.id })
        expect(StatementAccounts.unknown(in: next.rows, accounts: data.accounts, today: today).isEmpty)
        let second = Importer.apply(next.rows, fileName: "two.csv", to: &data, today: Day(2026, 12, 9))
        expect(second.record.added == 1 && second.record.duplicates == 5, "\(second.record.added) added, \(second.record.duplicates) already here")
        expect(data.account(made.id)?.balance == 151_253)
    }

    /// A CSV that names its accounts makes one for each.
    func fromACSVThatNamesItsAccounts() throws {
        var data = empty()
        let csv = CSVChecks().severalAccounts
        let read = try BankFormats.readOrGuess(csv, accounts: data.accounts)
        expect(read.format == "CSV" && read.layout?.account != nil && read.doubts.isEmpty, "\(read.doubts)")
        let found = StatementAccounts.unknown(in: read.rows, accounts: data.accounts, today: today)
        expect(found.map(\.accountText) == ["01234-5551234", "4500000000005560"], "\(found.map(\.accountText))")
        expect(found.map(\.kind) == [nil, .creditCard] && found.map(\.name) == ["Account ••1234", "Credit card ••5560"], "\(found.map(\.name))")
        expect(found.map(\.importKey) == ["01234-5551234", "5560"] && found.map(\.transactions) == [3, 2])

        let chequing = data.addAccount(for: found[0], name: "Everyday", kind: .chequing, layout: read.layout, today: today)
        let card = data.addAccount(for: found[1], layout: read.layout, today: today)
        // Rows that name their account are left to find it.
        expect(StatementAccounts.assign(read.rows, of: found[0], to: chequing).allSatisfy { $0.accountID == nil })
        let outcome = Importer.apply(read.rows, fileName: "all.csv", to: &data, today: today)
        expect(outcome.record.added == 5 && outcome.unknownAccounts.isEmpty, "\(outcome.unknownAccounts)")
        expect(data.transactions.filter { $0.accountID == chequing.id }.count == 3 && data.transactions.filter { $0.accountID == card.id }.count == 2)
        // The layout is kept, so the same file reads again without a guess, and adds nothing.
        let again = try BankFormats.readOrGuess(csv, accounts: data.accounts)
        expect(again.layout == nil && StatementAccounts.unknown(in: again.rows, accounts: data.accounts, today: today).isEmpty)
        expect(Importer.apply(again.rows, fileName: "all.csv", to: &data, today: today).record.added == 0)
    }

    /// A statement for an account that's already there under another number is tied to it; one with no number
    /// of its own gives the account its layout.
    func tiedToAnAccountThatIsThere() throws {
        var (data, chequing, card) = StatementChecks().household()
        expect(StatementAccounts.unknown(in: try BankFormats.read(StatementChecks().chequingQFX).rows, accounts: data.accounts, today: today).isEmpty)

        // The card was reissued: a new number, so its statement finds nothing until it's tied to the card.
        let reissued = StatementChecks().cardOFX.replacingOccurrences(of: "4500000000005560", with: "4500000000007788")
        let rows = try BankFormats.readOrGuess(reissued, accounts: data.accounts).rows
        let found = StatementAccounts.unknown(in: rows, accounts: data.accounts, today: today)
        expect(found.count == 1 && found.first?.importKey == "7788")
        guard let one = found.first else { return }
        expect(data.attach(one, to: card) && data.account(card)?.importKey == "7788" && data.accounts.count == 2)
        expect(!data.attach(one, to: UUID()), "no such account")
        let outcome = Importer.apply(StatementAccounts.assign(rows, of: one, to: data.account(card)!), fileName: "visa.ofx", to: &data, today: today)
        expect(outcome.record.added == 3 && outcome.unknownAccounts.isEmpty && data.account(card)?.balance == -128_644)

        // A CSV with no account column, for the chequing account: it keeps its number and gains the layout.
        let read = try BankFormats.readOrGuess(CSVChecks().chequingNoHeader, accounts: data.accounts)
        guard let bare = StatementAccounts.unknown(in: read.rows, accounts: data.accounts, today: today).first else { return expect(false, "nothing found") }
        expect(data.attach(bare, to: chequing, layout: read.layout))
        expect(data.account(chequing)?.importKey == "7781234" && data.account(chequing)?.csvMapping == read.layout)
        let landed = Importer.apply(StatementAccounts.assign(read.rows, of: bare, to: data.account(chequing)!), fileName: "one.csv", to: &data, today: today)
        expect(landed.record.added == 5 && data.transactions.filter { $0.accountID == chequing }.count == 5)
    }

    /// Formats the app already reads come through as they are, and what isn't a statement is still refused.
    func whatIsLeftAlone() throws {
        let headed = try BankFormats.readOrGuess(ImportTests().accountColumnCSV)
        expect(headed.format == "Bank CSV" && headed.layout == nil)
        let found = StatementAccounts.unknown(in: headed.rows, accounts: [], today: today)
        expect(found.count == 1 && found.first?.kind == .chequing && found.first?.name == "Chequing ••5678", "\(found.map(\.name))")
        expect(found.first?.importKey == "Chequing Plan - 0 - 12345678-cheq-0")

        // A file with nothing to say whose it is: the reader's own word for it isn't a name, nor anything to find it by.
        let plain = try BankFormats.readOrGuess("2026-12-04,COFFEE SHOP,4.50,\n2026-12-01,PAY,,500.00")
        let named = StatementAccounts.unknown(in: plain.rows, accounts: [], today: today)
        expect(plain.layout == nil && named.count == 1 && named.first?.kind == nil && named.first?.balance == nil, "\(plain.format)")
        expect(named.first?.name == "New account" && named.first?.importKey == nil, "\(named.map(\.name))")

        // What a guess couldn't settle comes along with it, for a screen to ask before anything is imported.
        let unsure = try BankFormats.readOrGuess(CSVChecks().purchasesPositive)
        expect(unsure.layout != nil && unsure.doubts == [.sign], "\(unsure.doubts)")

        var threw = false
        do { _ = try BankFormats.readOrGuess("Dear customer,\nyour statement is ready.\n") } catch ImportError.unrecognized { threw = true }
        expect(threw, "not a statement")
        expect(StatementAccounts.unknown(in: [], accounts: [], today: today).isEmpty)
    }
}

extension StatementAccountChecks: CheckList {
    static var checks: [Check] {
        [
            ("fromAStatementThatSaysWhatItIs", { try StatementAccountChecks().fromAStatementThatSaysWhatItIs() }),
            ("starredOutCards", { StatementAccountChecks().starredOutCards() }),
            ("balanceDatedAhead", { try StatementAccountChecks().balanceDatedAhead() }),
            ("kinds", { StatementAccountChecks().kinds() }),
            ("accountsThatShareANumber", { StatementAccountChecks().accountsThatShareANumber() }),
            ("keyThatFitsTwo", { StatementAccountChecks().keyThatFitsTwo() }),
            ("fromACSVThatNamesNoAccount", { try StatementAccountChecks().fromACSVThatNamesNoAccount() }),
            ("fromACSVThatNamesItsAccounts", { try StatementAccountChecks().fromACSVThatNamesItsAccounts() }),
            ("tiedToAnAccountThatIsThere", { try StatementAccountChecks().tiedToAnAccountThatIsThere() }),
            ("whatIsLeftAlone", { try StatementAccountChecks().whatIsLeftAlone() }),
        ]
    }
}
