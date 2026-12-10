import Foundation

// An automatic retirement plan. You say what you want to live on; from the day you stop working the plan pays that
// from your everyday account and moves money between accounts by itself, by three rules:
// 1. Keep a cushion in the everyday account.
// 2. Anything above the cushion goes to an account you choose.
// 3. When the everyday account runs short, take from your other accounts in an order, each used up before the next.
// The only thing that can go wrong is every account together not covering your spending: the money has run out.
//
// What it replaces, from the day it takes over: recurring expenses with no end date (they're in the spending figure
// from then), and recurring transfers into or out of savings and contributions landing in an RRSP or TFSA with no end
// date (the plan moves money itself). Anything with an end date, the mortgage, loans, and what stops when the home's
// sold carry on as scheduled.

extension Account {
    /// How much of a withdrawal is taxed: all of one from an RRSP, RRIF, LIF or FHSA, a quarter of one from
    /// investments outside a plan (for the growth in them), none from a TFSA or a bank account.
    public var taxedShare: Double {
        if let registration { return registration.taxedWithdrawals ? 1 : 0 }
        return kind == .investment ? 0.25 : 0
    }

    /// Withdrawals are all income, with tax held back: an RRSP, RRIF, LIF or FHSA.
    public var taxedWithdrawals: Bool { registration?.taxedWithdrawals == true }
}

extension RetirementPlan {
    /// The day an automatic plan takes over: the day you've stopped working, or today when that's passed.
    public func takeover(today: Day) -> Day? { isAutomatic ? (oneForecast == true ? today : max(retireDay, today)) : nil }

    /// What you want to live on a month at an age, in today's dollars.
    public func spendingMonthly(at age: Int) -> Cents { phase(at: age)?.monthly ?? 0 }
}

extension AppData {
    /// The everyday account of an automatic plan: where income lands and spending comes from.
    public func everydayAccount(_ plan: RetirementPlan) -> Account? {
        plan.moves?.accountID.flatMap(account) ?? accounts.first { $0.kind == .chequing }
    }

    /// Where anything above the cushion goes, if anywhere.
    public func extraAccount(_ plan: RetirementPlan) -> Account? {
        guard let a = plan.moves?.extraInto.flatMap(account), a.id != everydayAccount(plan)?.id else { return nil }
        return a
    }

    /// The accounts extra can go to: savings accounts and investments outside a plan. (Not a TFSA or RRSP: the app
    /// doesn't know how much room you have.)
    public func extraChoices(_ plan: RetirementPlan) -> [Account] {
        let everyday = everydayAccount(plan)?.id
        return accounts.filter { ($0.kind == .savings || $0.kind == .investment) && $0.registration == nil && $0.id != everyday }
    }

    /// Every account an automatic plan could take from: your other bank accounts and your investments.
    public func moveCandidates(_ plan: RetirementPlan) -> [Account] {
        let everyday = everydayAccount(plan)?.id
        let all = accounts.filter { [.chequing, .savings, .investment].contains($0.kind) && $0.id != everyday && $0.registration?.isLockedIn != true }
        func rank(_ a: Account) -> Int {
            a.registration == .tfsa ? 4 : a.taxedWithdrawals ? 3 : a.kind == .investment ? 2 : a.kind == .savings ? 1 : 0
        }
        let usual = all.sorted { (rank($0), -$0.balance, $0.name) < (rank($1), -$1.balance, $1.name) }
        guard let order = plan.moves?.order else { return usual }
        return order.compactMap { id in usual.first { $0.id == id } } + usual.filter { !order.contains($0.id) }
    }

    /// The accounts taken from when the everyday account runs short, first to last.
    public func moveSources(_ plan: RetirementPlan) -> [Account] {
        let skip = Set(plan.moves?.skip ?? [])
        return moveCandidates(plan).filter { !skip.contains($0.id) }
    }

    /// Whether a recurring item stops the day an automatic plan takes over: an expense with no end date (it's in the
    /// spending figure from then), a transfer into or out of savings with no end date (the plan moves money itself),
    /// or money with no end date that lands straight in an RRSP or TFSA (a contribution, which is saving too).
    /// One that only starts on or after that day is something you've planned for retirement, so it stays.
    public func endsAtTakeover(_ r: RecurringRule, plan: RetirementPlan, takeover: Day) -> Bool {
        guard plan.oneForecast != true, r.isActive, r.schedule.end == .never, r.schedule.start < takeover else { return false }
        switch r.schedule.recurrence {
        case .once, .dates: return false
        default: break
        }
        switch r.direction {
        case .income:
            return account(r.accountID)?.registration != nil && !jobRuleIDs.contains(r.id)
        case .expense:
            return !(plan.homeSale?.stops.contains(r.id) ?? false)
        case .transfer:
            return [account(r.accountID), account(r.toAccountID)].contains { a in
                a.map { $0.kind == .savings || $0.kind == .investment } ?? false
            }
        }
    }

