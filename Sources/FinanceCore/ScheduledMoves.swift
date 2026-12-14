import Foundation

// Money between accounts as scheduled transfers of yours. The forecast is literal: nothing moves unless it's scheduled.
// Where an account would go short, or cash would pile up in the everyday account, the stretch is flagged with a transfer
// drafted to fix it, which you can change like any other.

/// A stretch where an account goes below zero, or the everyday account holds far more than the comfortable amount.
public struct PlanGap: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case short, piling }
    public var kind: Kind
    public var accountID: UUID
    public var name: String
    /// The first month of it, and the month it's deepest (or highest): a transfer over these months fixes it.
    public var from: Day
    public var to: Day
    /// A month, in today's dollars, that covers it.
    public var monthly: Cents
    /// The furthest below zero (or above the comfortable amount) it gets, in today's dollars.
    public var most: Cents
    public var id: String { "\(kind)|\(accountID)|\(from)" }
    public init(kind: Kind, accountID: UUID, name: String, from: Day, to: Day, monthly: Cents, most: Cents) {
        self.kind = kind; self.accountID = accountID; self.name = name; self.from = from; self.to = to; self.monthly = monthly; self.most = most
    }
}

extension AppData {
    /// Where the forecast needs a transfer you haven't scheduled: accounts that go below zero, and the everyday account
    /// holding far more than the comfortable amount for half a year or more.
    public func planGaps(_ plan: RetirementPlan, today: Day, projection p: Projection) -> [PlanGap] {
        let end = min(plan.endDay(today: today), p.through)
        let everyday = everydayAccount(plan)?.id
        let cushion = Double(plan.moves?.cushion ?? 0)
        var out: [PlanGap] = []
        for a in accounts where [.chequing, .savings, .cash, .investment].contains(a.kind) {
            guard let pts = p.daily[a.id], !pts.isEmpty else { continue }
            // The lowest each month gets, in today's dollars.
            var months: [(first: Day, low: Double)] = []
            for pt in pts where pt.day >= today && pt.day < end {
                let v = Double(pt.balance) / plan.inflationFactor(from: today, to: pt.day)
                if let l = months.last, l.first.year == pt.day.year, l.first.month == pt.day.month { months[months.count - 1].low = min(l.low, v) }
                else { months.append((pt.day.firstOfMonth, v)) }
            }
            // Short: from the first month below zero to the month it's deepest.
            var i = 0
            while i < months.count {
                guard months[i].low < 0 else { i += 1; continue }
                var j = i, deep = i
                while j < months.count && months[j].low < 0 { if months[j].low < months[deep].low { deep = j }; j += 1 }
                // The most a month needs when the shortfall up to it is spread evenly from the first short month.
                var need = 0.0
                for k in i...deep {
                    let spread: Double = -months[k].low / Double(k - i + 1)
                    need = max(need, spread)
                }
                if -months[deep].low >= 10_000 {
                    out.append(PlanGap(kind: .short, accountID: a.id, name: a.name, from: max(months[i].first, today),
                                       to: months[deep].first.adding(months: 1).adding(days: -1),
                                       monthly: Cents((need / 5_000).rounded(.up)) * 5_000, most: Cents(-months[deep].low)))
                }
                i = j
            }
            // Piling up, in the everyday account only: above twice the comfortable amount and $10,000 for six months or more.
            guard a.id == everyday else { continue }
            let high = cushion * 2 + 1_000_000
            i = 0
            while i < months.count {
                guard months[i].low > high else { i += 1; continue }
                var j = i, peak = i
                while j < months.count && months[j].low > high { if months[j].low > months[peak].low { peak = j }; j += 1 }
                let n = max(1, peak - i + 1)
                let monthly = Cents(((months[peak].low - cushion) / Double(n) / 5_000).rounded(.down)) * 5_000
                if j - i >= 6 && monthly >= 10_000 {
                    out.append(PlanGap(kind: .piling, accountID: a.id, name: a.name, from: max(months[i].first, today),
                                       to: months[peak].first.adding(months: 1).adding(days: -1), monthly: monthly,
                                       most: Cents(months[peak].low - cushion)))
                }
                i = j
            }
        }
        return out.sorted { ($0.from, $0.name) < ($1.from, $1.name) }
    }

    /// The accounts a gap's transfer can come from (short) or go to (piling up), likeliest first.
    public func gapAccounts(_ gap: PlanGap, plan: RetirementPlan) -> [Account] {
        switch gap.kind {
        case .short:
            return moveCandidates(plan).filter { $0.id != gap.accountID }
                + (gap.accountID == everydayAccount(plan)?.id ? [] : [everydayAccount(plan)].compactMap { $0 })
        case .piling:
            let first = extraAccount(plan)
            return ([first].compactMap { $0 } + accounts.filter { [.savings, .investment].contains($0.kind) && $0.id != first?.id })
                .filter { $0.id != gap.accountID }
        }
    }

