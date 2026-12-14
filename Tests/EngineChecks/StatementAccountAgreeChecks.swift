import Foundation
import FinanceCore

/// A statement lands in the same account whichever way it comes in. There are two ways to work out which account a
/// statement is for:
/// - a bank's file dropped on the app: `importStatement`, which reads it, makes its accounts for a household with no
///   import keys yet (`makeFirstAccounts`), and imports it with `Importer.apply`, which finds the account by its
///   import key (what `Store.importFile` does);
/// - an assistant's `add_statement`: `existingAccount`, by the account's name, or else the only one of its kind whose
///   number ends in the statement's last four digits.
///
/// The assistant's way is strict on purpose: it refuses, or makes a new account and says which ones it could have
/// been, rather than guess. A file can't be asked, so it files what its import key settles and leaves the rest for
/// Settings ("No account for …"). So the two needn't be one; these hold them to the same account whenever both
/// pick one that's there, and pin where one asks while the other picks.
///
/// Each household is built the way the app builds it: from the statements setup reads (`StatementAccounts.unknown`
/// and `addAccount(for:)`), or by `add_account`. Each statement is made up once and handed over both ways: as an
/// OFX or CSV file, and as `add_statement`'s arguments. Every account number, payee and amount here is made up.
///
/// Four digits count only where a number ends, and the kind settles two accounts with the same four (#173). A name
/// whose account ends in other digits goes by the digits (#174).
struct StatementAccountAgreeChecks {
    let today = Day(2026, 12, 7)

    /// Where a statement went.
    enum Pick: Equatable, CustomStringConvertible {
        /// Into an account that was there, by its name.
        case into(String)
        /// Into an account made for it.
        case new(String)
        /// Nowhere: refused, or left for the person to say which account it is.
        case asks

        var description: String {
            switch self {
            case .into(let name): "into \(name)"
            case .new(let name): "a new account, \(name)"
            case .asks: "asks"
            }
        }
    }

    /// One account's November, made up, to hand over both ways.
    struct Statement {
        /// The account type a bank's file gives (CHECKING, SAVINGS), or nil for a card.
        var type: String?
        /// The whole number, as the bank's own file has it.
        var number: String
        /// As the account holds it: what's owed on a card is below zero.
        var opening: Cents
        var rows: [(day: Day, words: String, amount: Cents)]

        var closing: Cents { opening + rows.reduce(0) { $0 + $1.amount } }
        var kind: String { type == nil ? "creditCard" : type == "SAVINGS" ? "savings" : "chequing" }
        static let from = Day(2026, 11, 1), to = Day(2026, 11, 30)

        static func dollars(_ c: Cents) -> String { String(format: "%.2f", Double(c) / 100) }
        static func ofxDay(_ d: Day) -> String { String(format: "%04d%02d%02d", d.year, d.month, d.day) }

        /// The bank's OFX download, in its XML form.
        var ofx: String {
            let from = type.map { "<BANKACCTFROM><BANKID>000100000</BANKID><ACCTID>\(number)</ACCTID><ACCTTYPE>\($0)</ACCTTYPE></BANKACCTFROM>" }
                ?? "<CCACCTFROM><ACCTID>\(number)</ACCTID></CCACCTFROM>"
            let list = rows.enumerated().map { n, r in
                "<STMTTRN><TRNTYPE>\(r.amount < 0 ? "DEBIT" : "CREDIT")</TRNTYPE><DTPOSTED>\(Self.ofxDay(r.day))</DTPOSTED>"
                    + "<TRNAMT>\(Self.dollars(r.amount))</TRNAMT><FITID>\(n + 1)</FITID><NAME>\(r.words)</NAME></STMTTRN>"
            }.joined(separator: "\n")
            let (msgs, trn, rs) = type == nil ? ("CREDITCARDMSGSRSV1", "CCSTMTTRNRS", "CCSTMTRS") : ("BANKMSGSRSV1", "STMTTRNRS", "STMTRS")
            return """
            <?xml version="1.0" encoding="UTF-8"?>
            <?OFX OFXHEADER="200" VERSION="211" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>
            <OFX><\(msgs)><\(trn)><\(rs)><CURDEF>CAD</CURDEF>\(from)
            <BANKTRANLIST><DTSTART>\(Self.ofxDay(Self.from))</DTSTART><DTEND>\(Self.ofxDay(Self.to))</DTEND>
            \(list)
            </BANKTRANLIST>
            <LEDGERBAL><BALAMT>\(Self.dollars(closing))</BALAMT><DTASOF>\(Self.ofxDay(Self.to))</DTASOF></LEDGERBAL>
            </\(rs)></\(trn)></\(msgs)></OFX>
            """
        }

