import Foundation

// Money between accounts as scheduled transfers of yours, in place of rules that moved it for you. The forecast is
// literal: nothing moves unless it's scheduled. Where an account would go short, or cash would pile up in the everyday
// account, the stretch is flagged with a transfer drafted to fix it, which you can change like any other.

/// A stretch where an account goes below zero, or the everyday account holds far more than its cushion.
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
    /// The furthest below zero (or above the cushion) it gets, in today's dollars.
    public var most: Cents
    public var id: String { "\(kind)|\(accountID)|\(from)" }
    public init(kind: Kind, accountID: UUID, name: String, from: Day, to: Day, monthly: Cents, most: Cents) {
        self.kind = kind; self.accountID = accountID; self.name = name; self.from = from; self.to = to; self.monthly = monthly; self.most = most
    }
}

extension AppData {
    /// Whether moves between accounts are only the transfers you've scheduled.
    public var movesAreScheduled: Bool { retirement?.moves?.scheduled == true }

    /// Turns the plan's money rules into scheduled transfers: what the rules would have moved each year becomes a
    /// monthly transfer in today's dollars, rising with inflation, with years that move about the same joined into
    /// one. The forecast starts out close to what it was, and every move is yours to change. Returns what was done.
    @discardableResult
    public mutating func makeMovesScheduled(today: Day) -> [String] {
        guard let plan = resolvedRetirement, plan.oneForecast == true, let moves = plan.moves, moves.scheduled != true else { return [] }
        let p = ProjectionEngine.project(self, today: today, months: retirementProjectionMonths(plan, today: today), scenario: .expected)
        func factor(_ d: Day) -> Double { pow(1 + plan.inflation, max(0, Double(today.days(until: d)) / 365.25)) }
        var held: [String: Cents] = [:]
        for it in p.items where it.id.hasPrefix("retire|held|") { held[String(it.id.dropFirst("retire|held|".count))] = -it.amount }
        struct Pair: Hashable { var from: UUID; var to: UUID }
        var byYear: [Pair: [Int: Double]] = [:]
        for it in p.items where it.date >= today && it.isTransfer {
            // A RRIF's yearly minimum isn't one of the plan's moves: the forecast takes it either way.
            guard case .retirement = it.source, let to = it.toAccountID, !it.id.hasSuffix("|minimum") else { continue }
            var gross = -it.amount
            if it.id.hasPrefix("retire|draw|") { gross += held[String(it.id.dropFirst("retire|draw|".count))] ?? 0 }
            else if !it.id.hasPrefix("retire|away|") && !it.id.hasPrefix("retire|cover|") { continue }
            byYear[Pair(from: it.accountID, to: to), default: [:]][it.date.year, default: 0] += Double(gross) / factor(it.date)
        }
        // Put away and taken back in the same year: only the difference moves.
        for pair in Array(byYear.keys) {
            let back = Pair(from: pair.to, to: pair.from)
            guard pair.from.uuidString < pair.to.uuidString, let other = byYear[back] else { continue }
            for (y, v) in byYear[pair] ?? [:] {
                let both = min(v, other[y] ?? 0)
                if both > 0 { byYear[pair]?[y] = v - both; byYear[back]?[y] = (other[y] ?? 0) - both }
            }
        }
        let day = min(max(moves.day, 1), 28)
        var made: [RecurringRule] = []
        for (pair, years) in byYear.sorted(by: { ($0.key.from.uuidString, $0.key.to.uuidString) < ($1.key.from.uuidString, $1.key.to.uuidString) }) {
            guard let from = account(pair.from), let to = account(pair.to) else { continue }
            // Joined while each year is within a fifth or so of the stretch so far.
            var open: (first: Int, last: Int, total: Double, months: Int)?
            func close() {
                guard let s = open else { return }
                open = nil
                let monthly = Cents((s.total / Double(s.months) / 1_000).rounded()) * 1_000
                guard monthly >= 2_500 else { return }
                let start = s.first == today.year ? today : Day(s.first, 1, 1)
                var r = RecurringRule(name: "\(from.name) to \(to.name)", detail: "Was moved by your plan's money rules",
                                      direction: .transfer, amount: .fixed(monthly),
                                      schedule: Schedule(.monthly(.day(day)), start: start, end: .on(Day(s.last, 12, 31))),
                                      accountID: from.id, toAccountID: to.id, isEstimate: true)
                r.rises = AmountRise(from: today)
                made.append(r)
            }
            for y in years.keys.sorted() {
                let months = y == today.year ? max(1, 12 - today.month + (today.day <= day ? 1 : 0)) : 12
                let v = years[y] ?? 0, m = v / Double(months)
                if let s = open, y == s.last + 1, m > 0 {
                    let avg = s.total / Double(s.months)
                    if m >= avg * 0.8 && m <= avg * 1.25 { open = (s.first, y, s.total + v, s.months + months); continue }
                }
                close()
                if m > 0 { open = (y, y, v, months) }
            }
            close()
        }
        rules += made
        retirement?.moves?.scheduled = true
        // Even monthly amounts can't follow every lumpy month, so a few stretches come out short. They're tidied the
        // way the rules would have: a transfer out of an account that's run dry stops there, starting again once
        // there's money in it (a home sale's, say), and the everyday account is covered from the next account that
        // has the money.
        let before = Set(rules.map(\.id)).subtracting(made.map(\.id))
        for _ in 0..<40 {
            guard let now = resolvedRetirement else { break }
            let q = ProjectionEngine.project(self, today: today, months: retirementProjectionMonths(now, today: today), scenario: .expected)
            guard let g = planGaps(now, today: today, projection: q).first(where: { $0.kind == .short }) else { break }
            if g.accountID == everydayAccount(now)?.id {
                let choices = gapAccounts(g, plan: now)
                // The first account that can afford it over those months; failing that, the one with the most.
                let months = max(1, (g.to.year - g.from.year) * 12 + g.to.month - g.from.month + 1)
                let cost = Cents(Double(g.monthly) * Double(months) * factor(g.to))
                func left(_ a: Account) -> Cents { min(q.balance(a.id, on: g.from) ?? 0, q.balance(a.id, on: g.to) ?? 0) }
                guard let from = choices.first(where: { left($0) >= cost }) ?? choices.max(by: { left($0) < left($1) }), left(from) > 0 else { break }
                var r = draftTransfer(for: g, other: from, today: today)
                r.detail = "Was moved by your plan's money rules"
                rules.append(r)
            } else {
                let cut = g.from.firstOfMonth.adding(days: -1)
                var changed = false
                for i in rules.indices.reversed() where !before.contains(rules[i].id) && rules[i].accountID == g.accountID {
                    guard case .on(let e) = rules[i].schedule.end, e >= g.from else { continue }
                    // Short only for a while: the rest of it starts again once the stretch is over.
                    if e > g.to {
                        var rest = rules[i]
                        rest.id = UUID()
                        rest.schedule.start = max(g.to.adding(days: 1), rest.schedule.start)
                        rules.append(rest)
                    }
                    if cut < rules[i].schedule.start { rules.remove(at: i) } else { rules[i].schedule.end = .on(cut) }
                    changed = true
                }
                if !changed { break }
            }
        }
        made = rules.filter { !before.contains($0.id) }
        var notes = ["Money no longer moves between your accounts by rule. Every move is a scheduled transfer you can change, on Scheduled or by dragging its bar here."]
        if made.isEmpty {
            notes.append("Your rules weren't moving anything, so no transfers were added.")
        } else {
            let pairs = Set(made.map(\.name)).sorted()
            notes.append("What the rules were doing is now \(made.count) scheduled transfer\(made.count == 1 ? "" : "s"): \(pairs.joined(separator: "; ")). "
                         + "Each is a monthly amount in today's dollars, so months won't match the old forecast to the dollar.")
        }
        notes.append("Where an account would go short, or cash would pile up, it's flagged here with a transfer drafted for you.")
        let all = (retirement?.oneForecastNotes ?? []) + notes
        retirement?.oneForecastNotes = all
        return notes
    }

