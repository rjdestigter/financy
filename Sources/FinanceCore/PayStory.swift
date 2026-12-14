import Foundation

/// A coming pay told plainly, for someone who isn't a payroll expert: what lands in the account, what changed from the
/// pay before and by how much, where each dollar goes, the year's income tax as steps, and what the rest of the year's
/// pays do. Every figure comes from the same forecast as the pay itself, so the parts add up to the cent.
public struct PayStory: Sendable {
    /// The pay's lines, how each is worked out, and the year's tax.
    public var working: ForecastWorking
    /// The day the pay is scheduled for: what tells it apart from a pay moved onto the same day, or a bonus paid then.
    public var scheduled: Day
    /// The newest statement with regular pay, which the salary and the deductions come from. Nil for a job without
    /// statements: its pay is worked out from the gross set for it.
    public var basedOn: Day?
    /// The pay before this one, a statement or a forecast, and whether it's a forecast too.
    public var previous: PayStatement?
    public var previousIsEstimate: Bool
    /// What moved the net from the previous pay's, one line or group of lines each. They add up to the change exactly.
    public var changes: [Change]
    /// The year's pays in date order, statements and forecasts, a bonus paid on its own day included, and the first pay
    /// of the next year.
    public var year: [YearPay]
    public var nextYear: YearPay?
    /// The year's taxable income as steps of tax a dollar: the amounts before credits and a province's own rules are
    /// in them, so the steps' tax adds up to the year's (within a cent of it, which is cut to the cent).
    public var taxSteps: [TaxStep]
    /// The steps past the year's taxable income, as far as the biggest raise the what-if goes to.
    public var stepsAbove: [TaxStep]
    /// How far the what-if goes toward a raise, in dollars a year: a round amount up to a quarter of the taxable year.
    public var whatIfRange: Double
    /// The RRSP room left for the pay's year once the year's contributions are counted (payroll's, forecast pays
    /// included, yours and Wealthsimple's), in whole dollars; negative when they're past it. Nil when no RRSP deduction
    /// limit is entered for that year.
    public var rrspRoomLeft: Double?
    /// How far the what-if goes toward more RRSP, in dollars a year: the room left, none when it's used up, and no more
    /// than the taxable year; without a limit for the year, as far as a raise goes.
    public var moreRRSPRange: Double
    /// The year's pay (this gross × pays) less its taxable income: mostly RRSP, which isn't taxed when it's paid in.
    /// Negative when taxable benefits are more than what comes off before tax.
    public var notTaxedYear: Double
    /// How much less income tax this pay takes because of your own RRSP contribution.
    public var rrspTaxSaving: Cents
    /// What putting $100 more of this pay into the RRSP would take from what's deposited, after the tax it saves.
    public var hundredMoreRRSPCosts: Cents
    /// The raise you expect each year, in words ("2.5% raise each January"); nil without one.
    public var raise: String?

    public struct Change: Hashable, Sendable {
        public var label: String
        public var amount: Cents
    }

    public struct YearPay: Hashable, Sendable {
        /// The day it's scheduled for; a statement between pay days (a bonus on its own) has its pay date.
        public var scheduled: Day
        public var pay: PayStatement
        public var isStatement: Bool
    }

    /// What a change to the year would do: more RRSP (a negative change) or a raise (a positive one), in dollars a year.
    public struct WhatIf: Hashable, Sendable {
        public var change: Double
        /// The change in the year's income tax: negative when it saves tax.
        public var tax: Double
        /// The change in CPP, the second CPP amount and EI for the year.
        public var cppAndEI: Double
        /// For a raise, what more is deposited; for more RRSP, what it costs you once the tax it saves is counted.
        public var net: Double
        /// For a raise, what more goes into your RRSP from the pay at the rate on it, and what more your employer matches.
        public var rrsp: Double = 0, matched: Double = 0
    }

    /// The year this pay assumes (every pay like it, as payroll does), changed by `change` dollars: more RRSP takes
    /// them off taxable income; a raise adds them to the pay, with the CPP, CPP2 and EI it brings and the credits for
    /// them. Income tax comes from the same formula as the steps.
    /// A what-if moved inside the slider's ends: no more RRSP than the room left, no bigger raise than the range.
    public func inRange(_ change: Double) -> Double { min(max(change, -moreRRSPRange), whatIfRange) }

