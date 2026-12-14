import Foundation
import FinanceCore

/// The first step of reading a CSV bank file: which reader takes it (`BankFormats.read`, then `readOrGuess`). These
/// write down the engine as it is, so the next change here can tell what it moved. Made-up files only.
///
/// The order a CSV is offered to the readers, which every check below follows:
/// 1. A first row naming the columns "FullAccount" and "DebitAmount": the reader for that bank's layout ("Bank CSV").
/// 2. A layout kept with one of the accounts that reads the file ("CSV").
/// 3. A first row with four cells or more whose first cell is three numbers split by dashes (`Day(iso:)`), when
///    every such row fits its layout (`headerless`): the reader for files with no headings ("Bank CSV without
///    headings"). It always reads date, description, money out, money in, then the account in a fifth column, or
///    "Bank download" when there's none.
/// 4. Anything else is refused by `read`. `readOrGuess`, which setup uses, then works out the layout
///    (`CSVMapping.guess`, "CSV", with the layout and its doubts).
///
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
    ///   without the times goes to the guess too, as its fifth column is a balance (#194).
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

    /// A layout kept with an account comes before the reader for files with no headings: a file with a running
    /// balance and dashed dates is read by it, into that account. With no layout kept, the reader leaves that file to
    /// the guess (#194). The bank layout with an account column still comes first, even when a kept layout reads its
    /// file too.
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
        expect(refused(text), "with no layout kept, it's left to the guess (#194)")

        // A layout kept for the bank's own file, which reads it, still comes after that bank's reader.
        var savings = Account(name: "Savings", kind: .savings, balance: 0, balanceDate: Day(2026, 10, 1))
        savings.csvMapping = CSVMapping.guess(accountColumn)?.mapping
        let byKept = (try? savings.csvMapping?.rows(from: accountColumn)) ?? []
        expect(byKept.count == 5 && byKept.map(\.amount) == [-450, -20_000, -165_000, 248_012, 20_000], "the kept layout reads it: \(lines(byKept))")
        expect(try BankFormats.read(accountColumn, accounts: [chequing, savings]).format == "Bank CSV")
    }

    // MARK: - Files the reader for files with no headings doesn't fit

    /// Four rows read the same way whatever the file's layout: pay +$2,480.12, rent −$1,650.00, transfer −$200.00 and
    /// streaming −$16.99, with balances $3,480.12, $1,830.12, $1,630.12 and $1,613.13, in one account the file doesn't
    /// name.
    var withBalances: [String] {
        [row(Day(2026, 11, 13), 248_012, "PAYROLL NORTHWIND LOGISTICS", balance: 348_012),
         row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT", balance: 183_012),
         row(Day(2026, 12, 2), -20_000, "TFR-TO 9990001", balance: 163_012),
         row(Day(2026, 12, 4), -1_699, "STREAMING CO", balance: 161_313)]
    }

    /// #194. No headings, dashed dates, and a running balance in the fifth column: date, description, money out,
    /// money in, balance. A fifth column of amounts isn't an account, so the reader for files with no headings
    /// leaves it, and the guess reads it: one account, with its balances.
    ///
    /// With the dates written day first ("13-11-2026"), `Day(iso:)` would take the day for the year. A date that
    /// isn't one written year first leaves the file to the guess too, which reads the day first: the same rows.
    func headerlessWithBalanceGoesToTheGuess() throws {
        let text = """
        2026-11-13,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
        2026-12-01,RENT MAPLE COURT,1650.00,,1830.12
        2026-12-02,TFR-TO 9990001,200.00,,1630.12
        2026-12-04,STREAMING CO,16.99,,1613.13
        """
        expect(refused(text), "the reader for files with no headings leaves it")
        let read = try BankFormats.readOrGuess(text)
        expect(read.format == "CSV" && read.layout?.debit == 2 && read.layout?.credit == 3 && read.layout?.balance == 4 && read.doubts.isEmpty,
               "\(read.format) \(String(describing: read.layout)) \(read.doubts)")
        expect(lines(read.rows) == withBalances, "\(lines(read.rows))")

        let dayFirst = text.replacingOccurrences(of: "2026-11-13", with: "13-11-2026").replacingOccurrences(of: "2026-12-01", with: "01-12-2026")
            .replacingOccurrences(of: "2026-12-02", with: "02-12-2026").replacingOccurrences(of: "2026-12-04", with: "04-12-2026")
        expect(refused(dayFirst), "a date written day first isn't the reader's")
        let byDay = try BankFormats.readOrGuess(dayFirst)
        expect(byDay.format == "CSV" && byDay.layout?.dateOrder == .dayFirst && byDay.doubts.isEmpty, "\(byDay.format) \(byDay.doubts)")
        expect(lines(byDay.rows) == withBalances, "\(lines(byDay.rows))")

        // Dropped on a new household's setup, each makes one account with the four rows and a balance of $1,613.13
        // on 4 Dec, where it made four accounts with one row each.
        for file in [text, dayFirst] {
            var empty = Seed.blank(today: Day(2026, 12, 7))
            empty.accounts = []
            var draft = SetupDraft()
            draft.drops = [SetupDraft.Drop(fileName: "download.csv", text: file)]
            let built = draft.build(on: empty, today: Day(2026, 12, 7))
            let account = built.data.accounts.first
            expect(built.accounts.count == 1 && built.files.first?.problem == nil && built.data.transactions.count == 4, "\(built.accounts.map(\.name))")
            expect(account?.balance == 161_313 && account?.balanceDate == Day(2026, 12, 4), "\(String(describing: account))")
        }
    }

    /// #194. No headings, dashed dates, one signed amount and a running balance. Money out and money in both filled
    /// on a row, and a negative one, isn't the reader's layout, so the guess reads it: the signed amount, and the
    /// balance moving by it ($3,480.12 − $1,650.00 = $1,830.12).
    func headerlessSignedAmountGoesToTheGuess() throws {
        let text = """
        2026-11-13,PAYROLL NORTHWIND LOGISTICS,2480.12,3480.12
        2026-12-01,RENT MAPLE COURT,-1650.00,1830.12
        2026-12-02,TFR-TO 9990001,-200.00,1630.12
        2026-12-04,STREAMING CO,-16.99,1613.13
        """
        expect(refused(text), "the reader for files with no headings leaves it")
        let read = try BankFormats.readOrGuess(text)
        expect(read.format == "CSV" && read.layout?.amount == 2 && read.layout?.balance == 3 && read.layout?.amountFlipped == false && read.doubts.isEmpty,
               "\(String(describing: read.layout)) \(read.doubts)")
        expect(lines(read.rows) == withBalances, "\(lines(read.rows))")
    }

    /// #194. No headings, dashed dates, and the signed amount second: date, amount, a dash, the kind of transaction,
    /// the payee. A number for a description isn't the reader's layout, so the guess reads it: coffee −$4.50,
    /// transfer −$200.00, rent −$1,650.00 and pay +$2,480.12, each described by its payee.
    func amountInTheSecondColumnGoesToTheGuess() throws {
        let text = """
        2026-12-04,-4.50,-,POS Purchase,COFFEE SHOP
        2026-12-02,-200.00,-,Transfer,TO SAVINGS 9990001
        2026-12-01,-1650.00,-,Bill Payment,RENT MAPLE COURT
        2026-11-13,2480.12,-,Payroll Deposit,NORTHWIND LOGISTICS
        """
        expect(refused(text), "the reader for files with no headings leaves it")
        let read = try BankFormats.readOrGuess(text)
        expect(read.format == "CSV" && read.layout?.amount == 1 && read.layout?.description == [4] && read.doubts.isEmpty, "\(String(describing: read.layout))")
        expect(lines(read.rows) == [row(Day(2026, 12, 4), -450, "COFFEE SHOP"),
                                    row(Day(2026, 12, 2), -20_000, "TO SAVINGS 9990001"),
                                    row(Day(2026, 12, 1), -165_000, "RENT MAPLE COURT"),
                                    row(Day(2026, 11, 13), 248_012, "NORTHWIND LOGISTICS")], "\(lines(read.rows))")
    }

    /// The reader's own files still go to it: a card number of digits alone in the fifth column is an account, not
    /// an amount, and a money-out column with nothing in it is fine.
    func headerlessReaderKeepsItsOwnFiles() throws {
        let card = "2026-12-05,IRON GYM,42.00,,4500000000005560\n2026-11-20,PAYMENT THANK YOU,,500.00,4500000000005560\n"
        let read = try BankFormats.readOrGuess(card)
        expect(read.format == "Bank CSV without headings" && read.rows.map(\.amount) == [-4_200, 50_000], "\(read.format) \(lines(read.rows))")
        let deposits = "2026-12-03,INTEREST PAID,,3.10\n2026-11-30,TRANSFER IN,,200.00\n"
        expect(try BankFormats.readOrGuess(deposits).format == "Bank CSV without headings")
    }

    /// Files the reader for files with no headings would read wrong in part, so it leaves them, every row and not just
    /// the first: an amount its own reading can't parse ("1 234.56" would come out $0.00), a row with its date written
    /// another way (it would be passed over), and a fifth column of whole numbers that run with the amounts (a balance,
    /// not an account; it was four accounts with one row each).
    func headerlessReaderLeavesFilesItWouldMisread() throws {
        let spaced = "2026-12-05,IRON GYM,42.00,,4500********5560\n2026-12-03,FURNITURE BARN,\"1 234.56\",,4500********5560\n"
        expect(refused(spaced), "an amount with a space in it")
        let mixed = "2026-12-05,IRON GYM,42.00,,4500********5560\n2026/12/03,FURNITURE BARN,1234.56,,4500********5560\n"
        expect(refused(mixed), "a later row's date written with slashes")
        let short = "2026-12-05,IRON GYM,42.00,,4500********5560\n2026-12-03,FURNITURE BARN,1234.56\n"
        expect(refused(short), "a later row with three cells")
        let whole = "2026-11-13,PAYROLL NORTHWIND,,2480,3480\n2026-12-01,RENT MAPLE COURT,1650,,1830\n2026-12-04,STREAMING CO,17,,1813\n"
        expect(refused(whole), "whole-number balances")
        // The guess wants amounts written with cents, so the file is refused rather than read with its balances as accounts.
        var guessed = true
        do { _ = try BankFormats.readOrGuess(whole) } catch ImportError.unrecognized { guessed = false }
        expect(!guessed, "refused, not misread")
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

        // Mostly money in: a positive amount could as well be a card's charge, and a balance that rises with it a
        // card's balance owed, so which way the amounts go is asked, as for any single column. The file isn't misread.
        let depositHeavy = "Date,Description,Debit/Credit,Balance\n2026-11-13,PAYROLL NORTHWIND,2480.12,3480.12\n"
            + "2026-11-20,REFUND BOOK NOOK,100.00,3580.12\n2026-12-01,RENT MAPLE COURT,-1650.00,1930.12\n"
        let heavy = try BankFormats.readOrGuess(depositHeavy)
        expect(heavy.layout?.amount == 2 && heavy.doubts == [.sign], "\(String(describing: heavy.layout)) \(heavy.doubts)")

        // "Withdrawals/Deposits" is the same, and a column of each way, named one way each, is still a pair.
        let both = text.replacingOccurrences(of: "Debit/Credit", with: "Withdrawals / Deposits")
        let byBoth = try BankFormats.readOrGuess(both)
        expect(byBoth.layout?.amount == 2 && byBoth.doubts.isEmpty && lines(byBoth.rows) == signed, "\(lines(byBoth.rows))")
        let pair = "Date,Description,Debit,Credit,Balance\n2026-11-13,PAYROLL NORTHWIND,,2480.12,3480.12\n2026-12-01,RENT MAPLE COURT,1650.00,,1830.12\n"
        let byPair = try BankFormats.readOrGuess(pair)
        expect(byPair.layout?.debit == 2 && byPair.layout?.credit == 3 && byPair.rows.map(\.amount) == [248_012, -165_000], "\(String(describing: byPair.layout))")
    }
}

