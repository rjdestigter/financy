import Foundation
import FinanceCore

/// The Investments screen's figures, worked out by hand: what you put in against growth for an account and for "All
/// accounts", returns over a year, three, five and all (a simple Dietz return), dividends, interest and fees by kind,
/// the year's tax figures and contribution room, and holdings added up across accounts with one priced in US dollars
/// (`Investments.swift`, `Wealthsimple.swift`). These write down the engine as it is, so the next change here can tell
/// what it moved. Every account, fund and amount is made up, and every sync is built in code: nothing calls Wealthsimple.
///
/// How the engine works out a period's return, which every rate below follows (`InvestmentMath.period`): it starts at
/// the last weekly point on or before the period's first day (or the first point after it, for an account that opened
/// later) and ends at the last point on or before today. Growth is the change in value less the change in net deposits;
/// the rate is growth against the starting value plus half the money put in during the period.
///
/// Known differences, pinned as they are today: an emptied account left out of the top strip (#184), and "Fees a year"
/// for an account open less than a year (#188).
///
/// Rules already pinned elsewhere, so not copied here: the words each kind of activity is saved under and the funds a
/// managed portfolio paid from (`InvestmentActivityChecks`), reading accounts, activity and a US-dollar holding from
/// the API's JSON (`WealthsimpleTests.readsAccountsAndActivity`, `InvestmentReportTests.readsHoldings`), TFSA moves
/// between TFSAs (`InvestmentReportTests.tfsaContributions`), and the chart closing off an emptied account
/// (`InvestmentReportTests.emptiedAccountLeavesHistory`).
struct InvestmentChecks {
    /// Saturday 5 December 2026; the last weekly point is Friday the 4th.
    let today = Day(2026, 12, 5)

    func point(_ y: Int, _ m: Int, _ d: Int, _ value: Cents, _ put: Cents) -> WSHistoryPoint {
        WSHistoryPoint(date: Day(y, m, d), value: value, netDeposits: put)
    }
    func seen(_ r: PeriodReturn?) -> String {
        r.map { "\($0.from) to \($0.to): gain \($0.gain), rate \($0.rate.map { String($0) } ?? "none")" } ?? "no return"
    }
    func close(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }

    // MARK: - The household

    /// The RRSP, open since June 2020: $10,000.00 in at first, $20,000.00 put in by now, worth $23,000.00.
    let rrspPoints = [(2020, 6, 5, 1_000_000, 1_000_000), (2021, 12, 3, 1_200_000, 1_100_000), (2023, 12, 1, 1_500_000, 1_400_000),
                      (2025, 12, 5, 2_000_000, 1_800_000), (2025, 12, 26, 2_040_000, 1_800_000), (2026, 6, 5, 2_100_000, 1_950_000),
                      (2026, 12, 4, 2_300_000, 2_000_000)]
    /// The TFSA, open since January 2024: $12,000.00 put in, worth $12,600.00.
    let tfsaPoints = [(2024, 1, 5, 600_000, 600_000), (2025, 12, 5, 1_000_000, 900_000), (2025, 12, 26, 1_010_000, 900_000),
                      (2026, 6, 5, 1_200_000, 1_200_000), (2026, 12, 4, 1_260_000, 1_200_000)]
    /// The cash account: two points a year apart, $5,000.00 put in, worth $5,100.00 with the year's interest.
    let cashPoints = [(2025, 12, 5, 400_000, 400_000), (2026, 12, 4, 510_000, 500_000)]

    func history(_ id: String, _ ps: [(Int, Int, Int, Cents, Cents)]) -> WSHistory {
        WSHistory(accountID: id, points: ps.map { point($0.0, $0.1, $0.2, $0.3, $0.4) })
    }

    func activity(_ id: String, _ account: String, _ type: String, _ sub: String = "", _ amount: Cents, _ day: Day,
                  currency: String = "CAD", opposing: String? = nil, originator: String? = nil) -> WSActivity {
        WSActivity(id: id, accountID: account, type: type, subType: sub, amount: amount, currency: currency, date: day,
                   opposingAccountID: opposing, originator: originator)
    }

    /// A position priced in US dollars, as FetchIdentityPositions sends it.
    func usPosition(qty: String, usd: String, bookUSD: String, percent: Double) -> [String: Any] {
        ["quantity": qty, "percentageOfAccount": NSNumber(value: percent),
         "totalValue": ["amount": usd, "currency": "USD"], "bookValue": ["amount": bookUSD, "currency": "USD"],
         "security": ["id": "sec-vti", "securityType": "EXCHANGE_TRADED_FUND", "currency": "USD",
                      "stock": ["symbol": "VTI", "name": "Total market fund"]]]
    }

