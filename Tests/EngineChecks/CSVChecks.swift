import Foundation
import FinanceCore

/// CSV statements from banks the app has no ready-made reader for. The layouts follow what each bank's download
/// looks like; every account number, payee and amount is made up.
struct CSVChecks {
    /// Dates the way different banks write them. Numbers alone need to be told which comes first.
    func dates() {
        let december4 = Day(2026, 12, 4)
        for written in ["2026-12-04", "2026/12/04", "20261204", "2026-12-04T10:15:00", "2026-12-04 10:15:00", "12/04/2026 00:00:00",
                        "12/4/2026", "12-04-26", "04 Dec 2026", "4-Dec-2026", "Dec. 4, 2026", "December 4, 2026", "4 déc. 2026",
                        "12/04/2026 9:05 PM"] {
            expect(CSVText.day(written) == december4, written)
        }
        expect(CSVText.day("04/12/2026", order: .dayFirst) == december4 && CSVText.day("04/12/2026") == Day(2026, 4, 12))
        expect(CSVText.day("13/11/2026") == nil && CSVText.day("13/11/2026", order: .dayFirst) == Day(2026, 11, 13))
        expect(CSVText.day("1 juin 2026") == Day(2026, 6, 1) && CSVText.day("1 juil. 2026") == Day(2026, 7, 1) && CSVText.day("15 août 2026") == Day(2026, 8, 15))
        for written in ["", "COFFEE SHOP", "1,234.56", "1 234,56", "-4.50", "12.50", "2026-02-30", "20261304", "12345678",
                        "4500000000005560", "Payment 12 Dec", "Dec 4 2026 COFFEE", "12/04"] {
            expect(CSVText.day(written) == nil && CSVText.day(written, order: .dayFirst) == nil, written)
        }
    }

    /// Amounts the way different banks write them.
    func amounts() {
        let written: [(String, Cents?)] = [
            ("$1,234.56", 123_456), ("-1234.5", -123_450), ("(12.00)", -1_200), ("12.00-", -1_200), ("+5", 500), ("−$5.25", -525),
            ("1 234,56", 123_456), ("1.234,56", 123_456), ("12,34", 1_234), ("1,234", 123_400), ("-1650.0", -165_000), (".5", 50),
            ("0", 0), ("$0.00", 0), ("", nil), ("-", nil), ("n/a", nil), ("CAD$", nil), ("1e5", nil), ("12.34.56", nil), ("0x10", nil),
        ]
        for (text, cents) in written { expect(CSVText.amount(text) == cents, "\(text) read as \(String(describing: CSVText.amount(text)))") }
    }

    /// Columns can be separated by a comma, a semicolon or a tab, and a cell can hold the separator inside quotes.
    func separators() {
        let commas = "Date,Description,Amount\n2026-12-04,\"COFFEE; TEA, AND MORE\",-4.50\n2026-12-03,BOOKS,-20.00\n"
        expect(CSVText.separator(of: commas) == ",")
        expect(CSVText.table(commas, separator: ",")[1] == ["2026-12-04", "COFFEE; TEA, AND MORE", "-4.50"])
        // Commas for decimals, semicolons between columns.
        let semicolons = "Date;Description;Retrait;Dépôt;Solde\n2026-12-04; CAFÉ ;4,50;;1608,63\n2026-12-01;LOYER;1650,00;;1613,13\n"
        expect(CSVText.separator(of: semicolons) == ";")
        expect(CSVText.table(semicolons, separator: ";")[1] == ["2026-12-04", "CAFÉ", "4,50", "", "1608,63"])
        let tabs = "Date\tDescription\tAmount\n2026-12-04\tCOFFEE, TEA\t-4.50\n"
        expect(CSVText.separator(of: tabs) == "\t" && CSVText.table(tabs, separator: "\t")[1][1] == "COFFEE, TEA")
        expect(CSVText.tidy(" Date-Posted ") == "date posted" && CSVText.tidy("Dépôt") == "depot" && CSVText.tidy("CAD$") == "cad$")
    }

    // MARK: Layouts