    /// The recurring expenses the spending figure takes the place of.
    public func rulesInSpendingFigure(_ plan: RetirementPlan, today: Day) -> [RecurringRule] {
        let day = plan.takeover(today: today) ?? max(plan.retireDay, today)
        return rules.filter { $0.direction == .expense && endsAtTakeover($0, plan: plan, takeover: day) }
    }

    /// What those come to a month now: the next twelve months of them, at today's prices.
    public func spendingNow(_ plan: RetirementPlan, today: Day) -> Cents {
        let cal = BusinessCalendar(years: (today.year - 1)...(today.year + 2), settings: settings)
        let through = today.adding(months: 12).adding(days: -1)
        var total: Cents = 0
        for r in rulesInSpendingFigure(plan, today: today) {
            let received = r.amountFromBills ? r.billsByPayment(calendar: cal) : [:]
            for o in r.schedule.occurrences(from: today, through: through, calendar: cal) {
                total += r.expectedPayment(on: o.nominal, received: received).amount
            }
        }
        return total / 12
    }

    /// An automatic plan from before extra could be put away while you're still working starts doing that. Once: after
    /// this it's on or off as you leave it.
    @discardableResult
    public mutating func startExtraFromNow() -> Bool {
        guard retirement?.moves != nil, retirement?.moves?.extraFromNow == nil else { return false }
        retirement?.moves?.extraFromNow = true
        return true
    }

    /// Turns an automatic plan into one forecast: nothing is replaced when you stop working any more. What the old
    /// plan did by itself is written onto the items, so the forecast stays close to what it was: saving that used to
    /// stop when you stopped working gets that end date, and a spending figure above what your recurring expenses
    /// come to becomes a dated expense. Your recurring expenses themselves are left as they are. Returns what changed.
    @discardableResult
    public mutating func makeOneForecast(today: Day) -> [String] {
        guard let plan = resolvedRetirement, plan.isAutomatic, plan.oneForecast != true else { return [] }
        var notes: [String] = []
        let was = plan.takeover(today: today) ?? today
        let everyday = everydayAccount(plan)
        if was > today {
            // Saving with no end date stopped the day you stopped working.
            let stop = was.adding(days: -1)
            for i in rules.indices where rules[i].direction != .expense && endsAtTakeover(rules[i], plan: plan, takeover: was) {
                rules[i].schedule.end = .on(stop)
                notes.append("\(rules[i].name) had no end date and stopped when you stopped working. It now ends \(stop.medium).")
            }
        }
        // The spending figure took the place of your open-ended expenses. They carry on now; only the difference is kept.
        let now = spendingNow(plan, today: today)
        let phases = plan.phases
        let end = plan.birthday(plan.lifeExpectancy + 1)
        for (i, ph) in phases.enumerated() {
            let from = max(ph.fromAge.map { plan.birthday($0) } ?? was, was, today)
            let to = i + 1 < phases.count ? phases[i + 1].fromAge.map { plan.birthday($0).adding(days: -1) } : nil
            guard from < end, to.map({ $0 >= from }) ?? true else { continue }
            let extra = ph.monthly - now
            let when = to.map { "from \(from.medium) to \($0.medium)" } ?? "from \(from.medium)"
            if extra >= 5_000, let account = everyday {
                var r = RecurringRule(name: phases.count > 1 ? "Extra spending: \(ph.name)" : "Extra spending in retirement",
                                      detail: "From your old retirement plan", direction: .expense, amount: .fixed(extra),
                                      schedule: Schedule(.monthly(.day(1)), start: from, end: to.map { .on($0) } ?? .never),
                                      accountID: account.id, isEstimate: true)
                r.rises = AmountRise(from: today)
                if to == nil { r.runsForLife = true }   // the old figure ran for life, so this isn't flagged
                rules.append(r)
                notes.append("Your plan had you living on \(Money.format(ph.monthly, decimals: false)) a month \(when). Your scheduled expenses come to \(Money.format(now, decimals: false)), so the other \(Money.format(extra, decimals: false)) is now a scheduled expense, \(r.name).")
            } else if extra <= -5_000 {
                notes.append("Your plan had you living on \(Money.format(ph.monthly, decimals: false)) a month \(when), which is \(Money.format(-extra, decimals: false)) less than your scheduled expenses come to now. That isn't carried over: give the expenses that will stop an end date.")
            }
        }
        retirement?.spending = nil
        retirement?.switchedToAutomatic = nil
        retirement?.oneForecast = true
        if let hs = plan.homeSale, hs.date == nil { retirement?.homeSale?.date = plan.birthday(hs.age) }
        retirement?.moves?.extraFromNow = nil
        retirement?.oneForecastNotes = notes.isEmpty ? nil : notes
        return notes
    }

