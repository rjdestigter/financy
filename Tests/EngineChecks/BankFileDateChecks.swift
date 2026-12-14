import Foundation
import FinanceCore

/// Bank files with a row dated on a day that doesn't exist (#235). Each reader refuses the file, naming the row and
/// the date as written, rather than leaving the row out or filing it on another day. Every payee and amount is made up.
struct BankFileDateChecks {
    let today = Day(2026, 12, 7)
    let impossible = ["11/31/2026", "02/29/2026", "13/05/2026", "12/00/2026"]
    let impossibleISO = ["2026-11-31", "2026-02-29", "2026-13-05", "2026-12-00"]

    /// The Bank CSV with a FullAccount column; its second row (the file's row 3) is dated `date`.
    func fullAccount(_ date: String) -> String {
        """
        "FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"
        "9990001",12/01/2026,"RENT MAPLE COURT",,1650.00,,1830.12
        "9990001",\(date),"CORNER BAKERY",,42.00,,1788.12
        """
    }

    /// An OFX with two transactions, the second dated `date`, and its balance as of `asOf`.
    func ofx(_ date: String, user: String? = nil, asOf: String = "20261205") -> String {
        let dtuser = user.map { "<DTUSER>\($0)" } ?? ""
        return """
        OFXHEADER:100
        <OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>CAD<BANKACCTFROM><BANKID>001<ACCTID>9990001<ACCTTYPE>CHECKING</BANKACCTFROM>
        <BANKTRANLIST><DTSTART>20261201<DTEND>20261205
        <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261202<TRNAMT>-16.99<FITID>A1<NAME>STREAMING CO</STMTTRN>
        <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>\(date)\(dtuser)<TRNAMT>-42.00<FITID>A2<NAME>CORNER BAKERY</STMTTRN>
        </BANKTRANLIST><LEDGERBAL><BALAMT>1571.13<DTASOF>\(asOf)</LEDGERBAL></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
        """
    }

    /// A CSV with headings no ready-made reader knows, read by working out its layout; its fourth row (the
    /// file's row 5) is dated `date`.
    func guessed(_ date: String) -> String {
        """
        Date,Description,Amount,Balance
        2026-11-13,PAYROLL NORTHWIND LOGISTICS,2480.12,3480.12
        2026-12-01,RENT MAPLE COURT,-1650.00,1830.12
        2026-12-02,TFR-TO 9990001,-200.00,1630.12
        \(date),CORNER BAKERY,-42.00,1588.12
        2026-12-04,STREAMING CO,-16.99,1571.13
        """
    }

    /// The row and date a file was refused for, or nil when it wasn't.
    func refusal(_ read: () throws -> Any) -> (row: String, date: String)? {
        do { _ = try read() } catch ImportError.notADate(let row, let date) { return (row, date) } catch { return ("other: \(error)", "") }
        return nil
    }

    /// Each reader refuses a file with a row on a day that doesn't exist, naming the row and the date as written.
    func impossibleDatesAreRefused() {
        for date in impossible {
            let r = refusal { try BankFormats.read(fullAccount(date)) }
            expect(r?.row == "Row 3" && r?.date == date, "Bank CSV \(date): \(String(describing: r))")
        }
        for date in impossibleISO.map({ $0.replacingOccurrences(of: "-", with: "") }) {
            let r = refusal { try BankFormats.read(ofx(date)) }
            expect(r?.row == "The CORNER BAKERY transaction" && r?.date == date, "OFX \(date): \(String(describing: r))")
        }
        for date in impossibleISO {
            let r = refusal { try BankFormats.readOrGuess(guessed(date)) }
            expect(r?.row == "Row 5" && r?.date == date, "CSV by its layout \(date): \(String(describing: r))")
        }
    }

    /// In OFX a bad posted date isn't passed over for the day the person made the purchase, and a balance as of a
    /// day that doesn't exist refuses the file too.
    func ofxOtherDates() {
        let user = refusal { try BankFormats.read(ofx("20261131", user: "20261130")) }
        expect(user?.row == "The CORNER BAKERY transaction" && user?.date == "20261131", "\(String(describing: user))")
        let asOf = refusal { try BankFormats.read(ofx("20261203", asOf: "20261131")) }
        expect(asOf?.row == "The balance" && asOf?.date == "20261131", "\(String(describing: asOf))")
    }