extension CSVReaderChoiceChecks: CheckList {
    static var checks: [Check] {
        [
            ("accountColumnFileGoesToItsReader", { try CSVReaderChoiceChecks().accountColumnFileGoesToItsReader() }),
            ("headerlessCardFileGoesToItsReader", { try CSVReaderChoiceChecks().headerlessCardFileGoesToItsReader() }),
            ("headerlessChequingFileGoesToItsReader", { try CSVReaderChoiceChecks().headerlessChequingFileGoesToItsReader() }),
            ("fileWithHeadingsGoesToTheGuess", { try CSVReaderChoiceChecks().fileWithHeadingsGoesToTheGuess() }),
            ("filesTheHeaderlessReaderLeavesToTheGuess", { try CSVReaderChoiceChecks().filesTheHeaderlessReaderLeavesToTheGuess() }),
            ("dateOrderFromOneDate", { try CSVReaderChoiceChecks().dateOrderFromOneDate() }),
            ("keptLayoutComesBeforeTheHeaderlessReader", { try CSVReaderChoiceChecks().keptLayoutComesBeforeTheHeaderlessReader() }),
            ("headerlessWithBalanceGoesToTheGuess", { try CSVReaderChoiceChecks().headerlessWithBalanceGoesToTheGuess() }),
            ("headerlessSignedAmountGoesToTheGuess", { try CSVReaderChoiceChecks().headerlessSignedAmountGoesToTheGuess() }),
            ("amountInTheSecondColumnGoesToTheGuess", { try CSVReaderChoiceChecks().amountInTheSecondColumnGoesToTheGuess() }),
            ("headerlessReaderKeepsItsOwnFiles", { try CSVReaderChoiceChecks().headerlessReaderKeepsItsOwnFiles() }),
            ("headerlessReaderLeavesFilesItWouldMisread", { try CSVReaderChoiceChecks().headerlessReaderLeavesFilesItWouldMisread() }),
            ("debitCreditColumnIsSigned", { try CSVReaderChoiceChecks().debitCreditColumnIsSigned() }),
        ]
    }
}