    /// Makes the plan automatic, starting from what you have: one spending phase at what your recurring expenses come
    /// to now, a cushion of about two months of it, extra into your first savings account, and the usual order.
    /// Does nothing to a plan that's automatic already. Old withdrawal periods stay in the file, unused.
    @discardableResult
    public mutating func makeRetirementAutomatic(today: Day) -> Bool {
        guard var plan = retirement, plan.moves == nil else { return false }
        let hadWithdrawals = plan.drawdown?.starts != nil
        let everyday = plan.drawdown?.intoAccountID.flatMap(account) ?? accounts.first { $0.kind == .chequing }
        plan.moves = AutoMoves(cushion: 0, accountID: plan.drawdown?.intoAccountID.flatMap(account)?.id)
        retirement = plan
        // With the plan automatic, what the figure replaces can be worked out.
        guard var resolved = resolvedRetirement else { return false }
        let now = spendingNow(resolved, today: today)
        let monthly = max(0, Cents((Double(now) / 5_000).rounded()) * 5_000)
        resolved.spending = plan.spending ?? [SpendingPhase(name: "Retirement", monthly: monthly)]
        let savings = accounts.first { $0.kind == .savings && $0.registration == nil && $0.id != everyday?.id }
        resolved.moves = AutoMoves(cushion: max(200_000, monthly * 2 / 100_000 * 100_000), accountID: plan.moves?.accountID,
                                   extraInto: savings?.id, order: plan.drawdown?.order, extraFromNow: true)
        resolved.retireDate = nil
        resolved.retireAge = plan.retireAge
        resolved.switchedToAutomatic = hadWithdrawals ? true : nil
        retirement = resolved
        return true
    }
}

// MARK: - The timeline

/// One bar on the retirement timeline: something that starts and stops.
public struct TimelineBar: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A recurring item: a job, other income, or an expense with dates of its own.
        case rule(UUID)
        case cpp, oas
        case pension(UUID)
        /// Your partner's CPP, OAS or a pension of theirs: set under Your partner, not on the timeline.
        case partner(String)
        /// A single day: the home's sold.
        case homeSale
        /// A phase of what you live on.
        case phase(UUID)
        /// Your recurring expenses now, until the plan takes over.
        case workingSpending
        case mortgage
        case rent
        /// What the money rules do over a stretch of years: put extra away, or take from an account. Worked out, not set.
        case ruleMove(String)
    }
    public enum Edge: Hashable, Sendable { case start, end }
    public enum Group: Int, Hashable, Sendable { case comingIn, goingOut, between, rules }
    /// Which part of the timeline it's in. Nil: by `income`.
    public var group: Group? = nil
    public var section: Group { group ?? (income ? .comingIn : .goingOut) }
    /// An expense with no end date: it runs for the rest of the plan.
    public var noEnd = false

    public var kind: Kind
    public var name: String
    public var income: Bool
    /// Bars with the same row are drawn on one line (the phases of what you live on).
    public var row: String
    public var from: Day
    /// The last day. Nil: for the rest of the plan.
    public var to: Day?
    /// A month, in today's dollars. For the home sale, what's left after costs and the mortgage.
    public var monthly: Cents
    /// The ages the start and the end can be moved over. Nil: it can't be moved here.
    public var startAges: ClosedRange<Int>?
    public var endAges: ClosedRange<Int>?
    /// Why an end is where it is, when it isn't yours to move: "Until it's paid off".
    public var note: String?
    /// Your main job: the day after it ends is the day the plan takes over.
    public var isMainJob = false
    /// The recurring item behind it, to open it in Recurring or Pay.
    public var ruleID: UUID? = nil

    public var id: String {
        switch kind {
        case .rule(let id): "rule|\(id)"
        case .cpp: "cpp"
        case .oas: "oas"
        case .pension(let id): "pension|\(id)"
        case .partner(let what): "partner|\(what)"
        case .homeSale: "sale"
        case .phase(let id): "phase|\(id)"
        case .workingSpending: "working"
        case .mortgage: "mortgage"
        case .rent: "rent"
        case .ruleMove(let id): "move|\(id)"
        }
    }
    public var isPoint: Bool { kind == .homeSale }
}

extension RetirementPlan {
    /// A day as an age with a fraction, for placing it on the timeline.
    public func exactAge(on d: Day) -> Double { Double(birth.days(until: d)) / 365.25 }
    /// The last day before your birthday at an age: where a bar that ends "at 60" stops.
    public func lastDay(before age: Int) -> Day { birthday(age).adding(days: -1) }
    /// The age a bar ending on a day ends at: 60 when it's the day before your 60th birthday.
    public func endAge(of d: Day) -> Int { age(on: d.adding(days: 1)) }
}