    /// No header: date, description, money out, money in, running balance. Oldest first.
    let chequingNoHeader = """
    11/13/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
    12/01/2026,RENT MAPLE COURT,1650.00,,1830.12
    12/02/2026,TFR-TO 9990001,200.00,,1630.12
    12/04/2026,STREAMING CO,16.99,,1613.13
    12/04/2026,COFFEE SHOP,4.50,,1608.63
    """

    /// The same layout for a card: purchases in the first amount column, and the balance is what's owed.
    let cardNoHeader = """
    11/20/2026,PAYMENT - THANK YOU,,500.00,10.12
    12/03/2026,FURNITURE BARN,1234.56,,1244.68
    12/05/2026,IRON GYM,42.00,,1286.68
    """

    /// A header, one signed amount, two description columns, and several accounts in one file, each named.
    let severalAccounts = """
    "Account Type","Account Number","Transaction Date","Cheque Number","Description 1","Description 2","CAD$","USD$"
    Chequing,01234-5551234,11/13/2026,,"PAYROLL","NORTHWIND LOGISTICS",2480.12,,
    Chequing,01234-5551234,12/1/2026,,"RENT MAPLE COURT","",-1650.00,,
    Chequing,01234-5551234,12/4/2026,,"COFFEE SHOP","",-4.50,,
    Visa,4500000000005560,12/3/2026,,"FURNITURE BARN","ANYTOWN",-1234.56,,
    Visa,4500000000005560,12/5/2026,,"IRON GYM","",-42.00,,
    """

    /// No header: date, signed amount, a dash, the kind of transaction, the description. Newest first.
    let amountSecond = """
    12/4/2026,-4.50,-,"POS Purchase","COFFEE SHOP"
    12/4/2026,-16.99,-,"POS Purchase","STREAMING CO"
    12/2/2026,-200.00,-,"Transfer","TO SAVINGS 9990001"
    12/1/2026,-1650.00,-,"Bill Payment","RENT MAPLE COURT"
    11/13/2026,2480.12,-,"Payroll Deposit","NORTHWIND LOGISTICS"
    """

    /// Lines before the header, dates as eight digits, amounts not always written with two decimals.
    let linesBeforeHeader = """
    Following data is valid as of 20261205101500 (Year/Month/Day/Hour/Minute/Second)

    First Bank Card,Transaction Type,Date Posted, Transaction Amount,Description

    '5000111122223333',CREDIT,20261113,2480.12,[DN]PAYROLL NORTHWIND
    '5000111122223333',DEBIT,20261201,-1650.0,[PR]RENT MAPLE COURT
    '5000111122223333',DEBIT,20261204,-4.5,[PR]COFFEE SHOP
    """

    /// A header where the payee is under "Name", beside a kind and a memo.
    let nameAndMemo = """
    Date,Transaction,Name,Memo,Amount
    11/13/2026,CREDIT,PAYROLL NORTHWIND LOGISTICS,Direct deposit,2480.12
    12/1/2026,DEBIT,RENT MAPLE COURT,Pre-authorized,-1650
    12/2/2026,DEBIT,STREAMING CO,,-16.99
    12/4/2026,DEBIT,COFFEE SHOP,,-4.5
    12/5/2026,OTHER,,Interest Paid,0.37
    """

    /// No header and many columns: branch, account number, kind of account, date, a counter, description, cheque
    /// number, money out, money in, four columns for loans, balance.
    let manyColumns = """
    "CAISSE DU PLATEAU","81530001234","EOP","2026/11/13",00001,"PAIE NORTHWIND LOGISTIQUE","",,2480.12,,,,,3480.12
    "CAISSE DU PLATEAU","81530001234","EOP","2026/12/01",00002,"LOYER COUR DES ERABLES","",1650.00,,,,,,1830.12
    "CAISSE DU PLATEAU","81530001234","EOP","2026/12/04",00003,"CAFE DU COIN","",4.50,,,,,,1825.62
    """

