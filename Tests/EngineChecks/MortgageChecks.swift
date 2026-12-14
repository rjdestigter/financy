import Foundation
import FinanceCore

/// The mortgage's schedule, worked out by hand: how a regular payment splits into interest, principal and property
/// tax, the balance it leaves, the final payment, what the forecast takes from chequing, the Budget's plan, and extra
/// payments (`Mortgage.swift`). These write down the engine as it is, so the next change here can tell what it moved.
/// Made-up households only.
///
/// How the engine charges interest, which every figure below follows: a fixed Canadian mortgage compounds
/// semi-annually, so the daily rate is r = (1 + 5%/2)^(2/365) − 1 = 0.000135311140523. Interest builds up each day on
/// what's owed that day (owed × r × days, not compounded within the month) and is charged, rounded to the cent, on
/// the next regular payment. Payments here are on the 1st and never move: the schedule keeps weekend dates.
///
/// Rules already pinned elsewhere, so not copied here: the daily rate of the sample's 4.5% (`MortgageTests.dailyRate`),
/// extra payments paying it off sooner (`MortgageTests.extrasPayOffEarlier`), the bank's own interest from a mortgage
/// statement (`MortgageSplitTests.usesTheBanksNumbers`, `.skipsAGapInTheStatement`), marking a payment paid
/// (`MortgageSplitTests.markingAPaymentSplitsIt`), and two payments on one date (`SameDayPaymentsChecks`).
struct MortgageChecks {
    /// The 5th of January 2027: the 1 Jan payment is the last one the household knows about.
    let today = Day(2027, 1, 5)

    struct Household {
        var data: AppData
        var chequing: UUID
        var config: MortgageConfig
        var interest, principal, tax: UUID
    }

    /// Chequing with $20,000.00, and a mortgage paid from it on the 1st at 5% fixed (semi-annual). By default $200,000.00
    /// is owed after the 1 Jan 2027 payment, and the payment is $1,500.00, $200.00 of it property tax.
    func household(owed: Cents = 20_000_000, payment: Cents = 150_000, tax: Cents = 20_000,
                   extras: [ExtraPaymentPlan] = []) -> Household {
        let cheq = Account(name: "Chequing", kind: .chequing, balance: 2_000_000, balanceDate: today)
        let mort = Account(name: "Mortgage", kind: .mortgage, balance: -owed, balanceDate: Day(2027, 1, 1), includeInCash: false)
        let cfg = MortgageConfig(accountID: mort.id, payFromAccountID: cheq.id, balance: owed, balanceDate: Day(2027, 1, 1),
                                 annualRate: 0.05, payments: [PaymentChange(from: Day(2025, 1, 1), amount: payment, taxPortion: tax)],
                                 paymentSchedule: Schedule(.monthly(.day(1)), start: Day(2025, 1, 1)), originalAmount: 25_000_000,
                                 termName: "5-year closed", termStart: Day(2025, 1, 1), renewalDate: Day(2030, 1, 1), extras: extras)
        var d = AppData(accounts: [cheq, mort],
                        categories: [FinanceCore.Category(name: "Mortgage", group: "Mortgage", monthlyBudget: payment)], mortgage: cfg)
        // An older file's mortgage gets its interest, principal and property tax categories this way.
        d.version = 1
        d.migrate()
        let c = d.mortgageSplitCategories
        return Household(data: d, chequing: cheq.id, config: cfg, interest: c.interest!, principal: c.principal!, tax: c.tax!)
    }

    /// A $5,000.00 mortgage paid $1,000.00 a month, $100.00 of it property tax: paid off by its sixth payment.
    func small() -> Household { household(owed: 500_000, payment: 100_000, tax: 10_000) }

    /// Extra payments of one plan, once each on these days.
    func extra(_ name: String, _ amount: Cents, on days: [Day]) -> ExtraPaymentPlan {
        ExtraPaymentPlan(name: name, amount: .fixed(amount), schedule: Schedule(.dates(days), start: days.min()!))
    }

    let cal = BusinessCalendar(years: 2024...2060)
    func schedule(_ m: MortgageConfig, extras: Bool = true) -> MortgageProjection {
        MortgageEngine.project(m, calendar: cal, includeExtras: extras)
    }
    func regular(_ p: MortgageProjection, on day: Day) -> MortgageRow? { p.rows.first { $0.kind == .regular && $0.date == day } }
    func forecast(_ d: AppData, months: Int = 3) -> Projection { ProjectionEngine.project(d, today: today, months: months) }
    func seen(_ r: MortgageRow?) -> String {
        r.map { "\($0.date) paid \($0.payment): interest \($0.interest), tax \($0.tax), principal \($0.principal), owed \($0.balance)" } ?? "no row"
    }
    func isExtra(_ s: ProjectedItem.Source) -> Bool { if case .mortgageExtra = s { true } else { false } }
    func seen(_ lines: [LineItem]?) -> String { (lines ?? []).map { "\($0.name) \($0.amount)" }.joined(separator: ", ") }

    // MARK: - Regular payments

    /// The first payment, 1 Feb 2027, 31 days after 1 Jan:
    /// - interest 200,000.00 × r × 31 = 838.929… → $838.93;
    /// - principal 1,500.00 − 200.00 − 838.93 = $461.07, leaving $199,538.93.
    /// The splitter says the same for a payment still to come, and its lines go under the three categories.
    func firstPayment() {
        let h = household()
        let row = regular(schedule(h.config), on: Day(2027, 2, 1))
        expect(row?.payment == 150_000 && row?.interest == 83_893 && row?.tax == 20_000 && row?.principal == 46_107
               && row?.balance == 19_953_893, seen(row))
        guard let split = MortgageSplitter(h.config, transactions: [], calendar: cal).split(nominal: Day(2027, 2, 1), amount: 150_000)
        else { return expect(false, "a split") }
        expect(split.interest == 83_893 && split.tax == 20_000 && split.principal == 46_107, "\(split)")
        let lines = h.data.mortgageLines(split)
        expect(seen(lines) == "Interest 83893, Principal 46107, Property tax 20000", seen(lines))
        expect(lines.map(\.categoryID) == [h.interest, h.principal, h.tax], "each line under its own category")
    }

    /// A later payment, the sixth, on 1 Jul 2027. What's owed after each payment, worked out the same way (interest =
    /// owed before × r × days, principal = $1,300.00 − interest):
    ///
    /// | Payment | Days | Interest | Principal | Owed after  |
    /// |---------|------|----------|-----------|-------------|
    /// | 1 Feb   | 31   | 838.93   | 461.07    | 199,538.93  |
    /// | 1 Mar   | 28   | 756.00   | 544.00    | 198,994.93  |
    /// | 1 Apr   | 31   | 834.71   | 465.29    | 198,529.64  |
    /// | 1 May   | 30   | 805.90   | 494.10    | 198,035.54  |
    /// | 1 Jun   | 31   | 830.69   | 469.31    | 197,566.23  |
    /// | 1 Jul   | 30   | 801.99   | 498.01    | 197,068.22  |
    ///
    /// 1 Jul: 197,566.23 × r × 30 = 801.987… → $801.99. A shorter month charges less: March's 28 days $756.00.
    func laterPayment() {
        let h = household()
        let p = schedule(h.config)
        let jul = regular(p, on: Day(2027, 7, 1))
        expect(jul?.interest == 80_199 && jul?.principal == 49_801 && jul?.tax == 20_000 && jul?.balance == 19_706_822, seen(jul))
        let mar = regular(p, on: Day(2027, 3, 1))
        expect(mar?.interest == 75_600 && mar?.principal == 54_400 && mar?.balance == 19_899_493, seen(mar))
        let split = MortgageSplitter(h.config, transactions: [], calendar: cal).split(nominal: Day(2027, 7, 1), amount: 150_000)
        expect(split?.interest == 80_199 && split?.tax == 20_000 && split?.principal == 49_801, String(describing: split))
    }

