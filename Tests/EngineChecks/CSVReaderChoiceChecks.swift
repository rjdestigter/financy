import Foundation
import FinanceCore

/// The first step of reading a CSV bank file: which reader takes it (`BankFormats.read`, then `readOrGuess`). These
/// write down the engine as it is, so the next change here can tell what it moved. Made-up files only.
///
/// The order a CSV is offered to the readers, which every check below follows:
/// 1. A first row naming the columns "FullAccount" and "DebitAmount": the reader for that bank's layout ("Bank CSV").
/// 2. A layout kept with one of the accounts that reads the file ("CSV").
/// 3. A first row with four cells or more whose first cell is three numbers split by dashes (`Day(iso:)`): the reader
///    for files with no headings ("Bank CSV without headings"). It always reads date, description, money out, money
///    in, then the account in a fifth column, or "Bank download" when there's none.
/// 4. Anything else is refused by `read`. `readOrGuess`, which setup uses, then works out the layout
///    (`CSVMapping.guess`, "CSV", with the layout and its doubts).
///
/// Known differences, pinned as they are today: files with no headings laid out another way are taken by step 3
/// (#194).
///
/// Rules already pinned elsewhere, so not copied here: how the guess finds each column (`CSVChecks`), two accounts
/// keeping the same layout (`CSVChecks.sameLayoutOnTwoAccounts`), and OFX and QFX (`StatementChecks`).
struct CSVReaderChoiceChecks {
    /// A row as read: "2026-12-01 −$1,650.00 RENT MAPLE COURT [Bank download] no balance".
    func line(_ r: ParsedRow) -> String { row(r.date, r.amount, r.description, account: r.accountText, balance: r.balance) }
    func row(_ d: Day, _ amount: Cents, _ description: String, account: String = "", balance: Cents? = nil) -> String {
        "\(d) \(Money.format(amount, sign: true)) \(description) [\(account)] \(balance.map { "balance \(Money.format($0))" } ?? "no balance")"
    }
    func lines(_ rows: [ParsedRow]) -> [String] { rows.map(line) }

    /// Whether `read` (the app's own drop, with no layout kept) refuses the file as one it doesn't know.
    func refused(_ text: String, accounts: [Account] = []) -> Bool {
        do { _ = try BankFormats.read(text, accounts: accounts); return false } catch ImportError.unrecognized { return true } catch { return false }
    }

    // MARK: - Each ready-made reader takes its own file

    /// The bank layout with an account column: a chequing and a savings account in one file, newest first. Each
    /// amount is money in less money out, with the "$" and thousands commas read; the date is month first with a
    /// time after it; and spaces in a description are closed up.
    let accountColumn = """
    "FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"
    "Chequing Plan - 0 - 55501234-cheq-0",12/04/2026 00:00:00,"Point of Sale  COFFEE SHOP","","$4.50","$0.00","$1,408.63"
    "Chequing Plan - 0 - 55501234-cheq-0",12/02/2026 00:00:00,"Transfer Out to savings","","$200.00","$0.00","$1,413.13"
    "Chequing Plan - 0 - 55501234-cheq-0",12/01/2026 00:00:00,"Bill Payment RENT MAPLE COURT","","$1,650.00","$0.00","$1,613.13"
    "Chequing Plan - 0 - 55501234-cheq-0",11/13/2026 00:00:00,"AFT Credit NORTHWIND LOGISTICS","","$0.00","$2,480.12","$3,263.13"
    "Savings Plan - 0 - 55501234-sav-0",12/02/2026 00:00:00,"Transfer In from chequing","","$0.00","$200.00","$5,200.00"
    """