    /// French: semicolons between columns, commas for decimals, spaces in thousands. Newest first.
    let french = """
    Date;Description;Catégorie;Retrait;Dépôt;Solde
    2026-12-04;CAFÉ DU COIN;Restaurants;4,50;;1 825,62
    2026-12-01;LOYER COUR DES ÉRABLES;Logement;1 650,00;;1 830,12
    2026-11-13;PAIE NORTHWIND LOGISTIQUE;Revenus;;2 480,12;3 480,12
    """

    /// A card that writes purchases as positive amounts, with the month named and two date columns.
    let purchasesPositive = """
    Date,Date Processed,Description,Amount
    05 Dec 2026,06 Dec 2026,IRON GYM,42.00
    03 Dec 2026,04 Dec 2026,FURNITURE BARN,"1,234.56"
    20 Nov 2026,20 Nov 2026,PAYMENT RECEIVED - THANK YOU,-500.00
    """

    func read(_ text: String, line: UInt = #line) -> (mapping: CSVMapping, doubts: Set<CSVMapping.Doubt>, rows: [ParsedRow]) {
        guard let guess = CSVMapping.guess(text) else {
            expect(false, "no guess", line: line)
            return (CSVMapping(width: 0, date: 0, description: []), [], [])
        }
        let rows = try? guess.mapping.rows(from: text)
        expect(rows != nil, "the guess doesn't read its own file", line: line)
        return (guess.mapping, guess.doubts, rows ?? [])
    }

    // MARK: Guessing

    /// No header: the pair of amount columns, and the balance that runs with them, are found from what's in them.
    func columnsWithoutAHeader() {
        let (m, doubts, rows) = read(chequingNoHeader)
        expect(m.header == nil && m.width == 5 && m.date == 0 && m.description == [1], "\(m)")
        expect(m.debit == 2 && m.credit == 3 && m.amount == nil && m.balance == 4 && m.account == nil, "\(m)")
        expect(!m.amountFlipped && !m.balanceFlipped && doubts.isEmpty, "\(doubts)")
        expect(rows.count == 5 && rows[0].amount == 248_012 && rows[1].amount == -165_000 && rows[4].amount == -450)
        expect(rows[1].date == Day(2026, 12, 1) && rows[1].description == "RENT MAPLE COURT" && rows[4].balance == 160_863)
        expect(rows[4].index < rows[3].index && rows[3].index < rows[0].index, "numbered newest first")

        // The same columns for a card: what's owed comes in as negative.
        let card = read(cardNoHeader)
        expect(card.mapping.debit == 2 && card.mapping.credit == 3 && card.mapping.balance == 4 && card.mapping.balanceFlipped && !card.mapping.amountFlipped, "\(card.mapping)")
        expect(card.rows.map(\.amount) == [50_000, -123_456, -4_200] && card.rows.last?.balance == -128_668, "\(card.rows.map(\.balance))")

        // One signed amount, and a column of words that repeats beside the one that describes.
        let second = read(amountSecond)
        expect(second.mapping.date == 0 && second.mapping.amount == 1 && second.mapping.description == [4] && second.mapping.balance == nil, "\(second.mapping)")
        expect(second.doubts.isEmpty && second.rows.first?.description == "COFFEE SHOP" && second.rows.last?.amount == 248_012)
        expect(second.rows[0].index < second.rows[4].index, "newest first already")

        // Many columns: the account number is found, and the branch's name isn't taken for the description.
        let many = read(manyColumns)
        expect(many.mapping.date == 3 && many.mapping.description == [5] && many.mapping.debit == 7 && many.mapping.credit == 8, "\(many.mapping)")
        expect(many.mapping.balance == 13 && many.mapping.account == 1 && many.mapping.width == 14 && !many.mapping.balanceFlipped, "\(many.mapping)")
        expect(many.rows.map(\.amount) == [248_012, -165_000, -450] && many.rows[0].accountText == "81530001234" && many.rows[2].balance == 182_562)
    }