    /// After twelve payments, on 1 Jan 2028, $194,144.67 is owed, and $9,744.67 interest was charged. The two add up:
    /// principal paid 200,000.00 − 194,144.67 = 5,855.33, plus 9,744.67 interest, is 12 × $1,300.00.
    /// (Continuing the table: Aug 826.63, Sep 824.65, Oct 796.11, Nov 820.54, Dec 792.12, Jan 816.40.)
    func balanceAfterAYear() {
        let h = household()
        let rows = schedule(h.config).rows.filter { $0.kind == .regular }.prefix(12)
        expect(rows.last?.date == Day(2028, 1, 1) && rows.last?.balance == 19_414_467, seen(rows.last))
        let interest = rows.reduce(0) { $0 + $1.interest }
        expect(interest == 974_467, "\(interest)")
        expect(rows.map(\.interest) == [83_893, 75_600, 83_471, 80_590, 83_069, 80_199, 82_663, 82_465, 79_611, 82_054,
                                        79_212, 81_640], "\(rows.map(\.interest))")
    }

    /// $5,000.00 at $1,000.00 a month ($900.00 of it to the mortgage) is paid off by regular payments on 1 Jul 2027:
    ///
    /// | Payment | Days | Interest | Principal | Owed after |
    /// |---------|------|----------|-----------|------------|
    /// | 1 Feb   | 31   | 20.97    | 879.03    | 4,120.97   |
    /// | 1 Mar   | 28   | 15.61    | 884.39    | 3,236.58   |
    /// | 1 Apr   | 31   | 13.58    | 886.42    | 2,350.16   |
    /// | 1 May   | 30   | 9.54     | 890.46    | 1,459.70   |
    /// | 1 Jun   | 31   | 6.12     | 893.88    | 565.82     |
    /// | 1 Jul   | 30   | 2.30     | 565.82    | 0          |
    ///
    /// The last one is smaller: what's left, 565.82, plus 565.82 × r × 30 = 2.297… → 2.30 interest, plus the $100.00
    /// tax, $668.12. Nothing after it, and $68.12 interest in all.
    func finalPaymentIsSmaller() {
        let p = schedule(small().config)
        expect(p.payoffDate == Day(2027, 7, 1), "\(String(describing: p.payoffDate))")
        expect(p.rows.count == 6 && p.rows.allSatisfy { $0.kind == .regular }, "\(p.rows.map(seen))")
        let last = p.rows.last
        expect(last?.payment == 66_812 && last?.interest == 230 && last?.tax == 10_000 && last?.principal == 56_582
               && last?.balance == 0, seen(last))
        expect(p.rows.dropLast().allSatisfy { $0.payment == 100_000 }, "the others are the full payment")
        expect(p.totalInterest == 6_812, "\(p.totalInterest)")
    }

    // MARK: - The forecast and the Budget

    /// The forecast takes the full $1,000.00 from chequing each payment day, into the mortgage, split as the schedule
    /// splits it; $668.12 on 1 Jul, the final payment; then only the $100.00 property tax, which carries on once it's
    /// paid off and goes to no account.
    func forecastEachPaymentDay() {
        let h = small()
        let p = forecast(h.data, months: 8)
        let mine = p.items.filter { $0.source == .mortgagePayment && $0.date > today }
        let got = mine.map { "\($0.date) \($0.name) \($0.amount)" }
        expect(got == ["2027-02-01 Mortgage payment -100000", "2027-03-01 Mortgage payment -100000",
                       "2027-04-01 Mortgage payment -100000", "2027-05-01 Mortgage payment -100000",
                       "2027-06-01 Mortgage payment -100000", "2027-07-01 Mortgage payment -66812",
                       "2027-08-01 Property tax -10000", "2027-09-01 Property tax -10000"], "\(got)")
        expect(mine.allSatisfy { $0.accountID == h.chequing }, "all from chequing")
        expect(mine.prefix(6).allSatisfy { $0.toAccountID == h.config.accountID }, "payments go to the mortgage")
        expect(mine.suffix(2).allSatisfy { $0.toAccountID == nil && $0.detail == "Mortgage paid off" }, "\(mine.suffix(2).map(\.detail))")
        expect(mine.first { $0.date == Day(2027, 7, 1) }?.detail == "Final payment, includes property tax")
        // Split like the schedule: February's $20.97 interest, July's $2.30.
        expect(seen(mine.first?.lines) == "Interest 2097, Principal 87903, Property tax 10000", seen(mine.first?.lines))
        let jul = mine.first { $0.date == Day(2027, 7, 1) }
        expect(seen(jul?.lines) == "Interest 230, Principal 56582, Property tax 10000", seen(jul?.lines))
        // Chequing drops by exactly that much on each of those days, and by nothing else.
        for it in mine {
            let drop = (p.balance(h.chequing, on: it.date) ?? 0) - (p.balance(h.chequing, on: it.date.adding(days: -1)) ?? 0)
            expect(drop == it.amount, "\(it.date): chequing moved \(drop)")
        }
    }

    /// The Budget's mortgage plan for March 2027 is March's payment from the schedule: $756.00 interest
    /// (199,538.93 × r × 28 = 755.996…), $544.00 principal and $200.00 property tax. March and April together add
    /// April's $834.71 and $465.29.
    func budgetPlanForAMonth() {
        let h = household()
        let mar = h.data.mortgagePlan(from: Day(2027, 3, 1), through: Day(2027, 3, 31))
        expect(mar == [h.interest: 75_600, h.principal: 54_400, h.tax: 20_000], "\(mar)")
        let both = h.data.mortgagePlan(from: Day(2027, 3, 1), through: Day(2027, 4, 30))
        expect(both == [h.interest: 75_600 + 83_471, h.principal: 54_400 + 46_529, h.tax: 40_000], "\(both)")
    }

    /// Property tax is carried in the payment: when it goes up to $250.00 from 1 Jul 2027, with the payment going up to
    /// $1,550.00 to match, July's principal is still $498.01 and its interest $801.99; only the tax line changes. With no
    /// property tax in the payment, the split has no tax line.
    func propertyTaxCarried() {
        var h = household()
        h.config.payments.append(PaymentChange(from: Day(2027, 7, 1), amount: 155_000, taxPortion: 25_000))
        let p = schedule(h.config)
        let jun = regular(p, on: Day(2027, 6, 1)), jul = regular(p, on: Day(2027, 7, 1))
        expect(jun?.payment == 150_000 && jun?.tax == 20_000, seen(jun))
        expect(jul?.payment == 155_000 && jul?.tax == 25_000 && jul?.interest == 80_199 && jul?.principal == 49_801
               && jul?.balance == 19_706_822, seen(jul))
        let split = MortgageSplitter(h.config, transactions: [], calendar: cal).split(nominal: Day(2027, 7, 1), amount: 155_000)
        let taxed = split.map(h.data.mortgageLines)
        expect(seen(taxed) == "Interest 80199, Principal 49801, Property tax 25000", seen(taxed))
        // No tax: interest and principal only. The first payment's principal is then 1,500.00 − 838.93 = 661.07.
        let none = household(tax: 0)
        let first = regular(schedule(none.config), on: Day(2027, 2, 1))
        expect(first?.tax == 0 && first?.principal == 66_107, seen(first))
        let lines = MortgageSplitter(none.config, transactions: [], calendar: cal)
            .split(nominal: Day(2027, 2, 1), amount: 150_000).map(none.data.mortgageLines)
        expect(seen(lines) == "Interest 83893, Principal 66107", seen(lines))
    }