extension AppData {
    /// Everything on the retirement timeline, income first: each job and other income, pensions, CPP, OAS and the home
    /// sale; then what you live on by phase, expenses with their own dates, the mortgage, loans and rent.
    public func retirementTimeline(_ plan: RetirementPlan, today: Day, forecast f: RetirementForecast, projection p: Projection) -> [TimelineBar] {
        let now = plan.age(on: today)
        let last = max(plan.lifeExpectancy, now + 1)
        let takeover = plan.takeover(today: today) ?? max(plan.retireDay, today)
        let infl = plan.inflation
        func deflate(_ c: Cents, on d: Day) -> Double { Double(c) / pow(1 + infl, max(0, Double(today.days(until: d)) / 365.25)) }
        let saleDay: Day? = f.homeSale?.date
        let stops = Set(saleDay == nil ? [] : (plan.homeSale?.stops ?? []))

        // Recurring items: where each is in the forecast, and what its first year comes to.
        var first: [UUID: Day] = [:], final: [UUID: Day] = [:], total: [UUID: Double] = [:]
        for it in p.items {
            guard case .rule(let id) = it.source, !it.id.hasPrefix("payrollRRSP") else { continue }
            if first[id] == nil { first[id] = it.date }
            final[id] = it.date
            if let from = first[id], from.days(until: it.date) < 365 { total[id, default: 0] += deflate(abs(it.amount), on: it.date) }
        }
        func monthly(_ id: UUID) -> Cents {
            guard let a = first[id], let b = final[id] else { return 0 }
            let months = max(1, min(12, (b.year - a.year) * 12 + b.month - a.month + 1))
            return Cents(((total[id] ?? 0) / Double(months)).rounded())
        }
        func end(_ r: RecurringRule) -> Day? {
            switch r.schedule.end {
            case .never: return nil
            case .on(let d): return d
            case .after: return final[r.id]
            }
        }
        func regular(_ r: RecurringRule) -> Bool {
            switch r.schedule.recurrence {
            case .once, .dates: return false
            default: return true
            }
        }
        /// The ages a recurring item's ends can be moved over: its start only while that's still to come.
        func ages(_ r: RecurringRule, to: Day?) -> (start: ClosedRange<Int>?, end: ClosedRange<Int>?) {
            let startAge = plan.age(on: max(r.schedule.start, today))
            let endAge = to.map { plan.endAge(of: $0) } ?? last + 1
            let start = r.schedule.start > today ? (now + 1)...max(now + 1, endAge - 1) : nil
            return (start, min(startAge + 1, last + 1)...(last + 1))
        }

        var income: [TimelineBar] = [], spending: [TimelineBar] = []
        let mainJob = payroll?.ruleID
        let jobIDs = jobRuleIDs
        for r in rules where r.isActive && r.direction == .income && regular(r) {
            let to = end(r)
            guard to.map({ $0 >= today }) ?? true, first[r.id] != nil else { continue }
            let range = ages(r, to: to)
            var bar = TimelineBar(kind: .rule(r.id), name: r.name, income: true, row: "rule|\(r.id)", from: max(r.schedule.start, today), to: to,
                                  monthly: monthly(r.id), startAges: range.start, endAges: range.end)
            bar.isMainJob = r.id == mainJob && plan.oneForecast != true
            bar.ruleID = r.id
            if case .after = r.schedule.end { bar.endAges = nil; bar.note = "Ends after a set number of times" }
            if jobIDs.contains(r.id) && !bar.isMainJob { bar.note = "Take-home pay" }
            if bar.isMainJob { bar.note = "Take-home pay · the plan takes over the day after it ends" }
            if plan.isAutomatic && endsAtTakeover(r, plan: plan, takeover: takeover) {
                // A contribution into an RRSP or TFSA: saving, which the plan takes over.
                guard takeover > today else { continue }
                bar.to = takeover.adding(days: -1); bar.startAges = nil; bar.endAges = nil
                bar.note = "Goes into \(account(r.accountID)?.name ?? "a registered account"). It has no end date, so it stops when you stop working, like your other saving"
            }
            income.append(bar)
        }
        income.sort { ($0.isMainJob ? 0 : 1, $0.from, $0.name) < ($1.isMainJob ? 0 : 1, $1.from, $1.name) }

        let benefits = retirementBenefits(plan, today: today)
        for pen in plan.pensions where pen.annual > 0 {
            let from = max(plan.birthday(pen.fromAge), today)
            let to = pen.toAge.map { plan.lastDay(before: $0 + 1) }
            guard to.map({ $0 >= today }) ?? true else { continue }
            let amount = benefits.pensions(max(pen.fromAge, now)).first { $0.income.id == pen.id }?.amount ?? Double(pen.annual) / 100
            income.append(TimelineBar(kind: .pension(pen.id), name: pen.name, income: true, row: "pension|\(pen.id)", from: from, to: to,
                                      monthly: Cents((amount * 100 / 12).rounded()),
                                      startAges: pen.fromAge > now ? (now + 1)...last : nil,
                                      endAges: (max(pen.fromAge, now) + 1)...(last + 1)))
        }
        let cppAge = min(max(plan.cppStartAge, 60), 70), oasAge = min(max(plan.oasStartAge, 65), 70)
        income.append(TimelineBar(kind: .cpp, name: "CPP", income: true, row: "cpp", from: max(plan.birthday(cppAge), today), to: nil,
                                  monthly: Cents((benefits.cpp(max(cppAge, now)) * 100 / 12).rounded()),
                                  startAges: cppAge > now && now < 70 ? max(60, now + 1)...70 : nil, endAges: nil,
                                  note: f.cppIsEstimate ? "Estimated from your pay" : nil))
        income.append(TimelineBar(kind: .oas, name: "Old Age Security", income: true, row: "oas", from: max(plan.birthday(oasAge), today), to: nil,
                                  monthly: Cents((benefits.oas(max(oasAge, now)) * 100 / 12).rounded()),
                                  startAges: oasAge > now && now < 70 ? max(65, now + 1)...70 : nil, endAges: nil))
        // Your partner's, by their age, with ages on the timeline still yours.
        if let pb = partnerBenefits(plan, today: today), let p = plan.partner {
            let pp = pb.plan, theirs = p.age(on: today)
            for pen in p.pensions where pen.annual > 0 {
                let to = pen.toAge.map { pp.lastDay(before: $0 + 1) }
                guard to.map({ $0 >= today }) ?? true else { continue }
                let amount = pb.pensions(max(pen.fromAge, theirs)).first { $0.income.id == pen.id }?.amount ?? Double(pen.annual) / 100
                income.append(TimelineBar(kind: .partner("pension|\(pen.id)"), name: plan.partnerItem(pen.name), income: true,
                                          row: "partner|pension|\(pen.id)", from: max(pp.birthday(pen.fromAge), today), to: to,
                                          monthly: Cents((amount * 100 / 12).rounded()), startAges: nil, endAges: nil))
            }
            let cpp = min(max(p.cppStartAge, 60), 70), oas = min(max(p.oasStartAge, 65), 70)
            if (p.cppAt65 ?? 0) > 0 {
                income.append(TimelineBar(kind: .partner("cpp"), name: plan.partnerItem("CPP"), income: true, row: "partner|cpp",
                                          from: max(pp.birthday(cpp), today), to: nil,
                                          monthly: Cents((pb.cpp(max(cpp, theirs)) * 100 / 12).rounded()), startAges: nil, endAges: nil))
            }
            income.append(TimelineBar(kind: .partner("oas"), name: plan.partnerItem("OAS"), income: true, row: "partner|oas",
                                      from: max(pp.birthday(oas), today), to: nil,
                                      monthly: Cents((pb.oas(max(oas, theirs)) * 100 / 12).rounded()), startAges: nil, endAges: nil))
        }
        if let sale = f.homeSale, let hs = plan.homeSale {
            income.append(TimelineBar(kind: .homeSale, name: "Home sold", income: true, row: "sale", from: sale.date, to: sale.date,
                                      monthly: sale.proceedsToday, startAges: plan.age(on: sale.date) > now ? (now + 1)...last : nil, endAges: nil,
                                      note: "What's left after costs" + (sale.mortgageLeft > 0 ? " and the mortgage" : "")))
        }

        // What you live on: your recurring expenses until the plan takes over, then the phases.
        if plan.isAutomatic {
            if takeover > today {
                spending.append(TimelineBar(kind: .workingSpending, name: "While you're working", income: false, row: "living", from: today,
                                            to: takeover.adding(days: -1), monthly: spendingNow(plan, today: today), startAges: nil, endAges: nil,
                                            note: "Your scheduled expenses with no end date, as they are now"))
            }
            let phases = plan.phases
            let end = plan.birthday(last + 1)
            for (i, ph) in phases.enumerated() {
                let from = max(ph.fromAge.map { plan.birthday($0) } ?? takeover, takeover)
                let next = i + 1 < phases.count ? phases[i + 1].fromAge.map { plan.birthday($0) } : nil
                let to = next.map { $0.adding(days: -1) }
                guard from < end, to.map({ $0 >= from }) ?? true else { continue }
                var range: ClosedRange<Int>?
                if ph.fromAge != nil {
                    let lowest = max(plan.age(on: takeover), i > 0 ? (phases[i - 1].fromAge ?? Int.min) : Int.min, now) + 1
                    let highest = (i + 1 < phases.count ? (phases[i + 1].fromAge ?? last + 1) : last + 1) - 1
                    if lowest <= highest { range = lowest...highest }
                }
                spending.append(TimelineBar(kind: .phase(ph.id), name: ph.name, income: false, row: "living", from: from, to: to,
                                            monthly: ph.monthly, startAges: range, endAges: nil))
            }
        }
        var dated: [TimelineBar] = []
        for r in rules where r.isActive && regular(r) && r.direction != .income {
            let loan = r.direction == .transfer && account(r.toAccountID)?.kind == .loan
            guard r.direction == .expense || loan, first[r.id] != nil else { continue }
            if plan.isAutomatic && endsAtTakeover(r, plan: plan, takeover: takeover) { continue }
            var to = end(r)
            guard to.map({ $0 >= today }) ?? true else { continue }
            let range = ages(r, to: to)
            var bar = TimelineBar(kind: .rule(r.id), name: r.name, income: false, row: "rule|\(r.id)", from: max(r.schedule.start, today), to: to,
                                  monthly: monthly(r.id), startAges: range.start, endAges: range.end)
            bar.ruleID = r.id
            if loan {
                to = final[r.id]
                bar.to = to; bar.startAges = nil; bar.endAges = nil; bar.note = "Until it's paid off"
            } else if stops.contains(r.id), let saleDay, to.map({ $0 >= saleDay }) ?? true {
                // Stops with the home, unless its own end date comes first.
                bar.to = saleDay.adding(days: -1); bar.endAges = nil; bar.note = "Until the home's sold"
            } else if case .after = r.schedule.end {
                bar.endAges = nil; bar.note = "Ends after a set number of times"
            } else if plan.oneForecast == true, r.schedule.end == .never, r.runsForLife != true {
                bar.noEnd = true
            }
            dated.append(bar)
        }
        dated.sort { ($0.to ?? Day(9999, 1, 1), $0.name) < ($1.to ?? Day(9999, 1, 1), $1.name) }
        spending += dated
        if let m = mortgage, let mp = p.mortgage {
            let paid = mp.payoffDate
            let to = [paid, saleDay.map { $0.adding(days: -1) }].compactMap { $0 }.min()
            if to.map({ $0 >= today }) ?? true {
                let per = Double(m.paymentSchedule.recurrence.perYear ?? 12)
                let pay = m.payment(on: today)?.amount ?? 0
                spending.append(TimelineBar(kind: .mortgage, name: "Mortgage", income: false, row: "mortgage", from: today, to: to,
                                            monthly: Cents((Double(pay) * per / 12).rounded()), startAges: nil, endAges: nil,
                                            note: to == nil ? nil : (to == paid ? "Until it's paid off" : "Until the home's sold")))
            }
        }
        if let sale = f.homeSale, let hs = plan.homeSale, hs.rentMonthly > 0 {
            spending.append(TimelineBar(kind: .rent, name: "Rent", income: false, row: "rent", from: sale.date, to: nil, monthly: hs.rentMonthly,
                                        startAges: nil, endAges: nil, note: "From when the home's sold"))
        }
        guard plan.oneForecast == true else { return income + spending }

        // Money you move between your own accounts on a schedule.
        var between: [TimelineBar] = []
        for r in rules where r.isActive && regular(r) && r.direction == .transfer && account(r.toAccountID)?.kind != .loan {
            guard first[r.id] != nil else { continue }
            let to = end(r)
            guard to.map({ $0 >= today }) ?? true else { continue }
            let range = ages(r, to: to)
            var bar = TimelineBar(kind: .rule(r.id), name: r.name, income: false,
                                  row: "between|\(r.name)|\(r.accountID)|\(r.toAccountID?.uuidString ?? "")", from: max(r.schedule.start, today), to: to,
                                  monthly: monthly(r.id), startAges: range.start, endAges: range.end,
                                  note: "From \(account(r.accountID)?.name ?? "?") to \(account(r.toAccountID)?.name ?? "?")")
            bar.ruleID = r.id
            bar.group = .between
            if case .after = r.schedule.end { bar.endAges = nil; bar.note = "Ends after a set number of times" }
            between.append(bar)
        }
        // What the money rules do, as stretches of years.
        var moved: [TimelineBar] = []
        func stretches(_ value: (RetirementYear) -> Cents, _ id: String, _ name: String, _ note: String) {
            var start: Int?, total: Cents = 0, n = 0
            func close(_ endAge: Int) {
                guard let s = start, n > 0 else { return }
                let from = max(plan.birthday(s), today)
                var bar = TimelineBar(kind: .ruleMove("\(id)|\(s)"), name: name, income: false, row: "move|\(id)", from: from,
                                      to: endAge >= last ? nil : plan.lastDay(before: endAge + 1), monthly: total / Cents(n * 12),
                                      startAges: nil, endAges: nil, note: note)
                bar.group = .rules
                moved.append(bar)
                start = nil; total = 0; n = 0
            }
            for y in f.years {
                let v = value(y)
                if v >= 12_000 { if start == nil { start = y.age }; total += v; n += 1 } else { close(y.age - 1) }
            }
            close(last)
        }
        // With every move scheduled, transfers are drawn on the account lanes instead.
        if plan.moves?.scheduled == true { return income + spending }
        if let extra = extraAccount(plan) {
            stretches({ $0.putAway }, "away", "Puts extra into \(extra.name)", "Worked out from your money rules: what's above your cushion, once a month")
        }
        for a in moveSources(plan) {
            stretches({ $0.taken[a.id] ?? 0 }, "take|\(a.id)", "Takes from \(a.name)", "Worked out from your money rules: tops up \(everydayAccount(plan)?.name ?? "your everyday account") when it runs short")
        }
        return income + spending + between + moved
    }

