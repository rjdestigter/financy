import Foundation
import FinanceCore

struct DayTests {
    func weekdays() {
        expect(Day(1970, 1, 1).weekday == 4)       // Thursday
        expect(Day(2026, 12, 5).weekday == 6)      // Saturday
        expect(Day(2027, 1, 31).weekday == 7)      // Sunday
    }
    func roundTrip() {
        for s in stride(from: -1000, to: 30000, by: 37) {
            let d = Day(serial: s)
            expect(Day(d.year, d.month, d.day) == d)
        }
    }
    func addMonthsClamps() {
        expect(Day(2027, 1, 31).adding(months: 1) == Day(2027, 2, 28))
        expect(Day(2026, 12, 15).adding(months: 1) == Day(2027, 1, 15))
    }
}

struct HolidayTests {
    func alberta2027() {
        let h = Dictionary(uniqueKeysWithValues: Holidays.holidays(2027).map { ($0.id, $0) })
        expect(h["family-day"]?.date == Day(2027, 2, 15))
        expect(h["good-friday"]?.date == Day(2027, 3, 26))
        expect(h["victoria-day"]?.date == Day(2027, 5, 24))
        expect(h["heritage-day"]?.date == Day(2027, 8, 2))
        expect(h["thanksgiving"]?.date == Day(2027, 10, 11))
        expect(h["christmas"]?.observed == Day(2027, 12, 27))
        expect(h["boxing-day"]?.observed == Day(2027, 12, 28))
        expect(h["truth-reconciliation"]?.bankClosed == false)
        expect(h["truth-reconciliation"]?.noPayroll == true)
    }
    func victoriaDayIsMondayBeforeMay25() {
        for y in 2020...2035 {
            let v = Holidays.holidays(y).first { $0.id == "victoria-day" }!.date
            expect(v.weekday == 1 && v.month == 5 && v.day >= 18 && v.day <= 24)
        }
    }
}

struct ScheduleTests {
    let cal = BusinessCalendar(years: 2026...2028)

    func salaryFollowsThePayrollCalendar() {
        // 15th and last business day, business day before, payroll calendar.
        let s = Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll, start: Day(2026, 1, 1))
        let o = s.occurrences(from: Day(2026, 9, 1), through: Day(2026, 11, 30), calendar: cal).map(\.actual)
        // Sep 15, Sep 29 (Sept 30 holiday), Oct 15, Oct 30, Nov 13 (15th is Sunday), Nov 30.
        expect(o == [Day(2026, 9, 15), Day(2026, 9, 29), Day(2026, 10, 15), Day(2026, 10, 30), Day(2026, 11, 13), Day(2026, 11, 30)])
    }

    func monthEndMovesToFriday() {
        let s = Schedule(.monthly(.last), shift: .before, start: Day(2027, 1, 1))
        let o = s.occurrences(from: Day(2027, 1, 1), through: Day(2027, 3, 31), calendar: cal)
        expect(o.map(\.actual) == [Day(2027, 1, 29), Day(2027, 2, 26), Day(2027, 3, 31)])
        expect(o[0].movedReason == "Moved from Sun Jan 31, Sunday")
    }

    func familyDayMovesMidMonthPayment() {
        let s = Schedule(.monthly(.day(15)), shift: .before, start: Day(2027, 1, 1))
        let feb = s.occurrences(from: Day(2027, 2, 1), through: Day(2027, 2, 28), calendar: cal)
        expect(feb.first?.actual == Day(2027, 2, 12))
        expect(feb.first?.movedReason?.contains("Family Day") == true)
    }

    func seventhMovesToMonday() {
        let s = Schedule(.monthly(.day(7)), shift: .after, start: Day(2026, 1, 1))
        let nov = s.occurrences(from: Day(2026, 11, 1), through: Day(2026, 11, 30), calendar: cal)
        expect(nov.first?.actual == Day(2026, 11, 9))   // Nov 7 is a Saturday
    }

    func seasonalAmountsWrapAroundYearEnd() {
        let water = AmountRule.seasonal([SeasonPeriod(11, 7, 6000), SeasonPeriod(8, 10, 12000)])
        expect(water.amount(on: Day(2027, 1, 31)) == 6000)
        expect(water.amount(on: Day(2027, 9, 30)) == 12000)
        expect(water.amount(on: Day(2027, 11, 30)) == 6000)
    }

    func weeklyFromAnchor() {
        let s = Schedule(.weekly(weeks: 1, anchor: Day(2026, 12, 2)), start: Day(2026, 1, 1))
        let o = s.occurrences(from: Day(2026, 12, 6), through: Day(2026, 12, 20), calendar: cal).map(\.actual)
        expect(o == [Day(2026, 12, 9), Day(2026, 12, 16)])
    }
}

struct MortgageTests {
    /// Balances after three payments with extra payments in between.
    func balancesAfterExtraPayments() {
        let m = MortgageSplitTests().history()
        let p = MortgageEngine.project(m, calendar: BusinessCalendar(years: 2026...2060))
        let regular = p.rows.filter { $0.kind == .regular }.prefix(3)
        let expected: [Cents] = [15_773_318, 15_547_718, 15_319_370]   // Oct 1, Nov 1, Dec 1 balances
        // Owed at the end of the day: Dec 1's extra payment comes after the regular one.
        for (row, b) in zip(regular, expected) {
            let owed = p.rows.last { $0.date == row.date }!.balance
            expect(abs(owed - b) <= 10, "\(row.date): \(owed) vs \(b)")
        }
    }

    func dailyRate() {
        let m = Sample.make().mortgage!
        expect(abs(m.dailyRate - 0.00012191) < 0.0000001)
        expect(abs(m.effectiveAnnualRate - 0.045506) < 0.000001)
    }

    func extrasPayOffEarlier() {
        let m = Sample.make().mortgage!
        let cal = BusinessCalendar(years: 2026...2060)
        let plan = MortgageEngine.project(m, calendar: cal)
        let base = MortgageEngine.project(m, calendar: cal, includeExtras: false)
        expect(plan.payoffDate! < base.payoffDate!)
        expect(plan.totalInterest < base.totalInterest)
        expect(plan.payoffDate! < m.renewalDate!)
        expect(plan.extrasByYear[2027] == 2_400_000)
    }
}

struct ImportTests {
    let accountColumnCSV = """
    "FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"
    "Chequing Plan - 0 - 12345678-cheq-0",12/05/2026 00:00:00,"Online Banking - Bill Payment - VISA 4000********3333","","$45.00","$0.00","$1,850.00"
    "Chequing Plan - 0 - 12345678-cheq-0",12/04/2026 00:00:00,"Interac e-Transfer In - SAMPLE SENDER","","$0.00","$1,000.00","$5,000.00"
    "Chequing Plan - 0 - 12345678-cheq-0",12/01/2026 00:00:00,"Transfer Out to loan 1","","$1,600.00","$0.00","$1,500.00"
    "Chequing Plan - 0 - 12345678-cheq-0",12/01/2026 00:00:00,"Cash Withdrawal phone request to mortgage paymt","","$800.00","$0.00","$3,100.00"
    "Chequing Plan - 0 - 12345678-cheq-0",11/30/2026 00:00:00,"AFT Pre-Authorized Credit ACME ROBOTICS INC | 1000001","","$0.00","$4,361.69","$4,500.00"
    "Chequing Plan - 0 - 12345678-cheq-0",11/09/2026 00:00:00,"AFT Pre-Authorized Debit LIFEGUARD INS | 000000000001","","$90.00","$0.00","$900.00"
    """

    func parsesAccountColumnCSV() throws {
        let (fmt, rows) = try BankFormats.read(accountColumnCSV)
        expect(fmt == "Bank CSV")
        expect(rows.count == 6)
        expect(rows[0].amount == -4500 && rows[0].balance == 185_000)
        expect(rows[1].amount == 100_000)
    }

    func importMatchesAndDedupes() throws {
        var data = Sample.make()
        let rows = try BankFormats.read(accountColumnCSV).rows
        let first = Importer.apply(rows, fileName: "a.csv", to: &data, today: Day(2026, 12, 5))
        expect(first.record.added == 6)
        let again = Importer.apply(rows, fileName: "a.csv", to: &data, today: Day(2026, 12, 5))
        expect(again.record.added == 0 && again.record.duplicates == 6)

        let byPayee = Dictionary(grouping: data.transactions, by: \.payee)
        let salary = byPayee["AFT Pre-Authorized Credit ACME ROBOTICS INC | 1000001"]!.first!
        expect(salary.fulfills == Day(2026, 11, 30))
        let insurance = byPayee["AFT Pre-Authorized Debit LIFEGUARD INS | 000000000001"]!.first!
        expect(insurance.fulfills == Day(2026, 11, 7))
        let mortgage = byPayee["Transfer Out to loan 1"]!.first!
        expect(mortgage.ruleID == data.mortgage!.paymentRuleID && mortgage.isTransfer)
        let incoming = byPayee["Interac e-Transfer In - SAMPLE SENDER"]!.first!
        expect(incoming.needsReview)
        expect(data.accounts.first { $0.name == "Chequing" }!.balance == 185_000)
    }

    func csvQuotes() {
        let rows = CSV.parse("a,\"b, c\",\"say \"\"hi\"\"\"\r\n1,2,3\n")
        expect(rows == [["a", "b, c", "say \"hi\""], ["1", "2", "3"]])
    }
}

struct ProjectionTests {
    func projectsAndFindsLowPoint() {
        let data = Sample.make()
        let p = ProjectionEngine.project(data, today: Day(2026, 12, 5))
        let chequing = data.accounts.first { $0.name == "Chequing" }!
        expect(p.daily[chequing.id]?.first?.balance == 185_000)
        // Dec 15 salary arrives.
        expect(p.items.contains { $0.name == "Acme Robotics" && $0.date == Day(2026, 12, 15) && $0.amount == 436_169 })
        // Cards are paid from chequing.
        expect(p.items.contains { $0.name == "Everyday Mastercard payment" && $0.accountID == chequing.id })
        let low = p.lowPoint(chequing.id, within: 45, alert: chequing.lowBalanceAlert)
        expect(low != nil)
        // The mortgage account follows the mortgage engine.
        let mortgageID = data.mortgage!.accountID
        expect(p.balance(mortgageID, on: Day(2027, 1, 2))! > -15_000_000)
    }
}

func report() {
    let data = Sample.make()
    let today = Day(2026, 12, 5)
    let p = ProjectionEngine.project(data, today: today)
    let chequing = data.accounts.first { $0.name == "Chequing" }!
    if let low = p.lowPoint(chequing.id, within: 45, alert: chequing.lowBalanceAlert) {
        print("Low:", low.day.short, Money.format(low.balance), "tight from", low.tightFrom?.short ?? "-")
    }
    for it in p.items(for: chequing.id).prefix(30) {
        print(it.date.short, it.name, Money.format(it.amount), it.movedReason ?? "", it.isLate ? "LATE" : "", Money.format(p.balance(chequing.id, on: it.date)!))
    }
    print("Payoff:", p.mortgage?.payoffDate?.medium ?? "-", "base:", p.mortgageBaseline?.payoffDate?.medium ?? "-",
          "saved:", Money.format((p.mortgageBaseline?.totalInterest ?? 0) - (p.mortgage?.totalInterest ?? 0)))
    for m in [1, 3, 6, 12] { print("Chequing in \(m) mo:", Money.format(p.balance(chequing.id, on: today.adding(months: m))!)) }
}

func importReport(_ paths: [String]) {
    var data = Sample.make()
    for p in paths {
        guard let text = try? String(contentsOfFile: p, encoding: .utf8), let (fmt, rows) = try? BankFormats.read(text) else { print("can't read", p); continue }
        let o = Importer.apply(rows, fileName: (p as NSString).lastPathComponent, to: &data, today: Day(2026, 12, 5))
        print(fmt, "added", o.record.added, "matched", o.record.matched, "review", o.record.needsReview, "unknown", o.unknownAccounts)
    }
    let review = data.transactions.filter(\.needsReview)
    let byPayee = Dictionary(grouping: review, by: { String($0.payee.prefix(40)) }).mapValues(\.count).sorted { $0.value > $1.value }
    print("Top unreviewed payees:"); for (k, v) in byPayee.prefix(15) { print("  \(v)× \(k)") }
    let p = ProjectionEngine.project(data, today: Day(2026, 12, 5))
    let chequing = data.accounts.first { $0.name == "Chequing" }!
    print("Chequing now", Money.format(data.accounts.first { $0.name == "Chequing" }!.balance), "low",
          p.lowPoint(chequing.id, within: 45, alert: 25_000).map { "\($0.day.short) \(Money.format($0.balance))" } ?? "-")
    print("Late (expected, not seen):", p.items.filter(\.isLate).map { "\($0.name) \($0.nominal)" })
    let m = data.mortgage!
    print("Mortgage", Money.format(m.balance), m.balanceDate, "bank interest:", MortgageEngine.bankInterest(transactions: data.transactions, config: m).filter { $0.key >= Day(2026, 9, 1) }.sorted { $0.key < $1.key }.map { "\($0.key) \(Money.format($0.value))" })
}

struct ManualTests {
    let today = Day(2026, 12, 5)
    func setup() -> (AppData, Account, Account) {
        let d = Sample.make()
        return (d, d.accounts.first { $0.name == "Chequing" }!, d.accounts.first { $0.name == "Visa" }!)
    }

