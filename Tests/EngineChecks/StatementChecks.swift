import Foundation
import FinanceCore

/// Statements in the formats any bank can export. Every account number, payee and amount here is made up.
struct StatementChecks {
    /// The older tagged form: values have no closing tags, oldest transaction first, and Intuit's additions.
    let chequingQFX = """
    OFXHEADER:100
    DATA:OFXSGML
    VERSION:102
    SECURITY:NONE
    ENCODING:USASCII
    CHARSET:1252
    COMPRESSION:NONE
    OLDFILEUID:NONE
    NEWFILEUID:NONE

    <OFX>
    <SIGNONMSGSRSV1><SONRS><STATUS><CODE>0<SEVERITY>INFO</STATUS><DTSERVER>20261205120000<LANGUAGE>ENG<INTU.BID>00000</SONRS></SIGNONMSGSRSV1>
    <BANKMSGSRSV1><STMTTRNRS><TRNUID>1<STATUS><CODE>0<SEVERITY>INFO</STATUS>
    <STMTRS>
    <CURDEF>CAD
    <BANKACCTFROM><BANKID>000100000<ACCTID>000-7781234<ACCTTYPE>CHECKING</BANKACCTFROM>
    <BANKTRANLIST><DTSTART>20261101<DTEND>20261204
    <STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20261113120000.000[-7:MST]<TRNAMT>2480.12<FITID>90001<NAME>PAYROLL NORTHWIND LOGISTICS</STMTTRN>
    <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261201120000.000[-7:MST]<TRNAMT>-1650.00<FITID>90002<NAME>RENT   MAPLE COURT<MEMO>Pre-authorized</STMTTRN>
    <STMTTRN><TRNTYPE>XFER<DTPOSTED>20261202<TRNAMT>-200.00<FITID>90003<BANKACCTTO><BANKID>000100000<ACCTID>000-9990001<ACCTTYPE>SAVINGS</BANKACCTTO><MEMO>Transfer to savings</STMTTRN>
    <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261204<TRNAMT>-16.99<FITID>90004<NAME>STREAMING &amp; CO</STMTTRN>
    <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261204<TRNAMT>-4.50<FITID>90005<NAME>COFFEE SHOP</STMTTRN>
    </BANKTRANLIST>
    <LEDGERBAL><BALAMT>3184.52<DTASOF>20261204</LEDGERBAL>
    <AVAILBAL><BALAMT>3000.00<DTASOF>20261204</AVAILBAL>
    </STMTRS></STMTTRNRS></BANKMSGSRSV1>
    </OFX>
    """

    /// The XML form: a card, newest first, with a payee block, a wrapped value and a comma for the decimal.
    let cardOFX = """
    <?xml version="1.0" encoding="UTF-8"?>
    <?OFX OFXHEADER="200" VERSION="211" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>
    <OFX xmlns:x="urn:example">
      <CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS>
        <CURDEF>CAD</CURDEF>
        <CCACCTFROM><ACCTID>4500000000005560</ACCTID></CCACCTFROM>
        <BANKTRANLIST>
          <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20261205</DTPOSTED><TRNAMT>-42,00</TRNAMT><FITID>C-3</FITID><PAYEE><NAME>IRON GYM</NAME><CITY>Anytown</CITY></PAYEE></STMTTRN>
          <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20261203</DTPOSTED><TRNAMT>-1,234.56</TRNAMT><FITID>C-2</FITID><NAME><![CDATA[FURNITURE <BARN>]]></NAME></STMTTRN>
          <STMTTRN><TRNTYPE>CREDIT</TRNTYPE><DTPOSTED>20261120</DTPOSTED><TRNAMT>+500.00</TRNAMT><FITID>C-1</FITID><NAME>PAYMENT - THANK YOU</NAME></STMTTRN>
        </BANKTRANLIST>
        <LEDGERBAL><BALAMT>-1286.44</BALAMT><DTASOF>20261205</DTASOF></LEDGERBAL>
      </CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1>
    </OFX>
    """

