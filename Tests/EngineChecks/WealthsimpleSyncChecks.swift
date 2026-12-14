import Foundation
import FinanceCore

/// How a Wealthsimple sync turns activity into transactions, and the year's tax figures it adds up from that activity
/// (`AppData.applyWealthsimple` and `wealthsimpleTax`, `Wealthsimple.swift`): what comes in once, what waits, what's
/// left out, what's a transfer, and what counts as an RRSP or TFSA contribution in which year. These write down the
/// engine as it is, so the next change here can tell what it moved. Every account and amount is made up, and every
/// sync is built in code: nothing calls Wealthsimple.
///
/// Each sync here runs `WealthsimpleSync.fetch` against a stand-in for Wealthsimple (`StandIn`), which answers as the
/// server does: every account it lists, and the activity in the accounts asked for, between the days asked for.
///
/// Rules already pinned elsewhere, so not copied here: reading accounts and activity from the API's JSON and a
/// first sync's balances, transactions and tax figures (`WealthsimpleTests`), the words each kind of activity is saved
/// under (`InvestmentActivityChecks`), a deposit from the employer's payroll into a personal RRSP and contribution room
/// (`InvestmentChecks.taxFiguresFromActivity`, `InvestmentChecks.contributionRoom`), and TFSA moves between TFSAs in
/// one direction (`InvestmentReportTests.tfsaContributions`).
struct WealthsimpleSyncChecks {
    func activity(_ id: String, _ account: String, _ type: String, _ sub: String = "", _ amount: Cents, _ day: Day,
                  status: String = "settled", currency: String = "CAD", opposing: String? = nil,
                  originator: String? = nil) -> WSActivity {
        WSActivity(id: id, accountID: account, type: type, subType: sub, status: status, amount: amount, currency: currency,
                   date: day, opposingAccountID: opposing, originator: originator)
    }

    /// A household working at Maple Widgets, with Chequing and three accounts linked to Wealthsimple: Cash, a TFSA and
    /// an RRSP.
    func household() -> (data: AppData, accounts: [WSAccount]) {
        var d = AppData(accounts: [Account(name: "Chequing", kind: .chequing, balance: 200_000, balanceDate: Day(2026, 11, 1)),
                                   Account(name: "WS Cash", kind: .savings, balance: 0, balanceDate: Day(2026, 11, 1)),
                                   Account(name: "WS TFSA", kind: .investment, balance: 0, balanceDate: Day(2026, 11, 1)),
                                   Account(name: "WS RRSP", kind: .investment, balance: 0, balanceDate: Day(2026, 11, 1))],
                        categories: [Category(name: "Income", group: "Income", isIncome: true)])
        d.payroll = PayrollProfile(employer: "Maple Widgets")
        d.accounts[1].wealthsimpleID = "cash"
        d.accounts[2].wealthsimpleID = "tfsa"
        d.accounts[3].wealthsimpleID = "rrsp"
        let ws = [WSAccount(id: "cash", name: "Cash", type: "CASH", value: 500_000),
                  WSAccount(id: "tfsa", name: "TFSA", type: "SELF_DIRECTED_TFSA", value: 1_000_000),
                  WSAccount(id: "rrsp", name: "RRSP", type: "SELF_DIRECTED_RRSP", value: 2_000_000)]
        return (d, ws)
    }

    /// A sync on `today`, given everything that happened: `WealthsimpleSync.fetch` reads it from the stand-in, and
    /// `applyWealthsimple` brings in what it read, as Settings › Wealthsimple does.
    func sync(_ d: inout AppData, _ ws: [WSAccount], _ all: [WSActivity], on today: Day) {
        let link = d.wealthsimple ?? WealthsimpleLink()
        let read = WealthsimpleSyncChecks.wait { try await WealthsimpleSync.fetch(StandIn(listed: ws, feed: all), link: link, today: today) }
        guard let read else { expect(false, "fetch threw"); return }
        d.applyWealthsimple(accounts: read.accounts, activities: read.activities, from: read.from, today: today,
                            history: read.history, holdings: read.holdings)
    }

    /// Wealthsimple as the sync sees it, from made-up accounts and activity.
    struct StandIn: WealthsimpleReading {
        var listed: [WSAccount]
        var feed: [WSActivity]
        func accounts() async throws -> [WSAccount] { listed }
        func activities(in accounts: [WSAccount], from: Day, through: Day) async throws -> [WSActivity] {
            let ids = Set(accounts.map(\.id))
            return feed.filter { ids.contains($0.accountID) && $0.date >= from && $0.date <= through }
        }
        func history(of accountID: String, from: Day?) async throws -> [WSHistoryPoint] { [] }
        func holdings(in account: WSAccount) async throws -> [WSHolding] { [] }
    }