    func cardPaymentClearsCard() {
        var (d, chequing, visa) = setup()
        let before = ProjectionEngine.project(d, today: today)
        expect(before.items.contains { $0.source == .cardPayment(visa.id) && $0.amount == -4_500 })
        let ids = Manual.record(.init(kind: .transfer, accountID: chequing.id, toAccountID: visa.id, amount: 4_500,
                                      date: today, payee: "Visa payment"), in: &d)
        expect(ids.count == 2)
        let p = ProjectionEngine.project(d, today: today)
        expect(p.daily[visa.id]?.first?.balance == 0, "card should be paid off")
        expect(p.daily[chequing.id]?.first?.balance == 185_000 - 4_500)
        expect(!p.items.contains { $0.source == .cardPayment(visa.id) && $0.detail == "Pays the current statement" })
        // Setting the balance afterwards takes the entry as included, so it isn't counted twice.
        Manual.setBalance(chequing.id, to: 180_500, today: today, in: &d, now: Date().addingTimeInterval(1))
        expect(ProjectionEngine.project(d, today: today).daily[chequing.id]?.first?.balance == 180_500)
        // Deleting one side removes both.
        Manual.delete(ids[1], in: &d)
        expect(!d.transactions.contains { ids.contains($0.id) })
    }

    func markAsPaidTakesItOffTheForecast() {
        var (d, chequing, _) = setup()
        let p1 = ProjectionEngine.project(d, today: today)
        guard let it = p1.items.first(where: {
            if case .rule = $0.source { return $0.accountID == chequing.id && $0.amount < 0 && $0.date > today } else { return false }
        }), case .rule(let rid) = it.source else { expect(false, "no rule item"); return }
        Manual.record(.init(kind: .spending, accountID: chequing.id, amount: -it.amount, date: today, payee: it.name,
                            categoryID: it.categoryID, fulfils: .init(key: rid, nominal: it.nominal)), in: &d)
        let p2 = ProjectionEngine.project(d, today: today)
        expect(!p2.items.contains { $0.id == it.id })
        expect(p2.daily[chequing.id]?.first?.balance == 185_000 + it.amount)
        expect(p2.balance(chequing.id, on: it.date) == p1.balance(chequing.id, on: it.date), "same balance once the date passes")
    }

    func skipAndRestore() {
        var (d, chequing, _) = setup()
        let p1 = ProjectionEngine.project(d, today: today)
        guard let it = p1.items.first(where: {
            if case .rule = $0.source { return $0.accountID == chequing.id && $0.date > today } else { return false }
        }), case .rule(let rid) = it.source else { expect(false, "no rule item"); return }
        Manual.skip(rule: rid, nominal: it.nominal, in: &d)
        let p2 = ProjectionEngine.project(d, today: today)
        expect(!p2.items.contains { $0.id == it.id })
        expect(p2.skipped.contains { $0.id == it.id })
        Manual.unskip(rule: rid, nominal: it.nominal, in: &d)
        expect(ProjectionEngine.project(d, today: today).items.contains { $0.id == it.id })
        expect(d.rules.first { $0.id == rid }?.skipped == nil)
    }

    func statementReplacesTypedEntry() throws {
        var (d, chequing, _) = setup()
        Manual.record(.init(kind: .spending, accountID: chequing.id, amount: 4_500, date: Day(2026, 12, 4), payee: "Visa",
                            memo: "paid it"), in: &d)
        let (_, rows) = try BankFormats.read(ImportTests().accountColumnCSV)
        let out = Importer.apply(rows, fileName: "bank.csv", to: &d, today: today)
        expect(out.record.replacedManual == 1)
        expect(!d.transactions.contains { $0.isManual })
        let t = d.transactions.first { $0.amount == -4_500 }
        expect(t?.memo == "paid it" && t?.recordedAt != nil)
        // The bank's balance is the truth; the replaced entry isn't counted on top.
        expect(ProjectionEngine.project(d, today: today).daily[chequing.id]?.first?.balance == 185_000)
    }
}

struct InterestTests {
    func paidMonthlyOnDailyBalance() {
        let today = Day(2026, 12, 5)
        var acct = Account(name: "Savings", kind: .savings, balance: 100_000, balanceDate: today)
        acct.interestRate = 0.0365 // 0.01% a day: 10¢ a day on $1,000
        let data = AppData(accounts: [acct])
        let p = ProjectionEngine.project(data, today: today, months: 2)
        let interest = p.items.filter { $0.source == .interest(acct.id) }
        expect(interest.map(\.date) == [Day(2026, 12, 31), Day(2027, 1, 31)], "\(interest.map(\.date))")
        expect(interest.first?.amount == 310, "Dec: \(interest.first?.amount ?? 0)")      // 31 days × 10¢
        expect(interest.dropFirst().first?.amount == 311, "Jan: \(interest.dropFirst().first?.amount ?? 0)") // on $1,003.10
        expect(p.balance(acct.id, on: Day(2026, 12, 31)) == 100_310)
        expect(p.balance(acct.id, on: Day(2027, 1, 31)) == 100_621)
        // No rate, no interest.
        let none = ProjectionEngine.project(AppData(accounts: [Account(name: "S", kind: .savings, balance: 100_000, balanceDate: today)]),
                                            today: today, months: 2)
        expect(none.items.isEmpty)
    }
}

struct InvestmentTests {
    func growsWithContributions() {
        let today = Day(2026, 12, 5)
        let chq = Account(name: "Chq", kind: .chequing, balance: 1_000_000, balanceDate: today)
        var rrsp = Account(name: "RRSP", kind: .investment, balance: 1_000_000, balanceDate: today)
        rrsp.registration = .rrsp
        rrsp.interestRate = 0.06
        let rule = RecurringRule(name: "Contribution", direction: .transfer, amount: .fixed(50_000),
                                 schedule: Schedule(.monthly(.day(15)), start: today), accountID: chq.id, toAccountID: rrsp.id)
        let data = AppData(accounts: [chq, rrsp], rules: [rule])
        let p = ProjectionEngine.project(data, today: today, months: 12)
        let growth = p.items.filter { $0.source == .interest(rrsp.id) }
        expect(growth.first?.name == "Expected growth")
        // Dec 5–31 only (27 days): the value today already includes Dec 1–4.
        expect(growth.first?.amount == 4_446, "Dec \(growth.first?.amount ?? 0)")
        let end = p.balance(rrsp.id, on: p.through) ?? 0
        // $10,000 growing 6% plus twelve $500 contributions is about $16,775.
        expect((1_665_000...1_690_000).contains(end), "end \(end)")
        expect(p.balance(chq.id, on: p.through) == 1_000_000 - 12 * 50_000)
        // Without a rate, only the contributions move it.
        var flat = rrsp; flat.interestRate = nil
        let q = ProjectionEngine.project(AppData(accounts: [chq, flat], rules: [rule]), today: today, months: 12)
        expect(q.balance(flat.id, on: q.through) == 1_600_000)
    }
}

struct LongRangeTests {
    /// Twenty years out: loan payments stop when it's repaid, mortgage payments stop at payoff
    /// and leave the property tax, and nothing owed goes past zero.
    func paymentsStopAtPayoff() {
        let data = Sample.make()
        let today = Day(2026, 12, 5)
        let p = ProjectionEngine.project(data, today: today, months: 240)
        let loan = data.accounts.first { $0.kind == .loan }!
        let loanEnd = p.balance(loan.id, on: p.through) ?? -1
        expect(loanEnd == 0, "loan ends at \(loanEnd)")
        expect((p.daily[loan.id] ?? []).allSatisfy { $0.balance <= 0 }, "loan never goes positive")
        guard let m = data.mortgage, let payoff = p.mortgage?.payoffDate else { expect(false, "no payoff"); return }
        let after = p.items.filter { $0.accountID == m.payFromAccountID && $0.date > payoff && $0.source == .mortgagePayment }
        expect(!after.isEmpty && after.allSatisfy { $0.name == "Property tax" && $0.toAccountID == nil }, "after payoff \(after.prefix(2))")
        let extrasAfter = p.items.filter { if case .mortgageExtra = $0.source { $0.date > payoff } else { false } }
        expect(extrasAfter.isEmpty, "extras after payoff \(extrasAfter.count)")
        expect(p.balance(m.accountID, on: p.through) == 0)
    }
}

struct AssetTests {
    /// A home grows by its yearly rate; a car can lose value. Neither counts as cash.
    func changesByYearlyRate() {
        let today = Day(2026, 12, 5)
        var home = Account(name: "Home", kind: .asset, balance: 50_000_000, balanceDate: today)
        home.interestRate = 0.03
        var car = Account(name: "Car", kind: .asset, balance: 2_000_000, balanceDate: today)
        car.interestRate = -0.15
        let p = ProjectionEngine.project(AppData(accounts: [home, car]), today: today, months: 120)
        let homeIn10 = p.balance(home.id, on: today.adding(months: 120)) ?? 0
        // $500,000 at 3% a year for 10 years is about $671,958.
        expect(abs(homeIn10 - 67_195_800) < 50_000, "home \(homeIn10)")
        let carIn10 = p.balance(car.id, on: today.adding(months: 120)) ?? 0
        // $20,000 losing 15% a year for 10 years is about $3,937.
        expect(abs(carIn10 - 393_700) < 5_000, "car \(carIn10)")
        expect(p.items.first { $0.accountID == home.id }?.name == "Change in value")
        expect(!AccountKind.asset.isCash && !AccountKind.asset.isDebt && !AccountKind.asset.earns)
    }
}

struct AutoRecordTests {
    /// Due occurrences become transactions once; a deleted one isn't recorded again; earlier ones are left alone.
    func recordsDueOccurrencesOnce() {
        let start = Day(2026, 11, 1)
        let chq = Account(name: "Chq", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 11, 30))
        var rule = RecurringRule(name: "Streaming", direction: .expense, amount: .fixed(1_699),
                                 schedule: Schedule(.monthly(.day(3)), start: start), accountID: chq.id)
        rule.autoRecordFrom = Day(2026, 12, 1)
        var data = AppData(accounts: [chq], rules: [rule])

        // Dec 2: not due yet.
        var today = Day(2026, 12, 2)
        expect(Manual.autoRecord(in: &data, projection: ProjectionEngine.project(data, today: today), today: today).isEmpty)
        // Dec 3 (a Thursday): recorded, dated the 3rd, and off the forecast.
        today = Day(2026, 12, 3)
        let done = Manual.autoRecord(in: &data, projection: ProjectionEngine.project(data, today: today), today: today)
        expect(done.count == 1 && data.transactions.count == 1, "recorded \(done.count)")
        expect(data.transactions.first?.date == today && data.transactions.first?.amount == -1_699)
        let p = ProjectionEngine.project(data, today: today)
        expect(!p.items.contains { $0.nominal == Day(2026, 12, 3) }, "still in forecast")
        expect(p.balance(chq.id, on: today) == 100_000 - 1_699)
        // Running again records nothing new.
        expect(Manual.autoRecord(in: &data, projection: p, today: today).isEmpty)
        // Delete it: it isn't recorded again.
        Manual.delete(data.transactions[0].id, in: &data)
        expect(Manual.autoRecord(in: &data, projection: ProjectionEngine.project(data, today: today), today: today).isEmpty)
        // Off by default.
        var off = AppData(accounts: [chq], rules: [rule])
        off.rules[0].autoRecordFrom = nil
        expect(Manual.autoRecord(in: &off, projection: ProjectionEngine.project(off, today: today), today: today).isEmpty)
    }
}

struct CategoryTests {
    /// Version 1 groups become a tree: a category named like its group becomes the top level,
    /// otherwise a new top-level one is made. Budget totals don't change.
    func migratesGroupsToTree() {
        func cat(_ n: String, _ g: String, _ m: Cents, irregular: Bool = false, income: Bool = false) -> FinanceCore.Category {
            Category(name: n, group: g, monthlyBudget: m, isIrregular: irregular, isIncome: income)
        }
        var data = AppData(categories: [
            cat("Mortgage", "Mortgage", 180_000), cat("Extra mortgage payments", "Mortgage", 80_000),
            cat("Groceries", "Food", 70_000), cat("Takeout", "Food", 20_000),
            cat("Utilities", "Utilities", 50_000), cat("Bank fees", "Fees", 1_500),
            cat("Travel", "Irregular", 25_000, irregular: true), cat("Salary", "Income", 0, income: true)
        ])
        data.version = 1
        let p0 = ProjectionEngine.project(data, today: Day(2026, 12, 5), months: 1)
        let before = data.categories.filter { !$0.isIncome }.reduce(0) { $0 + $1.monthlyBudget }
        data.migrate()
        expect(data.version == AppData.currentVersion)
        let names = data.topCategories.map(\.name)
        expect(names == ["Mortgage", "Food", "Utilities", "Fees", "Irregular", "Income"], "tops \(names)")
        let mortgage = data.categories.first { $0.name == "Mortgage" }!
        expect(mortgage.parentID == nil && mortgage.role == .mortgage)
        expect(data.categories.first { $0.name == "Extra mortgage payments" }?.parentID == mortgage.id)
        expect(data.categories.first { $0.name == "Extra mortgage payments" }?.role == .extraMortgage)
        let food = data.topCategories.first { $0.name == "Food" }!
        expect(data.children(of: food.id).map(\.name) == ["Groceries", "Takeout"])
        expect(data.topCategories.first { $0.name == "Irregular" }?.isIrregular == true)
        let b = BudgetEngine.month(data, projection: p0, month: Day(2026, 12, 1))
        expect(b.budgeted == before, "budgeted \(b.budgeted) vs \(before)")
        expect(b.groups.first { $0.category.name == "Mortgage" }?.planned == 260_000)
        // Running it again changes nothing.
        let count = data.categories.count
        data.migrate()
        expect(data.categories.count == count)
    }