    /// $10,000.00 extra on Mon 15 Mar 2027, which doesn't pay it off. It all goes to principal on the day, leaving
    /// 198,994.93 − 10,000.00 = $188,994.93. The 1 Apr payment's interest is on what was owed each day:
    /// r × (198,994.93 × 14 days + 188,994.93 × 17 days) = 811.710… → $811.71, $23.00 less than without it ($834.71);
    /// principal $488.29, leaving $188,506.64. The forecast takes the $10,000.00 from chequing that day.
    func prepayment() {
        let h = household(extras: [extra("Bonus", 1_000_000, on: [Day(2027, 3, 15)])])
        let p = schedule(h.config)
        let ex = p.rows.first { $0.kind == .extra }
        expect(ex?.date == Day(2027, 3, 15) && ex?.payment == 1_000_000 && ex?.principal == 1_000_000 && ex?.interest == 0
               && ex?.balance == 18_899_493 && ex?.planName == "Bonus", seen(ex))
        let apr = regular(p, on: Day(2027, 4, 1))
        expect(apr?.interest == 81_171 && apr?.principal == 48_829 && apr?.balance == 18_850_664, seen(apr))
        expect(regular(schedule(h.config, extras: false), on: Day(2027, 4, 1))?.interest == 83_471, "without it")
        expect(p.extrasByYear[2027] == 1_000_000, "\(p.extrasByYear)")
        let it = forecast(h.data).items.filter { if case .mortgageExtra = $0.source { true } else { false } }
        expect(it.map { "\($0.date) \($0.amount)" } == ["2027-03-15 -1000000"] && it.first?.accountID == h.chequing
               && it.first?.toAccountID == h.config.accountID, "\(it.map { "\($0.date) \($0.amount)" })")
    }

    // MARK: - Recorded payments

    /// `splitMortgagePayments` splits each recorded payment from chequing:
    /// - 1 Feb, after the last known balance: as the schedule does, $838.93 / $461.07 / $200.00;
    /// - 1 Jan, the payment the balance is after: worked back from it. With X owed before it, X + X × r × 31 − 1,300.00
    ///   = 200,000.00, so X = 201,300.00 / (1 + 31r) = 200,459.14, and its interest X × r × 31 = 840.855… → $840.86,
    ///   principal $459.14.
    /// Lines you wrote yourself are kept, and a payment from another account isn't split.
    func splitsRecordedPayments() {
        var h = household()
        let rule = h.config.paymentRuleID
        func paid(_ day: Day, from account: UUID) -> Transaction {
            Transaction(accountID: account, date: day, payee: "Mortgage payment", amount: -150_000, ruleID: rule, fulfills: day)
        }
        var mine = paid(Day(2026, 12, 1), from: h.chequing)
        mine.lines = [LineItem(name: "Mortgage", amount: 150_000, categoryID: h.data.categoryID(role: .mortgage))]
        let elsewhere = paid(Day(2027, 3, 1), from: h.config.accountID)
        h.data.transactions = [paid(Day(2027, 1, 1), from: h.chequing), paid(Day(2027, 2, 1), from: h.chequing), mine, elsewhere]
        h.data.splitMortgagePayments()
        let t = h.data.transactions
        expect(seen(t[0].lines) == "Interest 84086, Principal 45914, Property tax 20000", "1 Jan: \(seen(t[0].lines))")
        expect(seen(t[1].lines) == "Interest 83893, Principal 46107, Property tax 20000", "1 Feb: \(seen(t[1].lines))")
        expect(t[0].lines?.map(\.categoryID) == [h.interest, h.principal, h.tax])
        expect(seen(t[2].lines) == "Mortgage 150000", "yours kept: \(seen(t[2].lines))")
        expect(t[3].lines == nil, "from another account: \(seen(t[3].lines))")
    }

    // MARK: - Paying it off with a lump sum

    /// #180: a lump sum that pays it off charges the interest since the last regular payment, and on a payment day the
    /// regular payment goes first, so the forecast's final payment is one the schedule really makes.
    ///
    /// On a payment day: $250,000.00 "Pay off" on 1 Jun 2027, with $198,035.54 owed after 1 May.
    /// - The regular payment as usual: interest 198,035.54 × r × 31 = $830.69, tax $200.00, principal $469.31, leaving
    ///   $197,566.23; the lump sum pays that. Chequing pays 1,500.00 + 197,566.23 = $199,066.23 that day
    ///   (198,035.54 + 830.69 + 200.00). The Budget plans June's $830.69 / $469.31 / $200.00. Total interest $4,066.23.
    ///
    /// Between payment days: $250,000.00 on 15 Mar 2027, with $198,994.93 owed after 1 Mar.
    /// - 14 days' interest, 198,994.93 × r × 14 = 376.967… → $376.97, in the payoff: $199,371.90. Total interest
    ///   1,594.93 + 376.97 = $1,971.90. No regular payment on 1 Apr, only the $200.00 tax.
    func payoffByLumpSum() {
        // On a payment day.
        let h = household(extras: [extra("Pay off", 25_000_000, on: [Day(2027, 6, 1)])])
        let p = schedule(h.config)
        expect(p.payoffDate == Day(2027, 6, 1), "\(String(describing: p.payoffDate))")
        let reg = regular(p, on: Day(2027, 6, 1))
        expect(reg?.payment == 150_000 && reg?.interest == 83_069 && reg?.tax == 20_000 && reg?.principal == 46_931
               && reg?.balance == 19_756_623, seen(reg))
        let off = p.rows.last
        expect(off?.kind == .extra && off?.payment == 19_756_623 && off?.interest == 0 && off?.balance == 0, seen(off))
        expect(p.totalInterest == 406_623, "\(p.totalInterest)")
        let jun = forecast(h.data, months: 6).items.filter { $0.date == Day(2027, 6, 1) && $0.accountID == h.chequing }
        expect(jun.reduce(0) { $0 - $1.amount } == 19_906_623, "out of chequing on 1 Jun: \(jun.map(\.amount))")
        let final = jun.first { $0.source == .mortgagePayment }
        expect(final?.amount == -150_000 && seen(final?.lines) == "Interest 83069, Principal 46931, Property tax 20000",
               seen(final?.lines))
        let plan = h.data.mortgagePlan(from: Day(2027, 6, 1), through: Day(2027, 6, 30))
        expect(plan == [h.interest: 83_069, h.principal: 46_931, h.tax: 20_000], "\(plan)")

        // Between payment days.
        let b = household(extras: [extra("Pay off", 25_000_000, on: [Day(2027, 3, 15)])])
        let q = schedule(b.config)
        let last = q.rows.last
        expect(q.payoffDate == Day(2027, 3, 15) && last?.kind == .extra && last?.payment == 19_937_190
               && last?.interest == 37_697 && last?.principal == 19_899_493 && last?.balance == 0, seen(last))
        expect(q.totalInterest == 197_190, "\(q.totalInterest)")
        let mar = forecast(b.data, months: 6).items.filter { $0.date == Day(2027, 3, 15) && $0.accountID == b.chequing }
        expect(mar.map(\.amount) == [-19_937_190], "\(mar.map(\.amount))")
        let apr = forecast(b.data, months: 6).items.filter { $0.source == .mortgagePayment && $0.date == Day(2027, 4, 1) }
        expect(apr.map { "\($0.name) \($0.amount)" } == ["Property tax -20000"], "\(apr.map { "\($0.name) \($0.amount)" })")
        expect(b.data.mortgagePlan(from: Day(2027, 4, 1), through: Day(2027, 4, 30)).isEmpty, "nothing planned after payoff")
    }