    func readsTheTaggedForm() throws {
        let (format, rows) = try BankFormats.read(chequingQFX)
        expect(format == "QFX", format)
        expect(rows.count == 5, "\(rows.count) rows")
        expect(rows.allSatisfy { $0.accountText == "Checking 000-7781234" }, rows.first?.accountText ?? "")
        expect(rows[0].date == Day(2026, 11, 13) && rows[0].amount == 248_012 && rows[0].description == "PAYROLL NORTHWIND LOGISTICS")
        expect(rows[1].amount == -165_000 && rows[1].description == "RENT MAPLE COURT", "the name, with its spaces tidied")
        // The account a transfer went to isn't mistaken for the statement's own, and the memo names it.
        expect(rows[2].description == "Transfer to savings" && rows[2].amount == -20_000)
        expect(rows[3].description == "STREAMING & CO")
        // The closing balance is on the newest row: the last one the bank wrote on the last day.
        expect(rows.filter { $0.balance != nil }.count == 1 && rows[4].balance == 318_452, "\(rows.map(\.balance))")
        expect(rows[4].index < rows[3].index && rows[3].index < rows[0].index, "numbered newest first")
        expect(Set(rows.compactMap(\.externalID)).count == 5 && rows[0].externalID == "ofx|000-7781234|90001")
    }

    func readsTheXMLForm() throws {
        let (format, rows) = try BankFormats.read(cardOFX)
        expect(format == "OFX", format)
        expect(rows.count == 3 && rows.allSatisfy { $0.accountText == "Card 4500000000005560" })
        expect(rows[0].description == "IRON GYM" && rows[0].amount == -4_200, "the payee's name, and a comma for the decimal")
        expect(rows[1].description == "FURNITURE <BARN>" && rows[1].amount == -123_456, "a wrapped value, and a comma for thousands")
        expect(rows[2].amount == 50_000 && rows[2].date == Day(2026, 11, 20))
        // Newest first already: the balance, negative for money owed, is on the first row.
        expect(rows[0].balance == -128_644 && rows[1].balance == nil && rows[2].balance == nil)
        expect(rows[0].index < rows[1].index && rows[1].index < rows[2].index)
    }

