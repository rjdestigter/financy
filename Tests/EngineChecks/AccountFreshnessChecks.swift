import Foundation
import FinanceCore

/// How up to date each account's statements are (#262): the last day they cover, the cycle they usually come on,
/// and whether they're late. Made-up households only.
struct AccountFreshnessChecks {
    let today = Day(2026, 12, 7)

    func row(_ a: Account, _ day: Day, _ n: Int) -> Transaction {
        Transaction(accountID: a.id, date: day, payee: "Made-up row \(n)", amount: -1_000, importHash: "made-up|\(a.name)|\(n)")
    }

    func record(_ day: Day, _ names: [String], problem: String? = nil) -> ImportRecord {
        ImportRecord(date: day.date.addingTimeInterval(12 * 3600), fileName: "made-up.csv", accountNames: names, problem: problem)
    }

    /// Chequing with rows to Nov 28 and a statement balance as of Dec 4; a Visa it pays, with statements to Oct 28;
    /// a store card nobody pays from chequing, also to Oct 28; savings with none; a Wealthsimple account; an investment
    /// and a mortgage, which get no statements.
    func household() -> (data: AppData, cheq: Account, visa: Account, store: Account, savings: Account, ws: Account) {
        let cheq = Account(name: "Chequing", kind: .chequing, balance: 250_000, balanceDate: Day(2026, 12, 4), importKey: "cheq-0")
        var visa = Account(name: "Visa", kind: .creditCard, balance: -40_000, balanceDate: Day(2026, 10, 28), importKey: "visa-0")
        visa.paidFrom = cheq.id
        visa.cardHabit = .statementInFull(statementDay: 20, dueDay: 12)
        let store = Account(name: "Store card", kind: .creditCard, balance: -9_000, balanceDate: Day(2026, 10, 20))
        let savings = Account(name: "Savings", kind: .savings, balance: 500_000, balanceDate: Day(2026, 9, 1))
        var ws = Account(name: "Wealthsimple Cash", kind: .savings, balance: 120_000, balanceDate: Day(2026, 9, 1))
        ws.wealthsimpleID = "made-up-ws"
        let tfsa = Account(name: "TFSA", kind: .investment, balance: 900_000, balanceDate: today)
        let mortgage = Account(name: "Mortgage", kind: .mortgage, balance: -30_000_000, balanceDate: Day(2026, 12, 1))
        let rows = [row(cheq, Day(2026, 11, 20), 1), row(cheq, Day(2026, 11, 28), 2),
                    row(visa, Day(2026, 10, 1), 3), row(visa, Day(2026, 10, 28), 4),
                    row(store, Day(2026, 10, 28), 5), row(ws, Day(2026, 8, 30), 6),
                    // Typed in by hand: doesn't count as a statement.
                    Transaction(accountID: savings.id, date: Day(2026, 12, 6), payee: "Typed in", amount: -500)]
        let data = AppData(accounts: [cheq, visa, store, savings, ws, tfsa, mortgage], transactions: rows)
        return (data, cheq, visa, store, savings, ws)
    }