        /// The bank's CSV download with an account column, newest first, naming the account `fullAccount`.
        func csv(_ fullAccount: String) -> String {
            var balance = closing
            var lines = ["\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\",\"Balance\""]
            for r in rows.reversed() {
                let date = String(format: "%02d/%02d/%04d 00:00:00", r.day.month, r.day.day, r.day.year)
                let debit = r.amount < 0 ? Self.dollars(-r.amount) : "0.00", credit = r.amount > 0 ? Self.dollars(r.amount) : "0.00"
                lines.append("\"\(fullAccount)\",\(date),\"\(r.words)\",\"\",\"$\(debit)\",\"$\(credit)\",\"$\(Self.dollars(balance))\"")
                balance -= r.amount
            }
            return lines.joined(separator: "\n")
        }

        /// The same statement as an assistant reads it off the page, for add_statement.
        func read(name: String, lastDigits: String? = nil) -> [String: Any] {
            let owed = type == nil
            var account: [String: Any] = ["name": name, "kind": kind]
            if let lastDigits { account["lastDigits"] = lastDigits }
            return ["account": account, "from": "\(Self.from)", "to": "\(Self.to)", "source": "november.pdf",
                    "openingBalance": Double(owed ? -opening : opening) / 100, "closingBalance": Double(owed ? -closing : closing) / 100,
                    "rows": rows.map { ["date": "\($0.day)", "description": $0.words, "amount": Double($0.amount) / 100] as [String: Any] }]
        }
    }

    func chequing(_ number: String, type: String = "CHECKING") -> Statement {
        Statement(type: type, number: number, opening: 150_000, rows: [
            (Day(2026, 11, 3), "PAYROLL HARBOUR DESIGN", 210_000), (Day(2026, 11, 5), "RENT MAPLE COURT", -165_000),
            (Day(2026, 11, 18), "GROCERY MART", -8_431),
        ])
    }

    func card(_ number: String) -> Statement {
        Statement(type: nil, number: number, opening: -50_000, rows: [
            (Day(2026, 11, 4), "HARDWARE STORE", -12_000), (Day(2026, 11, 12), "PAYMENT - THANK YOU", 50_000),
            (Day(2026, 11, 20), "BOOKSHOP", -3_050),
        ])
    }

    /// A household with no accounts yet.
    func empty() -> AppData {
        var data = Seed.blank(today: today)
        data.accounts = []
        return data
    }

    /// Accounts made the way setup makes them from each of these files, one file at a time, named as given.
    func setUp(_ files: [(text: String, name: String)]) throws -> AppData {
        var data = empty()
        for file in files {
            let rows = try BankFormats.read(file.text, accounts: data.accounts).rows
            for statement in StatementAccounts.unknown(in: rows, accounts: data.accounts, today: today) {
                data.addAccount(for: statement, name: file.name, today: today)
            }
        }
        return data
    }

    /// Accounts made by add_account, in this order.
    func made(_ accounts: [(name: String, kind: String, lastDigits: String?)]) throws -> AppData {
        var data = empty()
        for a in accounts {
            var args: [String: Any] = ["name": a.name, "kind": a.kind]
            if let digits = a.lastDigits { args["lastDigits"] = digits }
            _ = try data.runAssistantTool("add_account", args, today: today, documents: nil, client: "Claude")
        }
        return data
    }

    /// Where the rows that weren't in `before` went. A statement that went in at all went in whole: all `rows` of it.
    func pick(_ after: AppData, from before: AppData, rows: Int) -> Pick {
        let had = Set(before.transactions.map(\.id))
        let added = after.transactions.filter { !had.contains($0.id) }
        let landed = Set(added.map(\.accountID))
        guard landed.count == 1, let id = landed.first, let account = after.account(id) else {
            if landed.count > 1 { expect(false, "one statement went into \(landed.count) accounts") }
            return .asks
        }
        expect(added.count == rows, "\(added.count) of the statement's \(rows) rows went into \(account.name)")
        return before.account(id) == nil ? .new(account.name) : .into(account.name)
    }