    /// Where the forecast needs a transfer you haven't scheduled: accounts that go below zero, and the everyday account
    /// holding far more than its cushion for half a year or more.
    public func planGaps(_ plan: RetirementPlan, today: Day, projection p: Projection) -> [PlanGap] {
        guard plan.moves?.scheduled == true else { return [] }
        let end = min(plan.birthday(max(plan.lifeExpectancy, plan.age(on: today)) + 1), p.through)
        func factor(_ d: Day) -> Double { pow(1 + plan.inflation, max(0, Double(today.days(until: d)) / 365.25)) }
        let everyday = everydayAccount(plan)?.id
        let cushion = Double(plan.moves?.cushion ?? 0)
        var out: [PlanGap] = []
        for a in accounts where [.chequing, .savings, .cash, .investment].contains(a.kind) {
            guard let pts = p.daily[a.id], !pts.isEmpty else { continue }
            // The lowest each month gets, in today's dollars.
            var months: [(first: Day, low: Double)] = []
            for pt in pts where pt.day >= today && pt.day < end {
                let v = Double(pt.balance) / factor(pt.day)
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
            // Piling up, in the everyday account only: above twice the cushion and $10,000 for six months or more.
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
                              detail: short ? "Covers a short stretch in your plan" : "Puts away cash that was piling up",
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

    /// Transfers the app made (converted from the old rules, drafted for a gap, or suggested), as opposed to yours.
    public func isAppMadeTransfer(_ r: RecurringRule) -> Bool {
        r.direction == .transfer && (r.asNeeded == true || r.detail == "Was moved by your plan's money rules"
                                     || r.detail == "Covers a short stretch in your plan" || r.detail == "Puts away cash that was piling up"
                                     || r.detail == AppData.playedDetail)
    }

    /// A transfer with no set amount between the everyday account and another.
    public func asNeededTransfer(from: Account, to: Account, start: Day, end: Day?) -> RecurringRule {
        var r = RecurringRule(name: "\(from.name) to \(to.name)", detail: "As needed", direction: .transfer, amount: .fixed(0),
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
        guard let plan = resolvedRetirement, plan.moves?.scheduled == true, let everyday = everydayAccount(plan) else { return 0 }
        let mine = rules.filter { !isAppMadeTransfer($0) }
        rules = mine
        let end = plan.birthday(max(plan.lifeExpectancy, plan.age(on: today)) + 1)
        if let extra = extraAccount(plan) ?? extraChoices(plan).first {
            rules.append(asNeededTransfer(from: everyday, to: extra, start: today, end: nil))
        }
        var open: UUID?, tried: Set<UUID> = [], at: Day?
        for _ in 0..<24 {
            guard let now = resolvedRetirement else { break }
            let p = ProjectionEngine.project(self, today: today, months: retirementProjectionMonths(now, today: today), scenario: .expected)
            guard let short = p.daily[everyday.id]?.first(where: { $0.day >= today && $0.day < end && $0.balance < 0 })?.day else { break }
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