    /// With a header, the names say which column is which.
    func columnsByName() {
        let (m, doubts, rows) = read(severalAccounts)
        expect(m.header?.count == 8 && m.header?[6] == "cad$" && m.date == 2 && m.account == 1, "\(m)")
        expect(m.amount == 6 && m.debit == nil && m.balance == nil && m.description == [4, 5] && doubts.isEmpty, "\(m) \(doubts)")
        expect(rows.count == 5 && rows[0].description == "PAYROLL NORTHWIND LOGISTICS" && rows[1].description == "RENT MAPLE COURT")
        expect(rows[3].accountText == "4500000000005560" && rows[3].amount == -123_456 && rows[3].date == Day(2026, 12, 3))

        // A second description column with nothing in it this time is still part of the layout, so a later file
        // that fills it in is read in full.
        let secondEmpty = severalAccounts.replacingOccurrences(of: "\"NORTHWIND LOGISTICS\"", with: "\"\"").replacingOccurrences(of: "\"ANYTOWN\"", with: "\"\"")
        let fromEmpty = read(secondEmpty)
        expect(fromEmpty.mapping.description == [4, 5] && fromEmpty.rows[0].description == "PAYROLL", "\(fromEmpty.mapping.description)")
        expect((try? fromEmpty.mapping.rows(from: severalAccounts))?.first?.description == "PAYROLL NORTHWIND LOGISTICS")

        // An account number of eight digits reads as a date on every row. The header says which column is which.
        let numberLikeADate = read("Account Number,Date,Description,Amount\n20261204,2026-11-13,PAYROLL NORTHWIND,2480.12\n20261204,2026-12-01,RENT MAPLE COURT,-1650.00\n20261204,2026-12-02,STREAMING CO,-16.99\n")
        expect(numberLikeADate.mapping.date == 1 && numberLikeADate.mapping.account == 0 && numberLikeADate.mapping.description == [2], "\(numberLikeADate.mapping)")
        expect(numberLikeADate.rows.map(\.date) == [Day(2026, 11, 13), Day(2026, 12, 1), Day(2026, 12, 2)] && numberLikeADate.rows[0].accountText == "20261204")
        // Of two date columns, the posted one, wherever it sits.
        let twoDates = read("Posted Date,Transaction Date,Description,Amount\n2026-12-03,2026-12-01,RENT MAPLE COURT,-1650.00\n2026-12-05,2026-12-04,COFFEE SHOP,-4.50\n")
        let twoDatesSwapped = read("Transaction Date,Posted Date,Description,Amount\n2026-12-01,2026-12-03,RENT MAPLE COURT,-1650.00\n2026-12-04,2026-12-05,COFFEE SHOP,-4.50\n")
        expect(twoDates.mapping.date == 0 && twoDatesSwapped.mapping.date == 1 && twoDatesSwapped.rows[0].date == Day(2026, 12, 3), "\(twoDates.mapping.date) \(twoDatesSwapped.mapping.date)")

        // Lines before the header are passed over, and a named amount needn't be written with cents.
        let before = read(linesBeforeHeader)
        expect(before.mapping.header == ["first bank card", "transaction type", "date posted", "transaction amount", "description"], "\(String(describing: before.mapping.header))")
        expect(before.mapping.date == 2 && before.mapping.amount == 3 && before.mapping.account == 0 && before.mapping.description == [4], "\(before.mapping)")
        expect(before.rows.map(\.amount) == [248_012, -165_000, -450] && before.rows[1].date == Day(2026, 12, 1) && before.rows[0].accountText.contains("3333"))

        // The payee under "Name"; a row without one is described by its memo.
        let named = read(nameAndMemo)
        expect(named.mapping.description == [2] && named.mapping.amount == 4 && named.doubts.isEmpty, "\(named.mapping) \(named.doubts)")
        expect(named.rows.map(\.description) == ["PAYROLL NORTHWIND LOGISTICS", "RENT MAPLE COURT", "STREAMING CO", "COFFEE SHOP", "Interest Paid"], "\(named.rows.map(\.description))")
        expect(named.rows[1].amount == -165_000 && named.rows[4].amount == 37)

        // French names, semicolons, commas for decimals.
        let fr = read(french)
        expect(fr.mapping.separator == ";" && fr.mapping.debit == 3 && fr.mapping.credit == 4 && fr.mapping.balance == 5 && fr.mapping.description == [1], "\(fr.mapping)")
        expect(fr.rows.map(\.amount) == [-450, -165_000, 248_012] && fr.rows[0].balance == 182_562 && fr.rows[0].description == "CAFÉ DU COIN")
        expect(fr.rows[0].index < fr.rows[2].index && !fr.mapping.balanceFlipped)
    }