    /// Where a dropped file goes, as `Store.importFile` takes it.
    func byFile(_ text: String, into data: AppData) throws -> Pick {
        var copy = data
        let read = try BankFormats.readOrGuess(text, accounts: copy.accounts).rows
        _ = try copy.importStatement(text, fileName: "november.ofx", today: today)
        return pick(copy, from: data, rows: read.count)
    }

    /// Where add_statement files the same statement.
    func byAssistant(_ args: [String: Any], into data: AppData) -> Pick {
        var copy = data
        do { _ = try copy.runAssistantTool("add_statement", args, today: today, documents: nil, client: "Claude") } catch { return .asks }
        return pick(copy, from: data, rows: (args["rows"] as? [Any])?.count ?? 0)
    }

    /// Two chequing accounts at different banks, each made from its bank's file: each statement finds its own
    /// account, by the file's number or by the end of it.
    func chequingAtTwoBanks() throws {
        let everyday = chequing("000-7781234"), joint = chequing("88-0045521")
        let data = try setUp([(everyday.ofx, "Everyday"), (joint.ofx, "Joint")])
        expect(data.accounts.map(\.importKey) == ["Checking 000-7781234", "Checking 88-0045521"], "\(data.accounts.map(\.importKey))")
        expect(try byFile(everyday.ofx, into: data) == .into("Everyday"))
        expect(byAssistant(everyday.read(name: "Chequing ••1234", lastDigits: "1234"), into: data) == .into("Everyday"))
        expect(byAssistant(everyday.read(name: "Everyday"), into: data) == .into("Everyday"))
        expect(try byFile(joint.ofx, into: data) == .into("Joint"))
        expect(byAssistant(joint.read(name: "Chequing ••5521", lastDigits: "5521"), into: data) == .into("Joint"))
        expect(byAssistant(joint.read(name: "Joint"), into: data) == .into("Joint"))
    }

    /// Two cards whose last four differ, made from their files: setup keeps each by its last four, and both ways
    /// find each card by them.
    func twoCards() throws {
        let visa = card("4500000000005560"), mastercard = card("5200000000007788")
        let data = try setUp([(visa.ofx, "Visa"), (mastercard.ofx, "Mastercard")])
        expect(data.accounts.map(\.importKey) == ["5560", "7788"], "\(data.accounts.map(\.importKey))")
        expect(try byFile(visa.ofx, into: data) == .into("Visa"))
        expect(byAssistant(visa.read(name: "Visa ••5560", lastDigits: "5560"), into: data) == .into("Visa"))
        expect(try byFile(mastercard.ofx, into: data) == .into("Mastercard"))
        expect(byAssistant(mastercard.read(name: "Mastercard ••7788", lastDigits: "7788"), into: data) == .into("Mastercard"))
    }

    /// A chequing and a savings account under one client number at the same bank, from its CSV with an account
    /// column. Both end in the same four digits; the kind tells them apart for the assistant, and the whole of the
    /// file's name for the file.
    func twoAtTheSameBank() throws {
        let cheq = chequing("12345678"), save = chequing("12345678", type: "SAVINGS")
        let cheqName = "Chequing Plan - 0 - 12345678-cheq-0", saveName = "Savings Plan - 0 - 12345678-save-1"
        // Savings first: the order they're in mustn't decide.
        let data = try setUp([(save.csv(saveName), "Savings"), (cheq.csv(cheqName), "Chequing")])
        expect(data.accounts.map(\.importKey) == [saveName, cheqName], "\(data.accounts.map(\.importKey))")
        expect(try byFile(cheq.csv(cheqName), into: data) == .into("Chequing"))
        expect(byAssistant(cheq.read(name: "Chequing ••5678", lastDigits: "5678"), into: data) == .into("Chequing"))
        expect(try byFile(save.csv(saveName), into: data) == .into("Savings"))
        expect(byAssistant(save.read(name: "Savings ••5678", lastDigits: "5678"), into: data) == .into("Savings"))
    }