    /// Three linked Wealthsimple accounts (an RRSP named "Retirement" in the app, a TFSA and a cash account), plus an
    /// account in US dollars and a credit card, which aren't linked. Synced today, with 2026's activity and the
    /// weekly history above. The cash account's net deposits don't come through, so they're read from its history.
    /// RRSP room $18,450.00 and TFSA room $7,000.00 for 2026.
    func household() -> AppData {
        let rrsp = WSAccount(id: "rrsp", name: "RRSP: self-directed", type: "SELF_DIRECTED_RRSP", value: 2_300_000, netDeposits: 2_000_000)
        let tfsa = WSAccount(id: "tfsa", name: "TFSA", type: "SELF_DIRECTED_TFSA", value: 1_260_000, netDeposits: 1_200_000)
        let ws = [rrsp, tfsa,
                  WSAccount(id: "cash", name: "Cash", type: "CASH", value: 510_000),
                  WSAccount(id: "usd", name: "US dollars", type: "SELF_DIRECTED_NON_REGISTERED", currency: "USD", value: 300_000,
                            netDeposits: 300_000),
                  WSAccount(id: "card", name: "Credit card", type: "CREDIT_CARD", value: -45_000)]
        var d = AppData(accounts: [Account(name: "Retirement", kind: .investment, balance: 0, balanceDate: Day(2025, 12, 1)),
                                   Account(name: "TFSA", kind: .investment, balance: 0, balanceDate: Day(2025, 12, 1)),
                                   Account(name: "Cash", kind: .savings, balance: 0, balanceDate: Day(2025, 12, 1))],
                        categories: [Category(name: "Income", group: "Income", isIncome: true)])
        d.accounts[0].wealthsimpleID = "rrsp"
        d.accounts[1].wealthsimpleID = "tfsa"
        d.accounts[2].wealthsimpleID = "cash"
        d.payroll = PayrollProfile(employer: "Northwind Labs")
        var link = WealthsimpleLink()
        link.importFrom = Day(2025, 12, 1)
        d.wealthsimple = link
        let acts = [
            // RRSP: $1,000.00 by bank transfer, $500.00 moved in from Cash, $500.00 from the employer's payroll.
            activity("r1", "rrsp", "DEPOSIT", "EFT", 100_000, Day(2026, 3, 2)),
            activity("r2", "rrsp", "INTERNAL_TRANSFER", "DESTINATION", 50_000, Day(2026, 6, 1), opposing: "cash"),
            activity("r3", "rrsp", "DEPOSIT", "AFT", 50_000, Day(2026, 11, 27), originator: "NORTHWIND LABS INC"),
            // TFSA: $3,000.00 by bank transfer, $500.00 moved in from Cash, $500.00 taken out.
            activity("t1", "tfsa", "DEPOSIT", "EFT", 300_000, Day(2026, 2, 2)),
            activity("t2", "tfsa", "INTERNAL_TRANSFER", "DESTINATION", 50_000, Day(2026, 7, 2), opposing: "cash"),
            activity("t3", "tfsa", "WITHDRAWAL", "EFT", -50_000, Day(2026, 9, 1)),
            // Cash: $2,000.00 in, and the two moves out.
            activity("c1", "cash", "DEPOSIT", "EFT", 200_000, Day(2026, 1, 15)),
            activity("c2", "cash", "INTERNAL_TRANSFER", "SOURCE", -50_000, Day(2026, 6, 1), opposing: "rrsp"),
            activity("c3", "cash", "INTERNAL_TRANSFER", "SOURCE", -50_000, Day(2026, 7, 2), opposing: "tfsa"),
            // Paid and charged.
            activity("i1", "tfsa", "DIVIDEND", "", 4_500, Day(2026, 3, 27)),
            activity("i2", "rrsp", "DIVIDEND", "", 7_500, Day(2026, 6, 26)),
            activity("i3", "tfsa", "DIVIDEND", "", 1_200, Day(2026, 6, 26), currency: "USD"),
            activity("i4", "tfsa", "NON_RESIDENT_TAX", "", -180, Day(2026, 6, 26)),
            activity("i5", "cash", "INTEREST", "", 6_000, Day(2026, 6, 30)),
            activity("i6", "cash", "INTEREST", "", 4_000, Day(2026, 11, 30)),
            activity("i7", "rrsp", "INTEREST", "FPL_INTEREST", 250, Day(2026, 11, 30)),
            activity("i8", "tfsa", "FEE", "TRANSFER_FEE", -15_000, Day(2026, 2, 10)),
            activity("i9", "tfsa", "REFUND", "TRANSFER_FEE_REFUND", 10_000, Day(2026, 2, 20)),
            activity("i10", "tfsa", "DIVIDEND", "", 3_000, Day(2025, 12, 19)),
        ]
        let holdings = [
            WSHolding(accountID: "rrsp", securityID: "sec-veqt", symbol: "VEQT", name: "All-equity fund", securityType: "EXCHANGE_TRADED_FUND",
                      quantity: 500, value: 1_500_000, bookValue: 1_200_000),
            WSHolding(json: usPosition(qty: "10.5", usd: "4200.00", bookUSD: "3500.00", percent: 25), account: rrsp)!,
            WSHolding(accountID: "rrsp", securityID: "sec-xbb", symbol: "XBB", name: "Bond fund", securityType: "EXCHANGE_TRADED_FUND",
                      quantity: 50, value: 150_000),
            WSHolding(accountID: "tfsa", securityID: "sec-veqt", symbol: "VEQT", name: "All-equity fund", securityType: "EXCHANGE_TRADED_FUND",
                      quantity: 300, value: 900_000, bookValue: 810_000),
            WSHolding(json: usPosition(qty: "4.5", usd: "1840.00", bookUSD: "1600.00", percent: 20), account: tfsa)!,
            WSHolding(accountID: "tfsa", securityID: "sec-xbb", symbol: "XBB", name: "Bond fund", securityType: "EXCHANGE_TRADED_FUND",
                      quantity: 35, value: 100_000, bookValue: 98_000),
        ]
        d.applyWealthsimple(accounts: ws, activities: acts, from: Day(2025, 12, 1), today: today,
                            history: [history("rrsp", rrspPoints), history("tfsa", tfsaPoints), history("cash", cashPoints)],
                            holdings: holdings)
        d.wealthsimple?.tfsaRoom = 700_000
        d.wealthsimple?.tfsaRoomYear = 2026
        d.payroll?.rrspRoom = 1_845_000
        d.payroll?.rrspRoomYear = 2026
        return d
    }