    /// A household with the two accounts the statements are for, found by the last digits of their numbers.
    func household() -> (AppData, chequing: UUID, card: UUID) {
        var data = Seed.blank(today: Day(2026, 12, 7))
        let chequing = Account(name: "Everyday Chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 10, 1), importKey: "7781234")
        let card = Account(name: "Rewards Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 10, 1), importKey: "5560")
        data.accounts = [chequing, card]
        return (data, chequing.id, card.id)
    }

    /// Importing fills the accounts, sets their balances from the statements, and a second go adds nothing.
    func importsAndSetsBalances() throws {
        var (data, chequing, card) = household()
        let today = Day(2026, 12, 7)
        let first = Importer.apply(try BankFormats.read(chequingQFX).rows, fileName: "chequing.qfx", to: &data, today: today)
        expect(first.record.added == 5 && first.unknownAccounts.isEmpty, "\(first.record.added) added, unknown \(first.unknownAccounts)")
        expect(data.account(chequing)?.balance == 318_452 && data.account(chequing)?.balanceDate == Day(2026, 12, 4))
        let cards = Importer.apply(try BankFormats.read(cardOFX).rows, fileName: "visa.ofx", to: &data, today: today)
        expect(cards.record.added == 3)
        expect(data.account(card)?.balance == -128_644 && data.account(card)?.balanceDate == Day(2026, 12, 5), "owed, so negative")
        expect(data.transactions.filter { $0.accountID == chequing }.count == 5 && data.transactions.filter { $0.accountID == card }.count == 3)

        let again = Importer.apply(try BankFormats.read(chequingQFX).rows, fileName: "chequing.qfx", to: &data, today: today)
        expect(again.record.added == 0 && again.record.duplicates == 5, "\(again.record.added) added the second time")
        expect(data.transactions.count == 8)
    }

    /// A later download that overlaps the first adds only what's new, though the balance has moved to a
    /// different row, and the account's balance follows it.
    func overlappingDownloadAddsOnlyWhatIsNew() throws {
        var (data, chequing, _) = household()
        let today = Day(2026, 12, 9)
        _ = Importer.apply(try BankFormats.read(chequingQFX).rows, fileName: "one.qfx", to: &data, today: today)
        let later = chequingQFX
            .replacingOccurrences(of: "</BANKTRANLIST>", with: "<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261208<TRNAMT>-96.10<FITID>90006<NAME>HYDRO</STMTTRN>\n</BANKTRANLIST>")
            .replacingOccurrences(of: "<LEDGERBAL><BALAMT>3184.52<DTASOF>20261204", with: "<LEDGERBAL><BALAMT>3088.42<DTASOF>20261208")
        let second = Importer.apply(try BankFormats.read(later).rows, fileName: "two.qfx", to: &data, today: today)
        expect(second.record.added == 1 && second.record.duplicates == 5, "\(second.record.added) added, \(second.record.duplicates) already here")
        expect(data.account(chequing)?.balance == 308_842 && data.account(chequing)?.balanceDate == Day(2026, 12, 8))
    }

    /// Accents and punctuation written as numbered references come out as the characters, so payee rules match.
    /// Text that was itself escaped is decoded once and no further.
    func characterReferences() throws {
        func name(_ written: String) throws -> String {
            try BankFormats.read(chequingQFX.replacingOccurrences(of: "<NAME>COFFEE SHOP", with: "<NAME>" + written)).rows[4].description
        }
        let numbered = try name("CAF&#201; L&#x2019;&#xC9;TOILE")
        expect(numbered == "CAFÉ L’ÉTOILE", numbered)
        let windows = try name("CAF&#201; L&#146;&#201;TOILE")
        expect(windows == "CAFÉ L’ÉTOILE", windows)
        let named = try name("A&amp;W &lt;DRIVE-IN&gt; &quot;N&apos; GO&quot;")
        expect(named == "A&W <DRIVE-IN> \"N' GO\"", named)
        let plain = try name("A&W; B & C &#; &#xZZ; &bogus;")
        expect(plain == "A&W; B & C &#; &#xZZ; &bogus;", plain)
        let escaped = try name("&amp;#201; &amp;lt; &amp;amp;")
        expect(escaped == "&#201; &lt; &amp;", escaped)

        // Inside a wrapped value nothing is a reference.
        let wrapped = try BankFormats.read(cardOFX.replacingOccurrences(of: "FURNITURE <BARN>", with: "R&#201;NO &amp; <BARN>")).rows[1].description
        expect(wrapped == "R&#201;NO &amp; <BARN>", wrapped)
        let outside = try BankFormats.read(cardOFX.replacingOccurrences(of: "IRON GYM", with: "GYM &#233;lite")).rows[0].description
        expect(outside == "GYM élite", outside)
    }

    /// A statement's closing balance is as of its own day, which can be after the last transaction. A balance the
    /// account already has from a day in between gives way to it, and one from a later day doesn't.
    func balanceKeepsItsOwnDay() throws {
        let asOfThe7th = chequingQFX.replacingOccurrences(of: "<LEDGERBAL><BALAMT>3184.52<DTASOF>20261204", with: "<LEDGERBAL><BALAMT>3184.52<DTASOF>20261207120000.000[-7:MST]")
        let rows = try BankFormats.read(asOfThe7th).rows
        expect(rows[4].date == Day(2026, 12, 4) && rows[4].balance == 318_452 && rows[4].balanceDate == Day(2026, 12, 7), "\(String(describing: rows[4].balanceDate))")

        func balance(after known: Day, today: Day = Day(2026, 12, 9)) -> (Cents, Day, [Day]) {
            var (data, chequing, _) = household()
            data.accounts[0].balance = 100_000
            data.accounts[0].balanceDate = known
            _ = Importer.apply(rows, fileName: "chequing.qfx", to: &data, today: today)
            return (data.account(chequing)!.balance, data.account(chequing)!.balanceDate, data.transactions.map(\.date).sorted())
        }
        // Known as of the 5th, after the last transaction (the 4th) but before the statement's balance (the 7th).
        let newer = balance(after: Day(2026, 12, 5))
        expect(newer.0 == 318_452 && newer.1 == Day(2026, 12, 7), "\(newer.0) as of \(newer.1)")
        expect(newer.2.last == Day(2026, 12, 4), "the transaction keeps its own date")
        // Known as of the 8th: the statement's balance is older, so it's left alone.
        let older = balance(after: Day(2026, 12, 8))
        expect(older.0 == 100_000 && older.1 == Day(2026, 12, 8), "\(older.0) as of \(older.1)")
        // A balance dated ahead of today counts as today's.
        let early = balance(after: Day(2026, 12, 5), today: Day(2026, 12, 6))
        expect(early.0 == 318_452 && early.1 == Day(2026, 12, 6), "\(early.0) as of \(early.1)")

        // A balance from before the last transactions goes on the newest row it covers.
        let asOfThe2nd = try BankFormats.read(chequingQFX.replacingOccurrences(of: "<LEDGERBAL><BALAMT>3184.52<DTASOF>20261204", with: "<LEDGERBAL><BALAMT>3206.01<DTASOF>20261202")).rows
        expect(asOfThe2nd.filter { $0.balance != nil }.map(\.date) == [Day(2026, 12, 2)], "\(asOfThe2nd.map(\.balance))")
    }

    /// Two accounts whose numbers and transaction ids happen to be the same (a chequing and a savings account, or
    /// accounts at two banks) each keep their own transactions.
    func sameIdsInTwoAccounts() throws {
        func statement(_ type: String, _ payee: String) -> String {
            """
            OFXHEADER:100
            <OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS>
            <BANKACCTFROM><BANKID>000200000<ACCTID>0004410<ACCTTYPE>\(type)</BANKACCTFROM>
            <BANKTRANLIST>
            <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261201<TRNAMT>-25.00<FITID>1<NAME>\(payee)</STMTTRN>
            <STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20261203<TRNAMT>40.00<FITID>2<NAME>\(payee) REFUND</STMTTRN>
            </BANKTRANLIST>
            </STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
            """
        }
        var data = Seed.blank(today: Day(2026, 12, 7))
        let chequing = Account(name: "Chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 10, 1), importKey: "Checking 0004410")
        let savings = Account(name: "Savings", kind: .savings, balance: 0, balanceDate: Day(2026, 10, 1), importKey: "Savings 0004410")
        data.accounts = [chequing, savings]
        let today = Day(2026, 12, 7)
        let one = Importer.apply(try BankFormats.read(statement("CHECKING", "HARDWARE STORE")).rows, fileName: "chequing.ofx", to: &data, today: today)
        let two = Importer.apply(try BankFormats.read(statement("SAVINGS", "BOOKSHOP")).rows, fileName: "savings.ofx", to: &data, today: today)
        expect(one.record.added == 2 && two.record.added == 2 && two.record.duplicates == 0, "\(two.record.added) added, \(two.record.duplicates) skipped")
        expect(data.transactions.filter { $0.accountID == savings.id }.map(\.payee).sorted() == ["BOOKSHOP", "BOOKSHOP REFUND"])
        // Each still knows its own: the same file again adds nothing.
        let again = Importer.apply(try BankFormats.read(statement("SAVINGS", "BOOKSHOP")).rows, fileName: "savings.ofx", to: &data, today: today)
        expect(again.record.added == 0 && again.record.duplicates == 2 && data.transactions.count == 4)
    }

    /// A statement for an account the app doesn't have says which, and one with nothing in it says so.
    func unknownAndEmpty() throws {
        var data = Seed.blank(today: Day(2026, 12, 7))
        data.accounts = []
        let outcome = Importer.apply(try BankFormats.read(cardOFX).rows, fileName: "visa.ofx", to: &data, today: Day(2026, 12, 7))
        expect(outcome.record.added == 0 && outcome.unknownAccounts == ["Card 4500000000005560"], "\(outcome.unknownAccounts)")
        let empty = "OFXHEADER:100\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><BANKACCTFROM><ACCTID>1</BANKACCTFROM><BANKTRANLIST></BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>"
        var threw = false
        do { _ = try BankFormats.read(empty) } catch { threw = true }
        expect(threw, "an empty statement is refused")
        // Dates and amounts the reader can't make sense of are left out; the rest still come in.
        expect(OFX.day("2026130112") == nil && OFX.day("20260230") == nil && OFX.day("20261204120000[-5:EST]") == Day(2026, 12, 4))
        expect(OFX.amount("12,34") == 1_234 && OFX.amount("+1,234.56") == 123_456 && OFX.amount("-0.5") == -50 && OFX.amount("n/a") == nil)
        // The CSV formats are still told apart from OFX.
        expect(try BankFormats.read(ImportTests().accountColumnCSV).format == "Bank CSV")
    }

    /// Exports saved the way older Windows software does (accents and curly quotes in Windows-1252), or with a
    /// byte-order mark in front, read the same as plain UTF-8.
    func olderEncodings() throws {
        let french = chequingQFX.replacingOccurrences(of: "COFFEE SHOP", with: "CAFÉ L’ÉTOILE")
        func descriptions(_ data: Data) throws -> [String] {
            guard let text = BankFormats.text(from: data) else { return [] }
            return try BankFormats.read(text).rows.map(\.description)
        }
        let windows = french.data(using: .windowsCP1252)!
        expect(String(data: windows, encoding: .utf8) == nil, "these bytes aren't UTF-8")
        let read = try descriptions(windows).last
        expect(read == "CAFÉ L’ÉTOILE", read ?? "nothing")
        expect(try descriptions(Data(french.utf8)).last == "CAFÉ L’ÉTOILE", "UTF-8 as before")
        expect(try descriptions(french.data(using: .utf16)!).last == "CAFÉ L’ÉTOILE", "UTF-16 with its mark")

        // A mark in front of a CSV must not hide its first column's name.
        let marked = Data([0xEF, 0xBB, 0xBF]) + Data(ImportTests().accountColumnCSV.utf8)
        let text = BankFormats.text(from: marked) ?? ""
        expect(try BankFormats.read(text).format == "Bank CSV" && text.first == "\"", "the mark is gone")
        expect(try BankFormats.read(text).rows.count == 6)
    }
}

extension StatementChecks: CheckList {
    static var checks: [Check] {
        [
            ("readsTheTaggedForm", { try StatementChecks().readsTheTaggedForm() }),
            ("readsTheXMLForm", { try StatementChecks().readsTheXMLForm() }),
            ("importsAndSetsBalances", { try StatementChecks().importsAndSetsBalances() }),
            ("overlappingDownloadAddsOnlyWhatIsNew", { try StatementChecks().overlappingDownloadAddsOnlyWhatIsNew() }),
            ("characterReferences", { try StatementChecks().characterReferences() }),
            ("balanceKeepsItsOwnDay", { try StatementChecks().balanceKeepsItsOwnDay() }),
            ("sameIdsInTwoAccounts", { try StatementChecks().sameIdsInTwoAccounts() }),
            ("unknownAndEmpty", { try StatementChecks().unknownAndEmpty() }),
            ("olderEncodings", { try StatementChecks().olderEncodings() }),
        ]
    }
}
