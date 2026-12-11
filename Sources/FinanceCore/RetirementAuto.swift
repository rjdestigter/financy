import Foundation

// The accounts a retirement plan moves money between, its timeline, and what changing it does. Every scheduled item runs
// by its own dates and every move between accounts is a transfer of yours (see ScheduledMoves.swift), so the only thing
// that can go wrong is every account together not covering your spending: the money has run out.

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

extension AppData {
    /// The everyday account of a plan: where income lands and spending comes from.
    public func everydayAccount(_ plan: RetirementPlan) -> Account? {
        plan.moves?.accountID.flatMap(account) ?? accounts.first { $0.kind == .chequing }
    }

    /// Where anything above the comfortable amount goes, if an account's chosen.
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

    /// Every account the everyday one could be topped up from, likeliest first: your other bank accounts and your
    /// investments, but nothing locked in.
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
        case mortgage
        case rent
    }
    public enum Edge: Hashable, Sendable { case start, end }
    /// An expense with no end date: it runs for the rest of the plan.
    public var noEnd = false

    public var kind: Kind
    public var name: String
    public var income: Bool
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
        case .mortgage: "mortgage"
        case .rent: "rent"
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
    /// What a dollar today comes to on a day, by the plan's inflation. 1 for today and days past.
    public func inflationFactor(from today: Day, to day: Day) -> Double {
        pow(1 + inflation, max(0, Double(today.days(until: day)) / 365.25))
    }
    /// An amount on a day in today's dollars, to the cent.
    public func inTodaysDollars(_ amount: Cents, on day: Day, today: Day) -> Cents {
        Cents((Double(amount) / inflationFactor(from: today, to: day)).rounded())
    }
}