    // MARK: - Put in and growth

    /// One account: the RRSP is worth $23,000.00 with $20,000.00 put in, so $3,000.00 growth, 3,000 / 20,000 = 15.0% on
    /// what was put in. It's named as the app names it. The cash account's net deposits come from its last weekly
    /// point ($5,000.00), so its growth is the $100.00 of interest, 2.0%.
    func putInAndGrowthForOneAccount() {
        let perf = household().investmentPerformance(today: today)
        let rrsp = perf.first { $0.id == "rrsp" }
        expect(rrsp?.name == "Retirement" && rrsp?.value == 2_300_000 && rrsp?.netDeposits == 2_000_000 && rrsp?.growth == 300_000,
               "\(String(describing: rrsp))")
        expect(close(rrsp?.simpleReturn, 0.15), "\(String(describing: rrsp?.simpleReturn))")
        let cash = perf.first { $0.id == "cash" }
        expect(cash?.netDeposits == 500_000 && cash?.growth == 10_000 && close(cash?.simpleReturn, 0.02), "\(String(describing: cash))")
    }

    /// "All accounts" comes first, then each account, biggest first. It adds up the three Canadian-dollar accounts:
    /// 23,000 + 12,600 + 5,100 = $40,700.00 worth, 20,000 + 12,000 + 5,000 = $37,000.00 put in, $3,700.00 growth,
    /// 10.0%. The account in US dollars and the credit card are left out of both.
    func putInAndGrowthForAllAccounts() {
        let perf = household().investmentPerformance(today: today)
        expect(perf.map(\.id) == ["all", "rrsp", "tfsa", "cash"], "\(perf.map(\.id))")
        let all = perf.first
        expect(all?.name == "All accounts" && all?.value == 4_070_000 && all?.netDeposits == 3_700_000 && all?.growth == 370_000,
               "\(String(describing: all))")
        expect(close(all?.simpleReturn, 0.10), "\(String(describing: all?.simpleReturn))")
    }

    // MARK: - Returns

    /// The RRSP over the chart's ranges (today less 365 days a year), each from the last point on or before its start:
    ///
    /// | Range   | Starts at          | Change in value | Put in | Growth | Base                    | Rate    |
    /// |---------|--------------------|-----------------|--------|--------|-------------------------|---------|
    /// | 1 year  | 5 Dec 2025: 20,000 | 3,000           | 2,000  | 1,000  | 20,000 + 1,000 = 21,000 | 4.76%   |
    /// | 3 years | 1 Dec 2023: 15,000 | 8,000           | 6,000  | 2,000  | 15,000 + 3,000 = 18,000 | 11.11%  |
    /// | 5 years | 3 Dec 2021: 12,000 | 11,000          | 9,000  | 2,000  | 12,000 + 4,500 = 16,500 | 12.12%  |
    /// | All     | 5 Jun 2020: 10,000 | 13,000          | 10,000 | 3,000  | 10,000 + 5,000 = 15,000 | 20.00%  |
    ///
    /// Three years back is 6 Dec 2023 (2024 has 366 days), five 6 Dec 2021. "All" starts before the first point, so it
    /// takes the first one after. The rates aren't annualised: they're the return over the whole range.
    func returnsOverOneThreeFiveYearsAndAll() {
        let ps = history("rrsp", rrspPoints).points
        let end = Day(2026, 12, 4)
        let one = InvestmentMath.period(ps, from: today.adding(days: -365), to: today)
        expect(one?.from == Day(2025, 12, 5) && one?.to == end && one?.gain == 100_000 && close(one?.rate, 1_000.0 / 21_000.0), seen(one))
        let three = InvestmentMath.period(ps, from: today.adding(days: -365 * 3), to: today)
        expect(three?.from == Day(2023, 12, 1) && three?.gain == 200_000 && close(three?.rate, 2_000.0 / 18_000.0), seen(three))
        let five = InvestmentMath.period(ps, from: today.adding(days: -365 * 5), to: today)
        expect(five?.from == Day(2021, 12, 3) && five?.gain == 200_000 && close(five?.rate, 2_000.0 / 16_500.0), seen(five))
        let all = InvestmentMath.period(ps, from: Day(2000, 1, 1), to: today)
        expect(all?.from == Day(2020, 6, 5) && all?.gain == 300_000 && close(all?.rate, 3_000.0 / 15_000.0), seen(all))
        // The account's "12 months" is the 1-year figure.
        let rrsp = household().investmentPerformance(today: today).first { $0.id == "rrsp" }
        expect(rrsp?.lastYear == one, seen(rrsp?.lastYear))
    }

