import Foundation

// Investment reports from Wealthsimple: how each account has done (value against what you put in, week by week),
// what it paid you and cost you, contribution room, and what it holds.

/// One week of an account's history.
public struct WSHistoryPoint: Codable, Hashable, Sendable {
    public var date: Day
    public var value: Cents
    /// Everything put in less everything taken out, to that day.
    public var netDeposits: Cents

    public init(date: Day, value: Cents, netDeposits: Cents) { self.date = date; self.value = value; self.netDeposits = netDeposits }

    public init?(json a: WSJSON) {
        guard let d = (a["date"] as? String).flatMap({ Day(iso: String($0.prefix(10))) }),
              let v = WSParse.money(a["netLiquidationValueV2"]) else { return nil }
        self.init(date: d, value: v, netDeposits: WSParse.money(a["netDepositsV2"]) ?? 0)
    }
}

public struct WSHistory: Codable, Hashable, Sendable {
    public var accountID: String
    public var points: [WSHistoryPoint]
    public init(accountID: String, points: [WSHistoryPoint]) { self.accountID = accountID; self.points = points }
}

/// Something an account holds.
public struct WSHolding: Codable, Hashable, Sendable, Identifiable {
    public var id: String { accountID + "|" + securityID }
    public var accountID: String
    public var securityID: String
    public var symbol: String
    public var name: String
    /// e.g. "EXCHANGE_TRADED_FUND", "EQUITY", "CRYPTOCURRENCY".
    public var securityType: String
    public var quantity: Double
    /// What it's worth, in Canadian dollars.
    public var value: Cents
    /// What was paid for it, in Canadian dollars, when known.
    public var bookValue: Cents?
    /// The currency it trades in.
    public var currency: String

    public init(accountID: String, securityID: String, symbol: String, name: String, securityType: String, quantity: Double,
                value: Cents, bookValue: Cents? = nil, currency: String = "CAD") {
        self.accountID = accountID; self.securityID = securityID; self.symbol = symbol; self.name = name
        self.securityType = securityType; self.quantity = quantity; self.value = value; self.bookValue = bookValue; self.currency = currency
    }

    public var gain: Cents? { bookValue.map { value - $0 } }

    /// The mix's names for cash not in a holding and for managed portfolios, beside the kinds of holding.
    public static let cashKind = "Cash and savings"
    public static let managedKind = "Managed portfolios"

    /// What kind of thing it is, for the mix.
    public var kind: String {
        let t = securityType.uppercased()
        if t.contains("CRYPTO") { return "Crypto" }
        if t.contains("FUND") || t.contains("ETF") { return "Funds (ETFs)" }
        if t.contains("EQUITY") || t.contains("STOCK") { return "Stocks" }
        if t.contains("BOND") || t.contains("FIXED") { return "Bonds" }
        if t.contains("OPTION") { return "Options" }
        return securityType.isEmpty ? "Other" : WSAccount.label(securityType)
    }

    /// Reads a position from FetchIdentityPositions. Its value is put in Canadian dollars using its share of the account
    /// when it's priced in another currency.
    public init?(json p: WSJSON, account: WSAccount) {
        let sec = p["security"] as? WSJSON ?? [:]
        guard let secID = sec["id"] as? String else { return nil }
        let stock = sec["stock"] as? WSJSON ?? [:]
        let qty = (p["quantity"] as? String).flatMap(Double.init) ?? (p["quantity"] as? NSNumber)?.doubleValue ?? 0
        let total = p["totalValue"] as? WSJSON ?? [:]
        let currency = (total["currency"] as? String) ?? (sec["currency"] as? String) ?? "CAD"
        var value = WSParse.money(total) ?? 0
        var book = WSParse.money(p["bookValue"])
        if currency != "CAD" {
            // percentageOfAccount is a percentage (0–100) of the account's value in its own currency.
            let pct = (p["percentageOfAccount"] as? NSNumber)?.doubleValue ?? (p["percentageOfAccount"] as? String).flatMap(Double.init)
            if let pct, let acct = account.value, value != 0 {
                let cad = Cents((Double(acct) * pct / 100).rounded())
                book = book.map { Cents((Double($0) * Double(cad) / Double(value)).rounded()) }
                value = cad
            } else { book = nil }
        }
        self.init(accountID: account.id, securityID: secID, symbol: (stock["symbol"] as? String) ?? secID,
                  name: (stock["name"] as? String) ?? "", securityType: (sec["securityType"] as? String) ?? "",
                  quantity: qty, value: value, bookValue: book, currency: currency)
    }
}