    /// A monthly transfer over a gap's months that covers it: from `other` into the short account, or out of the
    /// everyday account into `other`. From an RRSP it's more than the gap, for the tax held back.
    public func draftTransfer(for gap: PlanGap, other: Account, today: Day) -> RecurringRule {
        let short = gap.kind == .short
        let amount = short && other.taxedWithdrawals ? Cents((Double(RetirementDrawdown.grossFor(net: gap.monthly)) / 5_000).rounded(.up)) * 5_000 : gap.monthly
        let from = short ? other.id : gap.accountID, to = short ? gap.accountID : other.id
        let start = short ? gap.from : max(gap.from, today)
        var r = RecurringRule(name: "\(account(from)?.name ?? "Account") to \(account(to)?.name ?? "account")",
                              detail: short ? AppData.shortStretchDetail : AppData.pilingUpDetail,
                              direction: .transfer, amount: .fixed(amount),
                              schedule: Schedule(.monthly(.day(1)), start: start, end: .on(gap.to)),
                              accountID: from, toAccountID: to, isEstimate: true)
        r.rises = AmountRise(from: today)
        // Into or out of the everyday account it moves what's needed, so covering one stretch can't open another.
        if let plan = resolvedRetirement, let everyday = everydayAccount(plan)?.id, from == everyday || to == everyday {
            r.asNeeded = true
            r.amount = .fixed(0)
            r.rises = nil
        }
        return r
    }

    /// The note on a transfer the app makes to move what's needed.
    public static let asNeededDetail = "As needed"
    /// The notes on a transfer the app drafts for a stretch that goes short, or where cash piles up.
    public static let shortStretchDetail = "Covers a short stretch in your plan"
    public static let pilingUpDetail = "Puts away cash that was piling up"
    /// The note on a transfer an earlier version made from a plan's money rules.
    public static let moneyRulesDetail = "Was moved by your plan's money rules"
    /// Every note the app gives the transfers it makes. A transfer with another note is yours, whatever it moves.
    public static var appMadeDetails: Set<String> { [asNeededDetail, shortStretchDetail, pilingUpDetail, moneyRulesDetail, playedDetail] }

    /// Transfers the app made (converted from the old rules by an earlier version, drafted for a gap, or suggested), as
    /// opposed to yours: told by their note, so one you made as needed, or whose note you changed, is yours.
    public func isAppMadeTransfer(_ r: RecurringRule) -> Bool {
        r.direction == .transfer && AppData.appMadeDetails.contains(r.detail)
    }

    /// A transfer with no set amount between the everyday account and another.
    public func asNeededTransfer(from: Account, to: Account, start: Day, end: Day?) -> RecurringRule {
        var r = RecurringRule(name: "\(from.name) to \(to.name)", detail: AppData.asNeededDetail, direction: .transfer, amount: .fixed(0),
                              schedule: Schedule(.monthly(.day(1)), start: start, end: end.map { .on($0) } ?? .never),
                              accountID: from.id, toAccountID: to.id, isEstimate: true)
        r.asNeeded = true
        return r
    }

    /// Replaces the transfers the app made with a short set of as-needed ones: extra goes to one account for life,
    /// and the everyday account is topped up from one account at a time, each until it runs dry, in the usual order
    /// (savings, investments outside a plan, RRSPs, then TFSAs). Transfers you set up yourself are left alone.
    /// Returns how many as-needed transfers there are afterwards.
    @discardableResult
    public mutating func suggestTransfers(today: Day) -> Int {
        guard let plan = resolvedRetirement, let everyday = everydayAccount(plan) else { return 0 }
        // Through deleteRules, so payments tied to them are let go too.
        deleteRules(Set(rules.filter { isAppMadeTransfer($0) }.map(\.id)))
        let end = plan.endDay(today: today)
        if let extra = extraAccount(plan) ?? extraChoices(plan).first {
            rules.append(asNeededTransfer(from: everyday, to: extra, start: today, end: nil))
        }
        var open: UUID?, tried: Set<UUID> = [], at: Day?
        for _ in 0..<24 {
            guard let now = resolvedRetirement else { break }
            let p = ProjectionEngine.project(self, today: today, months: retirementProjectionMonths(now, today: today), scenario: .expected)
            guard let short = firstShort(p, everyday: everyday.id, from: today, end: end) else { break }
            let cut = max(short.firstOfMonth, today)
            if at != cut { tried = []; at = cut }
            // The account that was covering it has run dry: it stops here, or goes if it never gave anything.
            if let id = open, let i = rules.firstIndex(where: { $0.id == id }) {
                if rules[i].schedule.start >= cut { rules.remove(at: i) } else { rules[i].schedule.end = .on(cut.adding(days: -1)) }
            }
            guard let next = moveCandidates(now).first(where: { !tried.contains($0.id) && (p.balance($0.id, on: short) ?? 0) > 10_000 }) else { break }
            tried.insert(next.id)
            let r = asNeededTransfer(from: next, to: everyday, start: cut, end: nil)
            rules.append(r)
            open = r.id
        }
        return rules.filter { $0.asNeeded == true }.count
    }
}