    /// Three levels at most, spending rolls up, and merge, archive and delete keep everything consistent.
    func editsTheTree() {
        let chq = Account(name: "Chq", kind: .chequing, balance: 0, balanceDate: Day(2026, 12, 1))
        var data = AppData(accounts: [chq], categories: [FinanceCore.Category(name: "Utilities", group: "Utilities", monthlyBudget: 10_000)])
        let util = data.categories[0].id
        let elec = data.addCategory(name: "Electricity", under: util)!
        let usage = data.addCategory(name: "Usage", under: elec)!
        let fees = data.addCategory(name: "Service fees", under: elec)!
        expect(data.addCategory(name: "Too deep", under: usage) == nil, "fourth level")
        expect(data.depth(of: usage) == 3 && data.path(of: usage) == "Utilities › Electricity › Usage")
        expect(data.category(usage)?.group == "Utilities")
        // A two-level branch can't go under a second-level category.
        let water = data.addCategory(name: "Water", under: util)!
        expect(!data.canMove(elec, under: water) && data.canMove(fees, under: water) && !data.canMove(util, under: usage))

        if let i = data.categories.firstIndex(where: { $0.id == usage }) { data.categories[i].monthlyBudget = 15_000 }
        data.transactions = [
            Transaction(accountID: chq.id, date: Day(2026, 12, 2), payee: "Enmax", amount: -12_000, categoryID: usage),
            Transaction(accountID: chq.id, date: Day(2026, 12, 2), payee: "Enmax", amount: -3_000, categoryID: fees),
            Transaction(accountID: chq.id, date: Day(2026, 12, 3), payee: "City", amount: -2_500, categoryID: util)
        ]
        let p = ProjectionEngine.project(data, today: Day(2026, 12, 5), months: 1)
        var b = BudgetEngine.month(data, projection: p, month: Day(2026, 12, 1))
        let top = b.groups[0]
        expect(top.planned == 25_000 && top.spent == 17_500 && top.ownSpent == 2_500, "rollup \(top.planned) \(top.spent)")
        expect(top.children.first { $0.id == elec }?.spent == 15_000)

        // Merge Service fees into Usage: its transaction moves, then it's gone.
        data.mergeCategory(fees, into: usage)
        expect(data.category(fees) == nil && data.transactions.filter { $0.categoryID == usage }.count == 2)
        // Something is filed under Usage, so it can't be deleted; Water can.
        expect(!data.canDeleteCategory(usage) && data.canDeleteCategory(water))
        data.deleteCategory(water)
        expect(data.category(water) == nil)
        // Archiving hides it from the budget only once nothing this month is filed under it.
        data.setArchived(elec, true)
        expect(data.category(usage)?.isArchived == true, "archives what's inside")
        b = BudgetEngine.month(data, projection: p, month: Day(2026, 12, 1))
        expect(b.groups[0].children.contains { $0.id == elec }, "kept while it has spending")
        b = BudgetEngine.month(data, projection: p, month: Day(2027, 1, 1))
        if let i = data.categories.firstIndex(where: { $0.id == usage }) { data.categories[i].monthlyBudget = 0 }
        b = BudgetEngine.month(data, projection: p, month: Day(2027, 1, 1))
        expect(!b.groups[0].children.contains { $0.id == elec }, "hidden in a quiet month")
        data.setArchived(usage, false)
        expect(data.category(elec)?.isArchived == false, "restoring restores its parent")
        // Kind is set at the top and inherited.
        data.setKind(util, .irregular)
        expect(data.category(usage)?.isIrregular == true)
    }

    /// A category used only on the lines of receipts and bills, or by a catalogue item, counts as in use, and merging
    /// it takes those along, so nothing spent or still to pay drops out of the Budget.
    func linesKeepTheirCategory() {
        let today = Day(2026, 12, 7), month = Day(2026, 12, 1)
        let chq = Account(name: "Chq", kind: .chequing, balance: 500_000, balanceDate: Day(2026, 12, 1))
        var data = AppData(accounts: [chq])
        let home = data.addCategory(name: "Home", under: nil)!
        let supplies = data.addCategory(name: "Household supplies", under: home)!
        let groceries = data.addCategory(name: "Groceries", under: nil)!
        let utilities = data.addCategory(name: "Utilities", under: nil)!
        let power = data.addCategory(name: "Electricity", under: utilities)!
        let water = data.addCategory(name: "Water", under: utilities)!
        let cleaning = data.addCategory(name: "Cleaning", under: home)!

        var shop = Transaction(accountID: chq.id, date: Day(2026, 12, 1), payee: "Corner store", amount: -9_000, categoryID: groceries)
        shop.lines = [LineItem(name: "Bread", amount: 5_000), LineItem(name: "Paper towels", amount: 4_000, categoryID: supplies)]
        data.transactions = [shop]
        let soap = data.addItem(name: "Dish soap", categoryID: cleaning)

        // November's bill has come and pays on December 15; January's is estimated from the template.
        var bill = RecurringRule(name: "City power", direction: .expense, amount: .fixed(20_000),
                                 schedule: Schedule(.monthly(.day(15)), start: Day(2026, 12, 15)), accountID: chq.id, categoryID: utilities)
        let energy = BillLine(name: "Energy", basis: .fixed, categoryID: power, fixed: 11_000)
        bill.bill = BillTemplate(lines: [energy, BillLine(name: "Service", basis: .fixed, fixed: 3_000)], followsBills: false)
        bill.bills = [Bill(date: Day(2026, 12, 2), lines: [
            LineItem(name: "Energy", amount: 12_000, categoryID: power, billLineID: energy.id),
            LineItem(name: "Water", amount: 2_000, categoryID: water)])]
        data.rules = [bill]

        for (id, what) in [(supplies, "a receipt line"), (power, "a bill's template"), (water, "a received bill"), (cleaning, "an item")] {
            expect(data.usage(of: id).total == 1 && !data.canDeleteCategory(id), "used by \(what): \(data.usage(of: id).total)")
            var copy = data
            copy.deleteCategory(id)
            expect(copy.category(id) != nil, "\(what)'s category was deleted")
        }

        func budget(_ d: AppData, _ m: Day) -> BudgetMonth {
            BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today, months: 2), month: m)
        }
        func spent(_ d: AppData) -> Cents { budget(d, month).groups.reduce(0) { $0 + $1.spent } }
        func bills(_ d: AppData, _ m: Day) -> Cents { budget(d, m).groups.first { $0.id == utilities }?.scheduled ?? 0 }
        let next = Day(2027, 1, 1)
        expect(spent(data) == 9_000 && bills(data, month) == 14_000 && bills(data, next) == 14_000,
               "before: \(spent(data)) \(bills(data, month)) \(bills(data, next))")
        data.mergeCategory(supplies, into: home)
        data.mergeCategory(cleaning, into: home)
        data.mergeCategory(power, into: utilities)
        data.mergeCategory(water, into: utilities)
        expect(spent(data) == 9_000, "merging dropped what was spent: \(spent(data))")
        expect(bills(data, month) == 14_000, "merging dropped part of the bill that came: \(bills(data, month))")
        expect(bills(data, next) == 14_000, "merging dropped part of the next bill: \(bills(data, next))")
        expect(data.transactions[0].lines?.map(\.categoryID) == [nil, home], "only the line filed under it moves")
        expect(data.item(soap)?.categoryID == home, "the item's next receipt is filed under Home")
    }
}

struct SplitTests {
    /// Each line counts under its own category; what the lines don't cover stays under the transaction's.
    func linesCountUnderTheirCategories() {
        let today = Day(2026, 12, 10)
        let chq = Account(name: "Chq", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 1))
        var data = AppData(accounts: [chq], categories: [FinanceCore.Category(name: "Food", group: "Food")])
        let food = data.categories[0].id
        let groceries = data.addCategory(name: "Groceries", under: food)!
        let household = data.addCategory(name: "Household", under: nil)!
        let ids = Manual.record(.init(kind: .spending, accountID: chq.id, amount: 15_000, date: Day(2026, 12, 6), payee: "Costco",
                                      categoryID: groceries,
                                      lines: [LineItem(name: "Milk 2% 4L", amount: 1_200, quantity: 2, unit: "jug"),
                                              LineItem(name: "Paper towels", amount: 2_500, categoryID: household)]),
                                in: &data)
        let t = data.transactions.first { $0.id == ids[0] }!
        expect(t.isSplit && t.unassigned == -11_300, "unassigned \(t.unassigned)")
        expect(t.allocations.map(\.amount) == [-1_200, -2_500, -11_300])
        let p = ProjectionEngine.project(data, today: today, months: 1)
        let b = BudgetEngine.month(data, projection: p, month: today)
        expect(b.groups.first { $0.id == household }?.spent == 2_500)
        expect(b.groups.first { $0.id == food }?.spent == 12_500, "food \(b.groups.first { $0.id == food }?.spent ?? 0)")
        expect(b.spent == 15_000 && b.uncategorizedSpent == 0)
        // The balance moves by the whole amount, once.
        expect(p.balance(chq.id, on: today) == 85_000)
        // Drill-down: Household shows the one line.
        let e = BudgetEngine.entries(data, projection: p, month: today, categories: [household])
        expect(e.count == 1 && e[0].line == "Paper towels" && e[0].spent == 2_500)
        let g = BudgetEngine.entries(data, projection: p, month: today, categories: [groceries])
        expect(g.map(\.line) == ["Milk 2% 4L", "Rest of it"] && g[0].quantity == "2 jug", "\(g.map(\.line)) \(g.first?.quantity ?? "")")
        expect(t.lines?.first?.unitPrice == 600)

        // A split with no category of its own is filed only when its lines cover everything.
        var u = FinanceCore.Transaction(accountID: chq.id, date: today, payee: "Shop", amount: -5_000)
        u.lines = [LineItem(name: "A", amount: 3_000, categoryID: household)]
        expect(!u.isFiled)
        u.lines?.append(LineItem(name: "B", amount: 2_000, categoryID: groceries))
        expect(u.isFiled)
    }

    /// When the statement arrives, its copy keeps the lines you typed in.
    func statementKeepsLines() throws {
        var (d, chequing, _) = ManualTests().setup()
        Manual.record(.init(kind: .spending, accountID: chequing.id, amount: 4_500, date: Day(2026, 12, 4), payee: "Visa",
                            lines: [LineItem(name: "Part", amount: 1_000)]), in: &d)
        let (_, rows) = try BankFormats.read(ImportTests().accountColumnCSV)
        _ = Importer.apply(rows, fileName: "bank.csv", to: &d, today: Day(2026, 12, 5))
        let t = d.transactions.first { $0.amount == -4_500 }
        expect(t?.isManual == false && t?.lines?.first?.name == "Part")
    }
}

struct BillTests {
    /// Electricity: 300 kWh in January, 200 the rest of the year.
    func template() -> (BillTemplate, BillMeter) {
        var usage = Array(repeating: 200.0, count: 12); usage[0] = 300
        let m = BillMeter(name: "Electricity", unit: "kWh", usage: usage)
        let t = BillTemplate(meters: [m], lines: [
            BillLine(name: "Energy", basis: .usage, meterID: m.id, perUnit: 10, isUsage: true),
            BillLine(name: "Admin", basis: .daily, meterID: m.id, perDay: 33),
            BillLine(name: "Distribution", basis: .dailyAndUsage, meterID: m.id, perUnit: 3, perDay: 100),
            BillLine(name: "Promotion", basis: .fixed, meterID: m.id, fixed: -500, ends: Day(2026, 12, 31)),
            BillLine(name: "GST", basis: .tax, meterID: m.id, rate: 0.05),
        ], days: 30)
        return (t, m)
    }

    func estimatesEachLine() {
        let (t, _) = template()
        let dec = t.estimate(on: Day(2026, 12, 15))
        // 2000 + 990 + (3000 + 600) − 500 = 6090; GST 304.5 → 305.
        expect(dec.map(\.amount) == [2_000, 990, 3_600, -500, 305], "\(dec.map(\.amount))")
        expect(dec[0].quantity == 200 && dec[0].unit == "kWh")
        let jan = t.estimate(on: Day(2027, 1, 15))
        // Winter use, and the promotion has ended: 3000 + 990 + 3900 = 7890; GST 394.5 → 395.
        expect(jan.map(\.amount) == [3_000, 990, 3_900, 395], "\(jan.map(\.amount))")
    }