    /// Runs async work to the end from these synchronous checks; nil if it threw.
    static func wait<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) -> T? {
        let box = WaitBox<T>(), done = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = try? await work()
            done.signal()
        }
        done.wait()
        return box.value
    }

    func linked(_ d: AppData, _ wsID: String) -> UUID? { d.accounts.first { $0.wealthsimpleID == wsID }?.id }
    func seen(_ t: WSTaxYear?) -> String {
        guard let t else { return "no figures" }
        return "RRSP \(Money.format(t.rrspContributions)), interest \(Money.format(t.interest)), dividends \(Money.format(t.dividends)), "
            + "TFSA in \(t.tfsaContributions.map { Money.format($0) } ?? "none"), out \(t.tfsaWithdrawals.map { Money.format($0) } ?? "none")"
    }
    func rows(_ d: AppData) -> String { "\(d.transactions.map { "\($0.date) \($0.payee) \(Money.format($0.amount))" })" }

    // MARK: - Transactions

    /// First synced on Sat 5 Dec 2026, so activity comes in from 1 Dec. A $500.00 bank transfer into Cash on 2 Dec has
    /// settled; a $2,000.00 RRSP deposit on 4 Dec is still pending, so it waits. By 8 Dec it has settled and comes in.
    /// A sync on 9 Dec with the same activity adds nothing: two transactions, and the year's figures are the same, not
    /// added again: $2,000.00 to RRSPs and the $40.00 of 30 Nov interest (before 1 Dec, so not a transaction).
    func pendingWaitsThenComesInOnce() {
        var (d, ws) = household()
        let deposit = activity("d1", "cash", "DEPOSIT", "EFT", 50_000, Day(2026, 12, 2))
        let interest = activity("i1", "cash", "INTEREST", "", 4_000, Day(2026, 11, 30))
        var rrsp = activity("r1", "rrsp", "DEPOSIT", "EFT", 200_000, Day(2026, 12, 4), status: "pending")
        expect(rrsp.use == .skip, "\(rrsp.use)")

        sync(&d, ws, [deposit, interest, rrsp], on: Day(2026, 12, 5))
        expect(d.wealthsimple?.importFrom == Day(2026, 12, 1), "\(String(describing: d.wealthsimple?.importFrom))")
        expect(d.transactions.count == 1 && d.transactions.first?.amount == 50_000, rows(d))

        rrsp.status = "settled"
        sync(&d, ws, [deposit, interest, rrsp], on: Day(2026, 12, 8))
        let inRRSP = d.transactions.filter { $0.accountID == linked(d, "rrsp") }
        expect(d.transactions.count == 2 && inRRSP.count == 1 && inRRSP.first?.amount == 200_000, rows(d))

        sync(&d, ws, [deposit, interest, rrsp], on: Day(2026, 12, 9))
        expect(d.transactions.count == 2, rows(d))
        let t = d.wealthsimple?.tax(2026)
        expect(t?.rrspContributions == 200_000 && t?.interest == 4_000, seen(t))
        expect(d.wealthsimple?.tax.map(\.year) == [2026], "\(d.wealthsimple?.tax.map(\.year) ?? [])")
    }

    /// Activity that didn't go through isn't read at all: cancelled (either spelling), rejected or expired, and the old
    /// kind of transfer Wealthsimple lists twice. A completed one is read. Synced, only that one $100.00 comes in.
    func cancelledOrRejectedDropped() {
        func json(_ id: String, type: String = "DEPOSIT", status: String) -> [String: Any] {
            ["canonicalId": id, "accountId": "cash", "type": type, "subType": "EFT", "amount": "100.00", "amountSign": "positive",
             "currency": "CAD", "status": status, "occurredAt": "2026-12-02T18:00:00.000000+00:00"]
        }
        let feed = [json("a1", status: "cancelled"), json("a2", status: "CANCELED"), json("a3", status: "rejected"),
                    json("a4", status: "expired"), json("a5", type: "LEGACY_TRANSFER", status: "completed"),
                    json("a6", status: "completed")]
        let read = feed.compactMap { WSActivity(json: $0) }
        expect(read.map(\.id) == ["a6"], "\(read.map(\.id))")
        var (d, ws) = household()
        sync(&d, ws, read, on: Day(2026, 12, 5))
        expect(d.transactions.count == 1 && d.transactions.first?.amount == 10_000 && d.transactions.first?.isTransfer == true, rows(d))
    }

    /// Changing Canadian dollars to US dollars inside an account doesn't change what you have, and activity in another
    /// currency isn't brought in: a $1,000.00 conversion, a US$500.00 deposit and US$10.00 of interest are all left out
    /// of the transactions and the year's interest. Only the $5.00 of Canadian interest comes in and counts. A linked
    /// account whose Wealthsimple account is in US dollars keeps the balance typed in: it isn't set to the US figure.
    func conversionsAndOtherCurrenciesLeftOut() {
        var (d, ws) = household()
        d.accounts.append(Account(name: "WS US dollars", kind: .investment, balance: 123_400, balanceDate: Day(2026, 11, 1)))
        d.accounts[4].wealthsimpleID = "usd"
        ws.append(WSAccount(id: "usd", name: "US dollars", type: "SELF_DIRECTED_NON_REGISTERED", currency: "USD", value: 300_000))
        let feed = [activity("fx", "cash", "FUNDS_CONVERSION", "", -100_000, Day(2026, 12, 2)),
                    activity("u1", "cash", "DEPOSIT", "EFT", 50_000, Day(2026, 12, 2), currency: "USD"),
                    activity("u2", "cash", "INTEREST", "", 1_000, Day(2026, 12, 3), currency: "USD"),
                    activity("c1", "cash", "INTEREST", "", 500, Day(2026, 12, 3))]
        sync(&d, ws, feed, on: Day(2026, 12, 5))
        expect(d.transactions.count == 1 && d.transactions.first?.amount == 500 && d.transactions.first?.payee == "Interest", rows(d))
        let t = d.wealthsimple?.tax(2026)
        expect(t?.interest == 500 && t?.income == 500, seen(t))
        expect(d.accounts[4].balance == 123_400, "US-dollar account at \(Money.format(d.accounts[4].balance)), should stay at \(Money.format(123_400))")
    }

    /// $1,000.00 moved from Cash to the TFSA, both linked, comes in on both sides: −$1,000.00 in WS Cash and +$1,000.00
    /// in WS TFSA, each a transfer, so neither counts as spending or income.
    func moveBetweenLinkedAccountsIsATransferOnBothSides() {
        var (d, ws) = household()
        let feed = [activity("m-out", "cash", "INTERNAL_TRANSFER", "SOURCE", -100_000, Day(2026, 12, 3), opposing: "tfsa"),
                    activity("m-in", "tfsa", "INTERNAL_TRANSFER", "DESTINATION", 100_000, Day(2026, 12, 3), opposing: "cash")]
        sync(&d, ws, feed, on: Day(2026, 12, 5))
        let out = d.transactions.first { $0.accountID == linked(d, "cash") }
        let into = d.transactions.first { $0.accountID == linked(d, "tfsa") }
        expect(d.transactions.count == 2, rows(d))
        expect(out?.amount == -100_000 && out?.isTransfer == true, "\(String(describing: out))")
        expect(into?.amount == 100_000 && into?.isTransfer == true, "\(String(describing: into))")
    }

    // MARK: - Tax figures

    /// With both accounts listed, $5,000.00 moved from one RRSP to another and $7,000.00 from one TFSA to another (both
    /// sides of each) isn't a contribution: nothing to RRSPs, and nothing into or out of TFSAs.
    func movesBetweenRRSPsOrTFSAsAreNotContributions() {
        let ws = [WSAccount(id: "rrspA", name: "RRSP A", type: "SELF_DIRECTED_RRSP"), WSAccount(id: "rrspB", name: "RRSP B", type: "MANAGED_RRSP"),
                  WSAccount(id: "tfsaA", name: "TFSA A", type: "SELF_DIRECTED_TFSA"), WSAccount(id: "tfsaB", name: "TFSA B", type: "MANAGED_TFSA")]
        let day = Day(2026, 6, 1)
        let feed = [activity("r-out", "rrspA", "INTERNAL_TRANSFER", "SOURCE", -500_000, day, opposing: "rrspB"),
                    activity("r-in", "rrspB", "INTERNAL_TRANSFER", "DESTINATION", 500_000, day, opposing: "rrspA"),
                    activity("t-out", "tfsaA", "INTERNAL_TRANSFER", "SOURCE", -700_000, day, opposing: "tfsaB"),
                    activity("t-in", "tfsaB", "INTERNAL_TRANSFER", "DESTINATION", 700_000, day, opposing: "tfsaA")]
        let t = AppData().wealthsimpleTax(feed, accounts: ws, from: Day(2026, 1, 1), through: Day(2026, 12, 5)).first { $0.year == 2026 }
        expect(t?.rrspContributions == 0 && t?.tfsaContributions == nil && t?.tfsaWithdrawals == nil, seen(t))
    }

    /// Deposits that come off your pay are already on the pay statements, so they aren't counted again:
    /// - $300.00 into a group RRSP, and a $100.00 group contribution there;
    /// - $400.00 into an RRSP named for the employer, which the first sync marks as through payroll;
    /// - $250.00 into your own RRSP from Maple Widgets' payroll.
    /// Only the $1,000.00 you sent from the bank counts.
    func groupRRSPAndEmployerDepositsDontCount() {
        var (d, ws) = household()
        ws += [WSAccount(id: "grp", name: "Group retirement plan", type: "GROUP_RRSP", value: 400_000),
               WSAccount(id: "mw", name: "Maple Widgets RRSP", type: "MANAGED_RRSP", value: 400_000)]
        let feed = [activity("g1", "grp", "DEPOSIT", "AFT", 30_000, Day(2026, 3, 13)),
                    activity("g2", "grp", "GROUP_CONTRIBUTION", "EMPLOYEE_CONTRIBUTION", 10_000, Day(2026, 3, 13)),
                    activity("w1", "mw", "DEPOSIT", "AFT", 40_000, Day(2026, 4, 15)),
                    activity("p1", "rrsp", "DEPOSIT", "AFT", 25_000, Day(2026, 5, 15), originator: "MAPLE WIDGETS LTD"),
                    activity("b1", "rrsp", "DEPOSIT", "EFT", 100_000, Day(2026, 6, 1))]
        sync(&d, ws, feed, on: Day(2026, 12, 5))
        expect(Set(d.wealthsimple?.throughPayroll ?? []) == ["grp", "mw"], "\(d.wealthsimple?.throughPayroll ?? [])")
        let t = d.wealthsimple?.tax(2026)
        expect(t?.rrspContributions == 100_000, "\(seen(t)), should be \(Money.format(100_000))")
    }

    /// This year is worked out from January 1, even when activity is brought in as transactions only from later. Linked
    /// from 1 Nov 2026, a sync on 5 Dec asks from 1 Jan 2026: the $30.00 of interest on 31 Mar counts toward 2026's
    /// $70.00 but isn't a transaction; the $40.00 on 30 Nov is both.
    ///
    /// A year the activity starts partway into isn't worked out at all, rather than counted short: a sync that reads
    /// from 1 Nov 2025 gives figures for 2026 only.
    func thisYearFromJanuaryFirst() {
        var (d, ws) = household()
        var link = WealthsimpleLink()
        link.importFrom = Day(2026, 11, 1)
        link.lastSync = Date(timeIntervalSince1970: 0)
        d.wealthsimple = link
        let feed = [activity("i3", "cash", "INTEREST", "", 3_000, Day(2026, 3, 31)),
                    activity("i11", "cash", "INTEREST", "", 4_000, Day(2026, 11, 30))]
        sync(&d, ws, feed, on: Day(2026, 12, 5))
        expect(d.wealthsimple?.tax(2026)?.interest == 7_000, seen(d.wealthsimple?.tax(2026)))
        expect(d.transactions.count == 1 && d.transactions.first?.date == Day(2026, 11, 30), rows(d))

        let years = AppData().wealthsimpleTax(feed + [activity("i0", "cash", "INTEREST", "", 2_000, Day(2025, 11, 30))], accounts: ws,
                                              from: Day(2025, 11, 1), through: Day(2026, 12, 5))
        expect(years.map(\.year) == [2026] && years.first?.interest == 7_000, "\(years.map(seen))")
    }

    /// The TFSA's year, $2,550.00 in and $500.00 out:
    /// - in: $2,000.00 by bank transfer, $50.00 sent to it by another Wealthsimple user, $500.00 moved in from Cash;
    /// - out: $300.00 to the bank, $200.00 moved to Cash.
    /// Not counted: $3,000.00 transferred in from another institution's TFSA (a direct transfer uses no room), its
    /// $10.00 dividend and a $5.00 fee.
    func tfsaInAndOut() {
        let (d, ws) = household()
        let feed = [activity("t1", "tfsa", "DEPOSIT", "EFT", 200_000, Day(2026, 2, 2)),
                    activity("t2", "tfsa", "P2P_PAYMENT", "RECEIVE", 5_000, Day(2026, 3, 1)),
                    activity("t3", "tfsa", "INTERNAL_TRANSFER", "DESTINATION", 50_000, Day(2026, 4, 1), opposing: "cash"),
                    activity("t4", "tfsa", "INSTITUTIONAL_TRANSFER_INTENT", "TRANSFER_IN", 300_000, Day(2026, 5, 1)),
                    activity("t5", "tfsa", "DIVIDEND", "", 1_000, Day(2026, 5, 29)),
                    activity("t6", "tfsa", "WITHDRAWAL", "EFT", -30_000, Day(2026, 6, 1)),
                    activity("t7", "tfsa", "INTERNAL_TRANSFER", "SOURCE", -20_000, Day(2026, 7, 1), opposing: "cash"),
                    activity("t8", "tfsa", "FEE", "", -500, Day(2026, 7, 31))]
        let t = d.wealthsimpleTax(feed, accounts: ws, from: Day(2026, 1, 1), through: Day(2026, 12, 5)).first { $0.year == 2026 }
        expect(t?.tfsaContributions == 255_000, "\(seen(t)), in should be \(Money.format(255_000))")
        expect(t?.tfsaWithdrawals == 50_000, "\(seen(t)), out should be \(Money.format(50_000))")
        expect(t?.dividends == 0, seen(t))
    }

    /// RRSP deposits count in the calendar year they're made: $1,000.00 on 10 Feb 2026 and $2,000.00 on 28 Dec 2026 make
    /// 2026's $3,000.00; $1,500.00 on 15 Feb 2027 counts in 2027, even though it's in the first 60 days. Claiming it for
    /// 2026 is left to the hand-entered "RRSP outside payroll" field, which adds to Wealthsimple's figure: with $1,500.00
    /// there, 2026's estimate deducts $4,500.00, of which $3,000.00 from Wealthsimple.
    func rrspByCalendarYear() throws {
        let feed = [activity("r1", "rrsp", "DEPOSIT", "EFT", 100_000, Day(2026, 2, 10)),
                    activity("r2", "rrsp", "DEPOSIT", "EFT", 200_000, Day(2026, 12, 28)),
                    activity("r3", "rrsp", "DEPOSIT", "EFT", 150_000, Day(2027, 2, 15))]
        let rrsp = WSAccount(id: "rrsp", name: "RRSP", type: "SELF_DIRECTED_RRSP", value: 450_000)
        var d = Sample.make()
        d.applyWealthsimple(accounts: [rrsp], activities: feed, from: Day(2026, 1, 1), today: Day(2027, 3, 1))
        let years = d.wealthsimple?.tax ?? []
        expect(years.map(\.year) == [2026, 2027], "\(years.map(seen))")
        expect(d.wealthsimple?.tax(2026)?.rrspContributions == 300_000, seen(d.wealthsimple?.tax(2026)))
        expect(d.wealthsimple?.tax(2027)?.rrspContributions == 150_000, seen(d.wealthsimple?.tax(2027)))

        let i = d.rules.firstIndex { $0.direction == .income }!
        let s = PayStatement(payDate: Day(2026, 10, 30),
                             items: [PayItem(name: "Regular", kind: .earning, amount: 300_000, yearToDate: 6_000_000),
                                     PayItem(name: "Income tax", kind: .incomeTax, amount: 60_000)], net: 240_000)
        try d.filePayStatement(s, employer: "Maple Widgets", deposit: d.rules[i].name)
        d.payroll?.extraRRSP = 150_000
        let e = d.taxEstimate(year: 2026)
        expect(e?.wealthsimpleRRSP == 300_000 && e?.rrspDeduction == 450_000,
               "deducts \(e.map { Money.format($0.rrspDeduction) } ?? "nothing"), should be \(Money.format(450_000))")
    }

    /// Activity that's still pending doesn't count toward the year's figures until it settles, as with the
    /// transactions (#217). Synced on 5 Dec 2026 with three pending items: $2,000.00 into the RRSP, $1,000.00 into the
    /// TFSA and $40.00 of interest in Cash. None of them counts yet: nothing to RRSPs, no interest, none into TFSAs.
    func pendingDoesntCountYet() {
        var (d, ws) = household()
        let feed = [activity("r1", "rrsp", "DEPOSIT", "EFT", 200_000, Day(2026, 12, 4), status: "pending"),
                    activity("t1", "tfsa", "DEPOSIT", "EFT", 100_000, Day(2026, 12, 4), status: "pending"),
                    activity("i1", "cash", "INTEREST", "", 4_000, Day(2026, 12, 4), status: "pending")]
        sync(&d, ws, feed, on: Day(2026, 12, 5))
        expect(d.transactions.isEmpty, rows(d))
        let t = d.wealthsimple?.tax(2026)
        expect(t?.tfsaContributions == nil, seen(t))
        expect(t?.rrspContributions == 0, "\(seen(t)); RRSP should be \(Money.format(0))")
        expect(t?.interest == 0, "\(seen(t)); interest should be \(Money.format(0))")
    }

    /// Money moved from an FHSA into an RRSP isn't an RRSP contribution (#215): the transfer is tax-free, isn't
    /// deductible and uses no RRSP room, like a move between RRSPs. $8,000.00 moved from the FHSA to the RRSP on
    /// 1 Jun 2026, both listed: nothing to RRSPs. $1,000.00 moved in from a TFSA the same day still counts.
    func fhsaToRRSPIsNotAContribution() {
        let ws = [WSAccount(id: "fhsa", name: "FHSA", type: "SELF_DIRECTED_FHSA"), WSAccount(id: "rrsp", name: "RRSP", type: "SELF_DIRECTED_RRSP"),
                  WSAccount(id: "tfsa", name: "TFSA", type: "SELF_DIRECTED_TFSA")]
        let feed = [activity("f-out", "fhsa", "INTERNAL_TRANSFER", "SOURCE", -800_000, Day(2026, 6, 1), opposing: "rrsp"),
                    activity("f-in", "rrsp", "INTERNAL_TRANSFER", "DESTINATION", 800_000, Day(2026, 6, 1), opposing: "fhsa")]
        let t = AppData().wealthsimpleTax(feed, accounts: ws, from: Day(2026, 1, 1), through: Day(2026, 12, 5)).first { $0.year == 2026 }
        expect(t?.rrspContributions == 0, "\(seen(t)); should be \(Money.format(0))")
        let fromTFSA = feed + [activity("t-out", "tfsa", "INTERNAL_TRANSFER", "SOURCE", -100_000, Day(2026, 6, 1), opposing: "rrsp"),
                               activity("t-in", "rrsp", "INTERNAL_TRANSFER", "DESTINATION", 100_000, Day(2026, 6, 1), opposing: "tfsa")]
        let u = AppData().wealthsimpleTax(fromTFSA, accounts: ws, from: Day(2026, 1, 1), through: Day(2026, 12, 5)).first { $0.year == 2026 }
        expect(u?.rrspContributions == 100_000, "\(seen(u)); should be \(Money.format(100_000))")
    }

    /// A linked credit card takes Wealthsimple's sign (#214): its value is what the account is worth, so owing is below
    /// zero and in credit above. Chequing $2,000.00 and a card linked to Wealthsimple, synced on 10 Dec 2026 at $25.00
    /// and then at −$25.00. In credit, the card adds $25.00: net worth $2,025.00. Owing, it takes $25.00 off: $1,975.00.
    /// Paid off, at $0.00, net worth is $2,000.00.
    func cardInCreditKeepsItsSign() {
        let today = Day(2026, 12, 10)
        var d = AppData(accounts: [Account(name: "Chequing", kind: .chequing, balance: 200_000, balanceDate: today),
                                   Account(name: "WS Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 12, 1))],
                        categories: [])
        d.accounts[1].wealthsimpleID = "card"
        var saved: [Cents] = [], worth: [Cents] = []
        for v: Cents in [2_500, -2_500, 0] {
            d.applyWealthsimple(accounts: [WSAccount(id: "card", name: "Credit card", type: "CREDIT_CARD", value: v)], activities: [],
                                from: Day(2026, 1, 1), today: today)
            saved.append(d.accounts[1].balance)
            worth.append(d.netWorth(ProjectionEngine.project(d, today: today), today: today))
        }
        expect(saved == [2_500, -2_500, 0], "\(saved.map { Money.format($0) })")
        expect(worth == [202_500, 197_500, 200_000], "\(worth.map { Money.format($0) })")
    }

    /// Last year's figures keep updating until the end of April (#212). Linked on 15 Nov 2026 (activity comes in from
    /// 1 Nov). Cash pays $40.00 interest at each month end of 2026; the RRSP gets $3,000.00 on 10 Jun and $2,000.00 on
    /// 28 Dec. Synced 15 Nov and 20 Dec 2026, when 2026 has $3,000.00 to RRSPs and 11 × 40 = $440.00 interest.
    /// After the syncs of 5 Jan, 15 Feb and 30 Apr 2027, 2026 is whole: 3,000 + 2,000 = $5,000.00 to RRSPs and
    /// 12 × 40 = $480.00 interest. From May the sync reads from January 1 of 2027 again, and 2026 stays as it is.
    func lastYearUpdatesUntilApril() {
        var (d, ws) = household()
        var feed = (1...12).map { activity("i\($0)", "cash", "INTEREST", "", 4_000, Day(2026, $0, 1).lastOfMonth) }
        feed += [activity("r1", "rrsp", "DEPOSIT", "EFT", 300_000, Day(2026, 6, 10)),
                 activity("r2", "rrsp", "DEPOSIT", "EFT", 200_000, Day(2026, 12, 28))]
        for day in [Day(2026, 11, 15), Day(2026, 12, 20)] { sync(&d, ws, feed, on: day) }
        let december = d.wealthsimple?.tax(2026)
        expect(december?.rrspContributions == 300_000 && december?.interest == 44_000, seen(december))
        for day in [Day(2027, 1, 5), Day(2027, 2, 15), Day(2027, 4, 30)] {
            sync(&d, ws, feed, on: day)
            let t = d.wealthsimple?.tax(2026)
            expect(t?.rrspContributions == 500_000 && t?.interest == 48_000, "\(day): \(seen(t))")
        }
        expect(d.transactions.contains { $0.date == Day(2026, 12, 28) && $0.amount == 200_000 }
               && d.transactions.contains { $0.date == Day(2026, 12, 31) && $0.amount == 4_000 }, rows(d))
        expect(d.transactions.allSatisfy { $0.date >= Day(2026, 11, 1) }, rows(d))

        // The boundary days, with no earlier "bring in activity from" day: January 1, the end of April, May 1.
        expect(WealthsimpleSync.activityStart(importFrom: nil, today: Day(2027, 1, 1)) == Day(2026, 1, 1))
        expect(WealthsimpleSync.activityStart(importFrom: nil, today: Day(2027, 4, 30)) == Day(2026, 1, 1))
        expect(WealthsimpleSync.activityStart(importFrom: nil, today: Day(2027, 5, 1)) == Day(2027, 1, 1))
        expect(WealthsimpleSync.activityStart(importFrom: Day(2026, 11, 1), today: Day(2027, 5, 1)) == Day(2026, 11, 1))
        expect(WealthsimpleSync.activityStart(importFrom: Day(2027, 2, 1), today: Day(2027, 5, 1)) == Day(2027, 1, 1))
        sync(&d, ws, feed + [activity("late", "rrsp", "DEPOSIT", "EFT", 100_000, Day(2026, 12, 30))], on: Day(2027, 5, 10))
        expect(d.wealthsimple?.tax(2026)?.rrspContributions == 500_000, seen(d.wealthsimple?.tax(2026)))
    }

    /// Closing an emptied account doesn't change the year's figures (#213): the sync still reads its activity, and a
    /// move out of it is still a move between TFSAs or RRSPs.
    ///
    /// Emptied out of Wealthsimple: $7,000.00 into TFSA A on 3 Feb, $5,000.00 into RRSP A on 20 Feb and a $120.00 dividend
    /// in Non-registered A on 15 Mar; on 1 Jun the TFSA goes to the bank, the RRSP to another institution, the
    /// non-registered account to the bank. Synced 10 Jun (worth nothing, still open), then closed and synced 10 Jul.
    /// Both times: TFSA $7,000.00 in and $7,000.00 out, $5,000.00 to RRSPs, $120.00 of dividends. The closed accounts
    /// drop out of the list kept.
    ///
    /// Moved inside Wealthsimple: TFSA A ($7,000.00) and RRSP A ($5,000.00), both put in before 2026, are moved to TFSA B
    /// and RRSP B on 1 Jun. Synced 10 Jun, then A closed and synced 10 Jul: none into TFSAs, nothing to RRSPs. If
    /// Wealthsimple then stopped listing A (synced 10 Aug), A was kept on 10 Jun while it was open, so the moves into B
    /// are still known to have come from a TFSA and an RRSP, and on later syncs too, as A was seen.
    func closedAccountStillCounts() {
        var (d, _) = household()
        var ws = [WSAccount(id: "tfsaA", name: "TFSA A", type: "SELF_DIRECTED_TFSA", value: 700_000),
                  WSAccount(id: "rrspA", name: "RRSP A", type: "SELF_DIRECTED_RRSP", value: 500_000),
                  WSAccount(id: "nrA", name: "Non-registered A", type: "SELF_DIRECTED_NON_REGISTERED", value: 112_000),
                  WSAccount(id: "cash", name: "Cash", type: "CASH", value: 50_000)]
        let feed = [activity("t1", "tfsaA", "DEPOSIT", "EFT", 700_000, Day(2026, 2, 3)),
                    activity("r1", "rrspA", "DEPOSIT", "EFT", 500_000, Day(2026, 2, 20)),
                    activity("d1", "nrA", "DIVIDEND", "", 12_000, Day(2026, 3, 15)),
                    activity("t2", "tfsaA", "WITHDRAWAL", "EFT", -700_000, Day(2026, 6, 1)),
                    activity("r2", "rrspA", "INSTITUTIONAL_TRANSFER_INTENT", "TRANSFER_OUT", -500_000, Day(2026, 6, 1)),
                    activity("d2", "nrA", "WITHDRAWAL", "EFT", -112_000, Day(2026, 6, 1))]
        for i in 0..<3 { ws[i].value = 0 }
        sync(&d, ws, feed, on: Day(2026, 6, 10))
        let open = d.wealthsimple?.tax(2026)
        expect(open?.tfsaContributions == 700_000 && open?.tfsaWithdrawals == 700_000 && open?.rrspContributions == 500_000
               && open?.dividends == 12_000, seen(open))
        for i in 0..<3 { ws[i].status = "closed" }
        sync(&d, ws, feed, on: Day(2026, 7, 10))
        let closed = d.wealthsimple?.tax(2026)
        expect(closed == open, "\(seen(closed)); should be \(seen(open))")
        expect(d.wealthsimple?.accounts.map(\.id) == ["cash"], "\(d.wealthsimple?.accounts.map(\.id) ?? [])")

        var (m, _) = household()
        var moved = [WSAccount(id: "tfsaA", name: "TFSA A", type: "SELF_DIRECTED_TFSA", value: 0),
                     WSAccount(id: "tfsaB", name: "TFSA B", type: "MANAGED_TFSA", value: 700_000),
                     WSAccount(id: "rrspA", name: "RRSP A", type: "SELF_DIRECTED_RRSP", value: 0),
                     WSAccount(id: "rrspB", name: "RRSP B", type: "MANAGED_RRSP", value: 500_000)]
        let moves = [activity("m1", "tfsaA", "INTERNAL_TRANSFER", "SOURCE", -700_000, Day(2026, 6, 1), opposing: "tfsaB"),
                     activity("m2", "tfsaB", "INTERNAL_TRANSFER", "DESTINATION", 700_000, Day(2026, 6, 1), opposing: "tfsaA"),
                     activity("m3", "rrspA", "INTERNAL_TRANSFER", "SOURCE", -500_000, Day(2026, 6, 1), opposing: "rrspB"),
                     activity("m4", "rrspB", "INTERNAL_TRANSFER", "DESTINATION", 500_000, Day(2026, 6, 1), opposing: "rrspA")]
        sync(&m, moved, moves, on: Day(2026, 6, 10))
        let before = m.wealthsimple?.tax(2026)
        expect(before?.tfsaContributions == nil && before?.rrspContributions == 0, seen(before))
        moved[0].status = "closed"; moved[2].status = "closed"
        sync(&m, moved, moves, on: Day(2026, 7, 10))
        let after = m.wealthsimple?.tax(2026)
        expect(after == before, "\(seen(after)); should be \(seen(before))")

        var (u, _) = household()
        var listed = moved
        listed[0].status = "open"; listed[2].status = "open"
        listed[0].value = 700_000; listed[2].value = 500_000
        sync(&u, listed, [], on: Day(2026, 5, 10))
        sync(&u, [moved[1], moved[3]], moves.filter { $0.accountID.hasSuffix("B") }, on: Day(2026, 8, 10))
        let unlisted = u.wealthsimple?.tax(2026)
        expect(unlisted?.tfsaContributions == nil && unlisted?.rrspContributions == 0, seen(unlisted))
        // Two more syncs without A: A is gone from the accounts kept, but seen before, so the moves still came from a
        // TFSA and an RRSP. The same when A was only ever listed closed and empty, and so never kept.
        var (c, _) = household()
        sync(&c, moved, [], on: Day(2026, 5, 10))
        for (h, first) in [(u, Day(2026, 9, 10)), (c, Day(2026, 8, 10))] {
            var h = h
            for k in 0..<3 where first.adding(months: k) <= Day(2026, 10, 10) {
                sync(&h, [moved[1], moved[3]], moves.filter { $0.accountID.hasSuffix("B") }, on: first.adding(months: k))
                let t = h.wealthsimple?.tax(2026)
                expect(t?.tfsaContributions == nil && t?.rrspContributions == 0, "\(first.adding(months: k)): \(seen(t))")
            }
            expect(h.wealthsimple?.accounts.map(\.id) == ["tfsaB", "rrspB"], "\(h.wealthsimple?.accounts.map(\.id) ?? [])")
            let seenIDs = Set(h.wealthsimple?.seen?.map(\.id) ?? [])
            expect(seenIDs == ["tfsaA", "tfsaB", "rrspA", "rrspB"], "seen: \(seenIDs)")
        }
        // First listed with no type, then as a TFSA and an RRSP, then not at all: the types named later are kept.
        var t = household().0
        var untyped = listed
        untyped[0].type = WSAccount.unknownType; untyped[2].type = WSAccount.unknownType
        sync(&t, untyped, [], on: Day(2026, 4, 10))
        sync(&t, listed, [], on: Day(2026, 5, 10))
        expect(t.wealthsimple?.seen?.first { $0.id == "tfsaA" }?.type == "SELF_DIRECTED_TFSA", "\(t.wealthsimple?.seen ?? [])")
        sync(&t, [moved[1], moved[3]], moves.filter { $0.accountID.hasSuffix("B") }, on: Day(2026, 8, 10))
        sync(&t, [moved[1], moved[3]], moves.filter { $0.accountID.hasSuffix("B") }, on: Day(2026, 9, 10))
        let typedLater = t.wealthsimple?.tax(2026)
        expect(typedLater?.tfsaContributions == nil && typedLater?.rrspContributions == 0, seen(typedLater))
        sync(&t, untyped, [], on: Day(2026, 10, 10))
        expect(t.wealthsimple?.seen?.first { $0.id == "rrspA" }?.type == "SELF_DIRECTED_RRSP", "no type doesn't replace one")
        // Then not listed: the untyped listing kept from 10 Oct doesn't hide the type seen before.
        sync(&t, [moved[1], moved[3]], moves.filter { $0.accountID.hasSuffix("B") }, on: Day(2026, 11, 10))
        let afterUntyped = t.wealthsimple?.tax(2026)
        expect(afterUntyped?.tfsaContributions == nil && afterUntyped?.rrspContributions == 0, seen(afterUntyped))
    }

    /// The accounts seen are a memory the app rebuilds: a file without them (an older one, or one an older app saved,
    /// which drops what it doesn't know) loads, and the next sync lists them again.
    func seenAccountsAreOptional() throws {
        var (d, ws) = household()
        sync(&d, ws, [], on: Day(2026, 6, 10))
        expect(d.wealthsimple?.seen?.map(\.id) == ws.map(\.id), "\(d.wealthsimple?.seen ?? [])")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as? [String: Any] ?? [:]
        var link = json["wealthsimple"] as? [String: Any] ?? [:]
        expect(link["seen"] != nil, "saved")
        link["seen"] = nil
        json["wealthsimple"] = link
        var old = try JSONDecoder().decode(AppData.self, from: JSONSerialization.data(withJSONObject: json))
        expect(old.wealthsimple?.seen == nil && old.wealthsimple?.accounts == d.wealthsimple?.accounts, "loads without it")
        sync(&old, ws, [], on: Day(2026, 7, 10))
        expect(old.wealthsimple?.seen?.map(\.id) == ws.map(\.id), "listed again: \(old.wealthsimple?.seen ?? [])")
        expect(old.wealthsimple?.tax(2026) == d.wealthsimple?.tax(2026), "the same figures")
    }

    /// An RRSP named for the employer that's already closed and empty on the first sync is still through payroll, so its
    /// deposits aren't counted again: $400.00 into "Maple Widgets RRSP" on 15 Apr 2026, closed by the 5 Dec sync.
    /// Only the $1,000.00 sent to the RRSP from the bank counts.
    func closedEmployerRRSPIsThroughPayroll() {
        var (d, ws) = household()
        ws.append(WSAccount(id: "mw", name: "Maple Widgets RRSP", type: "MANAGED_RRSP", status: "closed", value: 0))
        let feed = [activity("w1", "mw", "DEPOSIT", "AFT", 40_000, Day(2026, 4, 15)),
                    activity("b1", "rrsp", "DEPOSIT", "EFT", 100_000, Day(2026, 6, 1))]
        sync(&d, ws, feed, on: Day(2026, 12, 5))
        expect(d.wealthsimple?.throughPayroll == ["mw"], "\(d.wealthsimple?.throughPayroll ?? [])")
        expect(d.wealthsimple?.tax(2026)?.rrspContributions == 100_000, seen(d.wealthsimple?.tax(2026)))
    }
}

/// Carries a result out of `WealthsimpleSyncChecks.wait`, which reads it only after the work signals it's done.
final class WaitBox<T>: @unchecked Sendable { var value: T? }

extension WealthsimpleSyncChecks: CheckList {
    static var checks: [Check] {
        [
            ("pendingWaitsThenComesInOnce", { WealthsimpleSyncChecks().pendingWaitsThenComesInOnce() }),
            ("cancelledOrRejectedDropped", { WealthsimpleSyncChecks().cancelledOrRejectedDropped() }),
            ("conversionsAndOtherCurrenciesLeftOut", { WealthsimpleSyncChecks().conversionsAndOtherCurrenciesLeftOut() }),
            ("moveBetweenLinkedAccountsIsATransferOnBothSides", { WealthsimpleSyncChecks().moveBetweenLinkedAccountsIsATransferOnBothSides() }),
            ("movesBetweenRRSPsOrTFSAsAreNotContributions", { WealthsimpleSyncChecks().movesBetweenRRSPsOrTFSAsAreNotContributions() }),
            ("groupRRSPAndEmployerDepositsDontCount", { WealthsimpleSyncChecks().groupRRSPAndEmployerDepositsDontCount() }),
            ("thisYearFromJanuaryFirst", { WealthsimpleSyncChecks().thisYearFromJanuaryFirst() }),
            ("tfsaInAndOut", { WealthsimpleSyncChecks().tfsaInAndOut() }),
            ("rrspByCalendarYear", { try WealthsimpleSyncChecks().rrspByCalendarYear() }),
            ("lastYearUpdatesUntilApril", { WealthsimpleSyncChecks().lastYearUpdatesUntilApril() }),
            ("closedAccountStillCounts", { WealthsimpleSyncChecks().closedAccountStillCounts() }),
            ("closedEmployerRRSPIsThroughPayroll", { WealthsimpleSyncChecks().closedEmployerRRSPIsThroughPayroll() }),
            ("cardInCreditKeepsItsSign", { WealthsimpleSyncChecks().cardInCreditKeepsItsSign() }),
            ("pendingDoesntCountYet", { WealthsimpleSyncChecks().pendingDoesntCountYet() }),
            ("fhsaToRRSPIsNotAContribution", { WealthsimpleSyncChecks().fhsaToRRSPIsNotAContribution() }),
            ("seenAccountsAreOptional", { try WealthsimpleSyncChecks().seenAccountsAreOptional() }),
        ]
    }
}