    /// "2026 so far" starts at the last point on or before 1 Jan (26 Dec 2025), "12 months" at 5 Dec 2025.
    ///
    /// | Account | 2026 so far: growth, base, rate        | 12 months: growth, base, rate          |
    /// |---------|----------------------------------------|----------------------------------------|
    /// | RRSP    | 2,600 − 2,000 = 600; 21,400; 2.80%     | 3,000 − 2,000 = 1,000; 21,000; 4.76%   |
    /// | TFSA    | 2,500 − 3,000 = −500; 11,600; −4.31%   | 2,600 − 3,000 = −400; 11,500; −3.48%   |
    /// | Cash    | 1,100 − 1,000 = 100; 4,500; 2.22%      | the same: its last point before is 5 Dec |
    ///
    /// "All accounts" adds the histories week by week, carrying the cash account's 5 Dec point forward to 26 Dec:
    /// $34,500.00 worth and $31,000.00 put in then, $34,000.00 and $31,000.00 on 5 Dec, $40,700.00 and $37,000.00 on
    /// 4 Dec 2026. So 2026: 6,200 − 6,000 = $200.00 on 34,500 + 3,000, 0.53%; 12 months: 6,700 − 6,000 = $700.00 on
    /// 34,000 + 3,000, 1.89%. The gains add up to the accounts' own: 600 − 500 + 100 and 1,000 − 400 + 100.
    func thisYearAndLastTwelveMonths() {
        let perf = Dictionary(uniqueKeysWithValues: household().investmentPerformance(today: today).map { ($0.id, $0) })
        let rrsp = perf["rrsp"], tfsa = perf["tfsa"], cash = perf["cash"], all = perf["all"]
        expect(rrsp?.thisYear?.from == Day(2025, 12, 26) && rrsp?.thisYear?.gain == 60_000 && close(rrsp?.thisYear?.rate, 600.0 / 21_400.0),
               seen(rrsp?.thisYear))
        expect(tfsa?.thisYear?.gain == -50_000 && close(tfsa?.thisYear?.rate, -500.0 / 11_600.0), seen(tfsa?.thisYear))
        expect(tfsa?.lastYear?.gain == -40_000 && close(tfsa?.lastYear?.rate, -400.0 / 11_500.0), seen(tfsa?.lastYear))
        expect(cash?.thisYear?.from == Day(2025, 12, 5) && cash?.thisYear?.gain == 10_000 && close(cash?.thisYear?.rate, 100.0 / 4_500.0)
               && cash?.lastYear == cash?.thisYear, seen(cash?.thisYear))
        expect(all?.thisYear?.from == Day(2025, 12, 26) && all?.thisYear?.gain == 20_000 && close(all?.thisYear?.rate, 200.0 / 37_500.0),
               seen(all?.thisYear))
        expect(all?.lastYear?.gain == 70_000 && close(all?.lastYear?.rate, 700.0 / 37_000.0), seen(all?.lastYear))
        let combined = InvestmentMath.combine([history("rrsp", rrspPoints).points, history("tfsa", tfsaPoints).points,
                                               history("cash", cashPoints).points])
        let dec26 = combined.first { $0.date == Day(2025, 12, 26) }
        expect(dec26?.value == 3_450_000 && dec26?.netDeposits == 3_100_000, "\(String(describing: dec26))")
    }

    // MARK: - Paid and charged

    /// 2026's income and charges, from synced activity in the linked accounts, by kind:
    /// - dividends by month: $45.00 in March (TFSA), $75.00 in June (RRSP). The TFSA's $12.00 from its US fund is paid
    ///   in US dollars, which a sync doesn't bring in, so it isn't counted;
    /// - interest: $60.00 in June, and $40.00 plus $2.50 of stock lending in November;
    /// - fees: the $150.00 transfer fee; $100.00 of it paid back, so $50.00 net; $1.80 foreign tax held back.
    /// December 2025's $30.00 dividend counts in 2025. The TFSA has no management fee, and a refund alone isn't a fee,
    /// so it has no "Fees a year".
    func dividendsInterestAndFeesByKind() {
        let d = household()
        let y = d.investmentIncome(year: 2026)
        expect(y.dividends == [3: 4_500, 6: 7_500] && y.totalDividends == 12_000, "\(y.dividends)")
        expect(y.interest == [6: 6_000, 11: 4_250] && y.totalInterest == 10_250, "\(y.interest)")
        expect(y.fees == -15_000 && y.rebates == 10_000 && y.netFees == 5_000 && y.foreignTax == -180,
               "fees \(y.fees), rebates \(y.rebates), foreign tax \(y.foreignTax)")
        let last = d.investmentIncome(year: 2025)
        expect(last.dividends == [12: 3_000] && last.totalInterest == 0 && last.fees == 0, "\(last)")
        let tfsa = d.wealthsimple?.accounts.first { $0.id == "tfsa" }
        expect(tfsa != nil && tfsa.flatMap { d.feeRate($0, today: today) } == nil,
               "\(String(describing: tfsa.flatMap { d.feeRate($0, today: today) }))")
    }

    // MARK: - Tax figures and contribution room