    /// Where the slider lands for a raw position: each end exactly (your room left to the dollar is rarely a whole step),
    /// otherwise a round step, $500 on a side that goes $10,000 or more and $100 on a shorter one, kept inside the ends.
    public func slid(_ raw: Double) -> Double {
        if raw <= -moreRRSPRange { return -moreRRSPRange }
        if raw >= whatIfRange { return whatIfRange }
        let unit = (raw < 0 ? moreRRSPRange : whatIfRange) >= Self.wideSide ? 500.0 : 100.0
        return inRange((raw / unit).rounded() * unit)
    }
    /// A side of the slider this long or longer moves in $500 steps; a shorter one in $100 steps.
    static let wideSide = 10_000.0

    public func whatIf(_ change: Double) -> WhatIf {
        let s = working.statutory
        guard change != 0, s.taxable > 0 else { return WhatIf(change: 0, tax: 0, cppAndEI: 0, net: 0) }
        let t = PayrollTables.withholding(on: working.pay.payDate, working.employment)
        func tax(_ a: Double, _ cpp: Double, _ ei: Double) -> Double {
            let x = t.annualTax(taxable: a, cppBase: cpp, ei: ei, employment: a)
            return x.federal + x.provincial
        }
        let before = tax(s.taxable, s.cppCredit, s.eiCredit)
        if change < 0 {
            let more = min(-change, s.taxable)
            let saved = before - tax(s.taxable - more, s.cppCredit, s.eiCredit)
            return WhatIf(change: -more, tax: -saved, cppAndEI: 0, net: more - saved)
        }
        let r = PayrollEngine.raise(working, change)
        return WhatIf(change: change, tax: r.tax, cppAndEI: r.cppAndEI, net: change - r.tax - r.cppAndEI - r.rrsp, rrsp: r.rrsp, matched: r.matched)
    }

    public struct TaxStep: Hashable, Sendable {
        public var from: Double, to: Double
        /// Tax on each dollar in the step: federal and provincial together.
        public var rate: Double
        public var tax: Double
    }

    /// Of every $100 of gross pay: deposited, RRSP, income tax, CPP and EI (and QPIP), other deductions; each to the dime,
    /// adding up to $100.
    public var perHundred: [Cents] {
        let pay = working.pay
        let parts = [pay.net, pay.total(.rrsp), pay.total(.incomeTax),
                     pay.total(.cpp) + pay.total(.cpp2) + pay.total(.ei) + pay.total(.qpip), pay.total(.deduction)]
        guard pay.gross > 0 else { return parts.map { _ in 0 } }
        // In dimes, the largest remainders rounded up, so they add to exactly 1,000 dimes.
        let exact = parts.map { Double($0) / Double(pay.gross) * 1000 }
        var dimes = exact.map { Int($0.rounded(.down)) }
        let short = 1000 - dimes.reduce(0, +)
        for i in exact.indices.sorted(by: { exact[$0] - Double(dimes[$0]) > exact[$1] - Double(dimes[$1]) }).prefix(max(0, short)) { dimes[i] += 1 }
        return dimes.map { Cents($0 * 10) }
    }

    /// The last pay of the year that takes any of a kind, when later pays in the year take none: the pay that finishes it.
    public func finishes(_ kind: PayItemKind) -> Day? {
        guard let last = year.lastIndex(where: { $0.pay.total(kind) > 0 }), last < year.count - 1 else { return nil }
        return year[last].pay.payDate
    }

    /// The pays this year that take some of a kind.
    public func paying(_ kind: PayItemKind) -> [YearPay] { year.filter { $0.pay.total(kind) > 0 } }

    /// From when no CPP, CPP2, EI or QPIP comes off for the rest of the year, if that's before the year's last pay.
    public var doneForTheYear: YearPay? {
        let kinds: [PayItemKind] = [.cpp, .cpp2, .ei, .qpip]
        guard let last = year.lastIndex(where: { y in kinds.contains { y.pay.total($0) > 0 } }), last < year.count - 1 else { return nil }
        return year[last + 1]
    }

    /// The same net on every pay from when CPP, CPP2, EI and QPIP are done to the year's end; nil when they differ (a
    /// month-end premium, a raise) or nothing is done before the year's last pay.
    public var steadyNet: Cents? {
        guard let done = doneForTheYear, let from = year.firstIndex(of: done) else { return nil }
        let nets = Set(year[from...].map(\.pay.net))
        return nets.count == 1 ? nets.first : nil
    }

