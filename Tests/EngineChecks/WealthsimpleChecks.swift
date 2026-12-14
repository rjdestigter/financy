import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import FinanceCore

struct WealthsimpleTests {
    func json(_ s: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(s.utf8)) as! [String: Any] }

    /// Accounts and activity read the way the API sends them.
    func readsAccountsAndActivity() {
        let a = WSAccount(json: json(#"""
        {"id":"rrsp-1","status":"open","unifiedAccountType":"MANAGED_RRSP","currency":"CAD","nickname":null,
         "custodianAccounts":[{"id":"HQ123","branch":"WS","status":"open"}],
         "financials":{"currentCombined":{"netLiquidationValue":{"amount":"15000.00","cents":1500000,"currency":"CAD"}}}}
        """#))!
        expect(a.name == "RRSP: managed" && a.number == "HQ123" && a.value == 1_500_000 && a.isRRSP && !a.isTaxable, "\(a)")
        let cash = WSAccount(json: json(#"{"id":"c","status":"open","unifiedAccountType":"CASH","nickname":"Spending","financials":{"currentCombined":{"netLiquidationValue":{"amount":"12.30"}}}}"#))!
        expect(cash.name == "Spending" && cash.value == 1_230 && cash.isTaxable, "\(cash)")

        let w = WSActivity(json: json(#"{"canonicalId":"a1","accountId":"c","type":"WITHDRAWAL","subType":"E_TRANSFER","amount":"25.5","amountSign":"negative","currency":"CAD","status":"completed","occurredAt":"2026-11-20T18:00:00.000000+00:00","eTransferName":"Sam"}"#))!
        expect(w.amount == -2_550 && w.date == Day(2026, 11, 20) && w.description == "Interac e-Transfer to Sam" && w.use == .other, "\(w)")
        let buy = WSActivity(json: json(#"{"canonicalId":"a2","accountId":"c","type":"DIY_BUY","subType":"MARKET_ORDER","amount":"100","amountSign":"negative","currency":"CAD","occurredAt":"2026-11-20T18:00:00Z"}"#))!
        expect(buy.use == .skip)
        let eft = WSActivity(json: json(#"{"canonicalId":"a3","accountId":"c","type":"DEPOSIT","subType":"EFT","amount":"500","amountSign":"positive","currency":"CAD","occurredAt":"2026-11-20T18:00:00Z"}"#))!
        expect(eft.use == .transfer && eft.amount == 50_000)
        expect(WSActivity(json: json(#"{"canonicalId":"a4","accountId":"c","type":"DEPOSIT","subType":"EFT","amount":"5","status":"rejected","occurredAt":"2026-11-20T18:00:00Z"}"#)) == nil)
        let usd = WSActivity(json: json(#"{"canonicalId":"a5","accountId":"c","type":"DIVIDEND","amount":"5","amountSign":"positive","currency":"USD","occurredAt":"2026-11-20T18:00:00Z","assetSymbol":"VTI"}"#))!
        expect(usd.use == .skip && usd.description == "Dividend: VTI")
    }

    func sample() -> (AppData, [WSAccount]) {
        var d = AppData(accounts: [
            Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 11, 1)),
            Account(name: "Wealthsimple", kind: .savings, balance: 0, balanceDate: Day(2026, 11, 1)),
            Account(name: "RRSP", kind: .investment, balance: 0, balanceDate: Day(2026, 11, 1)),
        ], categories: [Category(name: "Income", group: "Income", isIncome: true)])
        d.payroll = PayrollProfile(employer: "Acme Robotics", otherIncome: 30_000)
        let ws = [WSAccount(id: "cash", name: "Cash", type: "CASH", value: 1_200_000),
                  WSAccount(id: "rrsp", name: "RRSP: self-directed", type: "SELF_DIRECTED_RRSP", value: 2_000_000),
                  WSAccount(id: "group", name: "Acme Robotics", type: "SELF_DIRECTED_RRSP", value: 4_000_000),
                  WSAccount(id: "tfsa", name: "TFSA: managed", type: "MANAGED_TFSA", value: 60_000)]
        d.accounts[1].wealthsimpleID = "cash"
        d.accounts[2].wealthsimpleID = "rrsp"
        return (d, ws)
    }

    var activity: [WSActivity] {
        [WSActivity(id: "1", accountID: "cash", type: "DEPOSIT", subType: "EFT", amount: 100_000, date: Day(2026, 12, 1)),
         WSActivity(id: "2", accountID: "cash", type: "INTEREST", amount: 4_000, date: Day(2026, 11, 30)),
         WSActivity(id: "3", accountID: "cash", type: "INTEREST", amount: 3_000, date: Day(2026, 3, 31)),
         WSActivity(id: "4", accountID: "rrsp", type: "DEPOSIT", subType: "EFT", amount: 350_000, date: Day(2026, 12, 2)),
         WSActivity(id: "5", accountID: "rrsp", type: "MANAGED_BUY", amount: -350_000, date: Day(2026, 12, 3)),
         WSActivity(id: "6", accountID: "group", type: "DEPOSIT", subType: "AFT", amount: 36_000, date: Day(2026, 11, 28), originator: "ACME ROBOTICS"),
         WSActivity(id: "7", accountID: "tfsa", type: "DIVIDEND", amount: 1_200, date: Day(2026, 11, 15)),
         WSActivity(id: "8", accountID: "cash", type: "WITHDRAWAL", subType: "E_TRANSFER", amount: -2_000, date: Day(2026, 12, 4))]
    }

    /// Balances from Wealthsimple, activity in linked accounts as transactions (once), and the year's tax figures.
    func syncLandsInTheData() {
        var (d, ws) = sample()
        let today = Day(2026, 12, 5)
        d.applyWealthsimple(accounts: ws, activities: activity, from: Day(2026, 1, 1), today: today)
        expect(d.accounts[1].balance == 1_200_000 && d.accounts[1].balanceDate == today)
        expect(d.accounts[2].balance == 2_000_000)
        // Only from the first of this month: the EFT, the RRSP deposit and the e-Transfer (the buy is left out).
        let tx = d.transactions.sorted { $0.date < $1.date }
        expect(tx.count == 3, "\(tx.map { "\($0.date) \($0.payee) \($0.amount)" })")
        expect(tx.filter(\.isTransfer).count == 2)
        expect(tx.contains { $0.amount == -2_000 && !$0.isTransfer && $0.payee.contains("e-Transfer") })
        // The group RRSP is through payroll, so only the $3,500 counts; interest in the cash account is taxable,
        // the TFSA's dividend isn't.
        let t = d.wealthsimple?.tax(2026)
        expect(t?.rrspContributions == 350_000 && t?.interest == 7_000 && t?.dividends == 0, "\(String(describing: t))")
        expect(d.wealthsimple?.throughPayroll == ["group"])
        expect(d.payroll?.otherIncome == 0, "the hand-set estimate gives way to Wealthsimple's figures")
        // Again: nothing twice, and the cleared income stays cleared once you set it again.
        d.payroll?.otherIncome = 5_000
        d.wealthsimple?.importFrom = Day(2026, 1, 1)
        d.applyWealthsimple(accounts: ws, activities: activity, from: Day(2026, 1, 1), today: today)
        expect(d.transactions.count == 5, "the earlier interest and the November one come in, nothing else: \(d.transactions.count)")
        let interest = d.transactions.filter { $0.payee == "Interest" }
        expect(interest.count == 2 && interest.allSatisfy { d.category($0.categoryID)?.isIncome == true })
        expect(d.payroll?.otherIncome == 5_000)
    }

    /// Rebalancing in a managed account is the same money as the transfer in; a group contribution comes off your pay.
    /// What an earlier sync brought in is corrected on the next one.
    func managedAccountsAndGroupContributions() {
        let reb = WSActivity(id: "r", accountID: "cash", type: "PORTFOLIO_REBALANCING", subType: "SCHEDULED_REBALANCING", amount: 150_000, date: Day(2026, 12, 2))
        let fund = WSActivity(id: "f", accountID: "cash", type: "PORTFOLIO_FUNDING_INTENT", amount: -250_000, date: Day(2026, 12, 2))
        let grp = WSActivity(id: "g", accountID: "cash", type: "GROUP_CONTRIBUTION", subType: "EMPLOYEE_CONTRIBUTION", amount: 18_000, date: Day(2026, 12, 2))
        expect(reb.use == .skip && fund.use == .skip && grp.use == .transfer)
        var (d, ws) = sample()
        let acct = d.accounts[1].id
        for (a, transfer) in [(reb, false), (grp, false)] {
            var t = Transaction(accountID: acct, date: a.date, payee: a.description, amount: a.amount, importHash: "ext|ws:\(a.id)")
            t.isTransfer = transfer; t.needsReview = true
            d.transactions.append(t)
        }
        d.applyWealthsimple(accounts: ws, activities: [reb, grp], from: Day(2026, 1, 1), today: Day(2026, 12, 5))
        expect(d.transactions.count == 1 && d.transactions[0].isTransfer && !d.transactions[0].needsReview, "\(d.transactions.map(\.payee))")
        expect(WSAccount(id: "group-rrsp-x", name: "Acme Robotics", type: "MANAGED_PORTFOLIO_RRSP").isGroup)
    }
}

struct InvestmentReportTests {
    /// Growth leaves out money put in; the rate is against the start plus half of what came in.
    func periodReturns() {
        let pts = [WSHistoryPoint(date: Day(2026, 1, 2), value: 1_000_000, netDeposits: 900_000),
                   WSHistoryPoint(date: Day(2026, 6, 5), value: 1_300_000, netDeposits: 1_100_000),
                   WSHistoryPoint(date: Day(2026, 12, 4), value: 1_400_000, netDeposits: 1_100_000)]
        let r = InvestmentMath.period(pts, from: Day(2026, 1, 1), to: Day(2026, 12, 5))!
        expect(r.gain == 200_000, "\(r)")
        expect(abs(r.rate! - 200_000.0 / 1_100_000.0) < 1e-9)
        let both = InvestmentMath.combine([pts, [WSHistoryPoint(date: Day(2026, 6, 5), value: 10_000, netDeposits: 10_000)]])
        expect(both.count == 3 && both[0].value == 1_000_000 && both[2].value == 1_410_000 && both[2].netDeposits == 1_110_000)
    }

    /// TFSA room: deposits and moves in from outside TFSAs count; moves between TFSAs don't.
    func tfsaContributions() {
        let d = AppData()
        let ws = [WSAccount(id: "a", name: "A", type: "HISA_TFSA"), WSAccount(id: "b", name: "B", type: "MANAGED_TFSA"),
                  WSAccount(id: "c", name: "C", type: "CASH")]
        let acts = [WSActivity(id: "1", accountID: "a", type: "DEPOSIT", subType: "EFT", amount: 100_000, date: Day(2026, 2, 1)),
                    WSActivity(id: "2", accountID: "b", type: "INTERNAL_TRANSFER", subType: "DESTINATION", amount: 50_000, date: Day(2026, 3, 1), opposingAccountID: "a"),
                    WSActivity(id: "3", accountID: "a", type: "INTERNAL_TRANSFER", subType: "SOURCE", amount: -50_000, date: Day(2026, 3, 1), opposingAccountID: "b"),
                    WSActivity(id: "4", accountID: "b", type: "INTERNAL_TRANSFER", subType: "DESTINATION", amount: 20_000, date: Day(2026, 4, 1), opposingAccountID: "c"),
                    WSActivity(id: "5", accountID: "a", type: "WITHDRAWAL", subType: "EFT", amount: -30_000, date: Day(2026, 5, 1))]
        let t = d.wealthsimpleTax(acts, accounts: ws, from: Day(2026, 1, 1), through: Day(2026, 12, 5)).first { $0.year == 2026 }
        expect(t?.tfsaContributions == 120_000 && t?.tfsaWithdrawals == 30_000, "\(String(describing: t))")
    }

    /// A holding priced in US dollars is valued in Canadian dollars from its share of the account.
    func readsHoldings() {
        let acct = WSAccount(id: "x", name: "X", type: "MANAGED_RRSP", value: 2_000_000)
        let json = try! JSONSerialization.jsonObject(with: Data(#"""
        {"quantity":"10.5","percentageOfAccount":25,"totalValue":{"amount":"3650.00","currency":"USD"},
         "bookValue":{"amount":"3000.00","currency":"USD"},
         "security":{"id":"sec-1","securityType":"EXCHANGE_TRADED_FUND","currency":"USD","stock":{"symbol":"VTI","name":"Vanguard Total Stock Market ETF"}}}
        """#.utf8)) as! [String: Any]
        let h = WSHolding(json: json, account: acct)!
        expect(h.symbol == "VTI" && h.value == 500_000 && h.quantity == 10.5 && h.kind == "Funds (ETFs)", "\(h)")
        expect(h.bookValue == 410_959, "\(String(describing: h.bookValue))")
    }

    /// An account emptied into another stops counting in the history chart, so the money isn't counted twice.
    func emptiedAccountLeavesHistory() {
        var d = AppData(accounts: [], categories: [])
        func a(_ id: String, _ value: Cents) -> WSAccount { WSAccount(id: id, name: id, type: "SELF_DIRECTED_NON_REGISTERED", value: value) }
        func p(_ day: Day, _ value: Cents, _ put: Cents) -> WSHistoryPoint { WSHistoryPoint(date: day, value: value, netDeposits: put) }
        // First sync: $10,000 in each.
        d.applyWealthsimple(accounts: [a("old", 1_000_000), a("new", 1_000_000)], activities: [], from: Day(2026, 1, 1), today: Day(2026, 11, 6),
                            history: [WSHistory(accountID: "old", points: [p(Day(2026, 11, 6), 1_000_000, 1_000_000)]),
                                      WSHistory(accountID: "new", points: [p(Day(2026, 11, 6), 1_000_000, 1_000_000)])])
        // Then everything in "old" moves to "new", and the sync brings no more history for "old".
        let history = [WSHistory(accountID: "new", points: [p(Day(2026, 12, 4), 2_000_000, 2_000_000)])]
        d.applyWealthsimple(accounts: [a("old", 0), a("new", 2_000_000)], activities: [], from: Day(2026, 1, 1), today: Day(2026, 12, 5), history: history)
        let now = d.investmentPerformance(today: Day(2026, 12, 5)).first
        expect(now?.value == 2_000_000, "worth now \(String(describing: now?.value))")
        let last = d.investmentHistory().last
        expect(last?.value == 2_000_000 && last?.netDeposits == 2_000_000, "chart ends at \(String(describing: last))")
        // The weeks before it was emptied keep its value.
        expect(d.investmentHistory().first?.value == 2_000_000, "\(d.investmentHistory())")
        // Later syncs still leave it out.
        d.applyWealthsimple(accounts: [a("new", 2_050_000)], activities: [], from: Day(2026, 1, 1), today: Day(2026, 12, 12),
                            history: [WSHistory(accountID: "new", points: [p(Day(2026, 12, 11), 2_050_000, 2_000_000)])])
        let later = d.investmentHistory().last
        expect(later?.value == 2_050_000 && later?.netDeposits == 2_000_000, "\(String(describing: later))")

        // An account whose balance didn't come through isn't taken to be empty.
        var u = AppData(accounts: [], categories: [])
        u.applyWealthsimple(accounts: [a("x", 500_000), a("y", 500_000)], activities: [], from: Day(2026, 1, 1), today: Day(2026, 11, 6),
                            history: [WSHistory(accountID: "x", points: [p(Day(2026, 11, 6), 500_000, 500_000)]),
                                      WSHistory(accountID: "y", points: [p(Day(2026, 11, 6), 500_000, 500_000)])])
        u.applyWealthsimple(accounts: [WSAccount(id: "x", name: "x", type: "SELF_DIRECTED_NON_REGISTERED"), a("y", 510_000)],
                            activities: [], from: Day(2026, 1, 1), today: Day(2026, 12, 5),
                            history: [WSHistory(accountID: "y", points: [p(Day(2026, 12, 4), 510_000, 500_000)])])
        expect(u.investmentHistory().last?.value == 1_010_000, "\(String(describing: u.investmentHistory().last))")

        // The only account emptied: there's no later point from another, so it ends at 0 after its last one.
        var o = AppData(accounts: [], categories: [])
        o.applyWealthsimple(accounts: [a("solo", 700_000)], activities: [], from: Day(2026, 1, 1), today: Day(2026, 11, 6),
                            history: [WSHistory(accountID: "solo", points: [p(Day(2026, 11, 6), 700_000, 700_000)])])
        o.applyWealthsimple(accounts: [a("solo", 0)], activities: [], from: Day(2026, 1, 1), today: Day(2026, 12, 5), history: [])
        let end = o.investmentHistory().last
        expect(end?.value == 0 && end.map { $0.date > Day(2026, 11, 6) } == true, "\(String(describing: end))")
    }
}

extension WealthsimpleTests: CheckList {
    static var checks: [Check] {
        [
            ("readsAccountsAndActivity", { WealthsimpleTests().readsAccountsAndActivity() }),
            ("syncLandsInTheData", { WealthsimpleTests().syncLandsInTheData() }),
            ("managedAccountsAndGroupContributions", { WealthsimpleTests().managedAccountsAndGroupContributions() }),
        ]
    }
}

extension InvestmentReportTests: CheckList {
    static var checks: [Check] {
        [
            ("periodReturns", { InvestmentReportTests().periodReturns() }),
            ("tfsaContributions", { InvestmentReportTests().tfsaContributions() }),
            ("readsHoldings", { InvestmentReportTests().readsHoldings() }),
            ("emptiedAccountLeavesHistory", { InvestmentReportTests().emptiedAccountLeavesHistory() }),
        ]
    }
}

/// The client calls Wealthsimple's own hosts only: the login page's script and redirects too. Made-up URLs; nothing is sent.
struct WealthsimpleHostChecks {
    let page = URL(string: "https://my.wealthsimple.com/app/login")!

    func loginPage(script src: String) -> String { #"<html><script defer src="\#(src)"></script></html>"# }

    /// A relative script stays on Wealthsimple; one on another host, or over plain http, is skipped.
    func scriptOffWealthsimpleIsSkipped() {
        let same = WealthsimpleHosts.appScript(inLoginPage: loginPage(script: "/app/assets/app-0a1b2c.js"), page: page)
        expect(same?.absoluteString == "https://my.wealthsimple.com/app/assets/app-0a1b2c.js", "\(String(describing: same))")
        let sub = WealthsimpleHosts.appScript(inLoginPage: loginPage(script: "https://static.wealthsimple.com/app-ff00.js"), page: page)
        expect(sub?.host == "static.wealthsimple.com", "\(String(describing: sub))")
        for src in ["https://cdn.example.net/app-0a1b2c.js", "//cdn.example.net/app-0a1b2c.js",
                    "http://my.wealthsimple.com/app-0a1b2c.js", "https://wealthsimple.com.example.net/app-0a1b2c.js",
                    "https://notwealthsimple.com/app-0a1b2c.js", "https://wealthsimple.com@example.net/app-0a1b2c.js"] {
            let url = WealthsimpleHosts.appScript(inLoginPage: loginPage(script: src), page: page)
            expect(url == nil, "\(src) → \(String(describing: url))")
        }
    }

    /// The host rule every request goes through.
    func onlyWealthsimpleHosts() {
        for ok in ["https://wealthsimple.com/", "https://my.wealthsimple.com/graphql", "https://API.Production.Wealthsimple.com/v1"] {
            expect(WealthsimpleHosts.allows(URL(string: ok)), ok)
        }
        for no in ["http://my.wealthsimple.com/", "https://example.net/", "https://wealthsimple.com.example.net/",
                   "https://evilwealthsimple.com/", "file:///etc/hosts"] {
            expect(!WealthsimpleHosts.allows(URL(string: no)), no)
        }
        expect(!WealthsimpleHosts.allows(nil))
    }

    /// A redirect to another Wealthsimple host is followed; one off Wealthsimple is refused. The task is never started.
    func redirectOffWealthsimpleIsRefused() {
        let task = URLSession.shared.dataTask(with: page)
        defer { task.cancel() }
        let moved = HTTPURLResponse(url: page, statusCode: 302, httpVersion: nil, headerFields: nil)!
        func follows(_ to: String) -> URL? {
            final class Box: @unchecked Sendable { var url: URL? }
            let box = Box()
            WealthsimpleRedirects().urlSession(.shared, task: task, willPerformHTTPRedirection: moved,
                                               newRequest: URLRequest(url: URL(string: to)!)) { box.url = $0?.url }
            return box.url
        }
        expect(follows("https://my.wealthsimple.com/app/login?next=1")?.host == "my.wealthsimple.com")
        expect(follows("https://cdn.example.net/app-0a1b2c.js") == nil)
        expect(follows("http://my.wealthsimple.com/app/login") == nil)
    }
}

extension WealthsimpleHostChecks: CheckList {
    static var checks: [Check] {
        [
            ("scriptOffWealthsimpleIsSkipped", { WealthsimpleHostChecks().scriptOffWealthsimpleIsSkipped() }),
            ("onlyWealthsimpleHosts", { WealthsimpleHostChecks().onlyWealthsimpleHosts() }),
            ("redirectOffWealthsimpleIsRefused", { WealthsimpleHostChecks().redirectOffWealthsimpleIsRefused() }),
        ]
    }
}
