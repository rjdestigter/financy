import Foundation

// Wealthsimple sync: what the app keeps of your Wealthsimple accounts, and how their values and activity land in
// your data. Linked accounts take Wealthsimple's value as their balance, and their activity comes in as transactions
// (buying and selling inside an account is left out: it doesn't change what the account is worth). Across all your
// Wealthsimple accounts, RRSP contributions you make yourself and interest and dividends outside registered accounts
// feed the Pay screen's tax estimate.

/// A Wealthsimple account as last seen.
public struct WSAccount: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// The number shown in the Wealthsimple app, when it has one.
    public var number: String?
    /// e.g. "SELF_DIRECTED_RRSP", "MANAGED_TFSA", "CASH".
    public var type: String
    public var currency: String
    public var status: String
    /// What it's worth now (netLiquidationValue), in its currency.
    public var value: Cents?
    public var netDeposits: Cents?

    public init(id: String, name: String, number: String? = nil, type: String, currency: String = "CAD", status: String = "open",
                value: Cents? = nil, netDeposits: Cents? = nil) {
        self.id = id; self.name = name; self.number = number; self.type = type; self.currency = currency; self.status = status
        self.value = value; self.netDeposits = netDeposits
    }

    /// The type kept for an account whose listing names none.
    public static let unknownType = "UNKNOWN"

    public var isOpen: Bool { status.lowercased() == "open" }
    /// Kept in the list of accounts, given a balance and read for history and holdings: open, or worth something.
    public var isShown: Bool { isOpen || value != 0 }
    public var isRRSP: Bool { type.contains("RRSP") }
    public var isGroup: Bool { type.contains("GROUP") || id.hasPrefix("group-") }
    /// Interest and dividends here are taxed: not an RRSP, TFSA, FHSA, RRIF, LIRA, LIF or RESP.
    public var isTaxable: Bool {
        !["RRSP", "TFSA", "FHSA", "RRIF", "LIRA", "LIF", "RESP", "CREDIT_CARD", "LINE_OF_CREDIT"].contains { type.contains($0) }
    }
    public var registration: Registration? {
        let kinds: [(String, Registration)] = [("TFSA", .tfsa), ("RRSP", .rrsp), ("RRIF", .rrif), ("FHSA", .fhsa), ("LIRA", .lira), ("LIF", .lif)]
        return kinds.first { type.contains($0.0) }?.1
    }

    public static let typeNames: [String: String] = [
        "SELF_DIRECTED_RRSP": "RRSP: self-directed", "MANAGED_RRSP": "RRSP: managed",
        "SELF_DIRECTED_SPOUSAL_RRSP": "RRSP: self-directed spousal", "MANAGED_SPOUSAL_RRSP": "RRSP: managed spousal",
        "SELF_DIRECTED_TFSA": "TFSA: self-directed", "MANAGED_TFSA": "TFSA: managed",
        "SELF_DIRECTED_FHSA": "FHSA: self-directed", "MANAGED_FHSA": "FHSA: managed",
        "SELF_DIRECTED_NON_REGISTERED": "Non-registered: self-directed",
        "SELF_DIRECTED_JOINT_NON_REGISTERED": "Non-registered: self-directed, joint",
        "SELF_DIRECTED_NON_REGISTERED_MARGIN": "Non-registered: self-directed margin",
        "MANAGED_JOINT": "Non-registered: managed, joint", "MANAGED_NON_REGISTERED": "Non-registered: managed",
        "SELF_DIRECTED_CRYPTO": "Crypto", "SELF_DIRECTED_RRIF": "RRIF: self-directed", "CREDIT_CARD": "Credit card",
        "SELF_DIRECTED_LIRA": "LIRA: self-directed", "MANAGED_LIRA": "LIRA: managed", "CASH": "Cash",
        "PORTFOLIO_LINE_OF_CREDIT": "Portfolio line of credit", "MANAGED_PORTFOLIO_RRSP": "RRSP: managed portfolio",
        "HISA_TFSA": "TFSA: high-interest savings", "CUSTOM_PORTFOLIO_TFSA": "TFSA: custom portfolio",
        "MANAGED_PORTFOLIO_TFSA": "TFSA: managed portfolio", "HISA_RRSP": "RRSP: high-interest savings",
    ]

    /// Reads an account from FetchAllAccountFinancials.
    public init?(json a: WSJSON) {
        guard let id = a["id"] as? String else { return nil }
        let type = (a["unifiedAccountType"] as? String) ?? (a["type"] as? String) ?? Self.unknownType
        let custodian = (a["custodianAccounts"] as? [WSJSON] ?? []).first {
            ["WS", "TR"].contains($0["branch"] as? String ?? "") && ($0["status"] as? String) == "open"
        }
        var name = (a["nickname"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Self.typeNames[type] ?? type
        if type == "CASH", a["accountOwnerConfiguration"] as? String == "MULTI_OWNER" { name = "Cash: joint" }
        let combined = ((a["financials"] as? WSJSON)?["currentCombined"] as? WSJSON) ?? [:]
        self.init(id: id, name: name, number: custodian?["id"] as? String, type: type,
                  currency: (a["currency"] as? String) ?? "CAD", status: (a["status"] as? String) ?? "",
                  value: WSParse.money(combined["netLiquidationValue"]), netDeposits: WSParse.money(combined["netDeposits"]))
    }
}

/// One item of a Wealthsimple activity feed.
public struct WSActivity: Hashable, Sendable {
    public var id: String
    public var accountID: String
    public var type: String
    public var subType: String
    public var status: String
    /// Signed: money into the account is positive.
    public var amount: Cents
    public var currency: String
    public var date: Day
    public var description: String
    public var opposingAccountID: String?
    /// Who sent a pre-authorized deposit, e.g. an employer.
    public var originator: String?

    public init(id: String, accountID: String, type: String, subType: String = "", status: String = "settled", amount: Cents,
                currency: String = "CAD", date: Day, description: String = "", opposingAccountID: String? = nil, originator: String? = nil) {
        self.id = id; self.accountID = accountID; self.type = type; self.subType = subType; self.status = status
        self.amount = amount; self.currency = currency; self.date = date; self.opposingAccountID = opposingAccountID
        self.originator = originator
        self.description = description.isEmpty ? WSActivity.describe(type: type, subType: subType, symbol: nil, name: nil) : description
    }

    /// Reads an activity from FetchActivityFeedItems; nil for one that didn't go through.
    public init?(json a: WSJSON, accounts: [WSAccount] = []) {
        guard let id = (a["canonicalId"] as? String) ?? (a["externalCanonicalId"] as? String),
              let account = a["accountId"] as? String, let type = a["type"] as? String,
              let day = WSParse.day(a["occurredAt"]) else { return nil }
        let status = (a["status"] as? String ?? "").lowercased()
        if type == "LEGACY_TRANSFER" || ["rejected", "cancelled", "canceled", "expired"].contains(where: status.contains) { return nil }
        let sub = a["subType"] as? String ?? ""
        var cents = abs(WSParse.money(a["amount"]) ?? 0)
        let sign = (a["amountSign"] as? String ?? "").lowercased()
        if sign == "negative" || (sign.isEmpty && ["WITHDRAWAL", "FEE", "SPEND", "INTEREST_CHARGE", "NON_RESIDENT_TAX"].contains(type)) {
            cents = -cents
        }
        let opposing = a["opposingAccountId"] as? String
        let name: String? = [a["spendMerchant"], a["billPayCompanyName"], a["eTransferName"], a["counterPartyName"], a["p2pHandle"],
                             a["aftOriginatorName"], a["institutionName"]]
            .compactMap { $0 as? String }.first { !$0.isEmpty }
        var desc = WSActivity.describe(type: type, subType: sub, symbol: a["assetSymbol"] as? String, name: name)
        if ["INTERNAL_TRANSFER", "ASSET_MOVEMENT"].contains(type), let o = accounts.first(where: { $0.id == opposing }) {
            desc = "Transfer \(sub == "SOURCE" ? "to" : "from") Wealthsimple \(o.name)"
        }
        self.init(id: id, accountID: account, type: type, subType: sub, status: status, amount: cents,
                  currency: (a["currency"] as? String) ?? "CAD", date: day, description: desc, opposingAccountID: opposing,
                  originator: a["aftOriginatorName"] as? String)
    }

    /// A short description, after ws-api's formatters.
    static func describe(type: String, subType sub: String, symbol: String?, name: String?) -> String {
        let n = name.map { " \($0)" } ?? ""
        switch (type, sub) {
        case ("DEPOSIT", "E_TRANSFER"), ("DEPOSIT", "E_TRANSFER_FUNDING"): return "Interac e-Transfer from\(n)"
        case ("WITHDRAWAL", "E_TRANSFER"): return "Interac e-Transfer to\(n)"
        case ("DEPOSIT", "AFT"): return "Direct deposit from\(n)"
        case ("WITHDRAWAL", "AFT"): return "Pre-authorized debit to\(n)"
        case ("WITHDRAWAL", "BILL_PAY"): return "Bill payment\(n)"
        case ("DEPOSIT", "PAYMENT_CARD_TRANSACTION"): return "Deposit: debit card funding"
        case ("DEPOSIT", _) where sub.contains("EFT"): return "Deposit by bank transfer"
        case ("WITHDRAWAL", _) where sub.contains("EFT"): return "Withdrawal by bank transfer"
        case ("DEPOSIT", _): return "Deposit"
        case ("WITHDRAWAL", _): return "Withdrawal"
        case ("INTEREST", "FPL_INTEREST"): return InvestmentActivity.stockLending.payee
        case ("INTEREST", _): return InvestmentActivity.interest.payee
        case ("DIVIDEND", _): return InvestmentActivity.dividend(fund: symbol).payee
        case ("FEE", "MANAGEMENT_FEE"): return InvestmentActivity.managementFee.payee
        case ("FEE", _): return InvestmentActivity.otherFee.payee
        case ("REFUND", "TRANSFER_FEE_REFUND"): return InvestmentActivity.reimbursement(of: "account transfer fee").payee
        case ("REIMBURSEMENT", "CASHBACK"): return "Cash back"
        case ("REIMBURSEMENT", _), ("REFUND", _): return InvestmentActivity.reimbursement(of: nil).payee
        case ("SPEND", _), ("CREDIT_CARD", "PURCHASE"): return "Purchase\(n.isEmpty ? "" : ":\(n)")"
        case ("CREDIT_CARD", "REFUND"): return "Refund\(n.isEmpty ? "" : ":\(n)")"
        case ("CREDIT_CARD", "PAYMENT"), ("CREDIT_CARD_PAYMENT", _): return "Credit card payment"
        case ("P2P_PAYMENT", "SEND"): return "Sent to\(n)"
        case ("P2P_PAYMENT", _): return "Received from\(n)"
        case ("INSTITUTIONAL_TRANSFER_INTENT", "TRANSFER_OUT"): return "Transfer out to\(n)"
        case ("INSTITUTIONAL_TRANSFER_INTENT", _): return "Transfer in from\(n.isEmpty ? " another institution" : n)"
        case ("NON_RESIDENT_TAX", _): return InvestmentActivity.nonResidentTax.payee
        case ("INTEREST_CHARGE", _): return "Interest charge"
        case ("PROMOTION", _), ("REFERRAL", _): return "Bonus"
        default:
            return [type, sub].filter { !$0.isEmpty }.map { $0.replacingOccurrences(of: "_", with: " ").lowercased() }
                .joined(separator: ": ").capitalizedFirst
        }
    }

    /// How it lands in your data.
    public enum Use: Equatable, Sendable { case skip, transfer, investmentIncome, other }

    public var use: Use {
        if currency != "CAD" { return .skip }
        if ["authorized", "pending", "in_progress", "new", "submitted"].contains(where: status.contains) { return .skip }
        if type.hasSuffix("_BUY") || type.hasSuffix("_SELL") || type.contains("BUY_") || type.contains("SELL_")
            || ["FUNDS_CONVERSION", "CORPORATE_ACTION", "STOCK_DIVIDEND", "CRYPTO_STAKING_ACTION", "CRYPTO_TRANSFER",
                "OPTIONS_EXPIRY", "OPTIONS_ASSIGNMENT", "OPTIONS_EXERCISE"].contains(type) {
            return .skip
        }
        // A managed account investing money that already came in (or taking it out to send on): the transfer itself
        // is already there.
        if type.contains("REBALANC") || type.contains("FUNDING_INTENT") { return .skip }
        if amount == 0 { return .skip }
        // Group RRSP contributions come off your pay, which is already filed.
        if type.contains("GROUP_CONTRIBUTION") || type.contains("GROUP_RRSP") { return .transfer }
        if ["INTEREST", "DIVIDEND"].contains(type) { return .investmentIncome }
        if ["INTERNAL_TRANSFER", "ASSET_MOVEMENT", "LEGACY_INTERNAL_TRANSFER", "INSTITUTIONAL_TRANSFER_INTENT",
            "CREDIT_CARD_PAYMENT"].contains(type) || (type == "CREDIT_CARD" && subType == "PAYMENT") { return .transfer }
        if ["DEPOSIT", "WITHDRAWAL"].contains(type) && (subType.contains("EFT") || subType == "PAYMENT_CARD_TRANSACTION") { return .transfer }
        return .other
    }
}

/// What a Wealthsimple transaction paid or charged. Only the payee is saved, so these words are how it's known
/// later: changing one stops older transactions from being counted.
enum InvestmentActivity: Equatable, Sendable {
    /// From a fund or stock, when the activity named it.
    case dividend(fund: String?)
    case interest, stockLending
    case managementFee
    /// Any other fee, such as for moving an account to another institution.
    case otherFee
    /// Money paid back, or taken back again, with what for when the activity said.
    case reimbursement(of: String?)
    /// Tax held back on a dividend from outside Canada.
    case nonResidentTax

    /// The words it's saved under.
    var payee: String {
        switch self {
        case .dividend(let fund): "Dividend" + (fund.map { ": \($0)" } ?? "")
        case .interest: "Interest"
        case .stockLending: "Stock lending earnings"
        case .managementFee: "Management fee"
        case .otherFee: "Fee"
        case .reimbursement(let what): "Reimbursement" + (what.map { ": \($0)" } ?? "")
        case .nonResidentTax: "Non-resident tax"
        }
    }

    /// What a payee says was paid or charged. It goes by the words, whatever made them: a kind of activity with no
    /// words of its own is saved as its type (`WSActivity.describe`), and one starting "Dividend" or "Management fee"
    /// counts as these do. Nil for any other payee, and for one that's been renamed.
    init?(payee: String) {
        func after(_ start: String) -> String? { payee.hasPrefix(start) ? String(payee.dropFirst(start.count)) : nil }
        if payee.hasPrefix("Dividend") { self = .dividend(fund: after("Dividend: ")) }
        else if payee == "Interest" { self = .interest }
        else if payee == "Stock lending earnings" { self = .stockLending }
        else if payee.hasPrefix("Management fee") { self = .managementFee }
        else if payee == "Fee" { self = .otherFee }
        else if payee.hasPrefix("Reimbursement") { self = .reimbursement(of: after("Reimbursement: ")) }
        else if payee == "Non-resident tax" { self = .nonResidentTax }
        else { return nil }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

enum WSParse {
    /// Cents from a Money object ({amount, cents}), a decimal string or a number.
    static func money(_ v: Any?) -> Cents? {
        if let m = v as? WSJSON {
            if let c = m["cents"] as? Int { return Cents(c) }
            if let c = m["cents"] as? String, let i = Int(c) { return Cents(i) }
            return money(m["amount"])
        }
        if let s = v as? String, let d = Decimal(string: s.trimmingCharacters(in: .whitespaces)) {
            var x = d * 100, r = Decimal()
            NSDecimalRound(&r, &x, 0, .plain)
            return Cents(NSDecimalNumber(decimal: r).int64Value)
        }
        if let n = v as? NSNumber { return Cents((n.doubleValue * 100).rounded()) }
        return nil
    }

    /// The local day of a timestamp like "2026-11-30T23:15:00.000000+00:00".
    static func day(_ v: Any?) -> Day? {
        // The date part first, strictly: the formatter counts a day past a month's end on into the next.
        guard let s = v as? String, Day(iso: String(s.prefix(10))) != nil else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return Day.today(d) }
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return Day.today(d) }
        // Microseconds (six digits) aren't read by the formatter: drop the fraction.
        if let dot = s.firstIndex(of: "."), let tz = s[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }),
           let d = f.date(from: String(s[..<dot]) + String(s[tz...])) { return Day.today(d) }
        return Day(iso: String(s.prefix(10)))
    }
}