    func rule(_ t: BillTemplate, account: UUID, category: UUID?) -> RecurringRule {
        var r = RecurringRule(name: "Power", direction: .expense, amount: .fixed(10_000),
                              schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 1)), accountID: account, categoryID: category)
        r.bill = t
        return r
    }

    /// A bill that's arrived sets its payment exactly; later payments are estimated, split by line.
    func forecastUsesBillsThenTheEstimate() {
        let today = Day(2026, 12, 5)
        let chq = Account(name: "Chq", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 1))
        var data = AppData(accounts: [chq], categories: [FinanceCore.Category(name: "Utilities", group: "Utilities")])
        let util = data.categories[0].id
        let elec = data.addCategory(name: "Electricity", under: util)!
        var (t, m) = template()
        t.lines[0].categoryID = elec
        t.followsBills = false
        var r = rule(t, account: chq.id, category: util)
        let energy = t.lines[0].id
        r.bills = [Bill(date: Day(2026, 11, 27), from: Day(2026, 10, 13), to: Day(2026, 11, 11),
                        readings: [MeterReading(meterID: m.id, amount: 244)],
                        lines: [LineItem(name: "Energy", amount: 2_250, quantity: 250, unit: "kWh", billLineID: energy),
                                LineItem(name: "Admin", amount: 1_080, billLineID: t.lines[1].id)])]
        data.rules = [r]
        let p = ProjectionEngine.project(data, today: today, months: 3)
        let items = p.items.filter { if case .rule = $0.source { true } else { false } }
        expect(items.first?.date == Day(2026, 12, 15) && items.first?.amount == -3_330, "\(items.first?.amount ?? 0)")
        expect(items.first?.billID == r.bills![0].id && items.first?.lines?.count == 2)
        expect(items.dropFirst().first?.amount == -8_285, "jan \(items.dropFirst().first?.amount ?? 0)") // 7890 + 395
        // The budget counts the energy line under Electricity, the rest under Utilities.
        let b = BudgetEngine.month(data, projection: p, month: today)
        let u = b.groups.first { $0.id == util }
        expect(u?.scheduled == 3_330 && u?.children.first?.scheduled == 2_250, "\(u?.scheduled ?? 0) \(u?.children.first?.scheduled ?? 0)")

        // Recording it keeps the bill's lines.
        var copy = data
        copy.rules[0].autoRecordFrom = Day(2026, 12, 1)
        let done = Manual.autoRecord(in: &copy, projection: ProjectionEngine.project(copy, today: Day(2026, 12, 15), months: 1),
                                     today: Day(2026, 12, 15))
        let tx = copy.transactions.first
        expect(done.count == 1 && tx?.amount == -3_330 && tx?.lines?.count == 2 && tx?.lines?.first?.categoryID == elec)
    }

    /// Rates come from the latest bill, a daily-plus-usage charge is fitted, use is averaged by payment month.
    func fitsTheTemplateToBills() {
        let chq = Account(name: "Chq", kind: .chequing, balance: 0, balanceDate: Day(2026, 1, 1))
        var data = AppData(accounts: [chq])
        let (t0, m) = template()
        var r = rule(t0, account: chq.id, category: nil)
        let (energy, admin, dist, gst) = (t0.lines[0].id, t0.lines[1].id, t0.lines[2].id, t0.lines[4].id)
        var bills: [Bill] = []
        // Statements on the 28th are paid on the 15th of the next month.
        let use: [Double] = [310, 240, 230, 280, 210, 220]
        for (k, u) in use.enumerated() {
            let date = Day(2026, k + 1, 28)
            let days = 28 + k % 3
            let price = k < 5 ? 12.39 : 8.95
            let e = Int((u * price).rounded()), a = 33 * days, d = Int((Double(days) * 120 + u * 2.5).rounded())
            let g = Int((Double(e + a + d) * 0.05).rounded())
            bills.append(Bill(date: date, from: date.adding(days: -days - 14), to: date.adding(days: -15),
                              readings: [MeterReading(meterID: m.id, amount: u)],
                              lines: [LineItem(name: "Energy", amount: e, quantity: u, unit: "kWh", billLineID: energy),
                                      LineItem(name: "Admin", amount: a, quantity: Double(days), unit: "day", billLineID: admin),
                                      LineItem(name: "Distribution", amount: d, billLineID: dist),
                                      LineItem(name: "GST", amount: g, billLineID: gst)]))
        }
        r.bills = bills
        data.rules = [r]
        data.refreshBillEstimates()
        let t = data.rules[0].bill!
        let l = Dictionary(uniqueKeysWithValues: t.lines.map { ($0.name, $0) })
        expect(abs(l["Energy"]!.perUnit - 8.95) < 0.01, "energy \(l["Energy"]!.perUnit)")
        expect(abs(l["Admin"]!.perDay - 33) < 0.01, "admin \(l["Admin"]!.perDay)")
        expect(abs(l["Distribution"]!.perDay - 120) < 0.5 && abs(l["Distribution"]!.perUnit - 2.5) < 0.05,
               "dist \(l["Distribution"]!.perDay) \(l["Distribution"]!.perUnit)")
        expect(abs(l["GST"]!.rate - 0.05) < 0.001)
        // January's bill is paid in February, and so on; months with no bill sit between their neighbours.
        let u = t.meters[0].usage
        expect(u[1] == 310 && u[6] == 220, "\(u)")
        expect(u[0] > 220 && u[0] < 310 && u[8] > 220 && u[8] < 310, "\(u)")
        // The price change shows up in the history.
        let c = data.rules[0].rateChanges()
        expect(c.count == 1 && c[0].line == "Energy" && abs(c[0].to - 8.95) < 0.01, "\(c)")
        let s = data.rules[0].billSummaries()
        expect(s.count == 6 && s.allSatisfy { $0.total == $0.bill.total } && s[0].usage == Int((310 * 12.39).rounded()))
    }

    /// A payment from the statement that matches a bill takes the bill's lines.
    func paymentTakesTheBillsLines() {
        let chq = Account(name: "Chq", kind: .chequing, balance: 0, balanceDate: Day(2026, 11, 1))
        var data = AppData(accounts: [chq])
        let (t, m) = template()
        var r = rule(t, account: chq.id, category: nil)
        r.matchText = ["power co"]
        r.bills = [Bill(date: Day(2026, 11, 27), readings: [MeterReading(meterID: m.id, amount: 200)],
                        lines: [LineItem(name: "Energy", amount: 2_000, billLineID: t.lines[0].id),
                                LineItem(name: "Admin", amount: 990, billLineID: t.lines[1].id)])]
        data.rules = [r]
        Manual.record(.init(kind: .spending, accountID: chq.id, amount: 2_990, date: Day(2026, 12, 15), payee: "POWER CO"), in: &data)
        expect(data.transactions.first?.lines?.count == 2, "\(data.transactions.first?.lines?.count ?? 0)")
        Manual.record(.init(kind: .spending, accountID: chq.id, amount: 3_100, date: Day(2027, 1, 15), payee: "POWER CO"), in: &data)
        expect(data.transactions.last?.lines == nil)
    }
}

extension BillTests {
    /// A line marked untaxed is left out of the tax, in the estimate and when fitting the rate.
    func untaxedLinesStayOutOfTax() {
        var t = BillTemplate(lines: [BillLine(name: "Plan", basis: .fixed, fixed: 4_000),
                                     BillLine(name: "Phone", basis: .fixed, fixed: 9_000),
                                     BillLine(name: "GST", basis: .tax, rate: 0.05)])
        t.lines[1].untaxed = true
        expect(t.estimate(on: Day(2026, 12, 24)).map(\.amount) == [4_000, 9_000, 200])
        let chq = Account(name: "Chq", kind: .chequing, balance: 0, balanceDate: Day(2026, 1, 1))
        var data = AppData(accounts: [chq])
        var r = rule(t, account: chq.id, category: nil)
        r.bill?.lines[2].rate = 0
        r.bills = [Bill(date: Day(2026, 11, 10), lines: [LineItem(name: "Plan", amount: 4_000, billLineID: t.lines[0].id),
                                                          LineItem(name: "Phone", amount: 9_000, billLineID: t.lines[1].id),
                                                          LineItem(name: "GST", amount: 200, billLineID: t.lines[2].id)])]
        data.rules = [r]
        data.refreshBillEstimates()
        expect(data.rules[0].bill?.lines[2].rate == 0.05, "\(data.rules[0].bill?.lines[2].rate ?? 0)")
    }
}

struct CatalogTests {
    func setup() -> (AppData, Account, UUID, UUID) {
        let visa = Account(name: "Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 12, 1), importKey: "4021")
        var data = AppData(accounts: [visa], categories: [FinanceCore.Category(name: "Food", group: "Food")])
        let groceries = data.addCategory(name: "Groceries", under: data.categories[0].id)!
        let household = data.addCategory(name: "Household", under: nil)!
        return (data, visa, groceries, household)
    }

    func exampleReceipt() throws -> Receipt {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/example-receipt.json")
        return try Receipts.read(Data(contentsOf: url))
    }

    /// The example in docs reads, adds up, and checks its total.
    func readsAndChecksReceipts() throws {
        let r = try exampleReceipt()
        expect(r.store.hasPrefix("Costco") && r.lines.count == 4 && r.totalCents == 3_634)
        var bad = r
        bad.total = 40
        let data = try Receipts.encode(bad)
        do { _ = try Receipts.read(data); expect(false, "a receipt that doesn't add up was read") }
        catch { expect("\(error.localizedDescription)".contains("not the total"), error.localizedDescription) }
        expect(!Receipts.isReceipt(Data("Date,Description,Amount".utf8)))
    }

    /// A receipt matches its card transaction and splits it; its items join the catalogue.
    func matchesAndSplits() throws {
        var (data, visa, groceries, household) = setup()
        data.transactions = [
            FinanceCore.Transaction(accountID: visa.id, date: Day(2026, 12, 5), payee: "COSTCO WHOLESALE W101", amount: -3_634, importHash: "a"),
            FinanceCore.Transaction(accountID: visa.id, date: Day(2026, 12, 5), payee: "SHELL", amount: -3_634, importHash: "b"),
        ]
        let r = try exampleReceipt()
        let out = data.addReceipt(r, fileName: "costco.json")
        let t = data.transactions[0]
        expect(out == .matched(t.id), "\(out)")
        expect(t.lines?.count == 5 && t.unassigned == 0 && (t.categoryID == household || t.categoryID == groceries))
        expect(t.lines?.first?.name == "Milk 2% 4L" && t.lines?.first?.categoryID == groceries && t.lines?.first?.quantity == 2)
        expect(data.catalog.count == 3 && !data.catalog.contains { $0.name.lowercased().contains("savings") }, "\(data.catalog.map(\.name))")
        let milk = data.item(matching: "kS  mlk 2% 4l")
        expect(milk?.name == "Milk 2% 4L" && milk?.categoryID == groceries)
        expect(data.purchases(of: milk!.id).first?.unitPrice == 649)
        // Reading it again changes nothing.
        expect(data.addReceipt(r, fileName: "costco.json") == .updated(t.id) && data.receipts?.count == 1)
        // Shell's transaction is the same amount but another store: it's left alone.
        expect(data.transactions[1].lines == nil)
    }

    /// A receipt waits for its statement, then matches on import.
    func waitsForTheStatement() throws {
        var (data, _, _, _) = setup()
        let r = try exampleReceipt()
        expect(data.addReceipt(r, fileName: "costco.json") == .waiting && data.waitingReceipts.count == 1)
        let rows = [ParsedRow(accountText: "Visa 4021", date: Day(2026, 12, 6), description: "COSTCO WHOLESALE W101", amount: -3_634)]
        let o = Importer.apply(rows, fileName: "visa.csv", to: &data, today: Day(2026, 12, 7))
        expect(o.record.receiptsMatched == 1 && data.waitingReceipts.isEmpty, "\(o.record)")
        expect(data.transactions.first?.isSplit == true && data.transactions.first?.needsReview == false)
    }

    /// Lines typed in link to items by name or alias; merging moves them.
    func linksMergesAndRecordsCash() throws {
        var (data, visa, groceries, _) = setup()
        let milk = data.addItem(name: "Milk 2% 4L", categoryID: groceries, unit: "jug")
        Manual.record(.init(kind: .spending, accountID: visa.id, amount: 2_000, date: Day(2026, 12, 2), payee: "Safeway",
                            lines: [LineItem(name: "milk 2%  4L", amount: 700, quantity: 1), LineItem(name: "Milk 2% (Safeway)", amount: 690)]),
                      in: &data)
        data.linkLines()
        let ls = data.transactions[0].lines!
        expect(ls[0].itemID == milk && ls[0].categoryID == groceries && ls[1].itemID == nil)
        expect(data.unlinkedLines().map(\.name) == ["Milk 2% (Safeway)"])
        let other = data.addItem(name: "Milk 2% (Safeway)")
        data.mergeItem(other, into: milk)
        expect(data.catalog.count == 1 && data.purchases(of: milk).count == 2 && data.unlinkedLines().isEmpty)
        expect(data.item(matching: "MILK 2% (SAFEWAY)")?.id == milk)
        // A receipt paid in cash is recorded as its own transaction.
        var r = try exampleReceipt()
        r.date = Day(2026, 11, 1); r.payment = nil
        expect(data.addReceipt(r, fileName: "cash.json") == .waiting)
        let id = data.recordReceipt(data.waitingReceipts[0].id, account: visa.id)
        expect(id != nil && data.waitingReceipts.isEmpty && data.transactions.first { $0.id == id }?.lines?.count == 5)
        expect(data.categoryID(fromText: "food > groceries") == groceries && data.categoryID(fromText: "Groceries") == groceries)
    }

    /// Something bought and returned was bought once: the refund isn't another purchase, whether it's an item in
    /// the catalogue or not.
    func returnsAreNotPurchases() {
        let d5 = Day(2026, 12, 5), d6 = Day(2026, 12, 6)
        func heater(_ amount: Double, name: String? = "Ceramic heater") -> ReceiptLine {
            ReceiptLine(text: "CERAMIC HTR 1500W", name: name, quantity: 1, unit: "each", amount: amount)
        }
        // The heater bought on the 5th for $80, then a second receipt on the 6th.
        func data(name: String? = "Ceramic heater", then total: Double, _ lines: [ReceiptLine]) -> AppData {
            var (data, visa, _, _) = setup()
            for r in [Receipt(store: "Canadian Tire", date: d5, lines: [heater(80, name: name)], total: 80),
                      Receipt(store: "Canadian Tire", date: d6, lines: lines, total: total)] {
                data.transactions.append(FinanceCore.Transaction(accountID: visa.id, date: r.date, payee: "CANADIAN TIRE #204",
                                                                 amount: -r.totalCents, importHash: "\(r.date)"))
                data.addReceipt(r, fileName: "receipt.json")
            }
            expect(data.transactions.allSatisfy(\.isSplit))
            return data
        }
        func bought(_ name: String, in data: AppData) -> [Day] {
            data.item(matching: name).map { data.purchases(of: $0.id).map(\.date) } ?? []
        }

        let returned = data(then: -80, [heater(-80)])
        expect(bought("Ceramic heater", in: returned) == [d5], "bought on \(bought("Ceramic heater", in: returned))")
        // The refund is in its history, and comes off what was spent.
        let history = returned.item(matching: "Ceramic heater").map { returned.history(of: $0.id) } ?? []
        expect(history.map(\.cost) == [8_000, -8_000] && history.map(\.unitPrice) == [8_000, 8_000], "\(history.map(\.cost))")

        // Without a name it stays out of the catalogue, and the refund isn't listed as something bought.
        let unlinked = data(name: nil, then: -80, [heater(-80, name: nil)]).unlinkedLines()
        expect(unlinked.map(\.count) == [1] && unlinked.map(\.total) == [8_000] && unlinked.map(\.last) == [d5], "\(unlinked)")

        // Returned on the receipt something else is bought on: one that gives money back, then one that doesn't.
        let fan = data(then: -50, [heater(-80), ReceiptLine(text: "DESK FAN", amount: 30)])
        expect(bought("Ceramic heater", in: fan) == [d5] && fan.unlinkedLines().map(\.total) == [3_000], "\(fan.unlinkedLines())")
        let dearer = data(then: 20, [heater(-80), ReceiptLine(text: "OIL HTR", name: "Oil heater", amount: 100)])
        expect(bought("Ceramic heater", in: dearer) == [d5] && bought("Oil heater", in: dearer) == [d6],
               "bought on \(bought("Ceramic heater", in: dearer))")
        // An even swap moves no money, and is still one returned and one bought.
        var even = setup().0
        even.addReceipt(Receipt(store: "Canadian Tire", date: d6,
                                lines: [heater(-80), ReceiptLine(text: "OIL HTR", name: "Oil heater", amount: 80)], total: 0),
                        fileName: "swap.json")
        even.recordReceipt(even.waitingReceipts[0].id, account: even.accounts[0].id)
        even.addItem(name: "Ceramic heater", aliases: ["CERAMIC HTR 1500W"])
        expect(bought("Oil heater", in: even) == [d6] && bought("Ceramic heater", in: even).isEmpty)
    }
}

struct BillFileTests {
    func data() -> AppData {
        let chq = Account(name: "Chq", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 1))
        var d = AppData(accounts: [chq], categories: [FinanceCore.Category(name: "Utilities", group: "Utilities")])
        let (t, _) = BillTests().template()
        d.rules.append(BillTests().rule(t, account: chq.id, category: d.categories[0].id))
        return d
    }