    /// The year's gross, deposits and RRSP from pay.
    public var yearTotals: (gross: Cents, net: Cents, rrsp: Cents) {
        year.reduce((0, 0, 0)) { ($0.0 + $1.pay.gross, $0.1 + $1.pay.net, $0.2 + $1.pay.total(.rrsp)) }
    }
}

extension AppData {
    /// The plain story of a job's forecast pay scheduled for `day` (its key in `pays(of:through:)`). Nil when that pay
    /// has its statement, or none is scheduled that day.
    public func payStory(of p: PayrollProfile, scheduled day: Day) -> PayStory? {
        guard let w = payWorking(of: p, scheduled: day) else { return nil }
        let pay = w.pay
        let both = payrollPays(p, through: Day(pay.payDate.year + 1, 2, 1))
        let order = { (a: PayStory.YearPay, b: PayStory.YearPay) in (a.pay.payDate, a.scheduled) < (b.pay.payDate, b.scheduled) }
        // The pay before is the scheduled one: a bonus on its own day isn't what this pay is told against.
        let scheduled = both.scheduled.map { PayStory.YearPay(scheduled: $0.key, pay: $0.value.pay, isStatement: $0.value.isStatement) }.sorted(by: order)
        let all = (scheduled + both.between.map { PayStory.YearPay(scheduled: $0.payDate, pay: $0, isStatement: true) }).sorted(by: order)
        let at = scheduled.firstIndex { $0.scheduled == day && !$0.isStatement }
        let previous = at.flatMap { $0 > 0 ? scheduled[$0 - 1] : nil }
        let me = all.firstIndex { $0.scheduled == day && !$0.isStatement }
        let rest = me.map { all[($0 + 1)...].filter { $0.pay.payDate.year == pay.payDate.year }.map(\.pay) } ?? []
        let basedOn = p.statements.filter { $0.regularGross > 0 }.map(\.payDate).max()
        let start = rule(p.ruleID)?.schedule.start
        let range = PayrollEngine.whatIfRange(w)
        let left = contributionRoom(year: pay.payDate.year).rrspLeft.map { (PayrollEngine.d($0)).rounded(.down) }
        return PayStory(working: w, scheduled: day, basedOn: basedOn, previous: previous?.pay, previousIsEstimate: previous.map { !$0.isStatement } ?? false,
                        changes: previous.map { PayrollEngine.changes(from: $0.pay, to: pay, rest: rest, p, startsOn: start, pension: w.employment.pension) } ?? [],
                        year: all.filter { $0.pay.payDate.year == pay.payDate.year },
                        nextYear: all.first { $0.pay.payDate.year == pay.payDate.year + 1 },
                        taxSteps: PayrollEngine.taxSteps(w),
                        stepsAbove: PayrollEngine.taxSteps(w, from: w.statutory.taxable, to: w.statutory.taxable + range, raise: true),
                        whatIfRange: range,
                        rrspRoomLeft: left,
                        moreRRSPRange: PayrollEngine.moreRRSPRange(left: left, taxable: w.statutory.taxable, raise: range),
                        notTaxedYear: PayrollEngine.d(pay.gross) * Double(w.statutory.periods) - w.statutory.taxable,
                        rrspTaxSaving: -PayrollEngine.taxWith(w, rrspChange: -pay.total(.rrsp)).saved,
                        hundredMoreRRSPCosts: 10_000 - PayrollEngine.taxWith(w, rrspChange: 10_000).saved,
                        raise: p.yearlyRaise.flatMap { $0 == 0 ? nil : "\(PayrollEngine.pct($0)) raise each \(Day(2000, min(max(p.raiseMonth ?? 1, 1), 12), 1).monthName)" })
    }
}

extension PayrollEngine {
    /// The note beside a coming pay on the Pay screen: what changes from the pay before, worth pointing out.
    /// `pension` names the job's plan (`Province.pension`).
    public static func comingNote(from a: PayStatement?, to b: PayStatement, pension: String) -> String? {
        guard let a else { return nil }
        if b.payDate.year != a.payDate.year { return "New year: \(pension) and EI start again" }
        // Only a real drop counts; the pension and EI move by cents with the benefits on each pay.
        if a.total(.ei) > 0 && b.total(.ei) < a.total(.ei) / 2 { return b.total(.ei) == 0 ? "EI maxed out" : "EI reaches its maximum" }
        if a.total(.cpp) > 0 && b.total(.cpp) < a.total(.cpp) / 2 {
            return b.total(.cpp) == 0 ? "\(pension) maxed out" : "\(pension) reaches its maximum"
        }
        if a.total(.cpp2) > 0 && b.total(.cpp2) == 0 { return "\(pension)2 maxed out" }
        if b.gross != a.gross { return "Pay changes" }
        return nil
    }