    /// The year's tax figures from the same activity:
    /// - RRSP contributions: the $1,000.00 deposit and the $500.00 moved in from Cash, $1,500.00. The $500.00 from
    ///   Northwind Labs' payroll is already on the pay statements, so it isn't counted again;
    /// - TFSA: $3,000.00 deposited and $500.00 moved in from Cash, $3,500.00 in; $500.00 out;
    /// - interest outside registered accounts: the cash account's $100.00. Not the RRSP's stock lending, and no
    ///   dividends: they were all in the RRSP and TFSA.
    func taxFiguresFromActivity() {
        let t = household().wealthsimple?.tax(2026)
        expect(t?.rrspContributions == 150_000, "\(String(describing: t))")
        expect(t?.tfsaContributions == 350_000 && t?.tfsaWithdrawals == 50_000, "\(String(describing: t))")
        expect(t?.interest == 10_000 && t?.dividends == 0 && t?.income == 10_000, "\(String(describing: t))")
    }

    /// Contribution room for 2026: RRSP $18,450.00 less the $1,500.00 contributed, $16,950.00 left; TFSA $7,000.00 less
    /// the $3,500.00 put in, $3,500.00 left. The $500.00 taken out isn't given back until next year.
    ///
    /// The engine works out no FHSA room: money put into an FHSA counts toward neither the RRSP nor the TFSA. With no
    /// pay statements, the RRSP figure is Wealthsimple's alone (with them, it's the tax estimate's whole deduction).
    /// For 2025, which has no room entered and whose activity wasn't synced from 1 January, there's nothing.
    func contributionRoom() {
        let d = household()
        let r = d.contributionRoom(year: 2026)
        expect(r.rrspRoom == 1_845_000 && r.rrspUsed == 150_000 && r.rrspLeft == 1_695_000, "\(r)")
        expect(r.tfsaRoom == 700_000 && r.tfsaContributions == 350_000 && r.tfsaWithdrawals == 50_000 && r.tfsaLeft == 350_000, "\(r)")
        let before = d.contributionRoom(year: 2025)
        expect(before.rrspRoom == nil && before.rrspUsed == 0 && before.tfsaRoom == nil && before.tfsaLeft == nil
               && before.tfsaContributions == 0, "\(before)")
        let fhsa = WSAccount(id: "fhsa", name: "FHSA", type: "SELF_DIRECTED_FHSA")
        let t = d.wealthsimpleTax([activity("f1", "fhsa", "DEPOSIT", "EFT", 400_000, Day(2026, 4, 1))], accounts: [fhsa],
                                  from: Day(2026, 1, 1), through: today).first
        expect(t?.rrspContributions == 0 && t?.tfsaContributions == nil, "\(String(describing: t))")
    }

    // MARK: - Holdings

    /// The US fund, priced in US dollars, is put in Canadian dollars from its share of each account:
    /// - in the RRSP, 25% of $23,000.00 is $5,750.00, and its US$3,500.00 book value scales the same way:
    ///   3,500 × 5,750 / 4,200 = 4,791.666… → $4,791.67;
    /// - in the TFSA, 20% of $12,600.00 is $2,520.00, book 1,600 × 2,520 / 1,840 = 2,191.304… → $2,191.30.
    /// Added up by security, biggest first:
    ///
    /// | Fund | Units          | Value                       | Book value                   |
    /// |------|----------------|-----------------------------|------------------------------|
    /// | VEQT | 500 + 300      | 15,000 + 9,000 = 24,000.00  | 12,000 + 8,100 = 20,100.00   |
    /// | VTI  | 10.5 + 4.5     | 5,750 + 2,520 = 8,270.00    | 4,791.67 + 2,191.30 = 6,982.97 |
    /// | XBB  | 50 + 35        | 1,500 + 1,000 = 2,500.00    | unknown: the RRSP's isn't known |
    func holdingsCombinedAcrossAccounts() {
        let h = household().combinedHoldings()
        expect(h.map(\.holding.symbol) == ["VEQT", "VTI", "XBB"], "\(h.map(\.holding.symbol))")
        expect(h.allSatisfy { $0.accounts == ["Retirement", "TFSA"] && $0.holding.accountID == "all" }, "\(h.map(\.accounts))")
        // Fewer than three is already a failure above; stop here rather than trap on the index.
        guard h.count == 3 else { return }
        let veqt = h[0].holding, vti = h[1].holding, xbb = h[2].holding
        expect(veqt.quantity == 800 && veqt.value == 2_400_000 && veqt.bookValue == 2_010_000 && veqt.gain == 390_000, "\(veqt)")
        expect(vti.quantity == 15 && vti.value == 827_000 && vti.bookValue == 698_297 && vti.currency == "USD" && vti.kind == "Funds (ETFs)",
               "\(vti)")
        expect(xbb.quantity == 85 && xbb.value == 250_000 && xbb.bookValue == nil && xbb.gain == nil, "\(xbb)")
    }

    /// Cash not in any holding: the cash account's $5,100.00, what the RRSP hasn't invested (23,000 − 15,000 − 5,750 −
    /// 1,500 = $750.00) and the TFSA's (12,600 − 9,000 − 2,520 − 1,000 = $80.00): $5,930.00. Not the US-dollar account
    /// nor the card.
    func cashNotInAHolding() {
        expect(household().uninvestedCash(today: today) == 593_000, "\(household().uninvestedCash(today: today))")
    }

    // MARK: - An account open less than a year