extension AppData {
    /// Everything on the retirement timeline, income first: each job and other income, pensions, CPP, OAS and the home
    /// sale; then expenses, the mortgage, loans and rent. Transfers are drawn on the account lanes instead.
    public func retirementTimeline(_ plan: RetirementPlan, today: Day, forecast f: RetirementForecast, projection p: Projection) -> [TimelineBar] {
        let now = plan.age(on: today)
        let last = max(plan.lifeExpectancy, now + 1)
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
        /// The ages a recurring item's ends can be moved over: its start only while that's still to come.
        func ages(_ r: RecurringRule, to: Day?) -> (start: ClosedRange<Int>?, end: ClosedRange<Int>?) {
            let startAge = plan.age(on: max(r.schedule.start, today))
            let endAge = to.map { plan.endAge(of: $0) } ?? last + 1
            let start = r.schedule.start > today ? (now + 1)...max(now + 1, endAge - 1) : nil
            return (start, min(startAge + 1, last + 1)...(last + 1))
        }

        var income: [TimelineBar] = [], spending: [TimelineBar] = []
        let jobIDs = jobRuleIDs
        for r in rules where r.isActive && r.direction == .income && r.schedule.repeats {
            let to = end(r)
            guard to.map({ $0 >= today }) ?? true, first[r.id] != nil else { continue }
            let range = ages(r, to: to)
            var bar = TimelineBar(kind: .rule(r.id), name: r.name, income: true, from: max(r.schedule.start, today), to: to,
                                  monthly: monthly(r.id), startAges: range.start, endAges: range.end)
            bar.ruleID = r.id
            if case .after = r.schedule.end { bar.endAges = nil; bar.note = "Ends after a set number of times" }
            if jobIDs.contains(r.id) { bar.note = "Take-home pay" }
            income.append(bar)
        }
        income.sort { ($0.from, $0.name) < ($1.from, $1.name) }

        let benefits = retirementBenefits(plan, today: today)
        for pen in plan.pensions where pen.annual > 0 {
            let from = max(plan.birthday(pen.fromAge), today)
            let to = pen.toAge.map { plan.lastDay(before: $0 + 1) }
            guard to.map({ $0 >= today }) ?? true else { continue }
            let amount = benefits.pensions(max(pen.fromAge, now)).first { $0.income.id == pen.id }?.amount ?? Double(pen.annual) / 100
            income.append(TimelineBar(kind: .pension(pen.id), name: pen.name, income: true, from: from, to: to,
                                      monthly: Cents((amount * 100 / 12).rounded()),
                                      startAges: pen.fromAge > now ? (now + 1)...last : nil,
                                      endAges: (max(pen.fromAge, now) + 1)...(last + 1)))
        }
        let cppAge = min(max(plan.cppStartAge, 60), 70), oasAge = min(max(plan.oasStartAge, 65), 70)
        income.append(TimelineBar(kind: .cpp, name: "CPP", income: true, from: max(plan.birthday(cppAge), today), to: nil,
                                  monthly: Cents((benefits.cpp(max(cppAge, now)) * 100 / 12).rounded()),
                                  startAges: cppAge > now && now < 70 ? max(60, now + 1)...70 : nil, endAges: nil,
                                  note: f.cppIsEstimate ? "Estimated from your pay" : nil))
        income.append(TimelineBar(kind: .oas, name: "Old Age Security", income: true, from: max(plan.birthday(oasAge), today), to: nil,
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
                                          from: max(pp.birthday(pen.fromAge), today), to: to,
                                          monthly: Cents((amount * 100 / 12).rounded()), startAges: nil, endAges: nil))
            }
            let cpp = min(max(p.cppStartAge, 60), 70), oas = min(max(p.oasStartAge, 65), 70)
            if (p.cppAt65 ?? 0) > 0 {
                income.append(TimelineBar(kind: .partner("cpp"), name: plan.partnerItem("CPP"), income: true,
                                          from: max(pp.birthday(cpp), today), to: nil,
                                          monthly: Cents((pb.cpp(max(cpp, theirs)) * 100 / 12).rounded()), startAges: nil, endAges: nil))
            }
            income.append(TimelineBar(kind: .partner("oas"), name: plan.partnerItem("OAS"), income: true,
                                      from: max(pp.birthday(oas), today), to: nil,
                                      monthly: Cents((pb.oas(max(oas, theirs)) * 100 / 12).rounded()), startAges: nil, endAges: nil))
        }
        if let sale = f.homeSale {
            income.append(TimelineBar(kind: .homeSale, name: "Home sold", income: true, from: sale.date, to: sale.date,
                                      monthly: sale.proceedsToday, startAges: plan.age(on: sale.date) > now ? (now + 1)...last : nil, endAges: nil,
                                      note: "What's left after costs" + (sale.mortgageLeft > 0 ? " and the mortgage" : "")))
        }

        // Expenses and loan payments, by when they end.
        var dated: [TimelineBar] = []
        for r in rules where r.isActive && r.schedule.repeats && r.direction != .income {
            let loan = r.direction == .transfer && account(r.toAccountID)?.kind == .loan
            guard r.direction == .expense || loan, first[r.id] != nil else { continue }
            var to = end(r)
            guard to.map({ $0 >= today }) ?? true else { continue }
            let range = ages(r, to: to)
            var bar = TimelineBar(kind: .rule(r.id), name: r.name, income: false, from: max(r.schedule.start, today), to: to,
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
            } else if r.schedule.end == .never, r.runsForLife != true {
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
                spending.append(TimelineBar(kind: .mortgage, name: "Mortgage", income: false, from: today, to: to,
                                            monthly: Cents((Double(pay) * per / 12).rounded()), startAges: nil, endAges: nil,
                                            note: to == nil ? nil : (to == paid ? "Until it's paid off" : "Until the home's sold")))
            }
        }
        if let sale = f.homeSale, let hs = plan.homeSale, hs.rentMonthly > 0 {
            spending.append(TimelineBar(kind: .rent, name: "Rent", income: false, from: sale.date, to: nil, monthly: hs.rentMonthly,
                                        startAges: nil, endAges: nil, note: "From when the home's sold"))
        }
        return income + spending
    }

    /// Expenses with no end date, largest first: they run for the rest of the plan.
    public func openEndedExpenses(_ plan: RetirementPlan) -> [RecurringRule] {
        let stops = Set(plan.homeSale?.stops ?? [])
        return rules.filter { r in
            r.isActive && r.direction == .expense && r.schedule.end == .never && r.schedule.repeats && r.runsForLife != true && !stops.contains(r.id)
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
        guard let plan = resolvedRetirement else { return nil }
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
    /// plan to means no end.
    public mutating func moveTimeline(_ kind: TimelineBar.Kind, _ edge: TimelineBar.Edge, toAge age: Int) {
        guard var plan = retirement else { return }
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
            guard let i = plan.pensions.firstIndex(where: { $0.id == id }) else { return }
            switch edge {
            case .start: plan.pensions[i].fromAge = age
            case .end: plan.pensions[i].toAge = none ? nil : max(plan.pensions[i].fromAge, age - 1)
            }
        case .homeSale:
            plan.homeSale?.age = age
            let day = plan.birthday(age)
            plan.homeSale?.date = day
        case .mortgage, .rent, .partner:
            return
        }
        retirement = plan
    }

    /// Moves a recurring item's start, or its end (`.some(nil)`: no end), to an exact day.
    public mutating func moveRule(_ id: UUID, start: Day? = nil, end: Day?? = nil) {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        if let start { rules[i].schedule.start = start }
        if let end { rules[i].schedule.end = end.map { .on($0) } ?? .never }
    }

    // MARK: - Does the money last, and the two helpers

    /// Whether the money lasts to the age planned to, in a scenario: the plan run to the end without running out. Nil
    /// when there's no plan.
    public func moneyLasts(today: Day, scenario: RateScenario) -> Bool? {
        guard let plan = resolvedRetirement else { return nil }
        let p = ProjectionEngine.project(self, today: today, months: retirementProjectionMonths(plan, today: today), scenario: scenario)
        let end = plan.birthday(max(plan.lifeExpectancy, plan.age(on: today)) + 1)
        return !p.shortfalls.contains { $0 < end }
    }

    /// The earliest age you can stop working (every job ending by the day before that birthday) with the money still
    /// lasting. Nil when there's no job to end, or it doesn't last even working to 75.
    public func earliestStop(today: Day, scenario: RateScenario) -> Int? {
        guard let plan = retirement, jobRuleIDs.contains(where: { id in rules.contains { $0.id == id } }) else { return nil }
        let now = plan.age(on: today)
        func lasts(_ age: Int) -> Bool {
            var copy = self
            copy.endJobs(byAge: age)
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