    /// 1 Apr's payment recorded on 3 Apr, 1 Jun's ($300.00 tax, up from $200.00) on 31 May with the payoff, $0.00 owed as
    /// of 1 Jul or 31 May: each split's interest is what $200,000.00 owed after 1 Jan earns to the day it went through,
    /// and the principal and the payoff come to the $200,000.00.
    func workBackFromRegularPaymentsOffTheirDates() {
        let paid = [(Day(2027, 2, 1), Day(2027, 2, 1)), (Day(2027, 3, 1), Day(2027, 3, 1)), (Day(2027, 4, 1), Day(2027, 4, 3)),
                    (Day(2027, 5, 1), Day(2027, 5, 1)), (Day(2027, 6, 1), Day(2027, 5, 31))]
        let june = Day(2027, 6, 1)
        func tax(due: Day) -> Cents { due >= june ? 30_000 : 20_000 }
        for owedAsOf in [Day(2027, 7, 1), Day(2027, 5, 31)] {
            var h = household(extras: [extra("Pay off", 25_000_000, on: [june])])
            h.config.payments.append(PaymentChange(from: june, amount: 150_000, taxPortion: 30_000))
            h.config.balance = 0
            h.config.balanceDate = owedAsOf
            h.data.mortgage = h.config
            // Walked forward from what's owed after 1 Jan, each payment's interest for the days since the one before.
            var owed = 20_000_000.0, last = Day(2027, 1, 1), want: [Double] = []
            for (due, day) in paid {
                let interest = owed * h.config.dailyRate * Double(last.days(until: day))
                want.append(interest)
                owed += interest - Double(150_000 - tax(due: due))
                last = day
            }
            for (due, day) in paid {
                Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: 150_000, date: day,
                                    payee: "Mortgage", fulfils: .init(key: h.config.paymentRuleID, nominal: due)), in: &h.data)
            }
            let payoff = Int(owed.rounded())
            Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: payoff,
                                date: Day(2027, 5, 31), payee: "Mortgage", fulfils: .init(key: h.config.extras[0].id, nominal: june)),
                          in: &h.data)
            let splitter = MortgageSplitter(h.config, transactions: h.data.transactions, calendar: cal)
            let got = paid.map { splitter.split(nominal: $0.0, amount: 150_000, paid: $0.1) }
            let off = zip(got, want).map { abs(Double($0?.interest ?? -1_000_000) - $1) }
            expect(off.allSatisfy { $0 <= 1 }, "\(owedAsOf): \(got.map { $0?.interest ?? -1 }) vs \(want.map { Int($0.rounded()) })")
            expect(got.last??.tax == 30_000, "\(owedAsOf): June's tax \(String(describing: got.last??.tax))")
            let principal = got.reduce(0) { $0 + ($1?.principal ?? 0) }
            expect(abs(principal + payoff - 20_000_000) <= paid.count, "\(owedAsOf): principal \(principal) + payoff \(payoff)")
        }
    }

    /// Paid on the 30th and the last, April's two both due the 30th: the first paid 3 May, the second 1 May (recorded
    /// after it) or not recorded. Told apart by the order they were recorded in, each split's interest is what's owed
    /// after 31 Mar earns to the day it went through.
    func workBackTellsTurnsByRecording() {
        let april = Day(2027, 4, 30)
        for second in [Day(2027, 5, 1), nil] {
            var h = household()
            h.config.paymentSchedule = Schedule(.twiceMonthly(.day(30), .last), start: Day(2025, 1, 1))
            // The first went through after the second when both are recorded.
            let days = [(1, Day(2027, 5, 3)), (2, second ?? april)].sorted { $0.1 < $1.1 }
            var owed = 20_000_000.0, last = Day(2027, 3, 31), want: [Int: Double] = [:]
            for (turn, day) in days {
                let interest = owed * h.config.dailyRate * Double(last.days(until: day))
                want[turn] = interest
                owed += interest - 130_000
                last = day
            }
            h.config.balance = Int(owed.rounded())
            h.config.balanceDate = Day(2027, 5, 15)
            h.data.mortgage = h.config
            for day in [Day(2027, 5, 3), second].compactMap({ $0 }) {
                Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: 150_000, date: day,
                                    payee: "Mortgage", fulfils: .init(key: h.config.paymentRuleID, nominal: april)), in: &h.data)
            }
            let splitter = MortgageSplitter(h.config, transactions: h.data.transactions, calendar: cal)
            for turn in [1, 2] {
                let got = splitter.split(nominal: april, turn: turn, amount: 150_000)?.interest ?? -1
                expect(abs(Double(got) - want[turn]!) <= 1, "\(String(describing: second)), turn \(turn): \(got) vs \(want[turn]!)")
            }
        }
    }

    /// A plan deleted after its payments were recorded: they went through all the same, so every split worked back
    /// past them is what it was with the plan there. A $10,000.00 lump sum on 15 Mar, then $0.00 owed after a payoff
    /// on 1 Jun, recorded too: 1 Feb to 1 May split as before the delete, and the splits add up to what was paid.
    func deletedPlanStillCounts() {
        let lump = extra("Lump sum", 1_000_000, on: [Day(2027, 3, 15)]), payoff = extra("Pay off", 25_000_000, on: [Day(2027, 6, 1)])
        var h = household(extras: [lump, payoff])
        h.config.balance = 0
        h.config.balanceDate = Day(2027, 7, 1)
        h.data.mortgage = h.config
        func record(_ amount: Cents, on day: Day, plan: UUID) {
            Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: amount, date: day,
                                payee: "Mortgage", fulfils: .init(key: plan, nominal: day)), in: &h.data)
        }
        let due = [Day(2027, 2, 1), Day(2027, 3, 1), Day(2027, 4, 1), Day(2027, 5, 1)]
        for d in due { record(150_000, on: d, plan: h.config.paymentRuleID) }
        record(1_000_000, on: Day(2027, 3, 15), plan: lump.id)
        record(18_700_000, on: Day(2027, 6, 1), plan: payoff.id)
        func splits(_ m: MortgageConfig) -> [MortgageSplit?] {
            let s = MortgageSplitter(m, transactions: h.data.transactions, calendar: cal)
            return due.map { s.split(nominal: $0, amount: 150_000) }
        }
        let kept = splits(h.config)
        expect(kept.allSatisfy { $0 != nil }, "split with the plans: \(kept)")
        var deleted = h.config
        deleted.extras = []
        expect(splits(deleted) == kept, "\(splits(deleted)) vs \(kept)")
        deleted.extras = [payoff]
        expect(splits(deleted) == kept, "only the lump sum's plan deleted")
        expect(kept.allSatisfy { ($0?.total ?? 0) == 150_000 }, "each split adds up to the payment")
        // On the mortgage's statement, the lump sum is still an extra payment, not a regular one with its own figure.
        // A statement row takes over the side typed in on the mortgage, keeping only its pair (`Importer.apply`).
        let owed: [Day: Cents] = [Day(2027, 2, 1): 19_953_893, Day(2027, 3, 1): 19_880_000, Day(2027, 3, 15): 18_917_000,
                                  Day(2027, 4, 1): 18_850_000]
        let statement = h.data.transactions.map { t -> Transaction in
            guard t.accountID == h.config.accountID, let o = owed[t.date] else { return t }
            var row = t; row.bankBalance = -o; return row
        }
        expect(statement.filter { $0.bankBalance != nil }.allSatisfy { $0.ruleID == nil && $0.pairID != nil }, "only the pair kept")
        let bank = MortgageEngine.bankInterest(transactions: statement, config: h.config, calendar: cal)
        expect(bank[Day(2027, 3, 15)] == nil && bank[Day(2027, 4, 1)] != nil, "\(bank)")
        expect(MortgageEngine.bankInterest(transactions: statement, config: deleted, calendar: cal) == bank, "the same with it deleted")
        // Recorded after the regular payments, a deleted plan's payment splits them again, as its plan's would.
        var late = household(extras: [])
        late.config.balance = 0
        late.config.balanceDate = Day(2027, 7, 1)
        late.data.mortgage = late.config
        for d in due {
            Manual.record(.init(kind: .transfer, accountID: late.chequing, toAccountID: late.config.accountID, amount: 150_000, date: d,
                                payee: "Mortgage", fulfils: .init(key: late.config.paymentRuleID, nominal: d)), in: &late.data)
        }
        for (amount, day, plan) in [(1_000_000, Day(2027, 3, 15), lump.id), (18_700_000, Day(2027, 6, 1), payoff.id)] {
            Manual.record(.init(kind: .transfer, accountID: late.chequing, toAccountID: late.config.accountID, amount: amount, date: day,
                                payee: "Mortgage", fulfils: .init(key: plan, nominal: day)), in: &late.data)
        }
        var again = late.data
        again.splitMortgagePayments()
        func lines(_ d: AppData) -> [[Cents]?] {
            d.transactions.filter { $0.ruleID == late.config.paymentRuleID }.map { $0.lines?.map(\.amount) }
        }
        expect(!lines(late.data).contains { $0 == nil } && lines(again) == lines(late.data), "\(lines(late.data)) vs \(lines(again))")
    }

    /// Walked forward from $200,000.00 owed after 1 Jan: each payment (date due, day paid, amount) with its interest
    /// for the days since the one before, and its tax by its date due, no more than it took. What's owed after the last.
    func walk(_ h: Household, _ paid: [(Day, Day, Cents)]) -> (interest: [Double], owed: Double) {
        var owed = 20_000_000.0, last = Day(2027, 1, 1), interest: [Double] = []
        for (due, day, amount) in paid {
            let i = owed * h.config.dailyRate * Double(last.days(until: day))
            interest.append(i)
            owed += i - Double(amount - min(h.config.payment(on: due)?.taxPortion ?? 0, amount))
            last = day
        }
        return (interest, owed)
    }

    /// $3,000.00 a month. May's recorded first on 1 May, then April's, overdue, paying it off that day: in the order they
    /// were recorded, May's has the interest since 1 Mar, April's none, and the principal comes to the $200,000.00.
    func workBackPayoffRecordedSecondOnADay() {
        var h = household(payment: 300_000)
        h.config.balance = 0
        h.config.balanceDate = Day(2027, 6, 1)
        h.data.mortgage = h.config
        var paid: [(Day, Day, Cents)] = [(Day(2027, 2, 1), Day(2027, 2, 1), 300_000), (Day(2027, 3, 1), Day(2027, 3, 1), 300_000),
                                         (Day(2027, 5, 1), Day(2027, 5, 1), 300_000)]
        let owed = walk(h, paid).owed
        paid.append((Day(2027, 4, 1), Day(2027, 5, 1), Int(owed.rounded()) + 20_000))
        for (due, day, amount) in paid {
            Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: amount, date: day,
                                payee: "Mortgage", fulfils: .init(key: h.config.paymentRuleID, nominal: due)), in: &h.data)
        }
        let want = walk(h, paid).interest
        let splitter = MortgageSplitter(h.config, transactions: h.data.transactions, calendar: cal)
        let got = paid.map { splitter.split(nominal: $0.0, amount: $0.2, paid: $0.1) }
        let off = zip(got, want).map { abs(Double($0?.interest ?? -1_000_000) - $1) }
        expect(off.allSatisfy { $0 <= 1 }, "\(got.map { $0?.interest ?? -1 }) vs \(want.map { Int($0.rounded()) })")
        let principal = got.reduce(0) { $0 + ($1?.principal ?? 0) }
        expect(abs(principal - 20_000_000) <= paid.count, "principal \(principal)")
    }

    /// 1 Mar's payment recorded at $100.00, less than its $200.00 tax: worked back from what's owed after 1 Apr, its tax
    /// is the $100.00 it took, as in its own split, and 1 Feb's interest is what $200,000.00 earns in January.
    func workBackTaxNoMoreThanItTook() {
        var h = household()
        let paid: [(Day, Day, Cents)] = [(Day(2027, 2, 1), Day(2027, 2, 1), 150_000), (Day(2027, 3, 1), Day(2027, 3, 1), 10_000),
                                         (Day(2027, 4, 1), Day(2027, 4, 1), 150_000)]
        let (want, owed) = walk(h, paid)
        h.config.balance = Int(owed.rounded())
        h.config.balanceDate = Day(2027, 4, 1)
        h.data.mortgage = h.config
        for (due, day, amount) in paid {
            Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: amount, date: day,
                                payee: "Mortgage", fulfils: .init(key: h.config.paymentRuleID, nominal: due)), in: &h.data)
        }
        let splitter = MortgageSplitter(h.config, transactions: h.data.transactions, calendar: cal)
        let got = paid.map { splitter.split(nominal: $0.0, amount: $0.2, paid: $0.1) }
        let off = zip(got, want).map { abs(Double($0?.interest ?? -1_000_000) - $1) }
        // 1 Mar's covers none of its interest: that's owed on, and its split is all tax.
        expect(off[0] <= 1 && off[2] <= 1, "\(got.map { $0?.interest ?? -1 }) vs \(want.map { Int($0.rounded()) })")
        expect(got[1].map { [$0.interest, $0.tax, $0.principal] } == [0, 10_000, 0], "\(String(describing: got[1]))")
    }

    /// $5,000.00 at $1,000.00 a month, paid off by its regular payments on 1 Jul 2027, $0.00 owed as of 1 Sep: worked back
    /// from the last one recorded, each split is the schedule's (1 May's interest $9.54) and the principal is the $5,000.00.
    /// With none recorded, nothing says when it was paid off: no split.
    func workBackFromARegularPayoff() {
        let h = small()
        let rows = schedule(h.config).rows.filter { $0.kind == .regular }
        var owed = h
        owed.config.balance = 0
        owed.config.balanceDate = Day(2027, 9, 1)
        owed.data.mortgage = owed.config
        let none = MortgageSplitter(owed.config, transactions: owed.data.transactions, calendar: cal)
        expect(none.split(nominal: Day(2027, 5, 1), amount: 100_000) == nil, "nothing recorded, no split")
        for r in rows {
            Manual.record(.init(kind: .transfer, accountID: owed.chequing, toAccountID: owed.config.accountID, amount: r.payment,
                                date: r.date, payee: "Mortgage", fulfils: .init(key: owed.config.paymentRuleID, nominal: r.nominal)),
                          in: &owed.data)
        }
        expect(rows.last?.date == Day(2027, 7, 1) && rows.last?.balance == 0 && (rows.last?.payment ?? 0) < 100_000,
               rows.map(seen).joined(separator: "; "))
        let splitter = MortgageSplitter(owed.config, transactions: owed.data.transactions, calendar: cal)
        let splits = rows.map { splitter.split(nominal: $0.nominal, amount: $0.payment) }
        expect(splits[3]?.interest == 954, "1 May: \(String(describing: splits[3]))")
        expect(zip(rows, splits).allSatisfy { $1?.interest == $0.interest && $1?.tax == $0.tax },
               "\(splits.map { $0?.interest ?? -1 }) vs \(rows.map(\.interest))")
        expect(splits.reduce(0) { $0 + ($1?.principal ?? 0) } == 500_000, "principal: \(splits.map { $0?.principal ?? -1 })")
        expect(splitter.split(nominal: Day(2027, 8, 1), amount: 100_000) == nil, "nothing due after the payoff")
        // August's $100.00 property tax, paid on its own after the payoff, pays nothing off: the splits stay.
        let august = Day(2027, 8, 1)
        Manual.record(.init(kind: .transfer, accountID: owed.chequing, toAccountID: owed.config.accountID, amount: 10_000,
                            date: august, payee: "Mortgage", fulfils: .init(key: owed.config.paymentRuleID, nominal: august)),
                      in: &owed.data)
        let withTax = MortgageSplitter(owed.config, transactions: owed.data.transactions, calendar: cal)
        let taxed = rows.map { withTax.split(nominal: $0.nominal, amount: $0.payment)?.interest }
        expect(taxed == rows.map(\.interest), "with August's tax: \(taxed.map { $0 ?? -1 })")
    }

    /// Two paid on one day: on the 30th and the last, so April's are both due the 30th; or on the 9th and the 10th moved
    /// past weekends, so January 2027's are both paid Monday the 11th. Paid off by either, every split after the first
    /// is still the schedule's, each payment told apart by its date due and turn.
    func workBackFromAPayoffOnASharedDay() {
        var turns: [String: Set<Int>] = [:]
        let start = Day(2027, 1, 1)
        let schedules = [("30th and last", Schedule(.twiceMonthly(.day(30), .last), start: start), 300_000...900_000),
                         ("9th and 10th", Schedule(.twiceMonthly(.day(9), .day(10)), shift: .after, start: start), 100_000...300_000)]
        for (name, paid, range) in schedules {
            for owed in stride(from: range.lowerBound, through: range.upperBound, by: 10_000) {
                var h = household(owed: owed, payment: 100_000, tax: 10_000)
                h.config.paymentSchedule = paid
                let rows = schedule(h.config).rows.filter { $0.kind == .regular }
                guard let payoff = rows.last, payoff.balance == 0 else { expect(false, "\(owed) not paid off"); continue }
                let sharing = rows.filter { $0.date == payoff.date }
                guard h.config.paymentSchedule.occurrences(from: payoff.date.adding(days: -7), through: payoff.date.adding(days: 7),
                                                           calendar: cal).filter({ $0.actual == payoff.date }).count == 2 else { continue }
                let turn = sharing.count
                turns[name, default: []].insert(turn)
                h.config.balance = 0
                h.config.balanceDate = payoff.date.adding(months: 2)
                h.data.mortgage = h.config
                for r in rows {
                    Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: r.payment,
                                        date: r.date, payee: "Mortgage", fulfils: .init(key: h.config.paymentRuleID, nominal: r.nominal)),
                                  in: &h.data)
                }
                let splitter = MortgageSplitter(h.config, transactions: h.data.transactions, calendar: cal)
                var seenTurns: [Day: Int] = [:]
                let got = rows.map { r -> Cents in
                    seenTurns[r.nominal, default: 0] += 1
                    return splitter.split(nominal: r.nominal, turn: seenTurns[r.nominal]!, amount: r.payment)?.interest ?? -1
                }
                // The first payment's period starts where the work-back can't see (the schedule's start): from the second on.
                expect(got.dropFirst() == rows.map(\.interest).dropFirst(),
                       "\(name) \(owed), turn \(turn): \(got) vs \(rows.map(\.interest))")
            }
        }
        expect(turns["30th and last"] == [1, 2] && turns["9th and 10th"]?.contains(2) == true, "by the first and by the second: \(turns)")
    }

    /// #283: working back from $0.00 owed after a lump sum that paid it off starts from what the lump sum took, recorded,
    /// not its planned $250,000.00: any lump sum that big leaves $0.00, so the balance can't say what was owed before it.
    /// - On a payment day: $197,566.23 taken on 1 Jun after the regular payment, so $197,566.23 was owed after
    ///   it, $198,035.54 after 1 May, and 1 May's interest is $805.90 (the schedule's table above).
    /// - Between payment days: $199,371.90 taken on 15 Mar = owed × (1 + r × 14), so $198,994.93 was owed after 1 Mar,
    ///   whose interest is $756.00; 1 Feb's $838.93.
    /// - With the lump sum not recorded, nothing says what was owed: no split, and the Budget plans May's payment whole
    ///   under Mortgage.
    func workBackFromAPayoff() {
        func paidOff(on day: Day, owedAsOf: Day) -> Household {
            var h = household(extras: [extra("Pay off", 25_000_000, on: [day])])
            h.config.balance = 0
            h.config.balanceDate = owedAsOf
            h.data.mortgage = h.config
            return h
        }
        func record(_ h: inout Household, _ amount: Cents, due: Day, rule: UUID) {
            Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: amount, date: due,
                                payee: "Mortgage", fulfils: .init(key: rule, nominal: due)), in: &h.data)
        }
        var a = paidOff(on: Day(2027, 6, 1), owedAsOf: Day(2027, 7, 1))
        let unrecorded = MortgageSplitter(a.config, transactions: a.data.transactions, calendar: cal)
        expect(unrecorded.split(nominal: Day(2027, 5, 1), amount: 150_000) == nil, "no record, no split")
        let mortgage = a.data.categoryID(role: .mortgage)!
        let whole = a.data.mortgagePlan(from: Day(2027, 5, 1), through: Day(2027, 5, 31))
        expect(whole == [mortgage: 150_000], "\(whole)")
        let mayMonth = BudgetEngine.month(a.data, projection: forecast(a.data), month: Day(2027, 5, 1))
        let may = mayMonth.allNodes
        let parts = Set([a.interest, a.principal, a.tax, mortgage])
        expect(may.filter { parts.contains($0.id) }.reduce(0) { $0 + $1.ownPlanned } == 150_000
               && may.first { $0.id == mortgage }?.ownPlanned == 150_000, "the Budget plans May's payment under Mortgage")
        expect(may.first { $0.id == mortgage }?.kind == .fixed && mayMonth.fixed == 150_000, "a fixed cost: \(mayMonth.fixed)")
        // The May payment recorded first, the payoff after: recording the payoff splits May again.
        record(&a, 150_000, due: Day(2027, 5, 1), rule: a.config.paymentRuleID)
        let before = a.data.transactions.first { $0.ruleID == a.config.paymentRuleID && $0.fulfills == Day(2027, 5, 1) }
        expect((before?.lines ?? []).isEmpty && before?.categoryID == mortgage, "whole under Mortgage: \(seen(before?.lines))")
        let spent = BudgetEngine.month(a.data, projection: forecast(a.data), month: Day(2027, 5, 1)).allNodes
            .first { $0.id == mortgage }?.ownSpent
        expect(spent == 150_000, "spent under Mortgage: \(String(describing: spent))")
        record(&a, 19_756_623, due: Day(2027, 6, 1), rule: a.config.extras[0].id)
        let after = a.data.transactions.first { $0.ruleID == a.config.paymentRuleID && $0.fulfills == Day(2027, 5, 1) }
        expect(seen(after?.lines) == "Interest 80590, Principal 49410, Property tax 20000", seen(after?.lines))

        // Paid a day early, on 31 May: 30 days' interest on $198,035.54 in it, and no 1 Jun regular payment to work back.
        var early = paidOff(on: Day(2027, 6, 1), owedAsOf: Day(2027, 7, 1))
        let interest = Int((19_803_554 * early.config.dailyRate * 30).rounded())
        Manual.record(.init(kind: .transfer, accountID: early.chequing, toAccountID: early.config.accountID, amount: 19_803_554 + interest,
                            date: Day(2027, 5, 31), payee: "Mortgage",
                            fulfils: .init(key: early.config.extras[0].id, nominal: Day(2027, 6, 1))),
                      in: &early.data)
        let fromEarly = MortgageSplitter(early.config, transactions: early.data.transactions, calendar: cal)
        expect(fromEarly.split(nominal: Day(2027, 5, 1), amount: 150_000)?.interest == 80_590, "paid early")
        // The same, with nothing owed as of the day it went through.
        early.config.balanceDate = Day(2027, 5, 31)
        let owedThatDay = MortgageSplitter(early.config, transactions: early.data.transactions, calendar: cal)
        expect(owedThatDay.split(nominal: Day(2027, 5, 1), amount: 150_000)?.interest == 80_590, "nothing owed as of 31 May")

        // Paid off in two parts, $10,000.00 on 15 May and the rest on 1 Jun: the same 1 May.
        var parts2 = paidOff(on: Day(2027, 6, 1), owedAsOf: Day(2027, 7, 1))
        let rest = 19_756_623 - Int((1_000_000 * (1 + parts2.config.dailyRate * 17)).rounded())
        for (amount, date) in [(1_000_000, Day(2027, 5, 15)), (rest, Day(2027, 6, 1))] {
            Manual.record(.init(kind: .transfer, accountID: parts2.chequing, toAccountID: parts2.config.accountID, amount: amount,
                                date: date, payee: "Mortgage", fulfils: .init(key: parts2.config.extras[0].id, nominal: Day(2027, 6, 1))),
                          in: &parts2.data)
        }
        let fromParts = MortgageSplitter(parts2.config, transactions: parts2.data.transactions, calendar: cal)
        expect(fromParts.split(nominal: Day(2027, 5, 1), amount: 150_000)?.interest == 80_590, "paid in two parts")

        // Recorded on 5 Jul, after the $0.00 owed as of 1 Jul: as if not recorded, nothing to split. Recorded on 1 Jun from a plan
        // switched off since: it still went through.
        var late = paidOff(on: Day(2027, 6, 1), owedAsOf: Day(2027, 7, 1))
        Manual.record(.init(kind: .transfer, accountID: late.chequing, toAccountID: late.config.accountID, amount: 19_756_623,
                            date: Day(2027, 7, 5), payee: "Mortgage",
                            fulfils: .init(key: late.config.extras[0].id, nominal: Day(2027, 6, 1))), in: &late.data)
        let fromLate = MortgageSplitter(late.config, transactions: late.data.transactions, calendar: cal)
        expect(fromLate.split(nominal: Day(2027, 5, 1), amount: 150_000) == nil, "recorded after the balance date")
        var off = paidOff(on: Day(2027, 6, 1), owedAsOf: Day(2027, 7, 1))
        record(&off, 19_756_623, due: Day(2027, 6, 1), rule: off.config.extras[0].id)
        off.config.extras[0].enabled = false
        let fromOff = MortgageSplitter(off.config, transactions: off.data.transactions, calendar: cal)
        expect(fromOff.split(nominal: Day(2027, 5, 1), amount: 150_000)?.interest == 80_590, "plan switched off since")

        // A plan due twice on 1 Jun, paid once: what was recorded counts once.
        var twice = household(extras: [extra("Pay off", 25_000_000, on: [Day(2027, 6, 1), Day(2027, 6, 1)])])
        twice.config.balance = 0
        twice.config.balanceDate = Day(2027, 7, 1)
        twice.data.mortgage = twice.config
        record(&twice, 19_756_623, due: Day(2027, 6, 1), rule: twice.config.extras[0].id)
        let fromTwice = MortgageSplitter(twice.config, transactions: twice.data.transactions, calendar: cal)
        expect(fromTwice.split(nominal: Day(2027, 5, 1), amount: 150_000)?.interest == 80_590, "due twice, counted once")

        // Two lump sums on 1 Jun, $10,000.00 and the $187,566.23 that pays it off: the same 1 May.
        var two = household(extras: [extra("Some", 1_000_000, on: [Day(2027, 6, 1)]), extra("Pay off", 25_000_000, on: [Day(2027, 6, 1)])])
        two.config.balance = 0
        two.config.balanceDate = Day(2027, 7, 1)
        two.data.mortgage = two.config
        record(&two, 1_000_000, due: Day(2027, 6, 1), rule: two.config.extras[0].id)
        record(&two, 18_756_623, due: Day(2027, 6, 1), rule: two.config.extras[1].id)
        let fromTwo = MortgageSplitter(two.config, transactions: two.data.transactions, calendar: cal)
        expect(fromTwo.split(nominal: Day(2027, 5, 1), amount: 150_000)?.interest == 80_590, "two lump sums on the day")

        var b = paidOff(on: Day(2027, 3, 15), owedAsOf: Day(2027, 4, 1))
        record(&b, 19_937_190, due: Day(2027, 3, 15), rule: b.config.extras[0].id)
        let back = MortgageSplitter(b.config, transactions: b.data.transactions, calendar: cal)
        let worked = [Day(2027, 2, 1), Day(2027, 3, 1)].map { back.split(nominal: $0, amount: 150_000)?.interest }
        expect(worked == [83_893, 75_600], "\(worked)")
    }

    /// Worked back from a payoff or not, recorded or not, each month's plan is the whole payment: interest, principal and
    /// property tax add up to $1,500.00, and none is below zero.
    func workBackKeepsThePayment() {
        for (day, asOf, paid) in [(Day(2027, 6, 1), Day(2027, 7, 1), 19_756_623), (Day(2027, 3, 15), Day(2027, 4, 1), 19_937_190)] {
            for recorded in [false, true] {
                var h = household(extras: [extra("Pay off", 25_000_000, on: [day])])
                h.config.balance = 0
                h.config.balanceDate = asOf
                h.data.mortgage = h.config
                if recorded {
                    Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: paid, date: day,
                                        payee: "Mortgage", fulfils: .init(key: h.config.extras[0].id, nominal: day)), in: &h.data)
                }
                var month = Day(2027, 2, 1)
                while month < day {
                    let plan = h.data.mortgagePlan(from: month, through: month.adding(months: 1).adding(days: -1))
                    expect(plan.values.reduce(0, +) == 150_000 && plan.values.allSatisfy { $0 >= 0 },
                           "\(day) recorded \(recorded), \(month): \(plan)")
                    month = month.adding(months: 1)
                }
            }
        }
    }

    /// A negative extra payment charges no interest: it adds to what's owed, as before.
    func negativeExtraChargesNoInterest() {
        let neg = household(extras: [extra("Back", -10_000, on: [Day(2027, 1, 20)])])
        let back = schedule(neg.config).rows.first { $0.kind == .extra }
        expect(back?.interest == 0 && back?.principal == -10_000 && back?.balance == 20_010_000, seen(back))
    }

    /// Two payments moved onto the payoff day (Sat 9 and Sun 10 Jan 2027, both to Mon 11 Jan), with $150.00 owed at no
    /// interest and $100.00 payments: the schedule pays $100.00 then $50.00, and the forecast and the Budget take the same.
    func paymentsMovedOntoThePayoffDay() {
        var h = household(owed: 15_000, payment: 10_000, tax: 0)
        h.config.annualRate = 0
        h.config.paymentSchedule = Schedule(.dates([Day(2027, 1, 9), Day(2027, 1, 10)]), shift: .after, start: Day(2027, 1, 9))
        h.data.mortgage = h.config
        let p = schedule(h.config)
        expect(p.rows.map(\.payment) == [10_000, 5_000] && p.payoffDate == Day(2027, 1, 11), "\(p.rows.map(\.payment))")
        let out = forecast(h.data).items.filter { $0.source == .mortgagePayment }.map { "\($0.date) \($0.amount)" }
        expect(out == ["2027-01-11 -10000", "2027-01-11 -5000"], "\(out)")
        let plan = h.data.mortgagePlan(from: Day(2027, 1, 1), through: Day(2027, 1, 31))
        expect(plan == [h.principal: 15_000], "\(plan)")
    }

    /// Over the mortgage's whole life, what's paid is what was owed plus the interest charged plus the property tax, to
    /// the cent: in the schedule (every row adds up, and the interest rows add to the total) and in what the forecast
    /// takes from chequing up to the payoff day. With no lump sum, with one on a payment day, between payment days, and
    /// one of $229.00 when $228.87 is owed with $0.59 interest: it pays the interest, and $0.46 is left for 1 Apr.
    func paymentsAddUp() {
        let small = small()
        let cases: [(String, Household, Int)] = [
            ("no lump sum, 30 years", household(), 0),
            ("no lump sum", small, 9),
            ("lump on a payment day", household(extras: [extra("Pay off", 25_000_000, on: [Day(2027, 6, 1)])]), 9),
            ("lump between days", household(extras: [extra("Pay off", 25_000_000, on: [Day(2027, 3, 15)])]), 9),
            ("lump on the small one", household(owed: 500_000, payment: 100_000, tax: 10_000,
                                                extras: [extra("Pay off", 300_000, on: [Day(2027, 3, 20)])]), 9),
            ("a lump short of owed + interest", household(owed: 500_000, payment: 100_000, tax: 10_000,
                                                extras: [extra("Some", 300_000, on: [Day(2027, 2, 10)]),
                                                         extra("Most", 22_900, on: [Day(2027, 3, 20)])]), 9),
        ]
        for (name, h, months) in cases {
            let p = schedule(h.config)
            let paid = p.rows.reduce(0) { $0 + $1.payment }
            let interest = p.rows.reduce(0) { $0 + $1.interest }, tax = p.rows.reduce(0) { $0 + $1.tax }
            let principal = p.rows.reduce(0) { $0 + $1.principal }
            expect(p.payoffDate != nil && p.rows.last?.balance == 0, "\(name): paid off")
            expect(p.rows.allSatisfy { $0.payment == $0.interest + $0.tax + $0.principal }, "\(name): each row adds up")
            expect(principal == h.config.balance && interest == p.totalInterest && paid == h.config.balance + p.totalInterest + tax,
                   "\(name): paid \(paid), owed \(h.config.balance) + interest \(p.totalInterest) + tax \(tax)")
            if name.hasPrefix("a lump short") {
                let short = p.rows.first { $0.date == Day(2027, 3, 20) }
                expect(short?.payment == 22_900 && short?.interest == 59 && short?.balance == 46, "\(name): \(seen(short))")
            }
            guard months > 0, let payoff = p.payoffDate else { continue }
            let out = forecast(h.data, months: months).items.filter {
                $0.accountID == h.chequing && $0.date > h.config.balanceDate && $0.date <= payoff
                    && ($0.source == .mortgagePayment || isExtra($0.source))
            }.reduce(0) { $0 - $1.amount }
            expect(out == paid, "\(name): forecast takes \(out), schedule \(paid)")
        }
    }
}

