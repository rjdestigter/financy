import Foundation

// Playing the plan: the forecast runs forward and stops at the first moment money has to move between accounts
// that no transfer covers. Each stop is one question with a few answers, and each answer becomes one scheduled
// transfer. Questions only ever come in time order, so an answer can't open a gap before it.

/// The next moment in the plan that needs a transfer.
public struct PlayQuestion: Hashable, Sendable {
    public enum Kind: Sendable {
        /// The everyday account goes below zero.
        case short
        /// Cash piles up in the everyday account.
        case extra
        /// One large amount lands in the everyday account (a home sale, say). Answered like extra: from that month
        /// on, what's above the comfortable amount goes to the account picked.
        case lump
    }
    public var kind: Kind
    /// When the transfer that answers it starts.
    public var date: Day
    /// Short and extra: about what it is a month, in today's dollars. A lump: its size, in today's dollars.
    public var monthly: Cents
    /// A lump: its size on the day.
    public var amount: Cents = 0
    /// Short: the account that was topping the everyday account up and has run dry.
    public var emptied: UUID?
    /// Short: an income that stopped just before.
    public var endedIncome: String?
    /// The accounts that can answer it.
    public var accounts: [UUID]
}

/// What answering a question with one account would do.
public struct PlayOption: Identifiable, Sendable {
    public var account: Account
    public var id: UUID { account.id }
    /// What's in the account when the question comes up, in today's dollars.
    public var holds: Cents
    /// Short: when the everyday account next goes below zero with this answer; nil when it never does.
    public var lastsUntil: Day?
    /// Short: what the first top-up takes from the account, and how much of that is tax held back, in today's
    /// dollars. It's the large one: it also brings the everyday account back up to the comfortable amount.
    public var first: Cents = 0
    public var firstHeld: Cents = 0
    /// Short: what the transfer takes a month over the rest of its first year (every month counted, or as many as
    /// the account lasts), and how much of that is tax held back, in today's dollars.
    public var monthly: Cents = 0
    public var held: Cents = 0
    /// Extra and lump: what the account holds at `laterDate` with this answer, in today's dollars.
    public var later: Cents = 0
    public var laterDate: Day?
    /// The forecast with this answer.
    public var projection: Projection
}

extension AppData {
    public static let playedDetail = "From playing your plan"

    public func playEnd(_ plan: RetirementPlan, today: Day) -> Day { plan.birthday(max(plan.lifeExpectancy, plan.age(on: today)) + 1) }

    public func playProjection(today: Day, scenario: RateScenario = .expected) -> Projection? {
        guard let plan = resolvedRetirement else { return nil }
        return ProjectionEngine.project(self, today: today, months: retirementProjectionMonths(plan, today: today), scenario: scenario)
    }

    /// The first day the everyday account is below zero, from a day on.
    public func firstShort(_ p: Projection, everyday: UUID, from: Day, end: Day) -> Day? {
        p.daily[everyday]?.first { $0.day >= from && $0.day < end && $0.balance < 0 }?.day
    }