    /// A managed account opened 5 Jun 2026 with $10,000.00, worth $10,300.00 on 4 Sep and $10,500.00 on 4 Dec, charged a
    /// $4.00 management fee at the end of each month from June to November.
    func newAccount() -> (data: AppData, account: WSAccount) {
        let w = WSAccount(id: "new", name: "Non-registered: managed", type: "MANAGED_NON_REGISTERED", value: 1_050_000, netDeposits: 1_000_000)
        var d = AppData(accounts: [Account(name: "Managed", kind: .investment, balance: 0, balanceDate: Day(2026, 6, 1))],
                        categories: [Category(name: "Income", group: "Income", isIncome: true)])
        d.accounts[0].wealthsimpleID = "new"
        var link = WealthsimpleLink()
        link.importFrom = Day(2026, 6, 1)
        d.wealthsimple = link
        let fees = [Day(2026, 6, 30), Day(2026, 7, 31), Day(2026, 8, 31), Day(2026, 9, 30), Day(2026, 10, 30), Day(2026, 11, 30)]
            .enumerated().map { activity("m\($0.offset)", "new", "FEE", "MANAGEMENT_FEE", -400, $0.element) }
        d.applyWealthsimple(accounts: [w], activities: fees, from: Day(2026, 1, 1), today: today,
                            history: [history("new", [(2026, 6, 5, 1_000_000, 1_000_000), (2026, 9, 4, 1_030_000, 1_000_000),
                                                      (2026, 12, 4, 1_050_000, 1_000_000)])])
        return (d, w)
    }

    /// Its "12 months" and "2026 so far" both run from the day it opened, 5 Jun, to 4 Dec: $500.00 growth on $10,000.00,
    /// 5.0%. That's the return over six months; it isn't annualised (it would be about 10.3% a year), which is the
    /// usual way to show a return over less than a year. With one account there's no "All accounts" row.
    func accountOpenLessThanAYear() {
        let perf = newAccount().data.investmentPerformance(today: today)
        expect(perf.map(\.id) == ["new"], "\(perf.map(\.id))")
        let r = perf.first?.lastYear
        expect(r?.from == Day(2026, 6, 5) && r?.to == Day(2026, 12, 4) && r?.gain == 50_000 && close(r?.rate, 0.05), seen(r))
        expect(perf.first?.thisYear == r, seen(perf.first?.thisYear))
    }

    // MARK: - Fees a year and an emptied account

    /// "Fees a year" for an account open less than a year is still a yearly rate (#188).
    ///
    /// The new managed account paid 6 × $4.00 = $24.00 from 5 Jun to 5 Dec (183 days), on an average of
    /// (10,000 + 10,300 + 10,500) / 3 = $10,266.67: a year's fees are 24 × 365 / 183 = $47.87, so 0.47%. Before, it was
    /// 24 / 10,266.67 = 0.23%, half the yearly rate.
    func feeRateUnderAYearIsYearly() {
        let (d, w) = newAccount()
        let rate = d.feeRate(w, today: today)
        expect(close(rate, 2_400.0 / (3_080_000.0 / 3.0) * 365.0 / 183.0), "\(String(describing: rate)), should be about 0.0047")
    }

    /// The RRSP, cash and TFSA of the emptied-account checks, each worth `value` with `put` put in.
    func emptyingAccounts(rrsp: Cents, cash: Cents, tfsa: Cents, tfsaPut: Cents) -> [WSAccount] {
        [WSAccount(id: "rrsp", name: "RRSP", type: "SELF_DIRECTED_RRSP", value: rrsp, netDeposits: 2_000_000),
         WSAccount(id: "cash", name: "Cash", type: "CASH", value: cash, netDeposits: 500_000),
         WSAccount(id: "tfsa", name: "TFSA", type: "SELF_DIRECTED_TFSA", value: tfsa, netDeposits: tfsaPut)]
    }

    /// A sync on `day`, with history only for accounts worth something, as `WealthsimpleSync.fetch` asks.
    func sync(_ d: inout AppData, _ ws: [WSAccount], on day: Day) {
        let history = ws.filter { ($0.value ?? 0) != 0 }.map {
            WSHistory(accountID: $0.id, points: [WSHistoryPoint(date: day, value: $0.value!, netDeposits: $0.netDeposits!)])
        }
        d.applyWealthsimple(accounts: ws, activities: [], from: Day(2026, 1, 1), today: day, history: history)
    }