    /// The household on Dec 7: dates, ages, which are late, and which of those the Overview headline names.
    func example() {
        let (d, cheq, visa, store, savings, ws) = household()
        let f = d.freshness(today: today)
        // Oldest first, a tie in the order listed, without a date last; the investment and the mortgage aren't listed.
        expect(f.map(\.accountID) == [ws.id, visa.id, store.id, cheq.id, savings.id], "\(f.map { d.account($0.accountID)?.name ?? "?" })")
        func of(_ a: Account) -> AccountFreshness? { f.first { $0.accountID == a.id } }
        // The statement's balance is as of Dec 4, later than its last row on Nov 28.
        expect(of(cheq)?.through == Day(2026, 12, 4) && of(cheq)?.age == 3 && of(cheq)?.isLate == false, "\(String(describing: of(cheq)))")
        // 40 days old, past 31 days and 7 days' leeway.
        expect(of(visa)?.through == Day(2026, 10, 28) && of(visa)?.age == 40 && of(visa)?.cycleDays == 31 && of(visa)?.isLate == true)
        expect(of(store)?.isLate == true)
        // A typed-in entry isn't a statement; a download is never late.
        expect(of(savings)?.state == .noStatements && of(savings)?.through == nil && of(savings)?.isLate == false)
        expect(of(ws)?.state == .downloaded && of(ws)?.through == Day(2026, 9, 1) && of(ws)?.isLate == false)
        // The headline rests on chequing and the cards it pays: the Visa, not the store card.
        expect(d.lateBehind(cheq.id, in: f).map(\.accountID) == [visa.id])
        expect(d.lateBehind(savings.id, in: f).isEmpty)
        // A card with no payment habit isn't in chequing's forecast, so it isn't named either.
        var noHabit = d
        noHabit.accounts[1].cardHabit = nil
        expect(noHabit.lateBehind(cheq.id, in: noHabit.freshness(today: today)).isEmpty)

        // On the boundary: 38 days old isn't late, 39 is.
        let visaOn = { (day: Day) in d.freshness(today: day).first { $0.accountID == visa.id } }
        expect(visaOn(Day(2026, 12, 5))?.isLate == false && visaOn(Day(2026, 12, 6))?.isLate == true)

        // Weekly downloads of chequing make its cycle 7 days, late after 10.
        var weekly = d
        weekly.imports = (0..<4).map { record(Day(2026, 11, 6).adding(days: 7 * $0), ["Chequing"]) }
        let wk = { (day: Day) in weekly.freshness(today: day).first { $0.accountID == cheq.id } }
        expect(wk(Day(2026, 12, 14))?.cycleDays == 7 && wk(Day(2026, 12, 14))?.isLate == false && wk(Day(2026, 12, 15))?.isLate == true,
               "\(String(describing: wk(Day(2026, 12, 15))))")
        // Two gaps aren't enough to go by; failed imports, and other accounts' files, don't count.
        var few = d
        few.imports = (0..<3).map { record(Day(2026, 11, 6).adding(days: 7 * $0), ["Chequing"]) }
            + [record(Day(2026, 12, 1), ["Chequing"], problem: "Not a statement"), record(Day(2026, 12, 2), ["Visa"])]
        expect(few.freshness(today: today).first { $0.accountID == cheq.id }?.cycleDays == 31)
        // Daily downloads count as weekly; quarterly ones as a little over a month.
        var daily = d, quarterly = d
        daily.imports = (0..<5).map { record(Day(2026, 11, 1).adding(days: $0), ["Chequing"]) }
        quarterly.imports = (0..<4).map { record(Day(2026, 1, 1).adding(days: 90 * $0), ["Chequing"]) }
        expect(daily.freshness(today: today).first { $0.accountID == cheq.id }?.cycleDays == 7)
        expect(quarterly.freshness(today: today).first { $0.accountID == cheq.id }?.cycleDays == 35)
        // An even number of gaps takes the two middle ones' average: 7, 7, 31 and 31 days make 19.
        var even = d
        even.imports = [Day(2026, 9, 1), Day(2026, 9, 8), Day(2026, 9, 15), Day(2026, 10, 16), Day(2026, 11, 16)]
            .map { record($0, ["Chequing"]) }
        expect(even.freshness(today: today).first { $0.accountID == cheq.id }?.cycleDays == 19)

        // Still waiting for its first balance, after a file with no balances: its rows count, not the placeholder date.
        var waiting = d
        var loan = Account(name: "Loan", kind: .loan, balance: 0, balanceDate: today)
        loan.waitingForBalance = true
        waiting.accounts.append(loan)
        waiting.transactions.append(row(loan, Day(2026, 10, 1), 7))
        let l = waiting.freshness(today: today).first { $0.accountID == loan.id }
        expect(l?.state == .statements && l?.through == Day(2026, 10, 1) && l?.isLate == true, "\(String(describing: l))")
    }

    /// What the screens say for each kind of date.
    func wording() {
        let (d, cheq, _, _, savings, ws) = household()
        let f = d.freshness(today: today)
        func phrase(_ a: Account, _ day: Day) -> String? { d.freshness(today: day).first { $0.accountID == a.id }?.phrase(today: day) }
        expect(phrase(cheq, today) == "through Dec 4", "\(String(describing: phrase(cheq, today)))")
        expect(phrase(cheq, Day(2027, 1, 3)) == "through Dec 4, 2026")
        expect(phrase(savings, today) == "no statements yet")
        expect(phrase(ws, today) == "updated Sep 1")
        expect(f.first { $0.accountID == cheq.id }?.day(today: today) == "Dec 4")
    }

    /// The demo household on every day for a year: each statement account is listed once and nothing else is; no
    /// date is after today; late means older than the cycle plus its leeway; and a statement row imported today makes
    /// that account current without moving any other account's date.
    func invariant() {
        let start = AppStates.today
        let base = Demo.make(today: start)
        let statementIDs = Set(base.accounts.filter { AccountFreshness.statementKinds.contains($0.kind) }.map(\.id))
        expect(!statementIDs.isEmpty)
        for k in stride(from: 0, through: 365, by: 3) {
            let day = start.adding(days: k)
            let f = base.freshness(today: day)
            expect(f.count == statementIDs.count && Set(f.map(\.accountID)) == statementIDs, "day \(day)")
            for x in f {
                expect(AccountFreshness.cycleDayRange.contains(x.cycleDays), "cycle \(x.cycleDays)")
                guard let through = x.through, let age = x.age else { expect(!x.isLate); continue }
                expect(through <= day && age == through.days(until: day), "\(through) on \(day)")
                expect(x.isLate == (x.state == .statements && age > x.cycleDays + AccountFreshness.grace(x.cycleDays)), "late on \(day)")
            }
            // Oldest first.
            let dated = f.compactMap(\.through)
            expect(dated == dated.sorted(), "order on \(day)")

            guard k % 30 == 0 else { continue }
            for a in base.accounts where statementIDs.contains(a.id) && a.wealthsimpleID == nil {
                guard let key = a.importKey else { continue }
                var d = base
                Importer.apply([ParsedRow(accountText: key, date: day, description: "Made-up row", amount: -1_234, index: 0)],
                               fileName: "made-up.csv", to: &d, today: day)
                let after = d.freshness(today: day)
                let mine = after.first { $0.accountID == a.id }
                expect(mine?.through == day && mine?.isLate == false && mine?.age == 0, "\(a.name) on \(day)")
                for other in f where other.accountID != a.id {
                    expect(after.first { $0.accountID == other.accountID }?.through == other.through, "\(a.name) moved another on \(day)")
                }
            }
        }
    }