extension WSAccount {
    public static func label(_ type: String) -> String {
        typeNames[type] ?? type.replacingOccurrences(of: "_", with: " ").lowercased().capitalizedFirst
    }
}

// MARK: - Reports

/// How an account (or all of them) has done.
public struct InvestmentPerformance: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var value: Cents
    /// Put in less taken out, since the account opened.
    public var netDeposits: Cents
    public var growth: Cents { value - netDeposits }
    /// Growth as a share of what's been put in.
    public var simpleReturn: Double? { netDeposits > 0 ? Double(growth) / Double(netDeposits) : nil }
    /// This year and the last 12 months: growth (not counting money put in or taken out), and as a rate.
    public var thisYear: PeriodReturn?
    public var lastYear: PeriodReturn?

    /// Accounts worth less than this aren't listed (an emptied cash account makes for meaningless percentages), but
    /// count in "All accounts".
    public static let listedFrom: Cents = 10_000
    /// Listed on its own: "All accounts", or one worth at least `listedFrom`.
    public var isListed: Bool { id == "all" || value >= Self.listedFrom }
}

public struct PeriodReturn: Hashable, Sendable {
    public var from: Day, to: Day
    public var gain: Cents
    public var rate: Double?
    /// How the investments themselves did over the same weeks, leaving out what was put in or taken out: each week's
    /// return, chained (a time-weighted return, estimated weekly). Nil when there's no such figure.
    public var timeWeighted: Double?
}

/// Paid and charged in a year, from the synced activity.
public struct InvestmentIncome: Hashable, Sendable {
    public var year: Int
    /// By month 1–12.
    public var dividends: [Int: Cents] = [:]
    public var interest: [Int: Cents] = [:]
    public var fees: Cents = 0
    public var rebates: Cents = 0
    public var foreignTax: Cents = 0
    public var totalDividends: Cents { dividends.values.reduce(0, +) }
    public var totalInterest: Cents { interest.values.reduce(0, +) }
    /// Fees less what's paid back, positive.
    public var netFees: Cents { -fees - rebates }
}

public struct ContributionRoom: Hashable, Sendable {
    public var year: Int
    public var rrspRoom: Cents?
    public var rrspUsed: Cents
    public var tfsaRoom: Cents?
    public var tfsaContributions: Cents
    public var tfsaWithdrawals: Cents
    public var rrspLeft: Cents? { rrspRoom.map { $0 - rrspUsed } }
    public var tfsaLeft: Cents? { tfsaRoom.map { $0 - tfsaContributions } }
}

public enum InvestmentMath {
    /// Days in the year that "12 months", fees a year and a young account's scaling count over.
    public static let yearDays = 365

    /// Growth over a period from weekly points: the change in value less the change in what was put in, against the
    /// starting value plus half the money put in during it (a simple Dietz return).
    public static func period(_ points: [WSHistoryPoint], from: Day, to: Day) -> PeriodReturn? {
        let ps = points.sorted { $0.date < $1.date }
        guard let end = ps.last(where: { $0.date <= to }) else { return nil }
        let start = ps.last(where: { $0.date <= from }) ?? ps.first(where: { $0.date >= from })
        guard let start, start.date < end.date else { return nil }
        let whole = dietz(start, end)
        let weeks = ps.filter { $0.date >= start.date && $0.date <= end.date }
        return PeriodReturn(from: start.date, to: end.date, gain: whole.gain, rate: whole.rate,
                            timeWeighted: timeWeighted(weeks))
    }

    /// Growth from one point to a later one, less money put in or taken out between them, and as a rate against the
    /// starting value plus half that money. No rate when there was nothing in to grow.
    public static func dietz(_ start: WSHistoryPoint, _ end: WSHistoryPoint) -> (gain: Cents, rate: Double?) {
        let flows = end.netDeposits - start.netDeposits
        let gain = (end.value - start.value) - flows
        let base = Double(start.value) + Double(flows) / 2
        return (gain, base > 0 ? Double(gain) / base : nil)
    }