    /// Cards made by add_account each go by their last four, and their files and statements find them.
    func cardsMadeByAddAccount() throws {
        let visa = card("4500000000005560"), mastercard = card("5200000000007788")
        let data = try made([("Visa ••5560", "creditCard", "5560"), ("Mastercard ••7788", "creditCard", "7788")])
        expect(data.accounts.map(\.importKey) == ["5560", "7788"], "\(data.accounts.map(\.importKey))")
        expect(try byFile(visa.ofx, into: data) == .into("Visa ••5560"))
        expect(byAssistant(visa.read(name: "Visa ••5560", lastDigits: "5560"), into: data) == .into("Visa ••5560"))
        expect(try byFile(mastercard.ofx, into: data) == .into("Mastercard ••7788"))
        expect(byAssistant(mastercard.read(name: "Mastercard", lastDigits: "7788"), into: data) == .into("Mastercard ••7788"))
    }

    /// A number the person typed into Settings with spaces or dashes, which the bank's file doesn't have. The file
    /// asks: an import key is found as it's written, and the import says "No account for …" so the person ties it in
    /// Settings. The assistant picks: it goes by the last four digits, wherever the spaces are.
    func numberWithSpacesOrDashes() throws {
        let everyday = chequing("000-7781234"), visa = card("4500000000005560")
        var data = empty()
        data.accounts = [Account(name: "Everyday", kind: .chequing, balance: 0, balanceDate: Statement.from, importKey: "000 778 1234"),
                         Account(name: "Visa", kind: .creditCard, balance: 0, balanceDate: Statement.from, importKey: "4500-0000-0000-5560")]
        expect(try byFile(everyday.ofx, into: data) == .asks)
        expect(byAssistant(everyday.read(name: "Chequing ••1234", lastDigits: "1234"), into: data) == .into("Everyday"))
        expect(try byFile(visa.ofx, into: data) == .asks)
        expect(byAssistant(visa.read(name: "Visa ••5560", lastDigits: "5560"), into: data) == .into("Visa"))

        // Written the way the bank writes it, dashes and all, both find it.
        data.accounts[0].importKey = "000-7781234"
        expect(try byFile(everyday.ofx, into: data) == .into("Everyday"))
        expect(byAssistant(everyday.read(name: "Chequing ••1234", lastDigits: "1234"), into: data) == .into("Everyday"))
    }

    /// An account with no number. In a household with no import keys yet, a file fills the one empty account of its
    /// kind, and the assistant finds it by its name. Given only the last four, the assistant makes a new account and
    /// names the one it could have been, so the person can undo it: it goes by name or digits, never a guess.
    func accountWithNoNumber() throws {
        let everyday = chequing("000-7781234")
        let new = Seed.blank(today: today)
        expect(new.accounts.map(\.name) == ["Chequing"] && new.accounts[0].importKey == nil)
        expect(try byFile(everyday.ofx, into: new) == .into("Chequing"))
        expect(byAssistant(everyday.read(name: "Chequing"), into: new) == .into("Chequing"))
        expect(byAssistant(everyday.read(name: "Chequing ••1234", lastDigits: "1234"), into: new) == .new("Chequing ••1234"))

        // Once another account has an import key, a file leaves an account with none for the person to tie in
        // Settings; the assistant still finds it by name.
        var keyed = new
        keyed.accounts.append(Account(name: "Visa", kind: .creditCard, balance: 0, balanceDate: Statement.from, importKey: "5560"))
        expect(try byFile(everyday.ofx, into: keyed) == .asks)
        expect(byAssistant(everyday.read(name: "Chequing"), into: keyed) == .into("Chequing"))
    }

    /// Cards made by add_account go by four digits. A Mastercard numbered 5200 1234 0000 5678 has the Visa's 1234
    /// inside its number, but four digits count only where a number ends: its file goes into the Mastercard, as the
    /// assistant files it (#173).
    func digitsInsideANumber() throws {
        let mastercard = card("5200123400005678")
        let data = try made([("Visa ••1234", "creditCard", "1234"), ("Mastercard ••5678", "creditCard", "5678")])
        expect(try byFile(mastercard.ofx, into: data) == .into("Mastercard ••5678"))
        expect(byAssistant(mastercard.read(name: "Mastercard ••5678", lastDigits: "5678"), into: data) == .into("Mastercard ••5678"))

        // Written in groups, with spaces or dashes, it's still one number that ends in 5678.
        for written in ["5200 1234 0000 5678", "5200-1234-0000-5678"] {
            expect(try byFile(card(written).ofx, into: data) == .into("Mastercard ••5678"), written)
            let visaOnly = try made([("Visa ••1234", "creditCard", "1234")])
            expect(try byFile(card(written).ofx, into: visaOnly) == .asks, written)
        }
    }