    /// Expenses with no end date, largest first: in one forecast they run for the rest of the plan.
    public func openEndedExpenses(_ plan: RetirementPlan) -> [RecurringRule] {
        let stops = Set(plan.homeSale?.stops ?? [])
        return rules.filter { r in
            guard r.isActive, r.direction == .expense, r.schedule.end == .never, r.runsForLife != true, !stops.contains(r.id) else { return false }
            switch r.schedule.recurrence {
            case .once, .dates: return false
            default: return true
            }
        }
    }

    /// The day after your last job ends, when they all have an end and it's still to come.
    public func jobsEnd(today: Day) -> Day? { lastDayOfWork.flatMap { $0 >= today ? $0.adding(days: 1) : nil } }

    /// An expense to try spending more: a month in today's dollars, rising with inflation, from the day your jobs end
    /// (or today) for life.
    public func extraSpending(_ monthly: Cents, plan: RetirementPlan, today: Day) -> RecurringRule? {
        guard let account = everydayAccount(plan) else { return nil }
        var r = RecurringRule(name: "Extra spending", detail: "The most you can spend, from your retirement plan", direction: .expense,
                              amount: .fixed(monthly), schedule: Schedule(.monthly(.day(1)), start: jobsEnd(today: today) ?? today),
                              accountID: account.id, isEstimate: true)
        r.rises = AmountRise(from: today)
        return r
    }