    /// What a file can't settle is said, so it can be asked: whether positive means money out, and which way
    /// round a date's numbers go.
    func doubts() {
        // Most rows positive: purchases are being written as positive. A guess, so it's flagged.
        let card = read(purchasesPositive)
        expect(card.mapping.date == 0 && card.mapping.amount == 3 && card.mapping.amountFlipped && card.doubts == [.sign], "\(card.mapping) \(card.doubts)")
        expect(card.rows.map(\.amount) == [-4_200, -123_456, 50_000] && card.rows[2].date == Day(2026, 11, 20))

        // Every date reads both ways. Month first unless only day first keeps the dates in order.
        let either = read("Date,Description,Amount\n03/04/2026,COFFEE SHOP,-4.50\n05/04/2026,BOOKS,-20.00\n")
        expect(either.mapping.dateOrder == .monthFirst && either.doubts == [.dateOrder] && either.rows[0].date == Day(2026, 3, 4), "\(either.doubts)")
        let dayFirst = read("Date,Description,Amount\n02/12/2026,COFFEE SHOP,-4.50\n01/12/2026,BOOKS,-20.00\n03/11/2026,SHOES,-80.00\n")
        expect(dayFirst.mapping.dateOrder == .dayFirst && dayFirst.doubts == [.dateOrder] && dayFirst.rows[2].date == Day(2026, 11, 3), "\(dayFirst.mapping.dateOrder)")
        // One date that only reads one way settles it.
        let settled = read("Date,Description,Amount\n02/12/2026,COFFEE SHOP,-4.50\n13/11/2026,BOOKS,-20.00\n")
        expect(settled.mapping.dateOrder == .dayFirst && settled.doubts.isEmpty && settled.rows[1].date == Day(2026, 11, 13))
    }

    /// A statement with only withdrawals, or only deposits, leaves the other column empty. The layout still has
    /// both, so a later file with the other kind reads in full.
    func oneSideEmpty() {
        let onlyOut = """
        11/30/2026,RENT MAPLE COURT,1650.00,,1830.12
        12/02/2026,TFR-TO 9990001,200.00,,1630.12
        12/04/2026,COFFEE SHOP,4.50,,1625.62
        """
        let out = read(onlyOut)
        expect(out.mapping.debit == 2 && out.mapping.credit == 3 && out.mapping.amount == nil && out.mapping.balance == 4, "\(out.mapping)")
        expect(!out.mapping.balanceFlipped && out.doubts.isEmpty && out.rows.map(\.amount) == [-165_000, -20_000, -450], "\(out.doubts) \(out.rows.map(\.amount))")
        expect((try? out.mapping.rows(from: chequingNoHeader))?.map(\.amount) == [248_012, -165_000, -20_000, -1_699, -450], "the deposit in a later file is read")

        let onlyIn = "11/13/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12\n11/27/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,5960.24\n"
        let into = read(onlyIn)
        expect(into.mapping.debit == 2 && into.mapping.credit == 3 && into.mapping.balance == 4 && into.doubts.isEmpty, "\(into.mapping) \(into.doubts)")
        expect(into.rows.map(\.amount) == [248_012, 248_012] && (try? into.mapping.rows(from: chequingNoHeader))?.count == 5)

        // No balance to say which half it is: it's read as one column, flagged, and a later file with something in
        // the other column is refused, not read with those rows left out.
        let noBalance = "12/01/2026,RENT MAPLE COURT,1650.00,\n12/02/2026,TFR-TO 9990001,200.00,\n12/04/2026,COFFEE SHOP,4.50,\n"
        let unsure = read(noBalance)
        expect(unsure.mapping.amount == 2 && unsure.mapping.debit == nil && unsure.doubts.contains(.columns), "\(unsure.mapping) \(unsure.doubts)")
        let withDeposit = noBalance + "12/05/2026,PAYROLL NORTHWIND,,2480.12\n12/06/2026,BOOKS,20.00,\n12/07/2026,SHOES,80.00,\n"
        expect((try? unsure.mapping.rows(from: withDeposit)) == nil, "a row with its amount in a column the layout doesn't read")
    }

