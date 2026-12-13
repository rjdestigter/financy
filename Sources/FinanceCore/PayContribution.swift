import Foundation

extension PayStory {
    /// How one pay's CPP, CPP2 or EI is worked out, for "Show the math": what counts, the rate and its parts, and where
    /// the year stands against its maximum. In dollars as worked out; the amount taken off is in cents, as on the pay.
    public struct Contribution: Hashable, Sendable {
        public enum How: Hashable, Sendable {
            /// The whole sum: what counts times the rate.
            case sum
            /// This pay reaches the year's maximum, so it takes only what was left of it.
            case rest
            /// The year's maximum was paid before this pay.
            case done
            /// Nothing counts this pay: for CPP, pay under the part of each pay it skips; for CPP2, a year not yet past
            /// the first ceiling.
            case nothing
        }
        /// A part of CPP's rate, and what it comes to this pay. The parts add up to the amount to the cent.
        public struct Part: Hashable, Sendable {
            public var rate: Double
            public var amount: Cents
            /// The base part counts for a tax credit; the enhanced part comes off taxable income.
            public var enhanced: Bool
        }
        public var kind: PayItemKind
        public var payDate: Day
        public var how: How
        public var amount: Cents
        /// What it's on this pay: pay and taxable benefits (CPP), pay and insurable benefits (EI), or what this pay brings
        /// the year past the first ceiling (CPP2).
        public var base: Double
        /// What comes off before the rate: the part of each pay CPP skips. Zero for the others.
        public var less: Double
        public var rate: Double
        /// CPP's rate in its base and enhanced parts; empty for CPP2 and EI.
        public var parts: [Part]
        /// The rate's sum, before the year's maximum.
        public var uncapped: Double
        public var max: Double
        /// What was left of the maximum before this pay.
        public var left: Double
        /// What was paid this year before this pay: on statements, and in forecast pays.
        public var fromStatements: Double, fromForecasts: Double
        /// What the year's pays take in all, this one and the forecast ones after it included.
        public var yearTotal: Double
        /// The pay that reaches the year's maximum, if one does this year.
        public var reachesMax: Day?
        /// The pay it starts on, when that's later this year (CPP2, once the year's pay passes the first ceiling).
        public var starts: Day?
        /// The year's pay it's on: up to `ceiling` (CPP, EI), between `floor` and `ceiling` (CPP2). CPP skips its first
        /// `yearExemption`.
        public var floor: Double, ceiling: Double, yearExemption: Double
        public var periods: Int
        /// For CPP2: the year's pay was past the first ceiling before this pay, so taking none is a pause (no pay that
        /// counts this pay), not a start still to come.
        public var pastFloor: Bool

        /// What was paid this year before this pay, both kinds.
        public var before: Double { fromStatements + fromForecasts }
    }

    /// The stub's lines for "Show the math": with a CPP2 line at nothing after CPP's when CPP2 starts later this year,
    /// so its box can say when.
    public var mathLines: [ForecastWorking.Line] {
        var lines = working.lines
        if !lines.contains(where: { $0.kind == .cpp2 }), let c = contribution(.cpp2), c.starts != nil {
            let line = ForecastWorking.Line(name: working.employment == .quebec ? "QPP2" : "CPP2", kind: .cpp2, amount: 0,
                                            note: c.pastFloor ? "none this pay" : "not yet this year")
            lines.insert(line, at: (lines.firstIndex { $0.kind == .cpp }).map { $0 + 1 } ?? lines.count)
        }
        return lines
    }

    /// How this pay's CPP, CPP2 or EI is worked out; nil for any other kind.
    public func contribution(_ kind: PayItemKind) -> Contribution? {
        guard [.cpp, .cpp2, .ei].contains(kind) else { return nil }
        let s = working.statutory, pay = working.pay, y = working.yearToDate
        let (base, less, rate, uncapped, max, left): (Double, Double, Double, Double, Double, Double) = switch kind {
        case .cpp: (s.pensionable, s.cppExemption, s.cppRate, s.cppUncapped, s.cppMax, s.cppLeft)
        case .cpp2: (s.cpp2Earnings, 0, s.cpp2Rate, s.cpp2Earnings * s.cpp2Rate, s.cpp2Max, s.cpp2Left)
        default: (s.insurable, 0, s.eiRate, s.eiRate * s.insurable, s.eiMax, s.eiLeft)
        }
        let amount = pay.total(kind)
        let i = year.firstIndex { $0.scheduled == scheduled && !$0.isStatement } ?? year.count
        let paidBefore = PayrollEngine.d(kind == .cpp ? y.cpp : kind == .cpp2 ? y.cpp2 : y.ei)
        // The year as payroll counts it, pay by pay: a statement's own year-to-date figures win over the sum before it.
        // Statements on their own too: a statement without the figure adds its amount to theirs, not to the forecasts'.
        var run = PayYearToDate(), statements = PayYearToDate(), reaches: Day?
        func value(_ y: PayYearToDate) -> Double { PayrollEngine.d(kind == .cpp ? y.cpp : kind == .cpp2 ? y.cpp2 : y.ei) }
        for (j, p) in year.enumerated() {
            run.add(p.pay)
            if j < i, p.isStatement { statements.add(p.pay) }
            // The pay that reaches the maximum; a later pay that still takes some means it wasn't reached there.
            if let r = reaches, p.pay.payDate > r, p.pay.total(kind) > 0 { reaches = nil }
            if reaches == nil, value(run) >= max - 0.005, p.pay.total(kind) > 0 { reaches = p.pay.payDate }
        }
        let yearTotal = value(run), onStatements = value(statements)
        let how: Contribution.How = left < 0.005 ? .done : uncapped < 0.005 ? .nothing
            : PayrollEngine.c(uncapped) > amount ? .rest : .sum
        // The base part to the cent (what counts at its rate, or its share of what was left), the enhanced part the
        // rest, so the two add up to what's taken off.
        var parts: [Contribution.Part] = []
        if kind == .cpp, amount > 0, s.cppRate > 0 {
            let basePart = how == .sum ? PayrollEngine.c((base - less) * s.cppBaseRate)
                : PayrollEngine.c(PayrollEngine.d(amount) * s.cppBaseRate / s.cppRate)
            parts = [.init(rate: s.cppBaseRate, amount: basePart, enhanced: false),
                     .init(rate: s.cppRate - s.cppBaseRate, amount: amount - basePart, enhanced: true)]
        }
        let starts = amount > 0 ? nil : year[i...].dropFirst().first { $0.pay.total(kind) > 0 }?.pay.payDate
        let t = PayrollTables.withholding(on: pay.payDate, working.employment)
        return Contribution(kind: kind, payDate: pay.payDate, how: how, amount: amount, base: base, less: less, rate: rate, parts: parts, uncapped: uncapped,
                            max: max, left: left, fromStatements: min(onStatements, paidBefore),
                            fromForecasts: Swift.max(0, paidBefore - onStatements),
                            yearTotal: yearTotal, reachesMax: reaches, starts: starts,
                            floor: kind == .cpp2 ? s.ympe : 0,
                            ceiling: kind == .cpp ? s.ympe : kind == .cpp2 ? s.yampe : (s.eiRate > 0 ? s.eiMax / s.eiRate : 0),
                            yearExemption: kind == .cpp ? t.cppExemption : 0, periods: s.periods,
                            pastFloor: kind == .cpp2 && PayrollEngine.d(y.pensionable) >= s.ympe)
    }
}