/// One year's figures for the tax estimate, from Wealthsimple activity.
public struct WSTaxYear: Codable, Hashable, Sendable {
    public var year: Int
    /// Deposits into your RRSPs, not counting ones made through payroll.
    public var rrspContributions: Cents
    /// Interest and dividends outside registered accounts.
    public var interest: Cents
    public var dividends: Cents
    /// Money put into TFSAs from outside them, and taken out.
    public var tfsaContributions: Cents? = nil
    public var tfsaWithdrawals: Cents? = nil
    public var income: Cents { interest + dividends }
    public init(year: Int, rrspContributions: Cents = 0, interest: Cents = 0, dividends: Cents = 0) {
        self.year = year; self.rrspContributions = rrspContributions; self.interest = interest; self.dividends = dividends
    }
}

/// What the app keeps about the Wealthsimple link (the session itself is in the Keychain).
/// A Wealthsimple account as a sync once listed it: only its id and type.
public struct WSSeenAccount: Codable, Hashable, Sendable {
    public var id: String
    public var type: String
    public init(id: String, type: String) { self.id = id; self.type = type }
}

public struct WealthsimpleLink: Codable, Hashable, Sendable {
    public var email: String?
    public var accounts: [WSAccount] = []
    /// Wealthsimple accounts whose deposits come through payroll (a group RRSP), so they aren't counted twice.
    public var throughPayroll: [String] = []
    /// Activity in linked accounts is brought in from this day on.
    public var importFrom: Day?
    public var lastSync: Date?
    public var lastResult: String?
    public var tax: [WSTaxYear] = []
    /// The hand-set other income was cleared once Wealthsimple started supplying it.
    public var clearedOtherIncome: Bool? = nil
    /// Each account's value and net deposits, week by week.
    public var history: [WSHistory]? = nil
    /// What each account holds, as of the last sync.
    public var holdings: [WSHolding]? = nil
    public var holdingsAsOf: Date? = nil
    /// TFSA room at the start of a year, from CRA My Account.
    public var tfsaRoom: Cents? = nil
    public var tfsaRoomYear: Int? = nil
    /// Every account a sync has listed, closed and empty ones too, by id and type: what a move from one was once
    /// Wealthsimple stops listing it. Never pruned; the app rebuilds it from the next sync if it's lost.
    public var seen: [WSSeenAccount]? = nil