    /// The earliest moment that needs a transfer nothing covers yet; nil once the plan plays through.
    public func nextPlayQuestion(today: Day, projection p: Projection) -> PlayQuestion? {
        guard let plan = resolvedRetirement, plan.moves?.scheduled == true, let everyday = everydayAccount(plan) else { return nil }
        let end = min(playEnd(plan, today: today), p.through)
        func factor(_ d: Day) -> Double { pow(1 + plan.inflation, max(0, Double(today.days(until: d)) / 365.25)) }
        var found: [PlayQuestion] = []
        /// Accounts a whole-balance transfer has emptied by a day: they're closed, so they're not offered again.
        func closed(by day: Day) -> Set<UUID> {
            Set(rules.filter { $0.isActive && $0.wholeBalance == true && $0.schedule.start <= day }.map(\.accountID))
        }

        // Short: the everyday account goes below zero and another account still has money.
        if let day = firstShort(p, everyday: everyday.id, from: today, end: end) {
            let cut = max(day.firstOfMonth, today)
            let gone = closed(by: day)
            let sources = moveCandidates(plan).filter { (p.balance($0.id, on: day) ?? 0) > 10_000 && !gone.contains($0.id) }
            if !sources.isEmpty {
                // About what a month it falls behind by over the next year.
                let ahead = min(day.adding(months: 12), end.adding(days: -1))
                let months = max(1.0, Double(day.days(until: ahead)) / 30.4)
                let behind = Double(-(p.balance(everyday.id, on: ahead) ?? 0)) / factor(ahead) / months
                let emptied = rules.filter { $0.isActive && $0.asNeeded == true && $0.toAccountID == everyday.id && $0.schedule.start <= day
                    && (p.balance($0.accountID, on: day) ?? 0) <= 10_000 }.max { $0.schedule.start < $1.schedule.start }?.accountID
                let ended = rules.first { r in
                    guard r.isActive, r.direction == .income, case .on(let e) = r.schedule.end else { return false }
                    return e <= day && e.days(until: day) <= 62
                }?.name
                found.append(PlayQuestion(kind: .short, date: cut, monthly: Cents((max(behind, 0) / 5_000).rounded()) * 5_000,
                                          emptied: emptied, endedIncome: emptied == nil ? ended : nil, accounts: sources.map(\.id)))
            }
        }
        // Extra piling up, with nothing taking it away.
        if let gap = planGaps(plan, today: today, projection: p).first(where: { $0.kind == .piling && $0.accountID == everyday.id }) {
            let from = max(gap.from.firstOfMonth, today), gone = closed(by: from)
            found.append(PlayQuestion(kind: .extra, date: from, monthly: gap.monthly,
                                      accounts: gapAccounts(gap, plan: plan).map(\.id).filter { !gone.contains($0) }))
        }
        // A lump: one month's sweep of extra that's far larger than usual, after the transfer's first month.
        let sweeps = Dictionary(rules.filter { $0.isActive && $0.asNeeded == true && $0.accountID == everyday.id }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if !sweeps.isEmpty {
            let floor = max(2_500_000.0, Double(plan.moves?.cushion ?? 0) * 3)
            var seen: Set<UUID> = []
            for it in p.items.sorted(by: { $0.date < $1.date }) where it.isTransfer && it.date >= today && it.date < end {
                guard case .rule(let id) = it.source, sweeps[id] != nil else { continue }
                guard seen.contains(id) else { seen.insert(id); continue }
                let size = Double(abs(it.amount)) / factor(it.date)
                guard size >= floor else { continue }
                let first = extraAccount(plan)
                let to = ([first].compactMap { $0 } + accounts.filter { [.savings, .investment].contains($0.kind) && $0.id != first?.id && $0.id != everyday.id })
                let gone = closed(by: it.date)
                found.append(PlayQuestion(kind: .lump, date: max(it.nominal, today), monthly: Cents(size), amount: abs(it.amount),
                                          accounts: to.map(\.id).filter { !gone.contains($0) }))
                break
            }
        }
        return found.min { ($0.date, $0.kind == .short ? 0 : 1) < ($1.date, $1.kind == .short ? 0 : 1) }
    }

    /// Answers a question with an account: one transfer, added to your scheduled items. Returns it.
    @discardableResult
    public mutating func answerPlay(_ q: PlayQuestion, with account: Account, today: Day) -> RecurringRule? {
        guard let plan = resolvedRetirement, let everyday = everydayAccount(plan), account.id != everyday.id else { return nil }
        /// The as-needed transfers this one takes over from stop the day before; any that start later go. One that
        /// starts the same day was an answer that ran dry at once: it keeps its one month, so what it had is used.
        /// Each end it changes is kept on the answer, so changing the answer can put it back.
        var tookOver: [TakenOver] = []
        func handOver(_ taken: (RecurringRule) -> Bool) {
            takeAway(Set(rules.filter { $0.asNeeded == true && taken($0) && $0.schedule.start > q.date }.map(\.id)))
            for i in rules.indices where rules[i].asNeeded == true && taken(rules[i]) {
                if case .on(let e) = rules[i].schedule.end, e < q.date { continue }
                let same = rules[i].schedule.start == q.date
                tookOver.append(TakenOver(id: rules[i].id, end: rules[i].schedule.end))
                rules[i].schedule.end = .on(same ? q.date.adding(months: 1).adding(days: -1) : q.date.adding(days: -1))
            }
        }
        var r: RecurringRule
        switch q.kind {
        case .short:
            handOver { $0.toAccountID == everyday.id }
            r = asNeededTransfer(from: account, to: everyday, start: q.date, end: nil)
        case .extra, .lump:
            // A lump is extra like any other: from its month on, what's above the comfortable amount goes here.
            handOver { $0.accountID == everyday.id }
            r = asNeededTransfer(from: everyday, to: account, start: q.date, end: nil)
        }
        r.detail = AppData.playedDetail
        if !tookOver.isEmpty { r.tookOver = tookOver }
        rules.append(r)
        return r
    }

    /// Each answer to a question, with what it would do.
    public func playOptions(_ q: PlayQuestion, today: Day, projection p: Projection, scenario: RateScenario = .expected) -> [PlayOption] {
        guard let plan = resolvedRetirement, let everyday = everydayAccount(plan) else { return [] }
        let end = playEnd(plan, today: today)
        func factor(_ d: Day) -> Double { pow(1 + plan.inflation, max(0, Double(today.days(until: d)) / 365.25)) }
        return q.accounts.compactMap { id -> PlayOption? in
            guard let a = account(id) else { return nil }
            var copy = self
            guard let rule = copy.answerPlay(q, with: a, today: today), let after = copy.playProjection(today: today, scenario: scenario) else { return nil }
            var o = PlayOption(account: a, holds: Cents(Double(p.balance(id, on: q.date) ?? 0) / factor(q.date)), projection: after)
            switch q.kind {
            case .short:
                o.lastsUntil = copy.firstShort(after, everyday: everyday.id, from: q.date, end: min(end, after.through))
                // The first month apart from the rest: it's the one that refills the everyday account.
                let second = q.date.adding(months: 1), year = q.date.adding(months: 12)
                var moved = [0.0, 0.0], held = [0.0, 0.0], last = second
                for it in after.items where it.date >= q.date && it.date < year {
                    let k = it.date < second ? 0 : 1
                    if case .rule(let rid) = it.source, rid == rule.id { moved[k] += Double(-it.amount) / factor(it.date); last = max(last, it.date) }
                    else if it.id.hasPrefix("retire|held|\(rule.id)") { held[k] += Double(-it.amount) / factor(it.date) }
                }
                o.first = Cents(moved[0] + held[0])
                o.firstHeld = Cents(held[0])
                // Every month of the rest of the year counts, or up to the last it gave anything when it runs dry.
                let dry = o.lastsUntil.map { $0 < year } ?? false
                let n = dry ? Double(max(1, (last.year - second.year) * 12 + last.month - second.month + 1)) : 11
                o.monthly = Cents((moved[1] + held[1]) / n)
                o.held = Cents(held[1] / n)
            case .extra, .lump:
                // Ten years on for monthly extra; a year on for a lump.
                let at = min(q.date.adding(months: q.kind == .extra ? 120 : 12), end.adding(days: -1), after.through)
                o.laterDate = at
                o.later = Cents(Double(after.balance(id, on: at) ?? 0) / factor(at))
            }
            return o
        }
    }

    /// Answers every question that's left by a plain rule: when short, the account with the most in it; extra and
    /// lumps go to the first account offered. Returns how many it answered.
    @discardableResult
    public mutating func answerRestOfPlay(today: Day) -> Int {
        var n = 0, last: PlayQuestion?
        for _ in 0..<40 {
            guard let p = playProjection(today: today), let q = nextPlayQuestion(today: today, projection: p) else { break }
            // The same question again means the answer didn't take: stop, and leave it to you.
            if let l = last, l == q { break }
            last = q
            let pick = q.kind == .short
                ? q.accounts.compactMap(account).max { (p.balance($0.id, on: q.date) ?? 0) < (p.balance($1.id, on: q.date) ?? 0) }
                : q.accounts.first.flatMap(account)
            guard let a = pick, answerPlay(q, with: a, today: today) != nil else { break }
            n += 1
        }
        return n
    }

    /// Takes away every transfer the app made, so the plan plays from the start. Yours stay.
    public mutating func startPlayOver() {
        let made = Set(rules.filter { isAppMadeTransfer($0) }.map(\.id))
        rules.removeAll { made.contains($0.id) }
    }

    /// Takes away one played transfer and every app-made one that starts after it, so its question comes up again.
    /// The transfers they took over from get back the ends they had.
    public mutating func replay(from rule: RecurringRule) {
        let start = rule.schedule.start
        let at = rules.firstIndex { $0.id == rule.id } ?? rules.endIndex
        // One on the same day that this answer took over from came before it, and stays.
        let kept = Set(((at < rules.endIndex ? rules[at] : rule).tookOver ?? []).map(\.id))
        let gone = rules.indices.filter { i in
            i == at || (isAppMadeTransfer(rules[i]) && !kept.contains(rules[i].id)
                        && (rules[i].schedule.start > start || (rules[i].schedule.start == start && i > at)))
        }
        takeAway(Set(gone.map { rules[$0].id }))
    }

    /// Removes transfers, and gives the ones they took over from back the ends they had, newest answer first.
    private mutating func takeAway(_ gone: Set<UUID>) {
        for t in rules.filter({ gone.contains($0.id) }).reversed().flatMap({ $0.tookOver ?? [] }) {
            if let i = rules.firstIndex(where: { $0.id == t.id }) { rules[i].schedule.end = t.end }
        }
        rules.removeAll { gone.contains($0.id) }
    }

    /// A one-time transfer between two accounts: a set amount in today's dollars, or everything that's in the account.
    public func lumpTransfer(from: Account, to: Account, on day: Day, amount: Cents?, today: Day) -> RecurringRule {
        var r = RecurringRule(name: "\(from.name) to \(to.name)", detail: amount == nil ? "Everything in \(from.name)" : "", direction: .transfer,
                              amount: .fixed(amount ?? 0), schedule: Schedule(.once(day), start: day), accountID: from.id, toAccountID: to.id, isEstimate: true)
        if amount == nil { r.wholeBalance = true } else { r.rises = AmountRise(from: today) }
        return r
    }
}
