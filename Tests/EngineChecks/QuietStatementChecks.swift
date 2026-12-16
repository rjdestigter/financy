import Foundation
import FinanceCore

/// An OFX statement from a quiet month, with a closing balance and no transactions (#478): it brings the account's
/// newer balance day, after setup, in setup and from Downloads. Taken twice, or older, it changes nothing; one with
/// no balance either is still refused. Every number, name and amount is made up.
struct QuietStatementChecks {
    let today = Day(2026, 12, 7)
    let lastRow = Day(2026, 10, 8)

    /// A card statement for the card ending 4510. `rows` are (day, amount, name); `balance` is (amount, as of).
    func cardOFX(rows: [(String, String, String)] = [], balance: (amount: String, asOf: String)? = ("0.00", "20261206")) -> String {
        let trns = rows.enumerated().map { i, r in
            "<STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>\(r.0)</DTPOSTED><TRNAMT>\(r.1)</TRNAMT><FITID>QS-\(i)</FITID><NAME>\(r.2)</NAME></STMTTRN>"
        }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <?OFX OFXHEADER="200" VERSION="211" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>
        <OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CURDEF>CAD</CURDEF>
        <CCACCTFROM><ACCTID>4500000000004510</ACCTID></CCACCTFROM>
        <BANKTRANLIST><DTSTART>20261107</DTSTART><DTEND>20261206</DTEND>
        \(trns)
        </BANKTRANLIST>
        \(balance.map { "<LEDGERBAL><BALAMT>\($0.amount)</BALAMT><DTASOF>\($0.asOf)</DTASOF></LEDGERBAL>" } ?? "")
        </CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>
        """
    }

    /// Chequing, and a card found by its last four digits whose last statement, and balance, are from Oct 8.
    func household() -> (data: AppData, card: UUID) {
        let cheq = Account(name: "Chequing", kind: .chequing, balance: 250_000, balanceDate: Day(2026, 12, 4), importKey: "cheq-0")
        let card = Account(name: "Made-up Visa", kind: .creditCard, balance: -2_500, balanceDate: lastRow, importKey: "4510")
        let rows = [Transaction(accountID: cheq.id, date: Day(2026, 12, 1), payee: "Made-up row 1", amount: -1_000, importHash: "made-up|1"),
                    Transaction(accountID: card.id, date: lastRow, payee: "Made-up row 2", amount: -2_500, importHash: "made-up|2")]
        var data = AppData(accounts: [cheq, card], transactions: rows)
        data.settings.importFromDownloads = true
        return (data, card.id)
    }

    /// Several statements in one file.
    func oneFile(_ statements: String...) -> String {
        "<OFX>" + statements.map { $0.components(separatedBy: "<OFX>")[1].replacingOccurrences(of: "</OFX>", with: "") }.joined() + "</OFX>"
    }

    func entries(_ d: AppData) -> [String] { d.transactions.map { "\($0.id)|\($0.accountID)|\($0.date)|\($0.amount)" } }

    /// Dropped on the window: no row is added, and the card's balance is $0 as of Dec 6, so it's up to date.
    func example() {
        var (d, card) = household()
        let before = entries(d)
        guard let taken = try? d.importStatement(cardOFX(), fileName: "quiet.ofx", today: today) else { return expect(false, "refused") }
        expect(taken.format == "OFX" && taken.made.isEmpty && taken.into == ["Made-up Visa"], "\(taken)")
        expect(taken.outcome.record.added == 0 && taken.outcome.record.duplicates == 0 && taken.outcome.laterBalances == [card])
        expect(d.account(card)?.balance == 0 && d.account(card)?.balanceDate == Day(2026, 12, 6))
        let f = d.freshness(today: today).first { $0.accountID == card }
        expect(f?.through == Day(2026, 12, 6) && f?.isLate == false && f?.isQuiet == false, "\(String(describing: f))")
        expect(entries(d) == before, "an entry changed")
    }

    /// The same file again, or one whose balance is no later than the card's, changes nothing at all.
    func twiceOrOlderChangesNothing() {
        var (d, _) = household()
        _ = try? d.importStatement(cardOFX(), fileName: "quiet.ofx", today: today)
        let once = d
        let again = try? d.importStatement(cardOFX(), fileName: "quiet (1).ofx", today: today)
        expect(again?.outcome.laterBalances.isEmpty == true && again?.into == [], "\(String(describing: again))")
        d.imports = once.imports
        expect(d == once, "taken twice")
        // A different balance on the same day, and an older one, don't replace the newer one either.
        for older in [("-50.00", "20261206"), ("-75.00", "20261101")] {
            var copy = once
            _ = try? copy.importStatement(cardOFX(balance: older), fileName: "older.ofx", today: today)
            copy.imports = once.imports
            expect(copy == once, "\(older) replaced the newer balance")
        }
        // Beside a statement with a new row for the card, a quiet one on the card's own balance day still doesn't
        // replace that day's balance. The row goes in.
        var beside = once
        let row = cardOFX(rows: [("20261115", "-8.00", "MADE-UP KIOSK")], balance: nil)
        let taken = try? beside.importStatement(oneFile(row, cardOFX(balance: ("-50.00", "20261206"))), fileName: "beside.ofx", today: today)
        expect(taken?.outcome.record.added == 1 && beside.accounts == once.accounts, "\(String(describing: taken))")
    }

    /// From the Downloads folder it goes in once, for its balance alone, or for a card's first balance; the same
    /// file again is left alone.
    func fromDownloadsOnce() {
        var (d, card) = household()
        let taken = d.importFromDownloads(cardOFX(), fileName: "quiet.ofx", today: today)
        expect(taken?.outcome.record.added == 0 && taken?.outcome.laterBalances == [card], "\(String(describing: taken))")
        expect(d.account(card)?.balanceDate == Day(2026, 12, 6))
        let after = d
        expect(d.importFromDownloads(cardOFX(), fileName: "quiet (1).ofx", today: today) == nil && d == after, "taken twice")

        // A card added with no balance yet, dated today as a stand-in, takes its first from a quiet statement of
        // yesterday's. Then it's no longer waiting, and the same file is left alone.
        var (waiting, new) = household()
        guard let i = waiting.accounts.firstIndex(where: { $0.id == new }) else { return expect(false, "no card") }
        waiting.accounts[i].balanceDate = today
        waiting.accounts[i].waitingForBalance = true
        let first = waiting.importFromDownloads(cardOFX(balance: ("-12.34", "20261206")), fileName: "first.ofx", today: today)
        expect(first?.outcome.laterBalances == [new] && first?.outcome.record.added == 0, "\(String(describing: first))")
        expect(waiting.account(new)?.balance == -1_234 && waiting.account(new)?.balanceDate == Day(2026, 12, 6))
        expect(waiting.account(new)?.waitingForBalance == nil)
        let settled = waiting
        expect(waiting.importFromDownloads(cardOFX(balance: ("-12.34", "20261206")), fileName: "first (1).ofx", today: today) == nil)
        expect(waiting == settled, "taken twice")
    }

    /// A statement with no transactions and no balance, a balance with no day, or transactions that can't be read
    /// is refused in plain words, and nothing changes. A balance dated after today counts as today's.
    func noBalanceRefused() {
        let (base, card) = household()
        for text in [cardOFX(balance: nil), cardOFX().replacingOccurrences(of: "<DTASOF>20261206</DTASOF>", with: "")] {
            var d = base
            do {
                _ = try d.importStatement(text, fileName: "empty.ofx", today: today)
                expect(false, "imported")
            } catch {
                expect(error.localizedDescription == "The file has no transactions in it.", error.localizedDescription)
            }
            expect(d == base)
        }
        // A statement whose transactions can't be read isn't a quiet month: refused, not taken for its balance.
        var unread = base
        let noAmount = cardOFX(rows: [("20261205", "", "MADE-UP CAFE")])
        expect((try? unread.importStatement(noAmount, fileName: "unread.ofx", today: today)) == nil && unread == base)
        var ahead = base
        _ = try? ahead.importStatement(cardOFX(balance: ("0.00", "20261231")), fileName: "ahead.ofx", today: today)
        expect(ahead.account(card)?.balanceDate == today)
    }

    /// In setup, a quiet month's statement makes its card with the statement's balance and no transactions. With the
    /// card's earlier statement, in either order, the later balance is the one kept.
    func inSetup() {
        var blank = Seed.blank(today: today)
        blank.accounts = []
        blank.settings.setupPending = true
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "quiet.ofx", text: cardOFX(balance: ("-12.34", "20261206")))]
        let built = draft.build(on: blank, today: today)
        expect(built.files.map(\.problem) == [nil] && built.accounts.count == 1, "\(built.files)")
        let made = built.accounts.first
        expect(made?.kind == .creditCard && made?.hasBalance == true && made?.balance == -1_234 && made?.transactions == 0, "\(String(describing: made))")
        expect(made?.files == ["quiet.ofx"] && built.files.first?.accounts == made.map { [$0.id] })
        expect(built.data.transactions.isEmpty && built.data.accounts.first?.balanceDate == Day(2026, 12, 6))

        let earlier = SetupDraft.Drop(fileName: "october.ofx", text: cardOFX(rows: [("20261008", "-25.00", "MADE-UP CAFE")],
                                                                              balance: ("-25.00", "20261008")))
        for order in [[earlier, draft.drops[0]], [draft.drops[0], earlier]] {
            var both = SetupDraft()
            both.drops = order
            let b = both.build(on: blank, today: today)
            expect(b.accounts.count == 1 && b.accounts.first?.transactions == 1 && b.accounts.first?.files.count == 2, "\(b.accounts)")
            expect(b.data.accounts.first?.balance == -1_234 && b.data.accounts.first?.balanceDate == Day(2026, 12, 6),
                   "\(order.map(\.fileName)): \(String(describing: b.data.accounts.first))")
        }
    }

    /// While setup is open, a $0 quiet statement makes its card, or fills the starting Chequing, and either is kept:
    /// its balance came from the statement, so it isn't the unused account a new profile starts with.
    func madeAccountKept() {
        var blank = Seed.blank(today: today)
        blank.settings.setupPending = true
        guard let starter = blank.accounts.first(where: { blank.isUnusedStarter($0.id) }) else { return expect(false, "no starter") }
        var d = blank
        let made = try? d.importStatement(cardOFX(), fileName: "quiet.ofx", today: today)
        let card = d.accounts.first { $0.importKey == "4510" }
        expect(made?.made.count == 1 && card?.balance == 0 && card?.balanceDate == Day(2026, 12, 6), "\(String(describing: made))")
        expect(card.map { !d.isUnusedStarter($0.id) && $0.balanceSetAt != nil } == true)

        let chequing = cardOFX().replacingOccurrences(of: "CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS", with: "BANKMSGSRSV1><STMTTRNRS><STMTRS")
            .replacingOccurrences(of: "</CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1", with: "</STMTRS></STMTTRNRS></BANKMSGSRSV1")
            .replacingOccurrences(of: "<CCACCTFROM><ACCTID>4500000000004510</ACCTID></CCACCTFROM>",
                                  with: "<BANKACCTFROM><ACCTID>chq-7</ACCTID><ACCTTYPE>CHECKING</ACCTTYPE></BANKACCTFROM>")
        var filled = blank
        let taken = try? filled.importStatement(chequing, fileName: "quiet-chequing.ofx", today: today)
        expect(taken?.made == [] && filled.accounts.count == blank.accounts.count, "\(String(describing: taken))")
        expect(filled.account(starter.id)?.balanceDate == Day(2026, 12, 6) && !filled.isUnusedStarter(starter.id))
    }

    /// Two statements for the card in one file: one whose Nov 30 row carries a balance as of Dec 7, and a quiet one
    /// as of Dec 6. The Dec 7 balance is the newest, after setup and in setup, whichever comes first in the file.
    func newestBalanceByItsDay() {
        let withRow = cardOFX(rows: [("20261130", "-10.00", "MADE-UP CAFE")], balance: ("-10.00", "20261207"))
        let quiet = cardOFX(balance: ("-99.00", "20261206"))
        var blank = Seed.blank(today: today)
        blank.accounts = []
        blank.settings.setupPending = true
        for file in [oneFile(withRow, quiet), oneFile(quiet, withRow)] {
            var (d, card) = household()
            _ = try? d.importStatement(file, fileName: "two.ofx", today: today)
            expect(d.account(card)?.balance == -1_000 && d.account(card)?.balanceDate == today, "\(String(describing: d.account(card)))")
            var draft = SetupDraft()
            draft.drops = [SetupDraft.Drop(fileName: "two.ofx", text: file)]
            let built = draft.build(on: blank, today: today)
            expect(built.data.accounts.map(\.balance) == [-1_000] && built.data.accounts.map(\.balanceDate) == [today],
                   "\(built.data.accounts.map { ($0.balance, $0.balanceDate) })")
        }
    }

    /// A file with a quiet card's statement and a chequing statement with rows: the rows go in, the card gets its
    /// balance, and money is conserved: the transactions added are exactly the file's rows.
    func invariant() {
        var (d, card) = household()
        let before = d.transactions.reduce(0) { $0 + $1.amount }
        let chequing = """
        <OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>CAD
        <BANKACCTFROM><BANKID>1<ACCTID>cheq-0<ACCTTYPE>CHECKING</BANKACCTFROM>
        <BANKTRANLIST><STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261205<TRNAMT>-40.00<FITID>QC-1<NAME>MADE-UP GROCER</STMTTRN></BANKTRANLIST>
        <LEDGERBAL><BALAMT>2450.00<DTASOF>20261205</LEDGERBAL>
        </STMTRS></STMTTRNRS></BANKMSGSRSV1>
        """
        guard let taken = try? d.importStatement(chequing + oneFile(cardOFX()).dropFirst(5), fileName: "both.ofx", today: today) else {
            return expect(false, "refused")
        }
        expect(taken.outcome.record.added == 1 && Set(taken.into) == ["Chequing", "Made-up Visa"], "\(taken)")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == before - 4_000)
        expect(d.account(card)?.balanceDate == Day(2026, 12, 6) && d.account(card)?.balance == 0)
        expect(d.accounts.first?.balance == 245_000 && d.accounts.first?.balanceDate == Day(2026, 12, 5))
    }
}

extension QuietStatementChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { QuietStatementChecks().example() }),
            ("twiceOrOlderChangesNothing", { QuietStatementChecks().twiceOrOlderChangesNothing() }),
            ("fromDownloadsOnce", { QuietStatementChecks().fromDownloadsOnce() }),
            ("noBalanceRefused", { QuietStatementChecks().noBalanceRefused() }),
            ("inSetup", { QuietStatementChecks().inSetup() }),
            ("madeAccountKept", { QuietStatementChecks().madeAccountKept() }),
            ("newestBalanceByItsDay", { QuietStatementChecks().newestBalanceByItsDay() }),
            ("invariant", { QuietStatementChecks().invariant() }),
        ]
    }
}