    public init(email: String? = nil) { self.email = email }

    public func tax(_ year: Int) -> WSTaxYear? { tax.first { $0.year == year } }
}

/// What a sync reads from Wealthsimple: `WealthsimpleClient`, or a stand-in in the checks.
public protocol WealthsimpleReading: Sendable {
    func accounts() async throws -> [WSAccount]
    func activities(in accounts: [WSAccount], from: Day, through: Day) async throws -> [WSActivity]
    func history(of accountID: String, from: Day?) async throws -> [WSHistoryPoint]
    func holdings(in account: WSAccount) async throws -> [WSHolding]
}

extension WealthsimpleClient: WealthsimpleReading {}

public enum WealthsimpleSync {
    /// Last year's tax figures keep being worked out until the end of this month: April, when returns are due.
    public static let lastYearOpenThroughMonth = 4

    /// The day a sync reads activity from: January 1 of this year (of last year until `lastYearOpenThroughMonth`),
    /// or the "bring in activity from" day if that's earlier. So late December activity still reaches last year.
    public static func activityStart(importFrom: Day?, today: Day) -> Day {
        let year = Day(today.month <= lastYearOpenThroughMonth ? today.year - 1 : today.year, 1, 1)
        return min(year, importFrom ?? year)
    }

    /// Reads every account, closed ones too, then their activity from `activityStart`: an account emptied and closed
    /// partway through the year still has that year's deposits.
    public static func fetch(_ client: some WealthsimpleReading, link: WealthsimpleLink, today: Day) async throws
        -> (accounts: [WSAccount], activities: [WSActivity], from: Day, history: [WSHistory]?, holdings: [WSHolding]?) {
        let accounts = try await client.accounts()
        let wanted = accounts.filter(\.isShown)
        let from = activityStart(importFrom: link.importFrom, today: today)
        let activities = try await client.activities(in: accounts, from: from, through: today)
        // History and holdings are extras: if they fail, the rest of the sync still counts.
        let invested = wanted.filter { ($0.value ?? 0) != 0 && !$0.type.contains("CREDIT") && $0.currency == "CAD" }
        var history: [WSHistory]? = []
        for a in invested {
            let known = link.history?.first { $0.accountID == a.id }?.points.map(\.date).max()
            do { history?.append(WSHistory(accountID: a.id, points: try await client.history(of: a.id, from: known?.adding(days: -21)))) }
            catch { WealthsimpleLog.write("history for \(a.type): \(error.localizedDescription)"); history = nil; break }
        }
        var holdings: [WSHolding]? = []
        for a in invested {
            do { holdings? += try await client.holdings(in: a) }
            catch { WealthsimpleLog.write("holdings for \(a.type): \(error.localizedDescription)"); holdings = nil; break }
        }
        return (accounts, activities, from, history, holdings)
    }
}

