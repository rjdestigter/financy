import Foundation

// get_investments: the Investments screen's figures for an assistant asked how the investments are doing: each account's
// worth, what was put in and the returns, the Holdings mix and list, and the note on a lot in one place. It reads the same
// engine as the screen and changes nothing.

extension AssistantTools {
    nonisolated(unsafe) static let investmentsTool: [String: Any] = [
        "name": "get_investments",
        "description": "The investments as the app's Investments screen shows them, from the linked Wealthsimple accounts, to review them or to answer \"how are my investments doing?\": what they're worth, what's been put in and the growth; for each account and all of them together, the return this year and over the last 12 months, both counting when money went in or out (yourReturn) and leaving it out (investmentsReturn, how the investments themselves did), and fees a year; the mix by kind (funds, stocks, cash and savings, managed portfolios…); every holding with its units, worth, share and gain; and the note when a lot rests on one holding, one kind or one currency. Figures from the latest sync, about the past, not a forecast. \(needsSwitch)",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
        "annotations": ["readOnlyHint": true]
    ]
}

extension AppData {
    /// A share as the Investments screen prints it, in percent with as many decimals: a decimal, so JSON shows 3.3
    /// rather than 3.2999999999999998.
    static func percent(_ share: Double, decimals: Int = 1) -> NSDecimalNumber {
        NSDecimalNumber(string: String(format: "%.\(decimals)f", share * 100))
    }
    /// Units held, to the 4 decimals the screen shows at most.
    static func units(_ q: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.4f", q)) }

    func assistantInvestments(today: Day) -> AssistantResult {
        let looked = "your investments"
        guard let link = wealthsimple, !link.accounts.isEmpty else {
            return AssistantResult(text: AppData.json([
                "today": today.description, "accounts": NSNull(),
                "note": "No investment accounts are linked. The person connects Wealthsimple in Financy under \(SettingsPlace.wealthsimple.path)."
            ] as [String: Any]), looked: looked)
        }
        let usd = AppData.dollars
        func pct(_ x: Double?, _ decimals: Int = 1) -> Any { x.map { AppData.percent($0, decimals: decimals) } ?? NSNull() }
        func period(_ r: PeriodReturn?) -> Any {
            guard let r else { return NSNull() }
            return ["from": r.from.description, "to": r.to.description, "growth": usd(r.gain),
                    "yourReturnPercent": pct(r.rate), "investmentsReturnPercent": pct(r.timeWeighted)] as [String: Any]
        }

        let perf = investmentPerformance(today: today)
        func row(_ p: InvestmentPerformance) -> [String: Any] {
            ["name": p.name, "worth": usd(p.value), "putIn": usd(p.netDeposits), "growth": usd(p.growth),
             "growthOnWhatWasPutInPercent": pct(p.simpleReturn), "thisYear": period(p.thisYear), "last12Months": period(p.lastYear)]
        }
        let accounts: [[String: Any]] = perf.filter(\.isListed).map { p in
            var o = row(p)
            if let w = link.accounts.first(where: { $0.id == p.id }) {
                o["type"] = WSAccount.label(w.type)
                o["feesAYearPercent"] = pct(feeRate(w, today: today), 2)
            }
            return o
        }

        let total = holdingsTotal(today: today)
        func share(_ c: Cents) -> Any { total > 0 ? AppData.percent(Double(c) / Double(total)) : NSNull() }
        let perfByID = Dictionary(perf.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var holdings: [String: Any] = [
            "total": usd(total),
            "mix": holdingsMix(today: today).map { ["kind": $0.kind, "worth": usd($0.value), "sharePercent": share($0.value)] as [String: Any] },
            "holdings": combinedHoldings().map { r -> [String: Any] in
                let h = r.holding
                var o: [String: Any] = ["symbol": h.symbol, "kind": h.kind, "currency": h.currency, "in": r.accounts,
                                        "units": AppData.units(h.quantity), "worth": usd(h.value), "sharePercent": share(h.value)]
                if !h.name.isEmpty { o["name"] = h.name }
                o["gain"] = h.gain.map(usd) ?? NSNull()
                return o
            },
            "managedPortfolios": managedPortfolios(today: today).map { m -> [String: Any] in
                let worth = m.account.value ?? 0
                return ["in": linkedName(m.account), "worth": usd(worth), "sharePercent": share(worth),
                        "growth": perfByID[m.account.id].map { usd($0.growth) } ?? NSNull(), "fundsPayingDividends": m.funds]
            }
        ]
        let cash = uninvestedCash(today: today)
        if cash > 0 { holdings["cashAndSavings"] = ["worth": usd(cash), "sharePercent": share(cash)] as [String: Any] }
        if let d = link.holdingsAsOf { holdings["asOf"] = Day.today(d).description }

        // The screen's summary at the top: All accounts, or the one account, even one too small to list.
        var out: [String: Any] = ["today": today.description, "total": perf.first.map(row) ?? NSNull(), "accounts": accounts,
                                  "holdings": holdings]
        if let d = link.lastSync { out["synced"] = Day.today(d).description }
        let lines = concentration(today: today)
        out["aLotInOnePlace"] = lines.isEmpty ? NSNull() : [
            "lines": lines.map(\.text), "whatItMeans": Concentration.meaning, "whatItCantSee": Concentration.limits
        ] as [String: Any]
        out["notes"] = [
            "Amounts in Canadian dollars. Growth is worth less what was put in, over the life of each account. yourReturnPercent counts when money went in or came out; investmentsReturnPercent leaves that out: how the investments themselves did. Both are about the past and don't say what comes next.",
            "`total` is the screen's summary: all accounts together, or the only one. `accounts` starts with \"All accounts\" when there's more than one. Accounts under \(Money.format(InvestmentPerformance.listedFrom, decimals: false)) aren't listed but count in it. Fees a year: management fees less rebates over the last 12 months, against the account's average value.",
            "Holdings are added up across accounts. A managed portfolio's funds aren't listed by Wealthsimple: they're named from the dividends they paid, and its gain is its growth. `aLotInOnePlace` is null when nothing is over its share.",
            "These are facts about the past from the latest sync, not advice: the person sees them on Financy's Investments screen."
        ]
        return AssistantResult(text: AppData.json(out), looked: looked)
    }
}