    /// Text that isn't a statement gets no guess, and a layout reads only files laid out its way.
    func whatDoesNotFit() {
        expect(CSVMapping.guess("Name,Email,Phone\nSam Sample,sam@example.com,555-0100\n") == nil)
        expect(CSVMapping.guess("Date,Amount\n2026-12-04,-4.50\n") == nil, "two columns aren't enough")
        expect(CSVMapping.guess("") == nil && CSVMapping.guess("just some words\n") == nil)

        let noHeader = read(chequingNoHeader).mapping
        expect((try? noHeader.rows(from: cardNoHeader))?.count == 3, "the same bank's other account is laid out the same")
        expect((try? noHeader.rows(from: amountSecond)) == nil && (try? noHeader.rows(from: manyColumns)) == nil && (try? noHeader.rows(from: severalAccounts)) == nil)
        // One row with a column missing among rows that fit: its cells would be read as the wrong things.
        expect((try? noHeader.rows(from: chequingNoHeader + "\n12/05/2026,REFUND,25.00,110.00\n")) == nil, "a row one column short")
        expect((try? noHeader.rows(from: chequingNoHeader + "\n12/05/2026,REFUND,,25.00,1633.63,EXTRA\n")) == nil, "a row one column over")
        let named = read(nameAndMemo).mapping
        expect((try? named.rows(from: purchasesPositive)) == nil && (try? named.rows(from: chequingNoHeader)) == nil, "a different header")
        // More rows, later, under the same header.
        expect((try? named.rows(from: nameAndMemo + "\n12/6/2026,DEBIT,BOOKSHOP,,-31.20\n"))?.count == 6)
    }

    // MARK: A layout kept with an account