    func bill(total: Double = 70.95) -> BillFile {
        BillFile(biller: "power", date: Day(2026, 11, 20), from: Day(2026, 10, 21), to: Day(2026, 11, 19),
                 readings: [BillFileReading(amount: 210)],
                 lines: [BillFileLine(name: "Energy", amount: 21.00, quantity: 210),
                         BillFileLine(name: "Admin fee", line: "Electricity › Admin", amount: 9.90),
                         BillFileLine(name: "Distribution", amount: 36.30),
                         BillFileLine(name: "Late fee", amount: 0.50),
                         BillFileLine(name: "GST", amount: 3.25)],
                 total: total)
    }

    func readsAndFiles() throws {
        // The lines must add up.
        let bad = try BillFiles.encode(bill(total: 71))
        do { _ = try BillFiles.read(bad); expect(false, "should refuse") } catch { expect("\(error.localizedDescription)".contains("70.95")) }
        let raw = try BillFiles.encode(bill())
        expect(BillFiles.isBill(raw) && !Receipts.isReceipt(raw))
        let b = try BillFiles.read(raw)
        var d = data()
        let f = try d.fileBill(b)
        let r = d.rules[0]
        expect(f.ruleName == "Power" && !f.replaced && f.unlinked == ["Late fee"], "\(f)")
        let saved = r.bills?.first
        expect(saved?.total == 7_095 && saved?.readings.first?.amount == 210 && saved?.readings.first?.meterID == r.bill?.meters[0].id)
        // Lines link to the template by name, or by "Meter › Line"; the energy line takes the meter's unit.
        expect(saved?.lines.filter { $0.billLineID != nil }.count == 4, "\(saved?.lines.map(\.name) ?? [])")
        expect(saved?.lines.first?.unit == "kWh" && saved?.lines[1].name == "Admin")
        // Filing it again replaces the bill with that date.
        let again = try d.fileBill(b)
        expect(again.replaced && again.billID == f.billID && d.rules[0].bills?.count == 1)
        // An unknown biller is refused with the names it could be.
        var other = b; other.biller = "Gas Co"
        expect(d.billProblems(other).first?.contains("Power") == true, "\(d.billProblems(other))")
    }

    /// Claude sets up a new biller from its first bill, then files the next one.
    func setsUpABillerAndFilesBills() throws {
        var d = data()
        d.categories.append(FinanceCore.Category(name: "Internet", group: "Utilities", parentID: d.categories[0].id))
        let setup: [String: Any] = [
            "name": "Telus", "account": "chq", "category": "Utilities › Internet", "paymentDay": 20,
            "meters": [["name": "Data", "unit": "GB"]],
            "lines": [["name": "Internet 500", "charged": "fixed"],
                      ["name": "Promo credit", "charged": "fixed", "ends": "2027-06-30"],
                      ["name": "Overage", "charged": "usage", "meter": "Data"],
                      ["name": "GST", "charged": "tax"]],
            "firstBill": ["date": "2026-11-05", "from": "2026-11-05", "to": "2026-12-04",
                          "readings": [["meter": "Data", "amount": 100]],
                          "lines": [["name": "Internet 500", "amount": 95.0], ["name": "Promo credit", "amount": -20.0],
                                    ["name": "Overage", "amount": 5.0], ["name": "GST", "amount": 4.0]],
                          "total": 84.0]
        ]
        let r = try d.runAssistantTool("set_up_biller", setup, today: Day(2026, 12, 5), documents: nil)
        let rule = d.rules.first { $0.name == "Telus" }
        expect(rule?.bills?.count == 1 && rule?.categoryID == d.categoryID(fromText: "Internet") && rule?.matchText == ["telus"], r.text)
        let t = rule?.bill
        // Rates from the first bill: $95 and −$20 a bill, 5¢/GB, GST 5% of the taxed lines (80).
        expect(t?.lines.map(\.fixed) == [9_500, -2_000, 0, 0] && t?.lines[2].perUnit == 5 && t?.lines[3].rate == 0.05, "\(t?.lines ?? [])")
        expect(t?.meters.first?.usage == Array(repeating: 100, count: 12))
        expect(r.text.contains("Estimate for the next bill: $84.00"), r.text)
        // Setting it up twice is refused, and so is an unknown account; neither changes anything.
        let before = d
        expect((try? d.runAssistantTool("set_up_biller", setup, today: Day(2026, 12, 5), documents: nil)) == nil && d.rules == before.rules && d.categories == before.categories)
        var bad = setup; bad["name"] = "Telus 2"; bad["account"] = "Nope"
        expect((try? d.runAssistantTool("set_up_biller", bad, today: Day(2026, 12, 5), documents: nil)) == nil && d.rules == before.rules && d.categories == before.categories)
        // A recurring item set up by hand gets the template, keeping its account and day.
        let hand = RecurringRule(name: "Enmax", direction: .expense, amount: .fixed(9_000),
                                 schedule: Schedule(.monthly(.day(3)), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(hand)
        let enmax: [String: Any] = ["name": "enmax", "lines": [["name": "Energy", "charged": "fixed"]],
                                    "firstBill": ["date": "2026-11-20", "lines": [["name": "Energy", "amount": 88.0]], "total": 88.0]]
        let er = try d.runAssistantTool("set_up_biller", enmax, today: Day(2026, 12, 5), documents: nil)
        let e = d.rules.first { $0.id == hand.id }
        expect(e?.hasBill == true && e?.bills?.count == 1 && e?.schedule == hand.schedule && d.rules.filter { $0.name == "Enmax" }.count == 1, er.text)
        expect(er.text.contains("existing scheduled item"), er.text)
        // The next bill: more data used, and the estimate follows.
        let next: [String: Any] = ["biller": "telus", "date": "2026-12-05", "from": "2026-12-05", "to": "2027-01-04",
                                   "readings": [["amount": 160]],
                                   "lines": [["name": "Internet 500", "amount": 95.0], ["name": "Promo credit", "amount": -20.0],
                                             ["name": "Overage", "amount": 8.0], ["name": "GST", "amount": 4.15]],
                                   "total": 87.15]
        let a = try d.runAssistantTool("add_bill", next, today: Day(2026, 12, 5), documents: nil)
        expect(d.rules.first { $0.name == "Telus" }?.bills?.count == 2, a.text)
        expect(a.text.contains("(was $84.00)"), a.text)
        // A receipt through the same door, then removed.
        let receipt: [String: Any] = ["store": "Safeway", "date": "2026-12-05", "total": 2.39,
                                      "lines": [["text": "BANANAS", "name": "Bananas", "amount": 2.39]]]
        let rr = try d.runAssistantTool("add_receipt", receipt, today: Day(2026, 12, 5), documents: nil)
        expect(rr.text.contains("waiting") && d.waitingReceipts.count == 1 && d.item(matching: "bananas") != nil, rr.text)
        _ = try d.runAssistantTool("remove_receipt", ["store": "safeway", "date": "2026-12-05", "total": 2.39],
                                   today: Day(2026, 12, 5), documents: nil)
        expect((d.receipts ?? []).isEmpty)
    }

    /// The app keeps a copy of a bill's PDF; anything that isn't one is refused.
    func keepsTheBillsDocument() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("docs-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdf = dir.appendingPathComponent("bill.pdf"), fake = dir.appendingPathComponent("fake.pdf")
        try Data("%PDF-1.7 test".utf8).write(to: pdf)
        try Data("hello".utf8).write(to: fake)
        let docs = BillDocuments(dataFile: dir.appendingPathComponent("finances.json"))
        var d = data()
        var args: [String: Any] = ["biller": "Power", "date": "2026-11-20", "lines": [["name": "Energy", "amount": 21.0]],
                                   "total": 21.0, "document": fake.path]
        expect((try? d.runAssistantTool("add_bill", args, today: Day(2026, 12, 5), documents: docs)) == nil)
        args["document"] = pdf.path
        _ = try d.runAssistantTool("add_bill", args, today: Day(2026, 12, 5), documents: docs)
        let doc = d.rules[0].bills?.first?.document
        expect(doc == "power/2026-11-20.pdf" && FileManager.default.fileExists(atPath: docs.url(doc!).path), "\(doc ?? "nil")")
    }
}

struct TypedInBalanceTests {
    /// A typed-in entry dated just before the balance counts (the statement lagged); an old one doesn't.
    func oldEntriesDontMoveTheBalance() {
        var a = Account(name: "Chq", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 5))
        a.balanceSetAt = Date(timeIntervalSince1970: 1_000)
        let later = Date(timeIntervalSince1970: 2_000)
        func t(_ d: Day) -> Transaction {
            var x = Transaction(accountID: a.id, date: d, payee: "Shop", amount: -1_000)
            x.recordedAt = later
            return x
        }
        let today = Day(2026, 12, 5)
        expect(ProjectionEngine.currentBalance(a, [t(Day(2026, 12, 2))], today: today) == 99_000)
        expect(ProjectionEngine.currentBalance(a, [t(Day(2019, 2, 11))], today: today) == 100_000)
        expect(ProjectionEngine.currentBalance(a, [t(Day(2026, 11, 27))], today: today) == 100_000)
    }
}

struct BillPaymentTests {
    /// A bill added after its payment was recorded brings that payment up to date.
    func billUpdatesARecordedPayment() throws {
        let file = BillFileTests()
        let due = Day(2026, 12, 15)  // the first payment on or after the Nov 20 bill
        func setup(_ amount: Cents, statement: Bool, auto: Bool) -> AppData {
            var d = file.data()
            var t = Transaction(accountID: d.accounts[0].id, date: due, payee: "Power", amount: amount)
            t.settle(.init(key: d.rules[0].id, nominal: due))
            if statement { t.importHash = "x" }
            d.transactions = [t]
            if auto { d.noteRecordedByApp(rule: d.rules[0].id, nominal: due) }
            return d
        }
        // Recorded by the app from the estimate: amount corrected, lines added.
        var a = setup(-6_000, statement: false, auto: true)
        let fa = try a.fileBill(file.bill())
        expect(a.transactions[0].amount == -7_095 && a.transactions[0].lines?.count == 5, "\(a.transactions[0])")
        expect(fa.payment?.contains("corrected") == true, fa.payment ?? "nil")
        // From a statement for the bill's amount: split into the bill's lines.
        var b = setup(-7_095, statement: true, auto: false)
        let fb = try b.fileBill(file.bill())
        expect(b.transactions[0].lines?.count == 5 && b.transactions[0].unassigned == 0 && fb.payment?.contains("split") == true)
        // From a statement for another amount: left alone.
        var c = setup(-5_000, statement: true, auto: false)
        let fc = try c.fileBill(file.bill())
        expect(c.transactions[0].amount == -5_000 && c.transactions[0].lines == nil && fc.payment?.contains("left as it is") == true)
        // Typed in by you for another amount: left alone too.
        var e = setup(-5_000, statement: false, auto: false)
        _ = try e.fileBill(file.bill())
        expect(e.transactions[0].amount == -5_000 && e.transactions[0].lines == nil)
        // Nothing recorded yet: nothing to say.
        var f = file.data()
        expect(try f.fileBill(file.bill()).payment == nil)
    }