    /// What moved the net from one pay to the next: the pay, CPP, EI, income tax with RRSP, and each other deduction.
    /// Each is a difference of lines, so they add up to the change in net exactly; a cause is named only where it's
    /// certain.
    /// `rest`, the year's pays after this one, says whether this one finishes CPP or EI for the year: none of them takes any.
    /// `startsOn` is the pay schedule's start, as the forecast has it; `pension` names the job's plan (`Province.pension`).
    static func changes(from a: PayStatement, to b: PayStatement, rest: [PayStatement], _ p: PayrollProfile,
                        startsOn: Day? = nil, pension: String = Province.ontario.pension) -> [PayStory.Change] {
        var out: [PayStory.Change] = []
        func add(_ label: String, _ amount: Cents) { if amount != 0 { out.append(.init(label: label, amount: amount)) } }
        let newYear = b.payDate.year != a.payDate.year
        let gross = b.gross - a.gross
        if gross != 0 {
            let now = p.forecastSalary(on: b.payDate, startsOn: startsOn), then = p.forecastSalary(on: a.payDate, startsOn: startsOn)
            // Only when both pays are just the salary: a bonus or overtime on either would be in the difference too.
            if gross > 0, let r = p.yearlyRaise, now.set == then.set, now.raises > then.raises, a.gross == then.gross, b.gross == now.gross {
                add("Your \(pct(r)) raise", gross)
            } else if let set = now.set, now.set != then.set, now.raises == 0, p.raises.contains(where: { $0.from == set }),
                      a.gross == then.gross, b.gross == now.gross {
                // The pay a raise you recorded starts on, both pays just the salary.
                add(gross > 0 ? "The raise you recorded from \(set.medium)" : "The pay change you recorded from \(set.medium)", gross)
            } else {
                add(gross > 0 ? "More pay" : "Less pay", gross)
            }
        }
        func took(_ s: PayStatement, _ k: PayItemKind) -> Cents { s.total(k) }
        let cpp = (took(b, .cpp) + took(b, .cpp2)) - (took(a, .cpp) + took(a, .cpp2))
        let ei = took(b, .ei) - took(a, .ei), qpip = took(b, .qpip) - took(a, .qpip)
        // None of the year's pays after this one takes any: a pay that takes none for a while isn't the end of it.
        func noneLater(_ k: PayItemKind) -> Bool { rest.allSatisfy { $0.total(k) == 0 } }
        func finishes(_ k: PayItemKind) -> Bool { took(b, k) > 0 && !rest.isEmpty && noneLater(k) }
        func done(_ k: PayItemKind) -> Bool { took(a, k) > 0 && took(b, k) == 0 && noneLater(k) }
        func restarts(_ k: PayItemKind) -> Bool { newYear && took(a, k) == 0 && took(b, k) > 0 }
        func label(_ name: String, _ k: PayItemKind) -> String {
            done(k) ? "\(name) done for the year" : finishes(k) ? "\(name) finishes this pay" : restarts(k) ? "\(name) starts again" : name
        }
        // Both stopped in December and start again: the year before's maximums were reached.
        if newYear && took(a, .cpp) + took(a, .cpp2) == 0 && took(b, .cpp) > 0 && restarts(.ei) {
            add("\(pension) and EI start again each January", -(cpp + ei))
        } else {
            add(cppLabel(a, b, finishes: finishes(.cpp), finishes2: finishes(.cpp2), done: done(.cpp), done2: done(.cpp2), name: pension), -cpp)
            add(label("EI", .ei), -ei)
        }
        add(label("QPIP", .qpip), -qpip)
        let tax = took(b, .incomeTax) - took(a, .incomeTax), rrsp = took(b, .rrsp) - took(a, .rrsp)
        add(rrsp == 0 ? "Income tax" : tax == 0 ? "RRSP" : "Income tax and RRSP", -(tax + rrsp))
        var names: [String] = []
        for i in (a.items + b.items) where i.kind == .deduction && !names.contains(Catalog.key(i.name)) { names.append(Catalog.key(i.name)) }
        for key in names {
            let was = a.items.filter { $0.kind == .deduction && Catalog.key($0.name) == key }.reduce(0) { $0 + $1.amount }
            let now = b.items.filter { $0.kind == .deduction && Catalog.key($0.name) == key }.reduce(0) { $0 + $1.amount }
            let name = (b.items + a.items).first { $0.kind == .deduction && Catalog.key($0.name) == key }?.name ?? key
            add(was == 0 ? "\(name) starts" : now == 0 ? "No \(name) this pay" : name, -(now - was))
        }
        return out.sorted { abs($0.amount) > abs($1.amount) }
    }