    /// Renaming an account keeps the cycle its imports give it: a file imported now records the account itself, not
    /// only its name. A new account given the old name doesn't take the history over.
    func renamedKeepsCycle() {
        let (base, cheq, _, _, _, _) = household()
        var d = base
        for k in 0..<4 {
            let day = Day(2026, 11, 6).adding(days: 7 * k)
            Importer.apply([ParsedRow(accountText: "cheq-0", date: day, description: "Made-up row", amount: -1_234, index: 0)],
                           fileName: "made-up-\(k).csv", to: &d, today: day)
            // Imported on that day, not when the checks run.
            d.imports[0].date = day.date.addingTimeInterval(12 * 3600)
        }
        expect(d.imports.allSatisfy { $0.accountIDs == [cheq.id] && $0.accountNames == ["Chequing"] }, "\(d.imports.map(\.accountIDs))")
        let cycle = { (data: AppData, id: UUID) in data.freshness(today: Day(2026, 12, 7)).first { $0.accountID == id }?.cycleDays }
        expect(cycle(d, cheq.id) == 7)
        d.accounts[0].name = "Joint chequing"
        expect(cycle(d, cheq.id) == 7, "\(String(describing: cycle(d, cheq.id)))")
        // Weekly, so its Dec 4 balance is late 11 days on, as it was before the rename.
        let late = d.freshness(today: Day(2026, 12, 15)).first { $0.accountID == cheq.id }
        expect(late?.through == Day(2026, 12, 4) && late?.isLate == true, "\(String(describing: late))")
        let other = Account(name: "Chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 12, 1))
        d.accounts.append(other)
        expect(cycle(d, other.id) == AccountFreshness.defaultCycleDays)
    }

    /// An import saved before the account was recorded reads as it did and still matches by name; one saved now
    /// keeps the account through a save and reload of the data file.
    func olderImportsMatchByName() {
        let (d, cheq, _, _, _, _) = household()
        var old = d
        old.imports = (0..<4).map { record(Day(2026, 11, 6).adding(days: 7 * $0), ["Chequing"]) }
        do {
            let json = try JSONEncoder().encode(old)
            expect(!(String(data: json, encoding: .utf8) ?? "").contains("accountIDs"), "nothing written for an older one")
            let read = try JSONDecoder.dataFile().decode(AppData.self, from: json)
            expect(read.imports == old.imports && read.imports.allSatisfy { $0.accountIDs == nil }, "reads the same")
            expect(read.freshness(today: today).first { $0.accountID == cheq.id }?.cycleDays == 7)
            // Renamed, an older import no longer names it: the default, as before.
            var renamed = read
            renamed.accounts[0].name = "Joint chequing"
            expect(renamed.freshness(today: today).first { $0.accountID == cheq.id }?.cycleDays == AccountFreshness.defaultCycleDays)
        } catch { expect(false, "\(error)") }
    }

    /// The accounts an import recorded survive a save and reload of the data file, under their own name.
    func accountIDsSurviveSaveAndReload() {
        let (base, cheq, visa, _, _, _) = household()
        var d = base
        Importer.apply([ParsedRow(accountText: "visa-0", date: Day(2026, 12, 1), description: "Made-up row", amount: -1_234, index: 0),
                        ParsedRow(accountText: "cheq-0", date: Day(2026, 12, 1), description: "Made-up row", amount: -2_345, index: 1)],
                       fileName: "made-up.csv", to: &d, today: Day(2026, 12, 1))
        let both = [cheq.id, visa.id].sorted { $0.uuidString < $1.uuidString }
        expect(d.imports.first?.accountIDs == both, "\(String(describing: d.imports.first?.accountIDs))")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-accounts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        do {
            try file.save(d)
            let text = try String(contentsOf: dir.appendingPathComponent("finances.json"), encoding: .utf8)
            expect(text.contains("\"accountIDs\""), "kept under its own name")
            let back = try file.load()
            expect(back.imports == d.imports && back.imports.first?.accountIDs == both, "\(back.imports)")
        } catch { expect(false, "\(error)") }
    }
}

extension AccountFreshnessChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { AccountFreshnessChecks().example() }),
            ("wording", { AccountFreshnessChecks().wording() }),
            ("invariant", { AccountFreshnessChecks().invariant() }),
            ("renamedKeepsCycle", { AccountFreshnessChecks().renamedKeepsCycle() }),
            ("olderImportsMatchByName", { AccountFreshnessChecks().olderImportsMatchByName() }),
            ("accountIDsSurviveSaveAndReload", { AccountFreshnessChecks().accountIDsSurviveSaveAndReload() }),
        ]
    }
}