    /// A payment the app recorded from the estimate is replaced by the statement's copy, even for another amount.
    func statementReplacesAnEstimatedPayment() {
        var d = BillFileTests().data()
        d.accounts[0].importKey = "CHQ-1"
        let due = Day(2026, 12, 15)
        var t = Transaction(accountID: d.accounts[0].id, date: due, payee: "Power", amount: -6_000)
        t.settle(.init(key: d.rules[0].id, nominal: due)); t.recordedAt = Date()
        t.lines = [LineItem(name: "Energy", amount: 6_000)]
        d.transactions = [t]
        d.noteRecordedByApp(rule: d.rules[0].id, nominal: due)
        d.rules[0].matchText = ["power co"]
        let row = ParsedRow(accountText: "CHQ-1", date: Day(2026, 12, 16), description: "POWER CO PAYMENT", amount: -6_812)
        let out = Importer.apply([row], fileName: "s.csv", to: &d, today: Day(2026, 12, 17))
        expect(d.transactions.count == 1 && d.transactions[0].amount == -6_812 && !d.transactions[0].isManual, "\(d.transactions)")
        expect(d.transactions[0].ruleID == d.rules[0].id && d.transactions[0].fulfills == due && d.transactions[0].lines == nil)
        expect(out.record.matched == 1)
    }
}

struct BudgetFromBillsTests {
    /// A category bills are filed under is planned from the bills paid that month, not its budget.
    func plansFromBills() {
        let today = Day(2026, 12, 5)
        let chq = Account(name: "Chq", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 1))
        var data = AppData(accounts: [chq], categories: [FinanceCore.Category(name: "Utilities", group: "Utilities")])
        let util = data.categories[0].id
        let elec = data.addCategory(name: "Electricity", under: util)!
        let other = data.addCategory(name: "Water", under: util)!
        for i in data.categories.indices { data.categories[i].monthlyBudget = 5_000 }
        var (t, _) = BillTests().template()
        t.lines[0].categoryID = elec
        data.rules.append(BillTests().rule(t, account: chq.id, category: util))
        expect(data.billCategories == [elec, util], "\(data.billCategories)")
        let p = ProjectionEngine.project(data, today: today)
        let m = BudgetEngine.month(data, projection: p, month: today)
        let u = m.groups.first { $0.id == util }!
        let e = u.children.first { $0.id == elec }!, w = u.children.first { $0.id == other }!
        // December's estimate: energy 2000 under Electricity, the other lines 990 + 3600 − 500 + 305 under Utilities.
        expect(e.fromBills && e.ownPlanned == 2_000 && u.fromBills && u.ownPlanned == 4_395, "\(e.ownPlanned) \(u.ownPlanned)")
        // A category no bill touches keeps the budget you set.
        expect(!w.fromBills && w.ownPlanned == 5_000)
        expect(u.planned == 2_000 + 4_395 + 5_000)
    }
}

struct MortgageSplitTests {
    /// Sep–Dec 2026: a Sep 1 balance and the extra payments made since.
    func history() -> MortgageConfig {
        var m = Sample.make().mortgage!
        m.balance = 16_000_000
        m.balanceDate = Day(2026, 9, 1)
        m.extras = [ExtraPaymentPlan(name: "Made", amount: .steps([
            AmountStep(from: Day(2026, 9, 15), amount: 100_000), AmountStep(from: Day(2026, 9, 29), amount: 50_000),
            AmountStep(from: Day(2026, 10, 15), amount: 100_000), AmountStep(from: Day(2026, 10, 30), amount: 50_000),
            AmountStep(from: Day(2026, 11, 13), amount: 100_000), AmountStep(from: Day(2026, 12, 1), amount: 50_000)]),
            schedule: Schedule(.dates([Day(2026, 9, 15), Day(2026, 9, 29), Day(2026, 10, 15), Day(2026, 10, 30),
                                       Day(2026, 11, 13), Day(2026, 12, 1)]), start: Day(2026, 9, 1)))]
        return m
    }

    /// Migrating adds Interest, Principal and Property tax inside Mortgage, and takes the payment off Mortgage's own budget.
    func addsTheCategories() {
        let d = Sample.make()
        let parent = d.categoryID(role: .mortgage)!
        let c = d.mortgageSplitCategories
        for id in [c.interest, c.principal, c.tax] {
            expect(id != nil && d.category(id)?.parentID == parent, "\(String(describing: id))")
        }
        expect(d.category(parent)?.monthlyBudget == 180_000 - 160_000, "\(d.category(parent)!.monthlyBudget)")
        // Savings interest still goes to its own Interest category, not the mortgage's.
        expect(d.categoryID(role: .interest) != c.interest)
        // Extra mortgage payments is planned by the mortgage too.
        expect(d.mortgageCategories == Set([c.interest!, c.principal!, c.tax!, d.categoryID(role: .extraMortgage)!]))
    }

    /// Payments still to come split the way the Mortgage screen's schedule does.
    func futurePaymentsFollowTheSchedule() {
        let m = history()
        let cal = BusinessCalendar(years: 2025...2028)
        let rows = MortgageEngine.project(m, calendar: cal).rows.filter { $0.kind == .regular }.prefix(3)
        let s = MortgageSplitter(m, transactions: [], calendar: cal)
        for r in rows {
            guard let x = s.split(nominal: r.date, amount: r.payment) else { return expect(false, "\(r.date): a split") }
            expect(x.interest == r.interest && x.principal == r.principal && x.tax == r.tax && x.total == r.payment, "\(r.date) \(x) \(r)")
        }
    }

    /// Payments before the last known balance are worked back from it, extra payments included, to within a few cents.
    func pastPaymentsWorkBackFromTheBalance() {
        var m = history()
        let cal = BusinessCalendar(years: 2025...2028)
        let all = MortgageEngine.project(m, calendar: cal).rows
        let rows = all.filter { $0.kind == .regular }
        // Owed after everything on 1 Dec, the extra payment that follows the regular one included.
        let dec = all.last { $0.date == Day(2026, 12, 1) }!
        m.balance = dec.balance
        m.balanceDate = dec.date
        let s = MortgageSplitter(m, transactions: [], calendar: cal)
        for r in rows.prefix(3) {
            guard let x = s.split(nominal: r.date, amount: r.payment) else { return expect(false, "\(r.date): a split") }
            expect(abs(x.interest - r.interest) <= 3 && x.total == r.payment, "\(r.date): \(x.interest) vs \(r.interest)")
        }
    }

    /// With the mortgage account's statement, the bank's own interest is used.
    func usesTheBanksNumbers() {
        let m = history()
        let cal = BusinessCalendar(years: 2025...2028)
        // Balances owed before and after the Nov 1 payment, as the mortgage statement shows them.
        let before = Transaction(accountID: m.accountID, date: Day(2026, 10, 30), payee: "Principal payment", amount: 50_000,
                                 bankBalance: -15_600_000)
        let pay = Transaction(accountID: m.accountID, date: Day(2026, 11, 2), payee: "Payment", amount: 160_000,
                              bankBalance: -15_520_000)
        let s = MortgageSplitter(m, transactions: [before, pay], calendar: cal)
        guard let x = s.split(nominal: Day(2026, 11, 1), amount: 160_000, paid: Day(2026, 11, 2)) else { return expect(false, "a split") }
        // payment − tax − drop in balance
        expect(x.interest == 160_000 - 25_000 - 80_000 && x.tax == 25_000 && x.principal == 80_000, "\(x)")
    }

    /// A gap in the mortgage statement: the drop in balance across it covers more than one payment, so it can't say
    /// what the next payment's interest was. The split falls back to working it out instead.
    func skipsAGapInTheStatement() {
        let m = Sample.make().mortgage!
        let cal = BusinessCalendar(years: 2025...2028)
        // Each $1,600.00 payment is $250.00 tax, $550.00 interest, $800.00 principal.
        func row(_ month: Int, _ owed: Cents) -> Transaction {
            Transaction(accountID: m.accountID, date: Day(2026, month, 1), payee: "Payment", amount: 160_000, bankBalance: -owed)
        }
        let all = [row(9, 15_160_000), row(10, 15_080_000), row(11, 15_000_000)]
        guard let full = MortgageSplitter(m, transactions: all, calendar: cal).split(nominal: Day(2026, 11, 1), amount: 160_000)
        else { return expect(false, "a split") }
        expect(full.interest == 55_000 && full.principal == 80_000, "all rows: \(full)")
        // The same statement without October.
        let gap = [all[0], all[2]]
        guard let s = MortgageSplitter(m, transactions: gap, calendar: cal).split(nominal: Day(2026, 11, 1), amount: 160_000)
        else { return expect(false, "a split") }
        expect(abs(s.interest - 55_000) < 5_000 && s.tax == 25_000 && s.total == 160_000, "October missing: \(s)")
        expect(MortgageEngine.bankInterest(transactions: gap, config: m)[Day(2026, 11, 1)] == nil, "no bank figure across the gap")
        // Paid a day early and a day late on either side of the gap still counts as one payment apart.
        let shifted = [Transaction(accountID: m.accountID, date: Day(2026, 9, 30), payee: "Payment", amount: 160_000, bankBalance: -15_080_000),
                       Transaction(accountID: m.accountID, date: Day(2026, 11, 2), payee: "Payment", amount: 160_000, bankBalance: -15_000_000)]
        expect(MortgageEngine.bankInterest(transactions: shifted, config: m)[Day(2026, 11, 2)] == 55_000, "one payment apart")
        // An extra payment the day before October's payment, which is missing: still a gap.
        let extra = Transaction(accountID: m.accountID, date: Day(2026, 9, 30), payee: "Principal payment", amount: 50_000,
                                bankBalance: -15_030_000)
        expect(MortgageEngine.bankInterest(transactions: [all[0], extra, all[2]], config: m)[Day(2026, 11, 1)] == nil,
               "gap after an extra payment")
        // Balances from before the schedule starts can't show whether a payment is missing.
        var late = m
        late.paymentSchedule.start = Day(2026, 11, 1)
        expect(MortgageEngine.bankInterest(transactions: gap, config: late)[Day(2026, 11, 1)] == nil, "before the schedule")
    }

    /// Marking the payment as paid records it split by category; the budget counts it once, in those categories.
    func markingAPaymentSplitsIt() {
        var d = Sample.make()
        let m = d.mortgage!
        let c = d.mortgageSplitCategories
        let today = Day(2026, 12, 5)
        // Next month's payment is scheduled split, and planned the same way.
        let p0 = ProjectionEngine.project(d, today: today)
        let item = p0.items.first { $0.source == .mortgagePayment && $0.nominal == Day(2027, 1, 1) }!
        expect(Set((item.lines ?? []).compactMap(\.categoryID)) == Set([c.interest!, c.principal!, c.tax!]), "\(item.lines ?? [])")
        let sched = BudgetEngine.month(d, projection: p0, month: Day(2027, 1, 1))
        let mortgage = sched.groups.first { $0.id == d.categoryID(role: .mortgage) }!
        let tax = mortgage.children.first { $0.id == c.tax }!
        expect(tax.ownScheduled == 25_000 && tax.ownPlanned == 25_000 && tax.auto == .mortgage, "\(tax.ownScheduled) \(tax.ownPlanned)")

        Manual.record(.init(kind: .transfer, accountID: m.payFromAccountID, toAccountID: m.accountID, amount: 160_000,
                            date: Day(2026, 12, 1), payee: "Mortgage payment", categoryID: d.categoryID(role: .mortgage),
                            fulfils: .init(key: m.paymentRuleID, nominal: Day(2026, 12, 1))), in: &d)
        let t = d.transactions.first { $0.accountID == m.payFromAccountID }!
        let lines = t.lines ?? []
        expect(lines.count == 3 && t.unassigned == 0, "\(lines)")
        expect(lines.first { $0.categoryID == c.tax }?.amount == 25_000)
        let interest = lines.first { $0.categoryID == c.interest }?.amount ?? 0
        expect(interest > 50_000 && interest < 60_000, "\(interest)")   // about 4.5% a year on ~$150k for a month
        let other = d.transactions.first { $0.accountID == m.accountID }!
        expect(other.categoryID == nil)

        let month = BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today), month: today)
        let g = month.groups.first { $0.id == d.categoryID(role: .mortgage) }!
        let spent = Dictionary(uniqueKeysWithValues: g.children.map { ($0.id, $0.spent) })
        expect(spent[c.tax!] == 25_000 && spent[c.interest!] == interest && spent[c.principal!] == 160_000 - 25_000 - interest,
               "\(spent)")
        expect(g.ownSpent == 0, "\(g.ownSpent)")
        let plannedInterest = g.children.first { $0.id == c.interest }!.ownPlanned
        expect(plannedInterest == interest, "\(plannedInterest) vs \(interest)")
    }
}