    static func cppLabel(_ a: PayStatement, _ b: PayStatement, finishes: Bool, finishes2: Bool, done: Bool, done2: Bool,
                         name: String = "CPP") -> String {
        let (c0, c1, s0, s1) = (a.total(.cpp), b.total(.cpp), a.total(.cpp2), b.total(.cpp2))
        if b.payDate.year != a.payDate.year { return c0 + s0 == 0 && c1 > 0 ? "\(name) starts again" : name }
        if done {
            // The second amount can start on the pay that finishes the first: then it goes on, it doesn't start.
            return s1 == 0 ? "\(name) done for the year"
                : s0 == 0 ? "\(name) done; a second, smaller \(name) amount starts" : "\(name) done; the second, smaller amount goes on"
        }
        if finishes && c1 < c0 { return "\(name) finishes this pay" }
        if s0 == 0 && s1 > 0 { return "A second, smaller \(name) amount starts" }
        if done2 { return "The second \(name) amount is done" }
        if finishes2 && s1 < s0 { return "The second \(name) amount finishes this pay" }
        return name
    }

    static func pct(_ r: Double) -> String { trimmed(r * 100, 2) + "%" }

    /// The year's taxable income as steps of tax a dollar, from the same formula with the same CPP and EI credits: the
    /// credits show as dollars without tax at the start, a surtax or a premium as the steps they make. Each step's rate
    /// is its tax over its width, so the area under the steps is the year's tax.
    /// With `raise`, the dollars past the year's taxable income are a raise's: the tax on each takes in the CPP and EI
    /// credits it brings and the enhanced CPP it takes off, as `PayStory.whatIf` does.
    static func taxSteps(_ w: ForecastWorking, from start0: Double = 0, to end0: Double? = nil, raise: Bool = false) -> [PayStory.TaxStep] {
        let s = w.statutory
        let end = end0 ?? s.taxable
        guard s.taxable > 1, end > start0 + 1, s.taxedBy == w.employment else { return [] }
        let t = PayrollTables.withholding(on: w.pay.payDate, w.employment)
        func tax(_ a: Double) -> Double {
            if raise, a > s.taxable { return tax(s.taxable) + Self.raise(w, a - s.taxable).tax }
            let x = t.annualTax(taxable: a, cppBase: s.cppCredit, ei: s.eiCredit, employment: a)
            return x.federal + x.provincial
        }
        func rate(_ a: Double, _ b: Double) -> Double { b > a ? ((tax(b) - tax(a)) / (b - a) * 2000).rounded() / 2000 : 0 }
        // Each $100, then each dollar where the rate changes inside one, so a step starts on its dollar.
        var edges: [Double] = [start0]
        var a = start0, last = rate(start0, min(start0 + 100, end))
        while a < end {
            let b = min(a + 100, end)
            let r = rate(a, b)
            if r != last {
                var x = a
                while x < b, rate(x, min(x + 1, b)) == last { x += 1 }
                if x > edges.last! { edges.append(x) }
                last = r
            }
            a = b
        }
        edges.append(end)
        // Steps found by their rounded rate; the rate drawn is worked out at the end.
        var steps: [PayStory.TaxStep] = []
        var carried: Double?
        for (from, to) in zip(edges, edges.dropFirst()) where to > from {
            let r = rate(from, to), start = carried ?? from
            // A dollar or two where two rates meet goes with the step before it, or with the one after where the step
            // before is the dollars without tax, so those stay without.
            if to - from < 5, let prev = steps.last, prev.rate != 0 {
                steps[steps.count - 1] = .init(from: prev.from, to: to, rate: prev.rate, tax: tax(to) - tax(prev.from))
                continue
            }
            if to - from < 5, to < end { carried = start; continue }
            carried = nil
            if let prev = steps.last, prev.rate == r {
                steps[steps.count - 1] = .init(from: prev.from, to: to, rate: r, tax: tax(to) - tax(prev.from))
            } else {
                steps.append(.init(from: start, to: to, rate: r, tax: tax(to) - tax(start)))
            }
        }
        return steps.map { .init(from: $0.from, to: $0.to, rate: abs($0.tax) < 0.005 ? 0 : $0.tax / ($0.to - $0.from), tax: $0.tax) }
    }