    /// A household with a chequing account and a card, each findable by the last digits of its number.
    func household() -> (AppData, chequing: UUID, card: UUID) {
        var data = Seed.blank(today: Day(2026, 12, 7))
        let chequing = Account(name: "Everyday Chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 10, 1), importKey: "5551234")
        let card = Account(name: "Rewards Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 10, 1), importKey: "5560")
        data.accounts = [chequing, card]
        return (data, chequing.id, card.id)
    }

    /// Once a layout is kept with an account, files laid out that way import into it with nothing more to say:
    /// the first, and a later one that overlaps it.
    func savedLayoutReadsTheNextFile() throws {
        var (data, chequing, card) = household()
        let today = Day(2026, 12, 9)
        var refused = false
        do { _ = try BankFormats.read(chequingNoHeader, accounts: data.accounts) } catch { refused = true }
        expect(refused, "not known until a layout is kept")

        data.accounts[0].csvMapping = read(chequingNoHeader).mapping
        let (format, rows) = try BankFormats.read(chequingNoHeader, accounts: data.accounts)
        expect(format == "CSV" && rows.count == 5 && rows.allSatisfy { $0.accountID == chequing })
        let first = Importer.apply(rows, fileName: "one.csv", to: &data, today: today)
        expect(first.record.added == 5 && first.unknownAccounts.isEmpty, "\(first.record.added) added, unknown \(first.unknownAccounts)")
        expect(data.account(chequing)?.balance == 160_863 && data.account(chequing)?.balanceDate == Day(2026, 12, 4), "\(String(describing: data.account(chequing)?.balance))")

        let later = chequingNoHeader + "\n12/08/2026,HYDRO,96.10,,1512.53\n"
        let second = Importer.apply(try BankFormats.read(later, accounts: data.accounts).rows, fileName: "two.csv", to: &data, today: today)
        expect(second.record.added == 1 && second.record.duplicates == 5, "\(second.record.added) added, \(second.record.duplicates) already here")
        expect(data.account(chequing)?.balance == 151_253 && data.account(chequing)?.balanceDate == Day(2026, 12, 8))
        expect(data.transactions.count == 6 && data.transactions.allSatisfy { $0.accountID == chequing })

        // The card's statement is laid out the same way. Kept with one account only, the file is that account's,
        // and what's owed is negative.
        data.accounts[0].csvMapping = nil
        data.accounts[1].csvMapping = read(cardNoHeader).mapping
        let cards = Importer.apply(try BankFormats.read(cardNoHeader, accounts: data.accounts).rows, fileName: "visa.csv", to: &data, today: today)
        expect(cards.record.added == 3 && data.account(card)?.balance == -128_668 && data.account(card)?.balanceDate == Day(2026, 12, 5), "\(String(describing: data.account(card)?.balance))")
    }

    /// Two accounts at one bank whose statements look alike: the file can't say which it's for, so it isn't guessed.
    func sameLayoutOnTwoAccounts() throws {
        var (data, _, _) = household()
        data.accounts[0].csvMapping = read(chequingNoHeader).mapping
        data.accounts[1].csvMapping = read(cardNoHeader).mapping
        var said = ""
        do { _ = try BankFormats.read(chequingNoHeader, accounts: data.accounts) } catch { said = error.localizedDescription }
        expect(said.contains("Everyday Chequing") && said.contains("Rewards Visa"), said)
        expect(data.transactions.isEmpty)
    }

    /// A file that names its accounts finds each by its import key, whichever account the layout is kept with.
    func fileThatNamesItsAccounts() throws {
        var (data, chequing, card) = household()
        data.accounts[0].csvMapping = read(severalAccounts).mapping
        let rows = try BankFormats.read(severalAccounts, accounts: data.accounts).rows
        expect(rows.count == 5 && rows.allSatisfy { $0.accountID == nil })
        let outcome = Importer.apply(rows, fileName: "all.csv", to: &data, today: Day(2026, 12, 9))
        expect(outcome.record.added == 5 && outcome.unknownAccounts.isEmpty, "\(outcome.unknownAccounts)")
        expect(data.transactions.filter { $0.accountID == chequing }.count == 3 && data.transactions.filter { $0.accountID == card }.count == 2)

        // The card keeps the same layout without its account column. The file still says whose each row is, and
        // that's what counts: nothing new goes to the card for being the one that keeps a layout.
        var bare = read(severalAccounts).mapping
        bare.account = nil
        data.accounts[0].csvMapping = nil
        data.accounts[1].csvMapping = bare
        expect(try BankFormats.read(severalAccounts, accounts: data.accounts).rows.allSatisfy { $0.accountID == card }, "kept by one account only, it's that account's")
        data.accounts[0].csvMapping = read(severalAccounts).mapping
        for accounts in [data.accounts, data.accounts.reversed()] {
            let both = try BankFormats.read(severalAccounts, accounts: Array(accounts)).rows
            expect(both.allSatisfy { $0.accountID == nil } && both[3].accountText == "4500000000005560", "the file's own account numbers are used")
        }
    }

    /// A file with several accounts, one after the other: each account's rows are put in order by its own dates
    /// and balance, so the balance kept is each account's latest. Here the file's first date is after its last,
    /// though each account's rows run oldest first.
    func eachAccountInItsOwnOrder() throws {
        let grouped = """
        Account,Date,Description,Amount,Balance
        5551234,12/04/2026,COFFEE SHOP,-4.50,1613.13
        5551234,12/04/2026,STREAMING CO,-16.99,1596.14
        4500000000005560,11/20/2026,PAYMENT - THANK YOU,500.00,-786.68
        4500000000005560,11/20/2026,IRON GYM,-42.00,-828.68
        """
        let (m, doubts, rows) = read(grouped)
        expect(m.account == 0 && m.date == 1 && m.amount == 3 && m.balance == 4 && !m.amountFlipped && !m.balanceFlipped, "\(m) \(doubts)")
        expect(rows[1].index < rows[0].index && rows[3].index < rows[2].index, "\(rows.map(\.index))")
        var (data, chequing, card) = household()
        data.accounts[0].csvMapping = m
        _ = Importer.apply(try BankFormats.read(grouped, accounts: data.accounts).rows, fileName: "all.csv", to: &data, today: Day(2026, 12, 9))
        expect(data.account(chequing)?.balance == 159_614 && data.account(card)?.balance == -82_868, "\(String(describing: data.account(chequing)?.balance)) \(String(describing: data.account(card)?.balance))")

        // One account, one day, equal amounts, newest first: the balance says which row is the latest.
        let sameDay = "Date,Description,Amount,Balance\n12/04/2026,PARKING,-5.00,90.00\n12/04/2026,PARKING,-5.00,95.00\n"
        let newestFirst = read(sameDay).rows
        expect(newestFirst[0].index < newestFirst[1].index && newestFirst[0].balance == 9_000, "\(newestFirst.map(\.index))")
        let oldestFirst = read("Date,Description,Amount,Balance\n12/04/2026,PARKING,-5.00,95.00\n12/04/2026,PARKING,-5.00,90.00\n").rows
        expect(oldestFirst[1].index < oldestFirst[0].index, "\(oldestFirst.map(\.index))")
    }

    /// The ready-made readers still read their own files when layouts are kept, and a layout survives being saved.
    func besideTheReadyMadeReaders() throws {
        var (data, _, _) = household()
        data.accounts[0].csvMapping = read(chequingNoHeader).mapping
        data.accounts[1].csvMapping = read(purchasesPositive).mapping
        expect(try BankFormats.read(ImportTests().accountColumnCSV, accounts: data.accounts).format == "Bank CSV")
        let headerless = "2026-12-04,COFFEE SHOP,4.50,,4500********5560\n2026-12-01,PAYMENT THANK YOU,,500.00,4500********5560\n"
        expect(try BankFormats.read(headerless, accounts: data.accounts).format == "Bank CSV without headings")
        expect(try BankFormats.read(StatementChecks().chequingQFX, accounts: data.accounts).format == "QFX")

        let saved = try JSONDecoder().decode([Account].self, from: JSONEncoder().encode(data.accounts))
        expect(saved[0].csvMapping == data.accounts[0].csvMapping && saved[1].csvMapping?.amountFlipped == true)
        // An account saved before layouts existed has none.
        data.accounts[0].csvMapping = nil
        let plain = try JSONEncoder().encode(data.accounts[0])
        expect(!String(decoding: plain, as: UTF8.self).contains("csvMapping"))
        expect(try JSONDecoder().decode(Account.self, from: plain).csvMapping == nil)
    }
}

extension CSVChecks: CheckList {
    static var checks: [Check] {
        [
            ("dates", { CSVChecks().dates() }),
            ("amounts", { CSVChecks().amounts() }),
            ("separators", { CSVChecks().separators() }),
            ("columnsWithoutAHeader", { CSVChecks().columnsWithoutAHeader() }),
            ("columnsByName", { CSVChecks().columnsByName() }),
            ("doubts", { CSVChecks().doubts() }),
            ("oneSideEmpty", { CSVChecks().oneSideEmpty() }),
            ("whatDoesNotFit", { CSVChecks().whatDoesNotFit() }),
            ("savedLayoutReadsTheNextFile", { try CSVChecks().savedLayoutReadsTheNextFile() }),
            ("sameLayoutOnTwoAccounts", { try CSVChecks().sameLayoutOnTwoAccounts() }),
            ("fileThatNamesItsAccounts", { try CSVChecks().fileThatNamesItsAccounts() }),
            ("eachAccountInItsOwnOrder", { try CSVChecks().eachAccountInItsOwnOrder() }),
            ("besideTheReadyMadeReaders", { try CSVChecks().besideTheReadyMadeReaders() }),
        ]
    }
}