    /// "All accounts" (the Investments screen's top strip) counts an account that's been emptied, as the chart does (#184).
    ///
    /// Three accounts synced on 2 Jan 2026: RRSP, cash and TFSA, worth what was put in ($20,000.00, $5,000.00 and
    /// $10,000.00). By 12 Jun the RRSP is worth $21,500.00 and the TFSA $11,000.00; then all $11,000.00 is taken out of
    /// the TFSA. On 4 Dec the RRSP is worth $23,000.00, the cash $5,000.00, the TFSA nothing, with net deposits of
    /// −$1,000.00 ($10,000.00 in, $11,000.00 out); no history comes for it, as the sync asks only for accounts worth
    /// something. $35,000.00 in and $11,000.00 out is $24,000.00 put in, worth $28,000.00: $4,000.00 growth ($3,000.00 in
    /// the RRSP, $1,000.00 in the TFSA), and the same for 2026 so far. Before, the strip said $25,000.00 and $3,000.00.
    /// The TFSA's own row isn't listed.
    func emptiedAccountCountsInAllAccounts() {
        var d = AppData(accounts: [], categories: [])
        sync(&d, emptyingAccounts(rrsp: 2_000_000, cash: 500_000, tfsa: 1_000_000, tfsaPut: 1_000_000), on: Day(2026, 1, 2))
        sync(&d, emptyingAccounts(rrsp: 2_150_000, cash: 500_000, tfsa: 1_100_000, tfsaPut: 1_000_000), on: Day(2026, 6, 12))
        sync(&d, emptyingAccounts(rrsp: 2_300_000, cash: 500_000, tfsa: 0, tfsaPut: -100_000), on: Day(2026, 12, 4))

        let perf = d.investmentPerformance(today: today)
        expect(perf.map(\.id) == ["all", "rrsp", "cash"], "\(perf.map(\.id))")
        let all = perf.first
        expect(all?.value == 2_800_000, "worth now \(String(describing: all?.value))")
        expect(all?.netDeposits == 2_400_000, "put in \(String(describing: all?.netDeposits))")
        expect(all?.growth == 400_000, "growth \(String(describing: all?.growth))")
        expect(all?.thisYear?.gain == 400_000 && all?.thisYear?.to == Day(2026, 12, 4), "2026 so far \(seen(all?.thisYear))")
        // The chart ends at the same: what's put in and the gap between the lines.
        let end = d.investmentHistory().last
        expect(end?.date == Day(2026, 12, 4) && end?.value == 2_800_000 && end?.netDeposits == 2_400_000, "\(String(describing: end))")

        // Emptied at a loss ($9,000.00 taken out of the $10,000.00 put in): the loss counts, so growth is lower.
        sync(&d, emptyingAccounts(rrsp: 2_300_000, cash: 500_000, tfsa: 0, tfsaPut: 100_000), on: Day(2026, 12, 4))
        let loss = d.investmentPerformance(today: today).first
        expect(loss?.netDeposits == 2_600_000 && loss?.growth == 200_000, "\(String(describing: loss))")

        // Emptied after its last weekly point, which falls on the same day as the others' last: it still ends at $0.
        var same = AppData(accounts: [], categories: [])
        sync(&same, emptyingAccounts(rrsp: 2_000_000, cash: 500_000, tfsa: 1_000_000, tfsaPut: 1_000_000), on: Day(2026, 1, 2))
        let points = [("rrsp", 2_300_000, 2_000_000), ("cash", 500_000, 500_000), ("tfsa", 1_100_000, 1_000_000)].map {
            WSHistory(accountID: $0.0, points: [WSHistoryPoint(date: Day(2026, 12, 4), value: $0.1, netDeposits: $0.2)])
        }
        same.applyWealthsimple(accounts: emptyingAccounts(rrsp: 2_300_000, cash: 500_000, tfsa: 0, tfsaPut: -100_000), activities: [],
                               from: Day(2026, 1, 1), today: Day(2026, 12, 4), history: points)
        let sameAll = same.investmentPerformance(today: today).first, sameEnd = same.investmentHistory().last
        expect(sameAll?.netDeposits == 2_400_000 && sameAll?.growth == 400_000 && sameEnd?.value == 2_800_000 && sameEnd?.netDeposits == 2_400_000,
               "strip \(String(describing: sameAll)), chart \(String(describing: sameEnd))")

        // Beside a single account still worth something, the total is still shown: it's not that account's figures.
        var one = AppData(accounts: [], categories: [])
        func pair(_ rrsp: Cents, _ tfsa: Cents, _ put: Cents) -> [WSAccount] {
            emptyingAccounts(rrsp: rrsp, cash: 0, tfsa: tfsa, tfsaPut: put).filter { $0.id != "cash" }
        }
        sync(&one, pair(2_000_000, 1_000_000, 1_000_000), on: Day(2026, 1, 2))
        sync(&one, pair(2_300_000, 0, -100_000), on: Day(2026, 12, 4))
        let alone = one.investmentPerformance(today: today)
        expect(alone.map(\.id) == ["all", "rrsp"] && alone.first?.netDeposits == 1_900_000 && alone.first?.growth == 400_000,
               "\(alone.map { "\($0.id) \($0.netDeposits) \($0.growth)" })")
    }