    /// Each step's return from one point to the next, chained: a weekly estimate, with money moved during a step counted as
    /// if at its midpoint. A step with nothing in it at either end counts as no change. Nil when every step was empty, or
    /// when a step can't be estimated this way (no base to grow from, or a loss beyond everything in it).
    public static func timeWeighted(_ points: [WSHistoryPoint]) -> Double? {
        let ps = points.sorted { $0.date < $1.date }
        var growth = 1.0, any = false
        for (a, b) in zip(ps, ps.dropFirst()) {
            if a.value == 0 && b.value == 0 { continue }
            guard let r = dietz(a, b).rate, 1 + r >= 0 else { return nil }
            growth *= 1 + r
            any = true
        }
        return any ? growth - 1 : nil
    }

    /// What was put in, net, by an account emptied after its last weekly point when nothing else says: as if its value
    /// then was all taken out. Growth after that point is lost, a week's at most while the history keeps up.
    public static func emptiedNetDeposits(after last: WSHistoryPoint) -> Cents { last.netDeposits - last.value }

    /// Several accounts' histories added up, week by week (each carried forward to dates it has no point for).
    public static func combine(_ histories: [[WSHistoryPoint]]) -> [WSHistoryPoint] {
        let sorted = histories.map { $0.sorted { $0.date < $1.date } }
        let dates = Set(sorted.flatMap { $0.map(\.date) }).sorted()
        return dates.map { d in
            var v: Cents = 0, n: Cents = 0
            for h in sorted { if let p = h.last(where: { $0.date <= d }) { v += p.value; n += p.netDeposits } }
            return WSHistoryPoint(date: d, value: v, netDeposits: n)
        }
    }
}

extension AppData {
    /// Each Wealthsimple account worth something, and all of them together (id "all"), best first. "All accounts" also
    /// counts an account now emptied, or closed and gone from the sync, as the chart does: what it made or lost is still
    /// the household's.
    public func investmentPerformance(today: Day) -> [InvestmentPerformance] {
        guard let link = wealthsimple else { return [] }
        let hist = Dictionary(investmentHistories().map { ($0.accountID, $0.points) }, uniquingKeysWith: { a, _ in a })
        func make(_ id: String, _ name: String, value: Cents, deposits: Cents, points: [WSHistoryPoint]) -> InvestmentPerformance {
            InvestmentPerformance(id: id, name: name, value: value, netDeposits: deposits,
                                  thisYear: InvestmentMath.period(points, from: Day(today.year, 1, 1), to: today),
                                  lastYear: InvestmentMath.period(points, from: today.adding(days: -InvestmentMath.yearDays), to: today))
        }
        func deposits(_ a: WSAccount) -> Cents { a.netDeposits ?? hist[a.id]?.last?.netDeposits ?? 0 }
        let counted = link.accounts.filter { $0.currency == "CAD" && !$0.type.contains("CREDIT") }
        let accts = counted.filter { ($0.value ?? 0) != 0 }
        let emptied = counted.filter { $0.value == 0 && hist[$0.id] != nil }
        // Gone from the sync: only its history is left, closed at 0 (the sync fetches history for counted accounts only).
        let listed = Set(link.accounts.map(\.id))
        let gone = hist.filter { !listed.contains($0.key) }.sorted { $0.key < $1.key }.map(\.value)
        var out = accts.map { a in
            make(a.id, linkedName(a), value: a.value ?? 0, deposits: deposits(a), points: hist[a.id] ?? [])
        }.sorted { $0.value > $1.value }
        let together = accts + emptied
        // With an emptied or gone account counted, the total differs from any one row's, even beside a single other.
        if accts.count > 1 || !emptied.isEmpty || !gone.isEmpty {
            let put = together.reduce(0) { $0 + deposits($1) } + gone.reduce(0) { $0 + ($1.last?.netDeposits ?? 0) }
            out.insert(make("all", "All accounts", value: out.reduce(0) { $0 + $1.value }, deposits: put,
                            points: InvestmentMath.combine(together.map { hist[$0.id] ?? [] } + gone)), at: 0)
        }
        return out
    }