    /// How much more you could spend a month, from the day your jobs end, with the money still lasting; to the
    /// nearest $50. Nil when it doesn't last as things are.
    public func roomToSpend(today: Day, scenario: RateScenario) -> Cents? {
        guard let plan = resolvedRetirement, plan.oneForecast == true else { return nil }
        func lasts(_ extra: Cents) -> Bool {
            var copy = self
            if extra > 0, let r = extraSpending(extra, plan: plan, today: today) { copy.rules.append(r) }
            return copy.moneyLasts(today: today, scenario: scenario) ?? false
        }
        guard lasts(0) else { return nil }
        let step: Cents = 5_000
        var low: Cents = 0, high: Cents = 100_000
        while lasts(high) {
            low = high
            high *= 2
            if high > 6_400_000 { return low }
        }
        while high - low > step {
            let mid = (low + high) / 2 / step * step
            let t = mid <= low ? low + step : mid
            if lasts(t) { low = t } else { high = t }
        }
        return low
    }

    /// Ends every job that would run later on the day before your birthday at an age. Returns the ones it changed.
    @discardableResult
    public mutating func endJobs(byAge age: Int) -> [String] {
        guard let plan = retirement else { return [] }
        let day = plan.lastDay(before: age)
        var changed: [String] = []
        for i in rules.indices where jobRuleIDs.contains(rules[i].id) && rules[i].isActive {
            if case .on(let d) = rules[i].schedule.end, d <= day { continue }
            rules[i].schedule.end = .on(day)
            changed.append(rules[i].name)
        }
        return changed
    }