extension MortgageChecks: CheckList {
    static var checks: [Check] {
        [
            ("firstPayment", { MortgageChecks().firstPayment() }),
            ("laterPayment", { MortgageChecks().laterPayment() }),
            ("balanceAfterAYear", { MortgageChecks().balanceAfterAYear() }),
            ("finalPaymentIsSmaller", { MortgageChecks().finalPaymentIsSmaller() }),
            ("forecastEachPaymentDay", { MortgageChecks().forecastEachPaymentDay() }),
            ("budgetPlanForAMonth", { MortgageChecks().budgetPlanForAMonth() }),
            ("propertyTaxCarried", { MortgageChecks().propertyTaxCarried() }),
            ("prepayment", { MortgageChecks().prepayment() }),
            ("splitsRecordedPayments", { MortgageChecks().splitsRecordedPayments() }),
            ("payoffByLumpSum", { MortgageChecks().payoffByLumpSum() }),
            ("paymentsAddUp", { MortgageChecks().paymentsAddUp() }),
            ("paymentsMovedOntoThePayoffDay", { MortgageChecks().paymentsMovedOntoThePayoffDay() }),
            ("negativeExtraChargesNoInterest", { MortgageChecks().negativeExtraChargesNoInterest() }),
            ("workBackFromAPayoff", { MortgageChecks().workBackFromAPayoff() }),
            ("deletedPlanStillCounts", { MortgageChecks().deletedPlanStillCounts() }),
            ("workBackFromARegularPayoff", { MortgageChecks().workBackFromARegularPayoff() }),
            ("workBackFromRegularPaymentsOffTheirDates", { MortgageChecks().workBackFromRegularPaymentsOffTheirDates() }),
            ("workBackTellsTurnsByRecording", { MortgageChecks().workBackTellsTurnsByRecording() }),
            ("workBackPayoffRecordedSecondOnADay", { MortgageChecks().workBackPayoffRecordedSecondOnADay() }),
            ("workBackTaxNoMoreThanItTook", { MortgageChecks().workBackTaxNoMoreThanItTook() }),
            ("workBackFromAPayoffOnASharedDay", { MortgageChecks().workBackFromAPayoffOnASharedDay() }),
            ("workBackKeepsThePayment", { MortgageChecks().workBackKeepsThePayment() }),
        ]
    }
}