    /// A savings and a chequing account under one number, both made by add_account: both go by the same four digits.
    /// The file's type, CHECKING, says which: it goes into the chequing, as the assistant files it by kind (#173). A
    /// file that doesn't say its type settles neither: it asks, rather than going into whichever is listed first.
    func sameFourDigits() throws {
        let cheq = chequing("000-4440001")
        let data = try made([("Savings ••0001", "savings", "0001"), ("Chequing ••0001", "chequing", "0001")])
        expect(try byFile(cheq.ofx, into: data) == .into("Chequing ••0001"))
        expect(byAssistant(cheq.read(name: "Chequing ••0001", lastDigits: "0001"), into: data) == .into("Chequing ••0001"))
        let untyped = cheq.ofx.replacingOccurrences(of: "<ACCTTYPE>CHECKING</ACCTTYPE>", with: "")
        expect(try byFile(untyped, into: data) == .asks)
    }

    /// Two cards, called Visa and Visa Infinite. A statement printed "VISA ••7788" is the Visa Infinite's: its file goes
    /// there. Read with the name Visa, the assistant files it there too, though the app has a Visa: that one's number
    /// ends in 5560, so the digits say which card it is (#174). Ending in 9999, which neither does, it's refused
    /// rather than put in the Visa.
    func digitsOverName() throws {
        let infinite = card("4500000000007788")
        let data = try made([("Visa", "creditCard", "5560"), ("Visa Infinite", "creditCard", "7788")])
        expect(try byFile(infinite.ofx, into: data) == .into("Visa Infinite"))
        expect(byAssistant(infinite.read(name: "Visa", lastDigits: "7788"), into: data) == .into("Visa Infinite"))
        expect(byAssistant(infinite.read(name: "Visa ••7788", lastDigits: "7788"), into: data) == .into("Visa Infinite"), "by its digits alone")
        expect(byAssistant(infinite.read(name: "Visa", lastDigits: "9999"), into: data) == .asks)
        expect(byAssistant(infinite.read(name: "Visa", lastDigits: "5560"), into: data) == .into("Visa"))

        // A name whose digits are out of date: "Visa ••7788" now goes by 5560. The statement ending in 7788 is still
        // the Visa Infinite's, not brought back to the account its old name points at.
        var renumbered = try made([("Visa ••7788", "creditCard", "7788"), ("Visa Infinite", "creditCard", "1111")])
        renumbered.accounts[0].importKey = "5560"
        renumbered.accounts[1].importKey = "7788"
        expect(byAssistant(infinite.read(name: "Visa ••7788", lastDigits: "7788"), into: renumbered) == .into("Visa Infinite"))
    }
}

extension StatementAccountAgreeChecks: CheckList {
    static var checks: [Check] {
        [
            ("chequingAtTwoBanks", { try StatementAccountAgreeChecks().chequingAtTwoBanks() }),
            ("twoCards", { try StatementAccountAgreeChecks().twoCards() }),
            ("twoAtTheSameBank", { try StatementAccountAgreeChecks().twoAtTheSameBank() }),
            ("cardsMadeByAddAccount", { try StatementAccountAgreeChecks().cardsMadeByAddAccount() }),
            ("numberWithSpacesOrDashes", { try StatementAccountAgreeChecks().numberWithSpacesOrDashes() }),
            ("accountWithNoNumber", { try StatementAccountAgreeChecks().accountWithNoNumber() }),
            ("digitsInsideANumber", { try StatementAccountAgreeChecks().digitsInsideANumber() }),
            ("sameFourDigits", { try StatementAccountAgreeChecks().sameFourDigits() }),
            ("digitsOverName", { try StatementAccountAgreeChecks().digitsOverName() }),
        ]
    }
}