    /// Moves a bar's start or end to your birthday at an age (an end: to the day before it). An end past the age you
    /// plan to means no end. When your main job's last day moves, whatever stopped that day or started the day after
    /// moves with it; their names come back.
    @discardableResult
    public mutating func moveTimeline(_ kind: TimelineBar.Kind, _ edge: TimelineBar.Edge, toAge age: Int, today: Day) -> [String] {
        guard var plan = retirement else { return [] }
        let none = age > plan.lifeExpectancy
        switch kind {
        case .rule(let id):
            switch edge {
            case .start: return moveRule(id, start: plan.birthday(age))
            case .end: return moveRule(id, end: none ? .some(nil) : .some(plan.lastDay(before: age)))
            }
        case .cpp:
            plan.cppStartAge = min(max(age, 60), 70)
        case .oas:
            plan.oasStartAge = min(max(age, 65), 70)
        case .pension(let id):
            guard let i = plan.pensions.firstIndex(where: { $0.id == id }) else { return [] }
            switch edge {
            case .start: plan.pensions[i].fromAge = age
            case .end: plan.pensions[i].toAge = none ? nil : max(plan.pensions[i].fromAge, age - 1)
            }
        case .homeSale:
            plan.homeSale?.age = age
            let day = plan.birthday(age)
            plan.homeSale?.date = day
        case .phase(let id):
            guard edge == .start, var phases = plan.spending, let i = phases.firstIndex(where: { $0.id == id }), phases[i].fromAge != nil else { return [] }
            phases[i].fromAge = age
            plan.spending = phases
        case .workingSpending, .mortgage, .rent, .ruleMove, .partner:
            return []
        }
        retirement = plan
        return []
    }