extension AppData {
    /// Interest and dividends: an income category the app files them under.
    mutating func investmentIncomeCategory() -> UUID? {
        if let id = categoryID(role: .interest), category(id)?.isIncome == true { return id }
        if let c = categories.first(where: { $0.isIncome && $0.role == nil && ["Interest", "Interest & dividends", "Investment income"].contains($0.name) }),
           let i = categories.firstIndex(where: { $0.id == c.id }) {
            categories[i].role = .interest
            return c.id
        }
        guard let income = categories.first(where: { $0.isIncome && $0.parentID == nil }),
              let id = addCategory(name: "Interest & dividends", under: income.id),
              let i = categories.firstIndex(where: { $0.id == id }) else { return nil }
        categories[i].role = .interest
        return id
    }

    /// Whether deposits into this Wealthsimple account come through payroll.
    public func isThroughPayroll(_ a: WSAccount) -> Bool {
        if let l = wealthsimple, l.throughPayroll.contains(a.id) { return true }
        return false
    }

    /// The tax figures for each year that the activity covers in full (from its first of January). A move from an
    /// account not in `accounts` is told apart by its type in `seen`.
    public func wealthsimpleTax(_ activities: [WSActivity], accounts: [WSAccount], seen: [WSSeenAccount] = [],
                                from: Day, through: Day) -> [WSTaxYear] {
        let byID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let seenByID = Dictionary(seen.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        /// The account a move came from or went to: as listed when that names its type, otherwise as seen before.
        func other(_ a: WSActivity) -> WSAccount? {
            guard let id = a.opposingAccountID else { return nil }
            if let listed = byID[id], listed.type != WSAccount.unknownType { return listed }
            return seenByID[id].map { WSAccount(id: $0.id, name: "", type: $0.type, status: "closed", value: 0) } ?? byID[id]
        }
        let employer = payroll.map { Catalog.key($0.employer) } ?? ""
        var years: [Int: WSTaxYear] = [:]
        for y in (from.month == 1 && from.day == 1 ? from.year : from.year + 1)...max(from.year, through.year) {
            years[y] = WSTaxYear(year: y)
        }
        // Activity that's left out of the transactions is left out here too: still pending, in another currency, or
        // buying and selling inside an account.
        for a in activities where a.currency == "CAD" && a.use != .skip && years[a.date.year] != nil {
            guard let acct = byID[a.accountID] else { continue }
            // TFSA: money in from outside your TFSAs uses room; money out gives it back next year. Moves between TFSAs
            // and transfers from another institution's TFSA don't count.
            if acct.registration == .tfsa {
                let otherTFSA = other(a)?.registration == .tfsa
                let isMove = ["INTERNAL_TRANSFER", "ASSET_MOVEMENT"].contains(a.type)
                if (a.type == "DEPOSIT" || a.type == "P2P_PAYMENT" || (isMove && !otherTFSA)) && a.amount > 0 {
                    years[a.date.year]!.tfsaContributions = (years[a.date.year]!.tfsaContributions ?? 0) + a.amount
                }
                if (a.type == "WITHDRAWAL" || (isMove && !otherTFSA)) && a.amount < 0 {
                    years[a.date.year]!.tfsaWithdrawals = (years[a.date.year]!.tfsaWithdrawals ?? 0) - a.amount
                }
            }
            guard a.amount > 0 else { continue }
            if acct.isRRSP && !acct.isGroup && !isThroughPayroll(acct) {
                let fromPayroll = !employer.isEmpty && Catalog.key(a.originator ?? "").contains(employer)
                // A move from another RRSP, or a tax-free transfer from an FHSA, uses no RRSP room and isn't deducted.
                let from = other(a)
                let directTransfer = from?.isRRSP == true || from?.registration == .fhsa
                let isContribution = (a.type == "DEPOSIT" && !fromPayroll)
                    || (["INTERNAL_TRANSFER", "ASSET_MOVEMENT"].contains(a.type) && a.subType != "SOURCE" && !directTransfer)
                if isContribution { years[a.date.year]!.rrspContributions += a.amount }
            }
            if acct.isTaxable {
                if a.type == "INTEREST" { years[a.date.year]!.interest += a.amount }
                if a.type == "DIVIDEND" { years[a.date.year]!.dividends += a.amount }
            }
        }
        return years.values.sorted { $0.year < $1.year }
    }

    /// Links app accounts to Wealthsimple accounts by name when it's clear which is which.
    public mutating func suggestWealthsimpleLinks() {
        guard let ws = wealthsimple?.accounts else { return }
        let linked = Set(accounts.compactMap(\.wealthsimpleID))
        for w in ws where !linked.contains(w.id) {
            let k = Catalog.key(w.name)
            let cands = accounts.indices.filter { i in
                accounts[i].wealthsimpleID == nil && !accounts[i].kind.isAsset && Catalog.key(accounts[i].name) == k
            }
            if cands.count == 1 { accounts[cands[0]].wealthsimpleID = w.id }
        }
    }

    /// Brings a sync in: values become balances, linked activity becomes transactions, and the year's RRSP deposits and
    /// investment income go to the tax estimate. `ws` is every account listed: closed, empty ones (and ones kept
    /// earlier but no longer listed) only count toward the tax figures. Returns a one-line summary.
    @discardableResult
    public mutating func applyWealthsimple(accounts ws: [WSAccount], activities: [WSActivity], from: Day, today: Day,
                                           history: [WSHistory]? = nil, holdings: [WSHolding]? = nil,
                                           now: Date = Date()) -> String {
        var link = wealthsimple ?? WealthsimpleLink()
        let everyAccount = ws + link.accounts.filter { a in !ws.contains { $0.id == a.id } }
        let shown = ws.filter(\.isShown)
        link.accounts = shown
        // A type a sync names replaces one kept before, unless it's the stand-in for none.
        var seen = link.seen ?? []
        for a in everyAccount {
            if let i = seen.firstIndex(where: { $0.id == a.id }) {
                if a.type != WSAccount.unknownType { seen[i].type = a.type }
            } else {
                seen.append(WSSeenAccount(id: a.id, type: a.type))
            }
        }
        link.seen = seen
        // Weekly history: new points replace ones with the same date.
        for h in history ?? [] {
            var all = link.history ?? []
            if let i = all.firstIndex(where: { $0.accountID == h.accountID }) {
                let fresh = Set(h.points.map(\.date))
                all[i].points = (all[i].points.filter { !fresh.contains($0.date) } + h.points).sorted { $0.date < $1.date }
            } else {
                all.append(WSHistory(accountID: h.accountID, points: h.points.sorted { $0.date < $1.date }))
            }
            link.history = all
        }
        if let holdings { link.holdings = holdings; link.holdingsAsOf = now }
        // A group RRSP is through payroll unless you've said otherwise.
        let employer = payroll.map { Catalog.key($0.employer) } ?? ""
        for w in ws where w.isRRSP && (w.isGroup || (!employer.isEmpty && Catalog.key(w.name).contains(employer)))
            && !link.throughPayroll.contains(w.id) && link.lastSync == nil {
            link.throughPayroll.append(w.id)
        }
        if link.importFrom == nil { link.importFrom = today.firstOfMonth }
        wealthsimple = link
        if link.lastSync == nil { suggestWealthsimpleLinks() }

        // Transactions in linked accounts.
        let linked = Dictionary(accounts.compactMap { a in a.wealthsimpleID.map { ($0, a.id) } }, uniquingKeysWith: { a, _ in a })
        let existing = Set(transactions.compactMap(\.importHash))
        let incomeCat = activities.contains { linked[$0.accountID] != nil && $0.use == .investmentIncome } ? investmentIncomeCategory() : nil
        var rows: [ParsedRow] = []
        for (i, a) in activities.enumerated() {
            guard let acct = linked[a.accountID], a.date >= (link.importFrom ?? from), a.use != .skip,
                  !existing.contains("ext|ws:\(a.id)") else { continue }
            var r = ParsedRow(accountText: "Wealthsimple", date: a.date, description: a.description, amount: a.amount, index: i)
            r.accountID = acct
            r.externalID = "ws:\(a.id)"
            r.isTransfer = a.use == .transfer
            if a.use == .investmentIncome { r.categoryID = incomeCat }
            rows.append(r)
        }
        // What earlier syncs brought in that's now read differently: left out, or a transfer. Only entries you haven't filed.
        let byID = Dictionary(activities.map { ("ext|ws:\($0.id)", $0) }, uniquingKeysWith: { a, _ in a })
        transactions.removeAll { t in
            guard let h = t.importHash, let a = byID[h] else { return false }
            return a.use == .skip && t.categoryID == nil && t.ruleID == nil && !t.isSplit
        }
        for i in transactions.indices {
            guard let h = transactions[i].importHash, byID[h]?.use == .transfer, !transactions[i].isTransfer,
                  transactions[i].categoryID == nil else { continue }
            transactions[i].isTransfer = true
            transactions[i].needsReview = false
        }
        var added = 0, review = 0
        if !rows.isEmpty {
            let out = Importer.apply(rows, fileName: "Wealthsimple sync", to: &self, today: today)
            added = out.record.added; review = out.record.needsReview
        }

        // Balances: what Wealthsimple says each linked account is worth now.
        var updated = 0
        for i in accounts.indices {
            guard let id = accounts[i].wealthsimpleID, let w = shown.first(where: { $0.id == id }), let v = w.value, w.currency == "CAD" else { continue }
            // Wealthsimple's value is what the account is worth, so a card or line of credit that's owing is below
            // zero, as the app keeps it, and one in credit is above.
            accounts[i].balance = v
            accounts[i].balanceDate = today
            accounts[i].balanceSetAt = now
            updated += 1
        }

        // Tax figures.
        let years = wealthsimpleTax(activities, accounts: everyAccount, seen: seen, from: from, through: today)
        var cleared: Cents = 0
        if var l = wealthsimple {
            l.tax = l.tax.filter { t in !years.contains { $0.year == t.year } } + years
            l.tax.sort { $0.year < $1.year }
            // Other income typed in by hand was an estimate of this interest: Wealthsimple has it now.
            if l.clearedOtherIncome != true, let p = payroll, p.otherIncome > 0, (l.tax(today.year)?.income ?? 0) > 0 {
                cleared = p.otherIncome
                payroll!.otherIncome = 0
                l.clearedOtherIncome = true
            }
            l.lastSync = now
            var parts = ["Updated \(updated) balance\(updated == 1 ? "" : "s")",
                         "added \(added) transaction\(added == 1 ? "" : "s")" + (review > 0 ? " (\(review) to review)" : "")]
            if let t = l.tax(today.year) {
                parts.append("\(today.year): \(Money.format(t.rrspContributions)) to RRSPs, \(Money.format(t.income)) investment income")
            }
            if cleared > 0 { parts.append("cleared the \(Money.format(cleared)) of other income set by hand") }
            l.lastResult = parts.joined(separator: "; ") + "."
            wealthsimple = l
        }
        return wealthsimple?.lastResult ?? ""
    }
}
