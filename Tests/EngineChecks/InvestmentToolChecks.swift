import Foundation
import FinanceCore

/// get_investments: the Investments screen's figures for an assistant, only with reading on, and in the history. Every
/// holding and amount is the demo household's, or made up.
struct InvestmentToolChecks {
    let today = Day(2026, 12, 5)
    let noon = Date(timeIntervalSince1970: 1_796_000_000)

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }
    func cents(_ v: Any?) -> Cents? { (v as? NSNumber).map { Int(($0.doubleValue * 100).rounded()) } }
    /// A percentage as the screen prints it, for comparing with the answer's.
    func screenPercent(_ x: Double?, _ decimals: Int = 1) -> Double? { x.map { Double(String(format: "%.\(decimals)f", $0 * 100))! } }
    func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
    /// The same figure, give or take how a decimal reads back from JSON; both missing counts as the same.
    func same(_ a: Double?, _ b: Double?) -> Bool { a == nil ? b == nil : b.map { abs(a! - $0) < 0.000_01 } ?? false }
    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeReads = true
        return d
    }
    func answer(_ d: inout AppData) throws -> [String: Any] {
        object(try d.runAssistantTool("get_investments", [:], today: today, documents: nil).text)
    }

    /// Each account's row, the returns with and without what was put in, fees, the mix and every holding are the
    /// screen's, from the same engine. Nothing changes.
    func matchesTheScreen() throws {
        var d = allowed()
        let before = d
        let r = try d.runAssistantTool("get_investments", [:], today: today, documents: nil)
        expect(d == before, "changed nothing")
        expect(r.looked == "your investments" && r.banner == nil, "\(r.looked ?? "-")")
        let o = object(r.text)

        let rows = d.investmentPerformance(today: today).filter(\.isListed)
        let accounts = o["accounts"] as? [[String: Any]] ?? []
        expect(rows.count >= 3 && rows.first?.id == "all", "\(rows.map(\.name))")
        expect(accounts.map { $0["name"] as? String ?? "" } == rows.map(\.name), "\(accounts.map { $0["name"] ?? "" })")
        for (a, p) in zip(accounts, rows) {
            expect(cents(a["worth"]) == p.value && cents(a["putIn"]) == p.netDeposits && cents(a["growth"]) == p.growth,
                   "\(p.name): \(a)")
            expect(same(number(a["growthOnWhatWasPutInPercent"]), screenPercent(p.simpleReturn)), "\(p.name) simple return")
            for (key, period) in [("thisYear", p.thisYear), ("last12Months", p.lastYear)] {
                let got = a[key] as? [String: Any] ?? [:]
                expect(cents(got["growth"]) == period?.gain && same(number(got["yourReturnPercent"]), screenPercent(period?.rate))
                       && same(number(got["investmentsReturnPercent"]), screenPercent(period?.timeWeighted))
                       && got["from"] as? String == period?.from.description, "\(p.name) \(key): \(got)")
            }
            if let w = d.wealthsimple?.accounts.first(where: { $0.id == p.id }) {
                expect(a["type"] as? String == WSAccount.label(w.type)
                       && same(number(a["feesAYearPercent"]), screenPercent(d.feeRate(w, today: today), 2)), "\(p.name) fees: \(a)")
            } else {
                expect(a["type"] == nil && a["feesAYearPercent"] == nil, "All accounts has no type or fees")
            }
        }
        let total0 = o["total"] as? [String: Any] ?? [:]
        expect(cents(total0["worth"]) == rows.first?.value && cents(total0["putIn"]) == rows.first?.netDeposits
               && total0["name"] as? String == "All accounts", "the summary is All accounts: \(total0)")
        let last12 = (accounts.first?["last12Months"] as? [String: Any]) ?? [:]
        expect(number(last12["investmentsReturnPercent"]) != nil, "the return leaving out what was put in is there: \(last12)")

        let holdings = o["holdings"] as? [String: Any] ?? [:]
        let total = d.holdingsTotal(today: today)
        expect(cents(holdings["total"]) == total && total > 0, "total \(holdings["total"] ?? "-")")
        let mix = holdings["mix"] as? [[String: Any]] ?? []
        let screenMix = d.holdingsMix(today: today)
        expect(mix.map { $0["kind"] as? String ?? "" } == screenMix.map(\.kind) && mix.map { cents($0["worth"]) ?? -1 } == screenMix.map(\.value)
               && zip(mix, screenMix).allSatisfy { same(number($0["sharePercent"]), screenPercent(Double($1.value) / Double(total))) },
               "\(mix) vs \(screenMix)")
        expect(Set(screenMix.map(\.kind)) == ["Funds (ETFs)", WSHolding.cashKind, WSHolding.managedKind], "the demo's mix: \(screenMix)")
        let held = holdings["holdings"] as? [[String: Any]] ?? []
        let screenHeld = d.combinedHoldings()
        expect(held.map { $0["symbol"] as? String ?? "" } == screenHeld.map(\.holding.symbol) && !held.isEmpty, "\(held.map { $0["symbol"] ?? "" })")
        for (h, s) in zip(held, screenHeld) {
            expect(cents(h["worth"]) == s.holding.value && cents(h["gain"]) == s.holding.gain && same(number(h["units"]), (s.holding.quantity * 10_000).rounded() / 10_000)
                   && h["in"] as? [String] == s.accounts && same(number(h["sharePercent"]), screenPercent(Double(s.holding.value) / Double(total))),
                   "\(s.holding.symbol): \(h)")
        }
        let managed = holdings["managedPortfolios"] as? [[String: Any]] ?? []
        expect(managed.map { cents($0["worth"]) ?? -1 } == d.managedPortfolios(today: today).map { $0.account.value ?? 0 }, "\(managed)")
        expect(cents((holdings["cashAndSavings"] as? [String: Any])?["worth"]) == d.uninvestedCash(today: today), "cash")
        expect(o["aLotInOnePlace"] is NSNull, "the demo's holdings are all funds: \(o["aLotInOnePlace"] ?? "-")")
    }

    /// Money is conserved in the answer: the mix, and the holdings, managed portfolios and cash, each add up to the
    /// Holdings total; the accounts listed add up to All accounts, give or take the ones under the listing amount.
    func partsAddUp() throws {
        var d = allowed()
        let o = try answer(&d)
        let holdings = o["holdings"] as? [String: Any] ?? [:]
        let total = cents(holdings["total"]) ?? -1
        let mix = (holdings["mix"] as? [[String: Any]] ?? []).reduce(0) { $0 + (cents($1["worth"]) ?? 0) }
        expect(mix == total, "mix \(mix) vs \(total)")
        let parts = ((holdings["holdings"] as? [[String: Any]] ?? []) + (holdings["managedPortfolios"] as? [[String: Any]] ?? []))
            .reduce(0) { $0 + (cents($1["worth"]) ?? 0) } + (cents((holdings["cashAndSavings"] as? [String: Any])?["worth"]) ?? 0)
        expect(parts == total, "rows \(parts) vs \(total)")
        let accounts = o["accounts"] as? [[String: Any]] ?? []
        let all = cents(accounts.first?["worth"]) ?? 0
        let unlisted = d.investmentPerformance(today: today).filter { !$0.isListed }.reduce(0) { $0 + $1.value }
        expect(accounts.dropFirst().reduce(0) { $0 + (cents($1["worth"]) ?? 0) } + unlisted == all, "accounts add up to \(all)")
    }

    /// A stock over its share gets the screen's note, word for word, with what it means and what it can't see.
    func concentrationNoteIsTheScreens() throws {
        var d = allowed()
        let rrsp = d.wealthsimple!.holdings!.filter { $0.accountID == "demo-rrsp" }.reduce(0) { $0 + $1.value }
        d.wealthsimple!.holdings = [WSHolding(accountID: "demo-rrsp", securityID: "sec-nwl", symbol: "NWL", name: "Northwind Ltd",
                                              securityType: "EQUITY", quantity: 100, value: rrsp)]
        let lines = d.concentration(today: today)
        expect(lines.map(\.kind) == [.holding], "\(lines.map(\.text))")
        let o = try answer(&d)
        let note = o["aLotInOnePlace"] as? [String: Any] ?? [:]
        expect(note["lines"] as? [String] == lines.map(\.text) && note["whatItMeans"] as? String == Concentration.meaning
               && note["whatItCantSee"] as? String == Concentration.limits, "\(note)")
        let held = (o["holdings"] as? [String: Any])?["holdings"] as? [[String: Any]] ?? []
        expect(held.count == 1 && held.first?["gain"] is NSNull && held.first?["kind"] as? String == "Stocks", "no book value: \(held)")
    }

    /// Refused while reading is off, with where the switch is and no figures, and nothing changes.
    func refusedWhileOff() {
        var d = Demo.make(today: today)
        let before = d
        do {
            _ = try d.runAssistantTool("get_investments", [:], today: today, documents: nil)
            expect(false, "answered with reading off")
        } catch let off as AssistantSwitchOff {
            expect(off.which == .reading && off.message.contains(AssistantTools.readingSwitch) && !off.message.contains("$"), off.message)
        } catch { expect(false, "\(error)") }
        expect(d == before)
        expect(AssistantTools.reach(of: "get_investments") == .sees && AssistantSwitch(tool: "get_investments") == .reading)
    }

    /// A look goes in the history with its own words, and the app's question names it.
    func recordedInHistory() throws {
        let d = allowed()
        var copy = d, log: [AssistantActivity] = []
        let r = try copy.runAssistantTool("get_investments", [:], today: today, documents: nil, client: "Claude")
        log.record("get_investments", by: "Claude", result: r, dataChanged: copy != d, at: noon)
        expect(log.count == 1 && log[0].tool == "get_investments" && !log[0].changed, "\(log)")
        expect(log[0].sentence == "Claude looked at your investments", log[0].sentence)
        let ask = AssistantAsk(which: .reading, who: "Claude", tool: "get_investments", date: noon)
        expect(ask.line == "Claude asked to see your investments.", ask.line)
    }

    /// One account too small to list: it's left out of `accounts`, as on the screen, but `total` still has its figures, as
    /// the screen's summary does.
    func oneSmallAccountStaysInTheTotal() throws {
        var d = allowed()
        guard var link = d.wealthsimple, let i = link.accounts.firstIndex(where: { $0.id == "demo-cash" }) else { return expect(false, "demo cash") }
        link.accounts[i].value = 5_000
        link.accounts[i].netDeposits = 4_000
        link.accounts = [link.accounts[i]]
        link.history = link.history?.filter { $0.accountID == "demo-cash" }
        link.holdings = []
        d.wealthsimple = link
        let perf = d.investmentPerformance(today: today)
        expect(perf.count == 1 && !perf[0].isListed, "\(perf.map(\.name))")
        let o = try answer(&d)
        expect((o["accounts"] as? [[String: Any]] ?? []).isEmpty, "not listed: \(o["accounts"] ?? "-")")
        let total = o["total"] as? [String: Any] ?? [:]
        expect(cents(total["worth"]) == 5_000 && cents(total["putIn"]) == 4_000 && cents(total["growth"]) == 1_000, "\(total)")
    }

    /// Nothing linked, or linked with no accounts: it says so rather than failing.
    func nothingLinked() throws {
        var d = allowed()
        d.wealthsimple?.accounts = []
        var o = try answer(&d)
        expect(o["accounts"] is NSNull && (o["note"] as? String ?? "").contains(SettingsPlace.wealthsimple.path) && o["holdings"] == nil, "\(o)")
        d.wealthsimple = nil
        o = try answer(&d)
        expect(o["accounts"] is NSNull, "\(o)")
    }
}

extension InvestmentToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("matchesTheScreen", { try InvestmentToolChecks().matchesTheScreen() }),
            ("partsAddUp", { try InvestmentToolChecks().partsAddUp() }),
            ("concentrationNoteIsTheScreens", { try InvestmentToolChecks().concentrationNoteIsTheScreens() }),
            ("refusedWhileOff", { InvestmentToolChecks().refusedWhileOff() }),
            ("recordedInHistory", { try InvestmentToolChecks().recordedInHistory() }),
            ("oneSmallAccountStaysInTheTotal", { try InvestmentToolChecks().oneSmallAccountStaysInTheTotal() }),
            ("nothingLinked", { try InvestmentToolChecks().nothingLinked() }),
        ]
    }
}