    /// Moves a recurring item's start, or its end (`.some(nil)`: no end), to an exact day. For your main job's last
    /// day, whatever stopped that day or started the day after moves with it.
    @discardableResult
    public mutating func moveRule(_ id: UUID, start: Day? = nil, end: Day?? = nil) -> [String] {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return [] }
        var moved: [String] = []
        if let start { rules[i].schedule.start = start }
        if let end {
            var old: Day?
            if case .on(let d) = rules[i].schedule.end { old = d }
            rules[i].schedule.end = end.map { .on($0) } ?? .never
            if retirement?.oneForecast != true, id == payroll?.ruleID, let old, let new = end, new != old {
                for j in rules.indices where j != i && rules[j].isActive {
                    if case .on(let d) = rules[j].schedule.end, d == old {
                        rules[j].schedule.end = .on(new)
                        moved.append(rules[j].name)
                    } else if rules[j].schedule.start == old.adding(days: 1) {
                        rules[j].schedule.start = new.adding(days: 1)
                        moved.append(rules[j].name)
                    }
                }
            }
        }
        return moved
    }

    // MARK: - Does the money last, and the two helpers

    /// Whether the money lasts to the age planned to, in a scenario: the plan run to the end without the everyday
    /// account going short. Nil when there's no automatic plan.
    public func moneyLasts(today: Day, scenario: RateScenario) -> Bool? {
        guard let plan = resolvedRetirement, plan.isAutomatic else { return nil }
        let p = ProjectionEngine.project(self, today: today, months: retirementProjectionMonths(plan, today: today), scenario: scenario)
        let end = plan.birthday(max(plan.lifeExpectancy, plan.age(on: today)) + 1)
        return !p.shortfalls.contains { $0 < end }
    }

    /// The most you can spend: how much every phase can go up by (or has to come down by) with the money still
    /// lasting, to the nearest $50 a month. Nil when there's no automatic plan, or it doesn't last even spending nothing.
    public func mostICanSpend(today: Day, scenario: RateScenario) -> Cents? {
        guard let plan = retirement, plan.isAutomatic, let phases = plan.spending, !phases.isEmpty else { return nil }
        let step: Cents = 5_000
        func lasts(_ change: Cents) -> Bool {
            var copy = self
            copy.retirement?.spending = phases.map { var p = $0; p.monthly = max(0, p.monthly + change); return p }
            return copy.moneyLasts(today: today, scenario: scenario) ?? false
        }
        let most = phases.map(\.monthly).max() ?? 0
        var low = -most
        guard lasts(low) else { return nil }
        // Find a rise that's too much, then close in.
        var high: Cents
        if lasts(0) {
            low = 0
            high = 100_000
            while lasts(high) {
                low = high
                high *= 2
                if high > 6_400_000 { return low }
            }
        } else {
            high = 0
        }
        while high - low > step {
            let mid = (low + high) / 2 / step * step
            let try_ = mid <= low ? low + step : mid
            if lasts(try_) { low = try_ } else { high = try_ }
        }
        return low
    }

    /// The earliest age you can stop working (your main job's last day the day before that birthday) with the money
    /// still lasting. Nil when there's no main job to end, or it doesn't last even working to 75.
    public func earliestStop(today: Day, scenario: RateScenario) -> Int? {
        guard let plan = retirement, plan.isAutomatic else { return nil }
        let one = plan.oneForecast == true
        guard let job = one ? jobRuleIDs.first : payroll?.ruleID, rules.contains(where: { $0.id == job }) else { return nil }
        let now = plan.age(on: today)
        func lasts(_ age: Int) -> Bool {
            var copy = self
            if one { copy.endJobs(byAge: age) } else { copy.moveTimeline(.rule(job), .end, toAge: age, today: today) }
            return copy.moneyLasts(today: today, scenario: scenario) ?? false
        }
        var low = now + 1, high = max(now + 1, min(75, plan.lifeExpectancy))
        guard lasts(high) else { return nil }
        while low < high {
            let mid = (low + high) / 2
            if lasts(mid) { high = mid } else { low = mid + 1 }
        }
        return high
    }
}