    /// With real dates, every row goes in on its own day: the readers still read what they did.
    func realDatesStillRead() throws {
        let a = try BankFormats.read(fullAccount("12/03/2026")).rows
        expect(a.map(\.date) == [Day(2026, 12, 1), Day(2026, 12, 3)] && a.map(\.amount) == [-165_000, -4_200], "\(a.map(\.date))")
        let b = try BankFormats.read(ofx("20261203")).rows
        expect(b.map(\.date) == [Day(2026, 12, 2), Day(2026, 12, 3)] && b.map(\.amount) == [-1_699, -4_200], "\(b.map(\.date))")
        let c = try BankFormats.readOrGuess(guessed("2026-12-03")).rows
        expect(c.count == 5 && c.contains { $0.date == Day(2026, 12, 3) && $0.amount == -4_200 }, "\(c.map(\.date))")
        // 29 February in a leap year is a real date in each reader.
        expect(try BankFormats.read(fullAccount("02/29/2028")).rows.last?.date == Day(2028, 2, 29))
        expect(try BankFormats.read(ofx("20280229")).rows.last?.date == Day(2028, 2, 29))
        expect(try BankFormats.readOrGuess(guessed("2028-02-29")).rows.contains { $0.date == Day(2028, 2, 29) })
        // A row with no date and no amount is still passed over; one with an amount and no date isn't.
        let blank = fullAccount("12/03/2026") + "\n\"9990001\",,\"NOTE\",,,,"
        expect(try BankFormats.read(blank).rows.count == 2)
        let r = refusal { try BankFormats.read(fullAccount("")) }
        expect(r?.row == "Row 3" && r?.date == "", "\(String(describing: r))")
        let undated = refusal { try BankFormats.readOrGuess(guessed("")) }
        expect(undated?.row == "Row 5" && undated?.date == "", "\(String(describing: undated))")
    }

    /// Invariant: a refused file changes nothing. After setup and in setup, the household's transactions and
    /// balances stay as they were, and setup shows the problem for the file instead of importing part of it.
    func refusedFileChangesNothing() {
        var data = ImportAfterSetupChecks().setUpFromCSV().data
        let before = data
        for text in [fullAccount("11/31/2026"), ofx("20261131"), guessed("2026-11-31")] {
            let r = refusal { try data.importStatement(text, fileName: "download.csv", today: today) }
            expect(r != nil && !(r?.row.hasPrefix("other") ?? true), "\(String(describing: r))")
            expect(data.transactions == before.transactions && data.accounts == before.accounts, "nothing changes")
        }
        var empty = Seed.blank(today: today)
        empty.accounts = []
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: guessed("2026-11-31"))]
        let built = draft.build(on: empty, today: today)
        expect(built.files.first?.problem != nil && built.data.transactions.isEmpty, "\(String(describing: built.files.first?.problem))")
    }

    /// A layout kept with an account: a misdated row of another width in a file with no headings means the file is
    /// laid out some other way (nil), never that the row is passed over. Under the layout's own headings, a file
    /// whose every row is misdated is still refused rather than left to be guessed again.
    func keptLayoutEdges() throws {
        let plain = CSVChecks().chequingNoHeader
        guard let noHeader = CSVMapping.guess(plain)?.mapping, let headed = CSVMapping.guess(guessed("2026-12-03"))?.mapping else {
            expect(false, "no layouts"); return
        }
        let wideFile = plain + "\n11/31/2026,REFUND,,25.00,1638.13,EXTRA\n"
        let wide = refusal { try noHeader.rows(from: wideFile) as Any }
        let wideRows = try noHeader.rows(from: wideFile)
        expect(wide == nil && wideRows == nil, "\(String(describing: wide)) \(String(describing: wideRows?.count))")
        let fits = refusal { try noHeader.rows(from: plain + "\n11/31/2026,REFUND,,25.00,1638.13\n") as Any }
        expect(fits?.row == "Row 6" && fits?.date == "11/31/2026", "\(String(describing: fits))")
        let allBad = "Date,Description,Amount,Balance\n2026-11-31,CORNER BAKERY,-42.00,1588.12\n2026-02-30,BOOK NOOK,-17.50,1570.62\n"
        let r = refusal { try headed.rows(from: allBad) as Any }
        expect(r?.row == "Row 2" && r?.date == "2026-11-31", "\(String(describing: r))")
    }

    /// Wording: the refusal names the row and the date as the file writes it.
    func refusalWording() {
        let said = ImportError.notADate(row: "Row 3", date: "11/31/2026").localizedDescription
        expect(said == "Row 3's date, 11/31/2026, isn't a real date, so nothing was imported from this file.", said)
    }
}

extension BankFileDateChecks: CheckList {
    static var checks: [Check] {
        [
            ("impossibleDatesAreRefused", { BankFileDateChecks().impossibleDatesAreRefused() }),
            ("ofxOtherDates", { BankFileDateChecks().ofxOtherDates() }),
            ("realDatesStillRead", { try BankFileDateChecks().realDatesStillRead() }),
            ("refusedFileChangesNothing", { BankFileDateChecks().refusedFileChangesNothing() }),
            ("keptLayoutEdges", { try BankFileDateChecks().keptLayoutEdges() }),
            ("refusalWording", { BankFileDateChecks().refusalWording() }),
        ]
    }
}