    /// The app account's name when linked, else Wealthsimple's.
    public func linkedName(_ w: WSAccount) -> String { accounts.first { $0.wealthsimpleID == w.id }?.name ?? w.name }

    /// The value of everything over time, against what was put in.
    public func investmentHistory() -> [WSHistoryPoint] { InvestmentMath.combine(investmentHistories().map(\.points)) }

    /// Each account's weekly history, sorted, as the chart and "All accounts" count it.
    /// An account now worth nothing (emptied, or closed and gone from the sync) has no history after that, since the
    /// sync asks only for accounts worth something: it ends at 0 on the latest date, so it isn't carried forward.
    /// When no other account has a later point (its last is the latest of all), it ends at 0 on the day of the sync.
    func investmentHistories() -> [WSHistory] {
        guard let link = wealthsimple else { return [] }
        let accounts = Dictionary(link.accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let all = link.history ?? []
        guard let end = all.flatMap({ $0.points.map(\.date) }).max() else { return [] }
        return all.map { h in
            let a = accounts[h.accountID]
            let points = h.points.sorted { $0.date < $1.date }
            // A balance that's unknown (nil) isn't a zero one.
            guard a == nil || a?.value == 0, let last = points.last, last.value != 0
            else { return WSHistory(accountID: h.accountID, points: points) }
            // Its last point is the latest of all (it was emptied since): it ends after it, on the day of the sync.
            let close = last.date < end ? end : max(link.lastSync.map { Day.today($0) } ?? last.date, last.date.adding(days: 1))
            let put = a?.netDeposits ?? InvestmentMath.emptiedNetDeposits(after: last)
            return WSHistory(accountID: h.accountID, points: points + [WSHistoryPoint(date: close, value: 0, netDeposits: put)])
        }
    }

    /// Dividends, interest, fees and foreign tax in linked Wealthsimple accounts, from the synced activity.
    public func investmentIncome(year: Int) -> InvestmentIncome {
        let linked = Set(accounts.filter { $0.wealthsimpleID != nil }.map(\.id))
        var r = InvestmentIncome(year: year)
        for t in transactions where linked.contains(t.accountID) && t.date.year == year
            && (t.importHash ?? "").hasPrefix("ext|ws:") {
            switch InvestmentActivity(payee: t.payee) {
            case .dividend?: r.dividends[t.date.month, default: 0] += t.amount
            case .interest?, .stockLending?: r.interest[t.date.month, default: 0] += t.amount
            case .managementFee?, .otherFee?: r.fees += t.amount
            case .reimbursement? where t.amount > 0: r.rebates += t.amount
            case .nonResidentTax?: r.foreignTax += t.amount
            default: break
            }
        }
        return r
    }

    /// Fees less rebates over the last 12 months, as a share of the account's average value. For an account open less
    /// than that, what it paid since it opened is scaled up to a year, so it's still a yearly rate.
    public func feeRate(_ w: WSAccount, today: Day) -> Double? {
        guard let app = accounts.first(where: { $0.wealthsimpleID == w.id }) else { return nil }
        let year = InvestmentMath.yearDays
        let from = today.adding(days: -year)
        // Management fees, and what's paid back. Not other fees.
        func counts(_ t: Transaction) -> Bool {
            switch InvestmentActivity(payee: t.payee) {
            case .managementFee?: true
            case .reimbursement?: t.amount > 0
            default: false
            }
        }
        let mine = transactions.filter { $0.accountID == app.id }
        let net = mine.filter { $0.date > from && $0.date <= today && counts($0) }.reduce(0) { $0 + $1.amount }
        let all = (wealthsimple?.history ?? []).first { $0.accountID == w.id }?.points ?? []
        let pts = all.filter { $0.date > from }
        let avg = pts.isEmpty ? Double(w.value ?? 0) : Double(pts.reduce(0) { $0 + $1.value }) / Double(pts.count)
        guard net < 0, avg > 0 else { return nil }
        // Open since its first weekly point or its first activity, whichever is earlier.
        let opened = ([all.map(\.date).min(), mine.map(\.date).min()].compactMap { $0 }).min() ?? from
        let days = max(1, min(year, opened.days(until: today)))
        return Double(-net) / avg * Double(year) / Double(days)
    }

    /// RRSP room from your notice of assessment and TFSA room you entered, against this year's contributions.
    public func contributionRoom(year: Int) -> ContributionRoom {
        let est = taxEstimate(year: year)
        let ws = wealthsimple?.tax(year)
        let rrspRoom = payroll.flatMap { $0.rrspRoomYear == year ? $0.rrspRoom : nil }
        let tfsaRoom = wealthsimple.flatMap { $0.tfsaRoomYear == year ? $0.tfsaRoom : nil }
        return ContributionRoom(year: year, rrspRoom: rrspRoom, rrspUsed: est?.rrspDeduction ?? (ws?.rrspContributions ?? 0),
                                tfsaRoom: tfsaRoom, tfsaContributions: ws?.tfsaContributions ?? 0, tfsaWithdrawals: ws?.tfsaWithdrawals ?? 0)
    }

    /// Holdings across accounts, added up by security, biggest first.
    public func combinedHoldings() -> [(holding: WSHolding, accounts: [String])] {
        guard let link = wealthsimple else { return [] }
        var by: [String: (WSHolding, [String])] = [:]
        for h in link.holdings ?? [] {
            let name = link.accounts.first { $0.id == h.accountID }.map(linkedName) ?? h.accountID
            if var e = by[h.securityID] {
                e.0.quantity += h.quantity; e.0.value += h.value
                e.0.bookValue = e.0.bookValue.flatMap { a in h.bookValue.map { a + $0 } }
                e.1.append(name)
                by[h.securityID] = e
            } else {
                var c = h; c.accountID = "all"
                by[h.securityID] = (c, [name])
            }
        }
        return by.values.map { (holding: $0.0, accounts: $0.1.sorted()) }.sorted { $0.holding.value > $1.holding.value }
    }

    /// Managed portfolios, whose funds Wealthsimple doesn't list as holdings: each with the funds its dividends came from
    /// in the last year.
    public func managedPortfolios(today: Day) -> [(account: WSAccount, funds: [String])] {
        guard let link = wealthsimple else { return [] }
        let held = Set((link.holdings ?? []).map(\.accountID))
        return link.accounts.filter { w in
            (w.value ?? 0) > 0 && !held.contains(w.id) && (w.type.contains("MANAGED") || w.type.contains("PORTFOLIO"))
                && !w.type.contains("HISA") && !w.type.contains("CREDIT")
        }.map { w in
            let app = accounts.first { $0.wealthsimpleID == w.id }?.id
            let funds = Set(transactions.filter { $0.accountID == app && $0.date > today.adding(days: -365) }.compactMap { t -> String? in
                if case .dividend(let fund?)? = InvestmentActivity(payee: t.payee) { return fund }
                return nil
            })
            return (w, funds.sorted())
        }.sorted { ($0.account.value ?? 0) > ($1.account.value ?? 0) }
    }

    /// What Holdings is made of, by kind, the largest first (alike ones by name): holdings, cash not in a holding and
    /// managed portfolios. The parts add up to `holdingsTotal`.
    public func holdingsMix(today: Day) -> [(kind: String, value: Cents)] {
        var byKind: [String: Cents] = [:]
        for r in combinedHoldings() { byKind[r.holding.kind, default: 0] += r.holding.value }
        let cash = uninvestedCash(today: today)
        let managed = managedPortfolios(today: today).reduce(0) { $0 + ($1.account.value ?? 0) }
        if cash > 0 { byKind[WSHolding.cashKind, default: 0] += cash }
        if managed > 0 { byKind[WSHolding.managedKind, default: 0] += managed }
        return byKind.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { (kind: $0.key, value: $0.value) }
    }

    /// Cash not in any holding: savings and cash accounts, and what self-directed accounts haven't invested.
    public func uninvestedCash(today: Day) -> Cents {
        guard let link = wealthsimple else { return 0 }
        let held = Dictionary(grouping: link.holdings ?? [], by: \.accountID).mapValues { $0.reduce(0) { $0 + $1.value } }
        let managed = Set(managedPortfolios(today: today).map(\.account.id))
        return link.accounts.filter { $0.currency == "CAD" && !$0.type.contains("CREDIT") && !managed.contains($0.id) }
            .reduce(0) { $0 + max(0, ($1.value ?? 0) - (held[$1.id] ?? 0)) }
    }
}