struct PayrollTests {
    /// A made-up pay statement: $6,000 gross, RRSP 3% matched, premiums at month end.
    func statement(_ d: Day, monthEnd: Bool, tax: Cents, cpp: Cents, cpp2: Cents = 0, ei: Cents, net: Cents) -> PayStatement {
        var items = [PayItem(name: "Regular", kind: .earning, amount: 600_000),
                     PayItem(name: "Federal Tax", kind: .incomeTax, amount: tax),
                     PayItem(name: "CPP", kind: .cpp, amount: cpp, yearToDate: 423_045),
                     PayItem(name: "CPP2", kind: .cpp2, amount: cpp2, yearToDate: 41_600),
                     PayItem(name: "EI", kind: .ei, amount: ei, yearToDate: 112_307),
                     PayItem(name: "EE RRSP $", kind: .rrsp, amount: 18_000),
                     PayItem(name: "Er Rrsp", kind: .benefit, amount: 18_000)]
        if monthEnd {
            items += [PayItem(name: "Co Pay", kind: .deduction, amount: 2_000), PayItem(name: "Ltd", kind: .deduction, amount: 3_500),
                      PayItem(name: "Ad&D And Life", kind: .benefit, amount: 2_500)]
        }
        return PayStatement(payDate: d, items: items, net: net)
    }

    /// Tax, CPP and EI (2026, Alberta) before and after the yearly maximums.
    func matchesTheStatements() {
        let t = PayrollTables.year(2026, .alberta)
        var ytd = PayYearToDate()
        // Feb 13: mid-month, CPP and EI still coming off.
        ytd.cpp = 72_000; ytd.ei = 20_000; ytd.pensionable = 1_236_000
        var s = PayrollEngine.statutory(gross: 600_000, benefits: 18_000, insurable: 18_000, rrsp: 36_000, ytd: ytd, periods: 24, tables: t)
        expect(s.tax == 137_259 && s.cpp == 35_903 && s.ei == 10_073 && s.cpp2 == 0, "\(s)")
        // May 15: EI and CPP reach their maximums, CPP2 starts.
        ytd.cpp = 403_045; ytd.ei = 109_307; ytd.pensionable = 7_200_000
        s = PayrollEngine.statutory(gross: 600_000, benefits: 18_000, insurable: 18_000, rrsp: 36_000, ytd: ytd, periods: 24, tables: t)
        expect(s.tax == 133_066 && s.cpp == 20_000 && s.ei == 3_000 && s.cpp2 == 14_320, "\(s)")
        // Jun 30: all maxed; month-end with life insurance.
        ytd.cpp = 423_045; ytd.cpp2 = 41_600; ytd.ei = 112_307; ytd.pensionable = 9_000_000
        s = PayrollEngine.statutory(gross: 600_000, benefits: 20_500, insurable: 18_000, rrsp: 36_000, ytd: ytd, periods: 24, tables: t)
        expect(s.tax == 140_331 && s.cpp == 0 && s.ei == 0 && s.cpp2 == 0, "\(s)")
    }

    /// Filing statements splits the deposit, learns the pay, and the forecast follows the maximums into next year.
    func filesAndForecasts() throws {
        var d = Sample.make()
        let r = d.rules.first { $0.direction == .income }!
        let chq = r.accountID
        // A deposit already in the app for the Oct 30 pay.
        d.transactions.append(Transaction(accountID: chq, date: Day(2026, 10, 30), payee: "ACME ROBOTICS PAYROLL", amount: 436_169,
                                          ruleID: r.id, fulfills: Day(2026, 10, 31), importHash: "x"))
        let oct15 = statement(Day(2026, 10, 15), monthEnd: false, tax: 139_431, cpp: 0, ei: 0, net: 442_569)
        let oct30 = statement(Day(2026, 10, 30), monthEnd: true, tax: 140_331, cpp: 0, ei: 0, net: 436_169)
        expect(oct15.computedNet == 442_569 && oct30.computedNet == 436_169, "\(oct15.computedNet) \(oct30.computedNet)")
        try d.filePayStatement(oct15, employer: "Acme Robotics Inc.", deposit: r.name)
        try d.filePayStatement(oct30, employer: "Acme Robotics Inc.")
        let p = d.payroll!
        expect(p.ruleID == r.id && p.gross(on: Day(2027, 1, 1)) == 600_000 && abs(p.rrspRate - 0.03) < 0.0001, "\(p.rrspRate)")
        // The deposit is split: gross under Salary, deductions under their categories, adding up to what was deposited.
        let t = d.transactions.first { $0.accountID == chq && $0.date == Day(2026, 10, 30) }!
        expect(t.isSplit && t.unassigned == 0, "\(t.lines ?? [])")
        expect(t.lines?.first { $0.categoryID == d.categoryID(role: .salary) }?.amount == 600_000)
        expect(t.lines?.first { $0.categoryID == d.categoryID(role: .incomeTax) }?.amount == -140_331)
        // Forecast: the rest of 2026 like October; January starts CPP and EI again, at 2027's rates.
        // Asking about years before the first statement (matching old activity) is fine.
        _ = d.pays(through: Day(2020, 3, 1))
        var old = d
        var row = ParsedRow(accountText: "x", date: Day(2020, 1, 15), description: "ACME ROBOTICS PAYROLL", amount: 100)
        row.accountID = chq
        let o = Importer.apply([row], fileName: "old", to: &old, today: Day(2026, 12, 5))
        expect(o.record.added == 1)
        let pays = d.pays(through: Day(2027, 2, 28)).values.map(\.pay).sorted { $0.payDate < $1.payDate }
        let nov = pays.first { $0.payDate.month == 11 && $0.payDate.year == 2026 && $0.payDate.day > 20 }!
        expect(nov.net == 436_169 && nov.total(.cpp) == 0, "\(nov.net)")
        let jan = pays.first { $0.payDate.year == 2027 }!
        expect(jan.total(.cpp) > 30_000 && jan.total(.ei) > 9_000 && jan.net < 442_569 - 30_000, "\(jan.items)")
        // 2027 CPP: 5.75% of pensionable pay less the exemption.
        let expectedCPP = PayrollEngine.c(0.0575 * ((600_000.0 + 18_000) / 100 - 3_500.0 / 24))
        expect(jan.total(.cpp) == expectedCPP, "\(jan.total(.cpp)) vs \(expectedCPP)")
        // The projection expects the forecast deposit, split; the budget plans the deductions.
        let proj = ProjectionEngine.project(d, today: Day(2026, 12, 5))
        let item = proj.items.first { $0.source == .rule(r.id) && $0.date.year == 2027 }!
        expect(item.amount == jan.net && item.lines?.count ?? 0 >= 5, "\(item.amount) \(jan.net)")
        let budget = BudgetEngine.month(d, projection: proj, month: Day(2027, 1, 1))
        let payroll = budget.groups.first { $0.category.name == "Payroll deductions" }!
        let tax = payroll.children.first { $0.id == d.categoryID(role: .incomeTax) }!
        expect(tax.auto == .payroll && tax.ownPlanned == pays.filter { $0.payDate.year == 2027 && $0.payDate.month == 1 }.reduce(0) { $0 + $1.total(.incomeTax) })
        // The year-end estimate counts the statements and the forecast pays.
        let est = d.taxEstimate(year: 2026)!
        expect(est.paysCounted == 2 && est.paysForecast > 0 && est.withheld > 0, "\(est)")
    }