    /// Its rows, worked out by hand: chequing's $3,263.13 − $1,650.00 = $1,613.13, − $200.00 = $1,413.13, − $4.50 =
    /// $1,408.63.
    func accountColumnFileGoesToItsReader() throws {
        let read = try BankFormats.readOrGuess(accountColumn)
        expect(read.format == "Bank CSV" && read.layout == nil && read.doubts.isEmpty, "\(read.format) \(read.doubts)")
        let cheq = "Chequing Plan - 0 - 55501234-cheq-0", sav = "Savings Plan - 0 - 55501234-sav-0"
        let want = [row(Day(2026, 12, 4), -450, "Point of Sale COFFEE SHOP", account: cheq, balance: 140_863),
                    row(Day(2026, 12, 2), -20_000, "Transfer Out to savings", account: cheq, balance: 141_313),
                    row(Day(2026, 12, 1), -165_000, "Bill Payment RENT MAPLE COURT", account: cheq, balance: 161_313),
                    row(Day(2026, 11, 13), 248_012, "AFT Credit NORTHWIND LOGISTICS", account: cheq, balance: 326_313),
                    row(Day(2026, 12, 2), 20_000, "Transfer In from chequing", account: sav, balance: 520_000)]
        expect(lines(read.rows) == want, "\(lines(read.rows))")
        expect(try BankFormats.read(accountColumn).format == "Bank CSV", "the app's own drop reads it the same way")
    }

    /// A card's download with no headings: date, description, money out, money in, card number. A refund and a
    /// payment are money in; there's no balance in the file.
    let headerlessCard = """
    2026-12-05,IRON GYM,42.00,,4500********5560
    2026-12-03,FURNITURE  BARN,1234.56,,4500********5560
    2026-11-28,REFUND BOOK NOOK,,18.40,4500********5560
    2026-11-20,PAYMENT THANK YOU/PAIEMENT MERCI,,500.00,4500********5560
    """

    func headerlessCardFileGoesToItsReader() throws {
        let read = try BankFormats.readOrGuess(headerlessCard)
        expect(read.format == "Bank CSV without headings" && read.layout == nil && read.doubts.isEmpty, "\(read.format) \(read.doubts)")
        let card = "4500********5560"
        let want = [row(Day(2026, 12, 5), -4_200, "IRON GYM", account: card),
                    row(Day(2026, 12, 3), -123_456, "FURNITURE BARN", account: card),
                    row(Day(2026, 11, 28), 1_840, "REFUND BOOK NOOK", account: card),
                    row(Day(2026, 11, 20), 50_000, "PAYMENT THANK YOU/PAIEMENT MERCI", account: card)]
        expect(lines(read.rows) == want, "\(lines(read.rows))")
    }