    /// How far the what-if goes either way: the roundest amount up to a quarter of the taxable year, $2,000 at least.
    /// A raise of `change` dollars a year: the income tax it adds, the CPP, CPP2 and EI it brings, and the RRSP it puts in
    /// at the pay's rates, as a forecast pay works them out. Your RRSP comes off taxable income; your employer's match is
    /// pay for CPP and EI and comes off again. The enhanced part of CPP and the second amount come off taxable income; the
    /// base part and EI are credits, up to their maximums.
    static func raise(_ w: ForecastWorking, _ change: Double) -> (tax: Double, cppAndEI: Double, rrsp: Double, matched: Double) {
        let s = w.statutory
        guard change > 0 else { return (0, 0, 0, 0) }
        let gross = d(w.pay.gross)
        let rrsp = gross > 0 ? change * d(w.pay.total(.rrsp)) / gross : 0
        let matched = gross > 0 ? change * d(w.pay.items.filter(\.isEmployerRRSP).reduce(0) { $0 + $1.amount }) / gross : 0
        let t = PayrollTables.withholding(on: w.pay.payDate, w.employment)
        func tax(_ a: Double, _ cpp: Double, _ ei: Double) -> Double {
            let x = t.annualTax(taxable: a, cppBase: cpp, ei: ei, employment: a)
            return x.federal + x.provincial
        }
        let p = Double(s.periods), pension = s.pensionable * p, insured = s.insurable * p
        let (c0, d0, e0) = yearCPPAndEI(pensionable: pension, insurable: insured, t)
        let (c1, d1, e1) = yearCPPAndEI(pensionable: pension + change + matched, insurable: insured + change + matched, t)
        let enhanced = (c1 - c0) * (t.cppRate - t.cppBaseRate) / t.cppRate + (d1 - d0)
        let after = tax(s.taxable + change - rrsp - enhanced, min(s.cppCredit + (c1 - c0) * t.cppBaseRate / t.cppRate, t.cppBaseMax),
                        min(s.eiCredit + (e1 - e0), t.eiMax))
        return (after - tax(s.taxable, s.cppCredit, s.eiCredit), (c1 - c0) + (d1 - d0) + (e1 - e0), rrsp, matched)
    }

    /// How far more RRSP goes: the room left, none past it, never more than the taxable year; without a limit, `raise`.
    static func moreRRSPRange(left: Double?, taxable: Double, raise: Double) -> Double {
        guard let left else { return raise }
        return min(max(0, left), max(0, taxable).rounded(.down))
    }

    static func whatIfRange(_ w: ForecastWorking) -> Double {
        let quarter = w.statutory.taxable / 4
        return [50_000, 25_000, 20_000, 10_000, 5_000, 2_000].first { Double($0) <= quarter }.map(Double.init) ?? 2_000
    }

    /// A whole year's CPP, second CPP amount and EI on a year's pensionable and insurable pay, each up to its maximum.
    static func yearCPPAndEI(pensionable: Double, insurable: Double, _ t: PayrollTables) -> (cpp: Double, cpp2: Double, ei: Double) {
        (min(max(0, t.cppRate * (pensionable - t.cppExemption)), t.cppMax),
         min(max(0, (min(pensionable, t.yampe) - t.ympe) * t.cpp2Rate), t.cpp2Max),
         min(max(0, t.eiRate * insurable), t.eiMax))
    }

    /// This pay's income tax with your RRSP contribution changed by `rrspChange`: how much it saves (positive: less tax).
    static func taxWith(_ w: ForecastWorking, rrspChange: Cents) -> (tax: Cents, saved: Cents) {
        let pay = w.pay
        let benefits = pay.items.filter { $0.kind == .benefit }
        let rrsp = c(w.statutory.rrsp) + rrspChange
        let s = statutoryWorking(gross: pay.gross, benefits: benefits.reduce(0) { $0 + $1.amount },
                                 insurable: benefits.filter(\.isInsurable).reduce(0) { $0 + $1.amount },
                                 rrsp: max(0, rrsp), ytd: w.yearToDate, periods: w.statutory.periods,
                                 tables: PayrollTables.withholding(on: pay.payDate, w.employment))
        return (s.tax, w.statutory.tax - s.tax)
    }
}