    /// Pays earlier in the year that have no statement are forecast, so the year-end estimate counts them. Made-up job:
    /// $3,000 twice a month since January 2026, with only the October 30 statement filed.
    func earlierPaysAreForecast() throws {
        var d = Sample.make()
        let i = d.rules.firstIndex { $0.direction == .income }!
        d.rules[i].schedule = Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll, start: Day(2026, 1, 1))
        let s = PayStatement(payDate: Day(2026, 10, 30),
                             items: [PayItem(name: "Regular", kind: .earning, amount: 300_000, yearToDate: 6_000_000),
                                     PayItem(name: "Income tax", kind: .incomeTax, amount: 60_000)],
                             net: 240_000)
        try d.filePayStatement(s, employer: "Maple Widgets", deposit: d.rules[i].name)
        let e = d.taxEstimate(year: 2026)!
        expect(e.paysCounted == 1 && e.paysForecast == 23, "\(e.paysCounted) statement + \(e.paysForecast) forecast pays")
        expect(e.employment == 7_200_000, "employment \(Money.format(e.employment))")
        // The pays before the statement are in the year's pays, as forecasts.
        let jan = d.pays(through: Day(2026, 12, 31)).values.filter { $0.pay.payDate.year == 2026 && $0.pay.payDate.month == 1 }
        expect(jan.count == 2 && jan.allSatisfy { !$0.isStatement && $0.pay.gross == 300_000 }, "\(jan.map(\.pay.payDate))")
    }

    /// One employer takes CPP and EI only to the year's maximums, so with one job nothing comes back, even when the
    /// pays worked out before a statement took more than its year-to-date says.
    func oneJobRefundsNoCPPOrEI() throws {
        var d = Sample.make()
        let i = d.rules.firstIndex { $0.direction == .income }!
        d.rules[i].schedule = Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll, start: Day(2026, 1, 1))
        // Made-up: $6,000 a pay now, but the year so far has less CPP and EI than that would have taken.
        var s = statement(Day(2026, 10, 30), monthEnd: true, tax: 140_000, cpp: 20_000, ei: 5_000, net: 0)
        for k in s.items.indices where s.items[k].kind == .cpp { s.items[k].yearToDate = 200_000 }
        for k in s.items.indices where s.items[k].kind == .ei { s.items[k].yearToDate = 60_000 }
        for k in s.items.indices where s.items[k].kind == .cpp2 { s.items[k].amount = 0; s.items[k].yearToDate = 0 }
        s.net = s.computedNet
        try d.filePayStatement(s, employer: "Maple Widgets", deposit: d.rules[i].name)
        let e = d.taxEstimate(year: 2026)!
        let t = PayrollTables.year(2026, d.settings.home)
        expect(e.overpaid == 0, "refunded \(Money.format(e.overpaid)) with one job")
        expect(e.cpp <= PayrollEngine.c(t.cppMax) && e.ei <= PayrollEngine.c(t.eiMax), "CPP \(Money.format(e.cpp)), EI \(Money.format(e.ei))")
    }

    /// A statement on a day of its own (a bonus, back pay) is part of the year's income and tax, and its CPP counts
    /// toward the maximum on later pays. Made-up job: $3,000 twice a month since January 2026.
    func statementsBetweenPayDaysCount() throws {
        var d = Sample.make()
        let i = d.rules.firstIndex { $0.direction == .income }!
        d.rules[i].schedule = Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll, start: Day(2026, 1, 1))
        func pay(_ day: Day, _ name: String, _ gross: Cents, tax: Cents, cpp: Cents) -> PayStatement {
            PayStatement(payDate: day, items: [PayItem(name: name, kind: .earning, amount: gross), PayItem(name: "Income tax", kind: .incomeTax, amount: tax),
                                               PayItem(name: "CPP", kind: .cpp, amount: cpp)], net: gross - tax - cpp)
        }
        // August 15 is a Saturday, so that pay is on the 14th.
        for day in [Day(2026, 8, 14), Day(2026, 10, 15), Day(2026, 10, 30)] {
            try d.filePayStatement(pay(day, "Regular", 300_000, tax: 60_000, cpp: 16_982), employer: "Maple Widgets", deposit: d.rules[i].name)
        }
        let before = d.taxEstimate(year: 2026)!
        let december = d.pays(through: Day(2026, 12, 31)).max { $0.key < $1.key }!.value.pay
        // Midway between two pay days; the day after one; and the 15th itself, when the pay came the day before.
        for day in [Day(2026, 10, 22), Day(2026, 10, 16), Day(2026, 8, 15)] {
            var with = d
            try with.filePayStatement(pay(day, "Bonus", 1_000_000, tax: 400_000, cpp: 50_000), employer: "Maple Widgets")
            let after = with.taxEstimate(year: 2026)!
            expect(before.paysCounted == 3 && after.paysCounted == 4, "\(day): statements counted: \(before.paysCounted) before, \(after.paysCounted) after")
            expect(after.paysForecast == before.paysForecast, "\(day): forecast pays: \(before.paysForecast) before, \(after.paysForecast) after")
            expect(after.employment - before.employment == 1_000_000, "\(day): employment \(Money.format(before.employment)) -> \(Money.format(after.employment))")
            // The bonus's CPP takes the year to its maximum, so the last pay has less of it.
            let max = PayrollEngine.c(PayrollTables.year(2026, d.settings.home).cppMax)
            expect(before.cpp < max && after.cpp == max, "\(day): CPP \(Money.format(before.cpp)) -> \(Money.format(after.cpp))")
            let last = with.pays(through: Day(2026, 12, 31)).max { $0.key < $1.key }!.value.pay
            expect(last.payDate == december.payDate && last.total(.cpp) < december.total(.cpp), "\(day): CPP on \(last.payDate): \(last.total(.cpp))")
            // The bonus isn't one of the scheduled pays, which the forecast and matching go by.
            let scheduled = with.pays(through: Day(2026, 12, 31)).values.map(\.pay)
            expect(scheduled.count == 24 && scheduled.allSatisfy { $0.gross == 300_000 }, "\(day): \(scheduled.count) scheduled pays")
            // Its tax is on top of theirs. (Theirs drops a little at the end: the bonus brings on CPP2, which comes off
            // taxable income.)
            let theirs = scheduled.reduce(0) { $0 + $1.total(.incomeTax) }
            expect(after.withheld == theirs + 400_000 && after.withheld > before.withheld + 390_000,
                   "\(day): withheld \(Money.format(before.withheld)) -> \(Money.format(after.withheld))")
            // Its tax is part of what comes off pay that month.
            let month = day.month == 10 ? (Day(2026, 10, 1), Day(2026, 10, 31)) : (Day(2026, 8, 1), Day(2026, 8, 31))
            let tax = d.categoryID(role: .incomeTax)!
            let more = with.payrollPlan(from: month.0, through: month.1)[tax, default: 0] - d.payrollPlan(from: month.0, through: month.1)[tax, default: 0]
            expect(more == 400_000, "\(day): income tax planned that month up \(Money.format(more))")
        }
    }

    /// Statements dated a few days after their pay days: each pay day takes its own, so none is counted both as a
    /// forecast and as a statement between pay days. Made-up weekly job with two pays, October 2 and 9.
    func lateStatementsCountOnce() throws {
        var d = Sample.make()
        let i = d.rules.firstIndex { $0.direction == .income }!
        d.rules[i].schedule = Schedule(.weekly(weeks: 1, anchor: Day(2026, 10, 2)), start: Day(2026, 10, 1), end: .on(Day(2026, 10, 9)))
        for day in [Day(2026, 10, 6), Day(2026, 10, 13)] {
            let s = PayStatement(payDate: day, items: [PayItem(name: "Regular", kind: .earning, amount: 300_000),
                                                       PayItem(name: "Income tax", kind: .incomeTax, amount: 60_000)], net: 240_000)
            try d.filePayStatement(s, employer: "Maple Widgets", deposit: d.rules[i].name)
        }
        let e = d.taxEstimate(year: 2026)!
        expect(e.paysCounted == 2 && e.paysForecast == 0, "\(e.paysCounted) statements + \(e.paysForecast) forecast pays")
        expect(e.employment == 600_000, "employment \(Money.format(e.employment))")
    }

    /// A statement whose lines don't add up to its net pay is refused.
    /// An exact half cent rounds up, though binary fractions hold it as just under; just under a half rounds down.
    func roundsHalfCentsUp() {
        let t = PayrollTables.withholding(on: Day(2026, 3, 13), .alberta)
        func ei(_ gross: Cents) -> Cents {
            PayrollEngine.statutory(gross: gross, benefits: 0, insurable: 0, rrsp: 0, ytd: PayYearToDate(), periods: 24, tables: t).ei
        }
        expect(ei(125_000) == 2_038, "1.63% of $1,250 is $20.375: \(ei(125_000))")
        expect(ei(100_092) == 1_631, "1.63% of $1,000.92 is $16.314996: \(ei(100_092))")
        expect(PayrollEngine.c(0.0163 * 1_250) == 2_038 && PayrollEngine.c(-0.0163 * 1_250) == -2_038)
        expect(PayrollEngine.c(16.314996) == 1_631 && PayrollEngine.c(-16.314996) == -1_631 && PayrollEngine.c(0.004999) == 0)
        expect(PayrollEngine.c(1_234_567.885) == 123_456_789 && PayrollEngine.c(1_234_567.884) == 123_456_788)
    }

    func refusesAStatementThatDoesntAddUp() {
        var args: [String: Any] = ["employer": "Acme Robotics", "payDate": "2026-10-30", "net": 4000.01,
                                   "items": [["name": "Regular", "kind": "earning", "amount": 6000.00],
                                             ["name": "Federal Tax", "kind": "incomeTax", "amount": 2000.00]]]
        expect((try? AppData.payStatement(args)) == nil)
        args["net"] = 4000.00
        expect((try? AppData.payStatement(args))?.statement.net == 400_000)
    }
}

extension DayTests: CheckList {
    static var checks: [Check] {
        [
            ("weekdays", { DayTests().weekdays() }),
            ("roundTrip", { DayTests().roundTrip() }),
            ("addMonthsClamps", { DayTests().addMonthsClamps() }),
        ]
    }
}

extension HolidayTests: CheckList {
    static var checks: [Check] {
        [
            ("alberta2027", { HolidayTests().alberta2027() }),
            ("victoriaDayIsMondayBeforeMay25", { HolidayTests().victoriaDayIsMondayBeforeMay25() }),
        ]
    }
}

extension ScheduleTests: CheckList {
    static var checks: [Check] {
        [
            ("salaryFollowsThePayrollCalendar", { ScheduleTests().salaryFollowsThePayrollCalendar() }),
            ("monthEndMovesToFriday", { ScheduleTests().monthEndMovesToFriday() }),
            ("familyDayMovesMidMonthPayment", { ScheduleTests().familyDayMovesMidMonthPayment() }),
            ("seventhMovesToMonday", { ScheduleTests().seventhMovesToMonday() }),
            ("seasonalAmountsWrapAroundYearEnd", { ScheduleTests().seasonalAmountsWrapAroundYearEnd() }),
            ("weeklyFromAnchor", { ScheduleTests().weeklyFromAnchor() }),
        ]
    }
}

extension MortgageTests: CheckList {
    static var checks: [Check] {
        [
            ("balancesAfterExtraPayments", { MortgageTests().balancesAfterExtraPayments() }),
            ("dailyRate", { MortgageTests().dailyRate() }),
            ("extrasPayOffEarlier", { MortgageTests().extrasPayOffEarlier() }),
        ]
    }
}

extension ImportTests: CheckList {
    static var checks: [Check] {
        [
            ("parsesAccountColumnCSV", { try ImportTests().parsesAccountColumnCSV() }),
            ("importMatchesAndDedupes", { try ImportTests().importMatchesAndDedupes() }),
            ("csvQuotes", { ImportTests().csvQuotes() }),
        ]
    }
}

extension ProjectionTests: CheckList {
    static var checks: [Check] {
        [
            ("projectsAndFindsLowPoint", { ProjectionTests().projectsAndFindsLowPoint() }),
        ]
    }
}

extension ManualTests: CheckList {
    static var checks: [Check] {
        [
            ("cardPaymentClearsCard", { ManualTests().cardPaymentClearsCard() }),
            ("markAsPaidTakesItOffTheForecast", { ManualTests().markAsPaidTakesItOffTheForecast() }),
            ("skipAndRestore", { ManualTests().skipAndRestore() }),
            ("statementReplacesTypedEntry", { try ManualTests().statementReplacesTypedEntry() }),
        ]
    }
}

extension InterestTests: CheckList {
    static var checks: [Check] {
        [
            ("paidMonthlyOnDailyBalance", { InterestTests().paidMonthlyOnDailyBalance() }),
        ]
    }
}

extension InvestmentTests: CheckList {
    static var checks: [Check] {
        [
            ("growsWithContributions", { InvestmentTests().growsWithContributions() }),
        ]
    }
}

extension LongRangeTests: CheckList {
    static var checks: [Check] {
        [
            ("paymentsStopAtPayoff", { LongRangeTests().paymentsStopAtPayoff() }),
        ]
    }
}

extension AssetTests: CheckList {
    static var checks: [Check] {
        [
            ("changesByYearlyRate", { AssetTests().changesByYearlyRate() }),
        ]
    }
}

extension AutoRecordTests: CheckList {
    static var checks: [Check] {
        [
            ("recordsDueOccurrencesOnce", { AutoRecordTests().recordsDueOccurrencesOnce() }),
        ]
    }
}

extension CategoryTests: CheckList {
    static var checks: [Check] {
        [
            ("migratesGroupsToTree", { CategoryTests().migratesGroupsToTree() }),
            ("editsTheTree", { CategoryTests().editsTheTree() }),
            ("linesKeepTheirCategory", { CategoryTests().linesKeepTheirCategory() }),
        ]
    }
}

extension SplitTests: CheckList {
    static var checks: [Check] {
        [
            ("linesCountUnderTheirCategories", { SplitTests().linesCountUnderTheirCategories() }),
            ("statementKeepsLines", { try SplitTests().statementKeepsLines() }),
        ]
    }
}

extension BillTests: CheckList {
    static var checks: [Check] {
        [
            ("estimatesEachLine", { BillTests().estimatesEachLine() }),
            ("forecastUsesBillsThenTheEstimate", { BillTests().forecastUsesBillsThenTheEstimate() }),
            ("fitsTheTemplateToBills", { BillTests().fitsTheTemplateToBills() }),
            ("paymentTakesTheBillsLines", { BillTests().paymentTakesTheBillsLines() }),
            ("untaxedLinesStayOutOfTax", { BillTests().untaxedLinesStayOutOfTax() }),
        ]
    }
}

extension CatalogTests: CheckList {
    static var checks: [Check] {
        [
            ("readsAndChecksReceipts", { try CatalogTests().readsAndChecksReceipts() }),
            ("matchesAndSplits", { try CatalogTests().matchesAndSplits() }),
            ("waitsForTheStatement", { try CatalogTests().waitsForTheStatement() }),
            ("linksMergesAndRecordsCash", { try CatalogTests().linksMergesAndRecordsCash() }),
            ("returnsAreNotPurchases", { CatalogTests().returnsAreNotPurchases() }),
        ]
    }
}

extension BillFileTests: CheckList {
    static var checks: [Check] {
        [
            ("readsAndFiles", { try BillFileTests().readsAndFiles() }),
            ("setsUpABillerAndFilesBills", { try BillFileTests().setsUpABillerAndFilesBills() }),
            ("keepsTheBillsDocument", { try BillFileTests().keepsTheBillsDocument() }),
        ]
    }
}

extension TypedInBalanceTests: CheckList {
    static var checks: [Check] {
        [
            ("oldEntriesDontMoveTheBalance", { TypedInBalanceTests().oldEntriesDontMoveTheBalance() }),
        ]
    }
}

extension BillPaymentTests: CheckList {
    static var checks: [Check] {
        [
            ("billUpdatesARecordedPayment", { try BillPaymentTests().billUpdatesARecordedPayment() }),
            ("statementReplacesAnEstimatedPayment", { BillPaymentTests().statementReplacesAnEstimatedPayment() }),
        ]
    }
}

extension BudgetFromBillsTests: CheckList {
    static var checks: [Check] {
        [
            ("plansFromBills", { BudgetFromBillsTests().plansFromBills() }),
        ]
    }
}

extension MortgageSplitTests: CheckList {
    static var checks: [Check] {
        [
            ("addsTheCategories", { MortgageSplitTests().addsTheCategories() }),
            ("futurePaymentsFollowTheSchedule", { MortgageSplitTests().futurePaymentsFollowTheSchedule() }),
            ("pastPaymentsWorkBackFromTheBalance", { MortgageSplitTests().pastPaymentsWorkBackFromTheBalance() }),
            ("usesTheBanksNumbers", { MortgageSplitTests().usesTheBanksNumbers() }),
            ("skipsAGapInTheStatement", { MortgageSplitTests().skipsAGapInTheStatement() }),
            ("markingAPaymentSplitsIt", { MortgageSplitTests().markingAPaymentSplitsIt() }),
        ]
    }
}

extension PayrollTests: CheckList {
    static var checks: [Check] {
        [
            ("matchesTheStatements", { PayrollTests().matchesTheStatements() }),
            ("filesAndForecasts", { try PayrollTests().filesAndForecasts() }),
            ("earlierPaysAreForecast", { try PayrollTests().earlierPaysAreForecast() }),
            ("oneJobRefundsNoCPPOrEI", { try PayrollTests().oneJobRefundsNoCPPOrEI() }),
            ("statementsBetweenPayDaysCount", { try PayrollTests().statementsBetweenPayDaysCount() }),
            ("lateStatementsCountOnce", { try PayrollTests().lateStatementsCountOnce() }),
            ("roundsHalfCentsUp", { PayrollTests().roundsHalfCentsUp() }),
            ("refusesAStatementThatDoesntAddUp", { PayrollTests().refusesAStatementThatDoesntAddUp() }),
        ]
    }
}