    /// #276: the same TFSA closed after it's emptied, so the 4 Dec sync no longer lists it, only its history is left.
    /// Its line ends at $0 with net deposits of −$1,000.00, its last point's $10,000.00 less the $11,000.00 it was worth
    /// then: the $1,000.00 growth still counts, in the chart and in "All accounts". Before, it ended with $0 put in.
    func closedAccountKeepsItsGrowth() {
        var d = AppData(accounts: [], categories: [])
        sync(&d, emptyingAccounts(rrsp: 2_000_000, cash: 500_000, tfsa: 1_000_000, tfsaPut: 1_000_000), on: Day(2026, 1, 2))
        sync(&d, emptyingAccounts(rrsp: 2_150_000, cash: 500_000, tfsa: 1_100_000, tfsaPut: 1_000_000), on: Day(2026, 6, 12))
        sync(&d, emptyingAccounts(rrsp: 2_300_000, cash: 500_000, tfsa: 0, tfsaPut: -100_000).filter { $0.id != "tfsa" }, on: Day(2026, 12, 4))
        expect(d.wealthsimple?.accounts.map(\.id) == ["rrsp", "cash"], "the TFSA is gone from the sync")
        let end = d.investmentHistory().last
        expect(end?.date == Day(2026, 12, 4) && end?.value == 2_800_000 && end?.netDeposits == 2_400_000, "\(String(describing: end))")
        let perf = d.investmentPerformance(today: today)
        expect(perf.map(\.id) == ["all", "rrsp", "cash"], "\(perf.map(\.id))")
        let all = perf.first
        expect(all?.value == 2_800_000 && all?.netDeposits == 2_400_000 && all?.growth == 400_000 && all?.thisYear?.gain == 400_000,
               "\(String(describing: all))")
        // Beside a single account still worth something, the total is still shown.
        var one = AppData(accounts: [], categories: [])
        let pair = { (rrsp: Cents, tfsa: Cents, put: Cents) in
            self.emptyingAccounts(rrsp: rrsp, cash: 0, tfsa: tfsa, tfsaPut: put).filter { $0.id != "cash" }
        }
        sync(&one, pair(2_000_000, 1_000_000, 1_000_000), on: Day(2026, 1, 2))
        sync(&one, pair(2_300_000, 0, -100_000).filter { $0.id != "tfsa" }, on: Day(2026, 12, 4))
        let alone = one.investmentPerformance(today: today)
        expect(alone.map(\.id) == ["all", "rrsp"] && alone.first?.netDeposits == 2_000_000 && alone.first?.growth == 300_000,
               "\(alone.map { "\($0.id) \($0.netDeposits) \($0.growth)" })")
    }

    /// Whatever the emptied TFSA made or lost, and whatever was taken out, "All accounts" puts in what the chart's last
    /// point does, and its growth is the chart's gap: nothing is lost between the two. The same when it's closed and
    /// gone from the sync.
    func allAccountsAgreesWithTheChart() {
        for (grownTo, takenOut, closed) in [(1_100_000, 1_100_000, false), (900_000, 900_000, false), (1_000_000, 1_000_000, false),
                                            (1_100_000, 0, false), (1_100_000, 1_100_000, true), (900_000, 900_000, true)] {
            var d = AppData(accounts: [], categories: [])
            sync(&d, emptyingAccounts(rrsp: 2_000_000, cash: 500_000, tfsa: 1_000_000, tfsaPut: 1_000_000), on: Day(2026, 1, 2))
            sync(&d, emptyingAccounts(rrsp: 2_150_000, cash: 500_000, tfsa: grownTo, tfsaPut: 1_000_000), on: Day(2026, 6, 12))
            let left = grownTo - takenOut
            sync(&d, emptyingAccounts(rrsp: 2_300_000, cash: 500_000, tfsa: left, tfsaPut: 1_000_000 - takenOut).filter { !closed || $0.id != "tfsa" },
                 on: Day(2026, 12, 4))
            if closed {
                // Gone: the TFSA's growth, grownTo − 1,000,000, is still in the gap.
                let end = d.investmentHistory().last
                expect(end.map { $0.value - $0.netDeposits } == 300_000 + grownTo - 1_000_000, "\(grownTo) closed: \(String(describing: end))")
            }
            let all = d.investmentPerformance(today: today).first { $0.id == "all" }
            let end = d.investmentHistory().last
            expect(all != nil && all?.value == end?.value && all?.netDeposits == end?.netDeposits && all?.growth == (end.map { $0.value - $0.netDeposits }),
                   "\(grownTo)/\(takenOut): strip \(String(describing: all)), chart \(String(describing: end))")
        }
    }
}

extension InvestmentChecks: CheckList {
    static var checks: [Check] {
        [
            ("putInAndGrowthForOneAccount", { InvestmentChecks().putInAndGrowthForOneAccount() }),
            ("putInAndGrowthForAllAccounts", { InvestmentChecks().putInAndGrowthForAllAccounts() }),
            ("returnsOverOneThreeFiveYearsAndAll", { InvestmentChecks().returnsOverOneThreeFiveYearsAndAll() }),
            ("thisYearAndLastTwelveMonths", { InvestmentChecks().thisYearAndLastTwelveMonths() }),
            ("dividendsInterestAndFeesByKind", { InvestmentChecks().dividendsInterestAndFeesByKind() }),
            ("taxFiguresFromActivity", { InvestmentChecks().taxFiguresFromActivity() }),
            ("contributionRoom", { InvestmentChecks().contributionRoom() }),
            ("holdingsCombinedAcrossAccounts", { InvestmentChecks().holdingsCombinedAcrossAccounts() }),
            ("cashNotInAHolding", { InvestmentChecks().cashNotInAHolding() }),
            ("accountOpenLessThanAYear", { InvestmentChecks().accountOpenLessThanAYear() }),
            ("feeRateUnderAYearIsYearly", { InvestmentChecks().feeRateUnderAYearIsYearly() }),
            ("emptiedAccountCountsInAllAccounts", { InvestmentChecks().emptiedAccountCountsInAllAccounts() }),
            ("closedAccountKeepsItsGrowth", { InvestmentChecks().closedAccountKeepsItsGrowth() }),
            ("allAccountsAgreesWithTheChart", { InvestmentChecks().allAccountsAgreesWithTheChart() }),
        ]
    }
}