    /// A chequing download with no headings has four columns and no account: each row is the stand-in "Bank
    /// download". An empty fifth column is the same.
    func headerlessChequingFileGoesToItsReader() throws {
        let four = "2026-12-04,STREAMING CO,16.99,\n2026-12-01,RENT MAPLE COURT,1650.00,\n2026-11-13,PAYROLL NORTHWIND LOGISTICS,,2480.12\n"
        let want = [row(Day(2026, 12, 4), -1_699, "STREAMING CO", account: "Bank download"),
                    row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", account: "Bank download"),
                    row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", account: "Bank download")]
        let read = try BankFormats.readOrGuess(four)
        expect(read.format == "Bank CSV without headings" && read.layout == nil, read.format)
        expect(lines(read.rows) == want, "\(lines(read.rows))")

        let emptyFifth = four.replacingOccurrences(of: "\n", with: ",\n")
        let five = try BankFormats.readOrGuess(emptyFifth)
        expect(five.format == "Bank CSV without headings" && lines(five.rows) == want, "\(five.format) \(lines(five.rows))")
    }

    // MARK: - What goes to the guess

    /// A file with headings, though its dates are written with dashes: no ready-made reader takes it. The app's own
    /// drop refuses it, and setup works out the layout from the names: money out, money in, a running balance.
    func fileWithHeadingsGoesToTheGuess() throws {
        let headed = """
        Date,Description,Withdrawals,Deposits,Balance
        2026-11-13,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
        2026-12-01,RENT MAPLE COURT,1650.00,,1830.12
        2026-12-04,STREAMING CO,16.99,,1813.13
        """
        expect(refused(headed), "the app's own drop doesn't know it")
        let read = try BankFormats.readOrGuess(headed)
        expect(read.format == "CSV" && read.doubts.isEmpty, "\(read.format) \(read.doubts)")
        let m = read.layout
        expect(m?.header?.count == 5 && m?.date == 0 && m?.description == [1], "\(String(describing: m))")
        expect(m?.debit == 2 && m?.credit == 3 && m?.amount == nil && m?.balance == 4 && m?.account == nil, "\(String(describing: m))")
        // $3,480.12 − $1,650.00 = $1,830.12, − $16.99 = $1,813.13.
        let want = [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", balance: 348_012),
                    row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", balance: 183_012),
                    row(Day(2026, 12, 4), -1_699, "STREAMING CO", balance: 181_313)]
        expect(lines(read.rows) == want, "\(lines(read.rows))")
    }

    /// Files with no headings the reader for them doesn't take, so the guess reads them, and reads them right:
    /// - dates written with slashes;
    /// - three columns: date, description, one signed amount;
    /// - dates written with dashes and a time after them. `Day(iso:)` can't read "2026-12-01 09:30:00". The same file
    ///   without the times is taken by the reader for files with no headings, and read wrong (#194).
    func filesTheHeaderlessReaderLeavesToTheGuess() throws {
        let slashes = """
        11/13/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
        12/01/2026,RENT MAPLE COURT,1650.00,,1830.12
        12/04/2026,STREAMING CO,16.99,,1813.13
        """
        let withBalance = [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", balance: 348_012),
                           row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", balance: 183_012),
                           row(Day(2026, 12, 4), -1_699, "STREAMING CO", balance: 181_313)]
        let bySlashes = try BankFormats.readOrGuess(slashes)
        expect(bySlashes.format == "CSV" && bySlashes.layout?.debit == 2 && bySlashes.layout?.credit == 3 && bySlashes.layout?.balance == 4,
               "\(bySlashes.format) \(String(describing: bySlashes.layout))")
        expect(bySlashes.doubts.isEmpty && lines(bySlashes.rows) == withBalance, "\(bySlashes.doubts) \(lines(bySlashes.rows))")

        // One payment in among two going out: the positive one is money in, with no doubt.
        let three = "2026-11-13,PAYROLL NORTHWIND LOGISTICS,2480.12\n2026-12-01,RENT MAPLE COURT,-1650.00\n2026-12-04,COFFEE SHOP,-4.50\n"
        let byThree = try BankFormats.readOrGuess(three)
        expect(byThree.format == "CSV" && byThree.layout?.amount == 2 && byThree.layout?.amountFlipped == false && byThree.doubts.isEmpty,
               "\(byThree.format) \(String(describing: byThree.layout)) \(byThree.doubts)")
        expect(lines(byThree.rows) == [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS"),
                                       row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT"),
                                       row(Day(2026, 12, 4), -450, "COFFEE SHOP")], "\(lines(byThree.rows))")

        let timed = """
        2026-11-13 08:00:00,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
        2026-12-01 09:30:00,RENT MAPLE COURT,1650.00,,1830.12
        2026-12-04 21:05:00,STREAMING CO,16.99,,1813.13
        """
        let byTime = try BankFormats.readOrGuess(timed)
        expect(byTime.format == "CSV" && byTime.doubts.isEmpty && lines(byTime.rows) == withBalance, "\(byTime.format) \(lines(byTime.rows))")
    }

    /// Dates with slashes and the day first, newest first. "02/12/2026" and "01/12/2026" read either way round, but
    /// "13/11/2026" only reads with the day first, so the whole file is read that way with nothing to ask. Written
    /// month first, "11/13/2026" settles it the other way, to the same days.
    func dateOrderFromOneDate() throws {
        let dayFirst = """
        02/12/2026,STREAMING CO,16.99,,1613.13
        01/12/2026,RENT MAPLE COURT,1650.00,,1630.12
        13/11/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,3280.12
        """
        // Newest first: each balance is the one below it plus this row's amount. $3,280.12 − $1,650.00 = $1,630.12,
        // − $16.99 = $1,613.13.
        let want = [row(Day(2026, 12, 2), -1_699, "STREAMING CO", balance: 161_313),
                    row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", balance: 163_012),
                    row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", balance: 328_012)]
        let read = try BankFormats.readOrGuess(dayFirst)
        expect(read.format == "CSV" && read.layout?.dateOrder == .dayFirst && read.doubts.isEmpty, "\(read.format) \(String(describing: read.layout?.dateOrder)) \(read.doubts)")
        expect(lines(read.rows) == want, "\(lines(read.rows))")

        let monthFirst = dayFirst.replacingOccurrences(of: "02/12/", with: "12/02/").replacingOccurrences(of: "01/12/", with: "12/01/")
            .replacingOccurrences(of: "13/11/", with: "11/13/")
        let other = try BankFormats.readOrGuess(monthFirst)
        expect(other.layout?.dateOrder == .monthFirst && other.doubts.isEmpty && lines(other.rows) == want, "\(String(describing: other.layout?.dateOrder)) \(lines(other.rows))")
    }

    // MARK: - A kept layout

    /// A layout kept with an account comes before the reader for files with no headings, so a file with a running
    /// balance and dashed dates is read right once its layout is kept (the way out of #194 for a second file). The
    /// bank layout with an account column still comes first, even when a kept layout reads its file too.
    func keptLayoutComesBeforeTheHeaderlessReader() throws {
        let text = """
        2026-11-13,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
        2026-12-01,RENT MAPLE COURT,1650.00,,1830.12
        2026-12-02,TFR-TO 9990001,200.00,,1630.12
        2026-12-04,STREAMING CO,16.99,,1613.13
        """
        var chequing = Account(name: "Everyday Chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 10, 1))
        guard let guess = CSVMapping.guess(text) else { expect(false, "no guess"); return }
        chequing.csvMapping = guess.mapping
        let (format, rows) = try BankFormats.read(text, accounts: [chequing])
        expect(format == "CSV" && rows.allSatisfy { $0.accountID == chequing.id }, format)
        expect(lines(rows) == [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", balance: 348_012),
                               row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", balance: 183_012),
                               row(Day(2026, 12, 2), -20_000, "TFR-TO 9990001", balance: 163_012),
                               row(Day(2026, 12, 4), -1_699, "STREAMING CO", balance: 161_313)], "\(lines(rows))")
        expect(try BankFormats.read(text).format == "Bank CSV without headings", "with no layout kept")

        // A layout kept for the bank's own file, which reads it, still comes after that bank's reader.
        var savings = Account(name: "Savings", kind: .savings, balance: 0, balanceDate: Day(2026, 10, 1))
        savings.csvMapping = CSVMapping.guess(accountColumn)?.mapping
        let byKept = savings.csvMapping?.rows(from: accountColumn) ?? []
        expect(byKept.count == 5 && byKept.map(\.amount) == [-450, -20_000, -165_000, 248_012, 20_000], "the kept layout reads it: \(lines(byKept))")
        expect(try BankFormats.read(accountColumn, accounts: [chequing, savings]).format == "Bank CSV")
    }

    // MARK: - Known differences

    /// Known difference, see #194. No headings, dashed dates, and a running balance in the fifth column: date,
    /// description, money out, money in, balance. The reader for files with no headings takes it and reads the
    /// balance as the account, so each row is an account of its own and none has a balance.
    ///
    /// The right result, which the guess reads: one account, pay +$2,480.12, rent −$1,650.00, transfer −$200.00,
    /// streaming −$16.99, with balances $3,480.12, $1,830.12, $1,630.12 and $1,613.13.
    ///
    /// With the dates written day first ("13-11-2026"), `Day(iso:)` takes the day for the year and the year for the
    /// day, and the days run on past the month's end: 13-11-2026 is 1 Nov 0013 plus 2,025 days, 19 May 0019.
    func knownDifferenceHeadlessWithBalance() throws {
        let text = """
        2026-11-13,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
        2026-12-01,RENT MAPLE COURT,1650.00,,1830.12
        2026-12-02,TFR-TO 9990001,200.00,,1630.12
        2026-12-04,STREAMING CO,16.99,,1613.13
        """
        let read = try BankFormats.readOrGuess(text)
        expect(read.format == "Bank CSV without headings" && read.layout == nil && read.doubts.isEmpty, "\(read.format)")
        expect(lines(read.rows) == [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", account: "3480.12"),
                                    row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", account: "1830.12"),
                                    row(Day(2026, 12, 2), -20_000, "TFR-TO 9990001", account: "1630.12"),
                                    row(Day(2026, 12, 4), -1_699, "STREAMING CO", account: "1613.13")], "\(lines(read.rows))")

        let right = [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", balance: 348_012),
                     row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", balance: 183_012),
                     row(Day(2026, 12, 2), -20_000, "TFR-TO 9990001", balance: 163_012),
                     row(Day(2026, 12, 4), -1_699, "STREAMING CO", balance: 161_313)]
        let guess = CSVMapping.guess(text)
        expect(guess?.doubts.isEmpty == true && lines(guess?.mapping.rows(from: text) ?? []) == right, "the guess reads it right")

        let dayFirst = text.replacingOccurrences(of: "2026-11-13", with: "13-11-2026").replacingOccurrences(of: "2026-12-01", with: "01-12-2026")
            .replacingOccurrences(of: "2026-12-02", with: "02-12-2026").replacingOccurrences(of: "2026-12-04", with: "04-12-2026")
        let byDay = try BankFormats.readOrGuess(dayFirst)
        expect(byDay.format == "Bank CSV without headings", byDay.format)
        expect(byDay.rows.map(\.date) == [Day(19, 5, 19), Day(7, 6, 18), Day(8, 6, 17), Day(10, 6, 18)], "\(byDay.rows.map(\.date))")
        let dayGuess = CSVMapping.guess(dayFirst)
        expect(dayGuess?.mapping.dateOrder == .dayFirst && lines(dayGuess?.mapping.rows(from: dayFirst) ?? []) == right, "the guess reads it right")
    }

    /// Known difference, see #194. No headings, dashed dates, one signed amount and a running balance. The reader
    /// for files with no headings takes the signed amount for money out and the balance for money in, so each row
    /// is its balance less its amount: $3,480.12 − $2,480.12 = +$1,000.00, $1,830.12 − (−$1,650.00) = +$3,480.12,
    /// $1,630.12 − (−$200.00) = +$1,830.12, $1,613.13 − (−$16.99) = +$1,630.12.
    ///
    /// The right result, which the guess reads: the same four transactions and balances as with two money columns.
    func knownDifferenceHeadlessSignedAmount() throws {
        let text = """
        2026-11-13,PAYROLL NORTHWIND LOGISTICS,2480.12,3480.12
        2026-12-01,RENT MAPLE COURT,-1650.00,1830.12
        2026-12-02,TFR-TO 9990001,-200.00,1630.12
        2026-12-04,STREAMING CO,-16.99,1613.13
        """
        let read = try BankFormats.readOrGuess(text)
        expect(read.format == "Bank CSV without headings" && read.doubts.isEmpty, read.format)
        expect(lines(read.rows) == [row(Day(2026, 11, 13), 100_000, "PAYROLL NORTHWIND LOGISTICS", account: "Bank download"),
                                    row(Day(2026, 12, 1), 348_012, "RENT MAPLE COURT", account: "Bank download"),
                                    row(Day(2026, 12, 2), 183_012, "TFR-TO 9990001", account: "Bank download"),
                                    row(Day(2026, 12, 4), 163_012, "STREAMING CO", account: "Bank download")], "\(lines(read.rows))")

        let guess = CSVMapping.guess(text)
        expect(guess?.mapping.amount == 2 && guess?.mapping.balance == 3 && guess?.mapping.amountFlipped == false && guess?.doubts.isEmpty == true,
               "\(String(describing: guess?.mapping))")
        expect(lines(guess?.mapping.rows(from: text) ?? []) == [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", balance: 348_012),
                                                                 row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", balance: 183_012),
                                                                 row(Day(2026, 12, 2), -20_000, "TFR-TO 9990001", balance: 163_012),
                                                                 row(Day(2026, 12, 4), -1_699, "STREAMING CO", balance: 161_313)],
               "the guess reads it right")
    }

    /// Known difference, see #194. No headings, dashed dates, and the signed amount second: date, amount, a dash,
    /// the kind of transaction, the payee. The reader for files with no headings takes the amount for the
    /// description, the dash and the kind for money out and in (neither a number, so $0.00), and the payee for the
    /// account.
    ///
    /// The right result, which the guess reads: one account, coffee −$4.50, transfer −$200.00, rent −$1,650.00
    /// and pay +$2,480.12, each described by its payee.
    func knownDifferenceAmountInTheSecondColumn() throws {
        let text = """
        2026-12-04,-4.50,-,POS Purchase,COFFEE SHOP
        2026-12-02,-200.00,-,Transfer,TO SAVINGS 9990001
        2026-12-01,-1650.00,-,Bill Payment,RENT MAPLE COURT
        2026-11-13,2480.12,-,Payroll Deposit,NORTHWIND LOGISTICS
        """
        let read = try BankFormats.readOrGuess(text)
        expect(read.format == "Bank CSV without headings", read.format)
        expect(lines(read.rows) == [row(Day(2026, 12, 4), 0, "-4.50", account: "COFFEE SHOP"),
                                    row(Day(2026, 12, 2), 0, "-200.00", account: "TO SAVINGS 9990001"),
                                    row(Day(2026, 12, 1), 0, "-1650.00", account: "RENT MAPLE COURT"),
                                    row(Day(2026, 11, 13), 0, "2480.12", account: "NORTHWIND LOGISTICS")], "\(lines(read.rows))")

        let guess = CSVMapping.guess(text)
        expect(guess?.mapping.amount == 1 && guess?.mapping.description == [4] && guess?.doubts.isEmpty == true, "\(String(describing: guess?.mapping))")
        expect(lines(guess?.mapping.rows(from: text) ?? []) == [row(Day(2026, 12, 4), -450, "COFFEE SHOP"),
                                                                 row(Day(2026, 12, 2), -20_000, "TO SAVINGS 9990001"),
                                                                 row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT"),
                                                                 row(Day(2026, 11, 13), 248_012, "NORTHWIND LOGISTICS")],
               "the guess reads it right")
    }

    /// One amount column headed "Debit/Credit", with a minus on what went out, beside a balance (#195). A name with a
    /// word each way is one column of signed amounts: pay +$2,480.12, rent −$1,650.00, transfer −$200.00, streaming
    /// −$16.99, with nothing to ask. The balance moves by each signed amount: $3,480.12 − $1,650.00 = $1,830.12. The
    /// French download, headed "Débit/Crédit", is read the same.
    func debitCreditColumnIsSigned() throws {
        let text = """
        Date,Description,Debit/Credit,Balance
        2026-11-13,PAYROLL NORTHWIND,2480.12,3480.12
        2026-12-01,RENT MAPLE COURT,-1650.00,1830.12
        2026-12-02,TFR-TO 9990001,-200.00,1630.12
        2026-12-04,STREAMING CO,-16.99,1613.13
        """
        let signed = [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND", balance: 348_012),
                      row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", balance: 183_012),
                      row(Day(2026, 12, 2), -20_000, "TFR-TO 9990001", balance: 163_012),
                      row(Day(2026, 12, 4), -1_699, "STREAMING CO", balance: 161_313)]
        let read = try BankFormats.readOrGuess(text)
        expect(read.format == "CSV" && read.layout?.amount == 2 && read.layout?.debit == nil && read.layout?.credit == nil
               && read.layout?.balance == 3 && read.layout?.amountFlipped == false, "\(String(describing: read.layout))")
        expect(read.doubts.isEmpty && lines(read.rows) == signed, "\(read.doubts) \(lines(read.rows))")

        let french = """
        Date;Description;Débit/Crédit;Solde
        2026-11-13;PAYROLL NORTHWIND;2 480,12;3 480,12
        2026-12-01;RENT MAPLE COURT;-1 650,00;1 830,12
        2026-12-02;TFR-TO 9990001;-200,00;1 630,12
        2026-12-04;STREAMING CO;-16,99;1 613,13
        """
        let fr = try BankFormats.readOrGuess(french)
        expect(fr.layout?.separator == ";" && fr.layout?.amount == 2 && fr.layout?.balance == 3 && fr.doubts.isEmpty && lines(fr.rows) == signed, "\(lines(fr.rows))")

        // "Withdrawals/Deposits" is the same, and a column of each way, named one way each, is still a pair.
        let both = text.replacingOccurrences(of: "Debit/Credit", with: "Withdrawals / Deposits")
        let byBoth = try BankFormats.readOrGuess(both)
        expect(byBoth.layout?.amount == 2 && byBoth.doubts.isEmpty && lines(byBoth.rows) == signed, "\(lines(byBoth.rows))")
        let pair = "Date,Description,Debit,Credit,Balance\n2026-11-13,PAYROLL NORTHWIND,,2480.12,3480.12\n2026-12-01,RENT MAPLE COURT,1650.00,,1830.12\n"
        let byPair = try BankFormats.readOrGuess(pair)
        expect(byPair.layout?.debit == 2 && byPair.layout?.credit == 3 && byPair.rows.map(\.amount) == [248_012, -165_000], "\(String(describing: byPair.layout))")
    }
}
