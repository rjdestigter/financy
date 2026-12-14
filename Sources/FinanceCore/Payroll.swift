import Foundation

// Pay statements and the pay calculator. Each statement is kept on your payroll profile, and its deposit is split
// into gross pay and what came off it (income tax, CPP, EI, RRSP, benefit premiums). Future pays are worked out the way
// payroll does it: the CRA's formulas (T4127, option 1) with that year's tables, so the forecast follows CPP and EI
// reaching their yearly maximums and starting again in January.

public enum PayItemKind: String, Codable, CaseIterable, Sendable {
    /// Pay: regular, sabbatical, overtime, a bonus paid in cash.
    case earning
    /// Income tax withheld. Most statements have one line for federal and provincial together; a Quebec statement
    /// has two, each an item of this kind. `cpp` and `cpp2` are QPP and its second contribution there.
    case incomeTax, cpp, cpp2, ei
    /// Quebec's parental insurance (QPIP, RQAP in French), taken off beside a lower EI premium. Quebec statements only.
    case qpip
    /// Your contribution to a group RRSP, taken off the pay.
    case rrsp
    /// Anything else taken off: benefit premiums, long-term disability, co-pays.
    case deduction
    /// A taxable benefit you don't get as cash (your employer's RRSP match, life insurance): it's taxed, not paid.
    case benefit

    public var label: String {
        switch self {
        case .earning: "Pay"
        case .incomeTax: "Income tax"
        case .cpp: "CPP"
        case .cpp2: "CPP2"
        case .ei: "EI"
        case .qpip: "QPIP"
        case .rrsp: "RRSP"
        case .deduction: "Deduction"
        case .benefit: "Taxable benefit"
        }
    }
    /// Taken off the pay.
    public var isDeduction: Bool { self != .earning && self != .benefit }
    public var isStatutory: Bool { [.incomeTax, .cpp, .cpp2, .ei, .qpip].contains(self) }
    /// The category it's filed under.
    public var role: CategoryRole? {
        switch self {
        case .earning: .salary
        case .incomeTax: .incomeTax
        case .cpp, .cpp2: .cpp
        // Filed with EI, which it takes the place of for parental leave.
        case .ei, .qpip: .ei
        case .rrsp: .rrspContribution
        case .deduction: .payrollBenefits
        case .benefit: nil
        }
    }
}

public struct PayItem: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: PayItemKind
    /// This pay's amount, positive, except an earning taken back (unpaid leave), which is negative as printed.
    /// Zero when the statement only shows a year-to-date figure.
    public var amount: Cents
    public var yearToDate: Cents?
    public var hours: Double?

    public init(id: UUID = UUID(), name: String, kind: PayItemKind, amount: Cents, yearToDate: Cents? = nil, hours: Double? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.amount = amount; self.yearToDate = yearToDate; self.hours = hours
    }

    /// A benefit that counts as insurable earnings for EI: your employer's RRSP match and cash-like rewards.
    /// Insurance premiums and wellness or spending accounts don't.
    public var isInsurable: Bool {
        guard kind == .benefit else { return kind == .earning }
        return namesRRSP || namesBonus
    }
    var namesBonus: Bool { Catalog.key(name).contains("bonus") }
    /// Pay that isn't expected again: a bonus or back pay by its name, in English or French, or pay taken back (a negative
    /// line, such as unpaid leave). Any other name is regular pay: sabbatical and vacation take the place of it, and
    /// overtime and commission come again.
    public var isOneTimePay: Bool {
        guard kind == .earning else { return false }
        if amount < 0 || namesBonus { return true }
        let k = Catalog.key(name.folding(options: .diacriticInsensitive, locale: nil))
        let words = Set(k.split(separator: " ").map(String.init))
        if !words.isDisjoint(with: ["backpay", "retro", "boni", "bonis", "bonification", "bonifications"]) { return true }
        if words.contains(where: { $0.hasPrefix("retroacti") }) { return true }
        // "Prime" is a bonus, but a "prime de quart" is a shift premium, and a "rappel au travail" is call-back pay.
        if k == "prime" || k == "primes" { return true }
        if " \(k) ".contains(" call back pay ") { return false }
        return ["back pay", "prime annuelle", "prime de rendement", "prime au rendement", "prime de performance", "prime de fin d annee",
                "prime de signature", "prime d embauche", "prime exceptionnelle",
                "rappel de salaire", "rappel de paie", "rappel de paye", "rappel de traitement",
                "arrieres de salaire", "arriere de salaire", "arrieres de paie", "arrieres de paye"].contains { " \(k) ".contains(" \($0) ") }
    }
    /// The employer's RRSP contribution: a taxable benefit that also counts as your own RRSP contribution.
    public var isEmployerRRSP: Bool { kind == .benefit && namesRRSP }
    /// Named for an RRSP, or a REER as a statement in French has it ("Cotisation REER employeur"). REER as a word
    /// of its own: "Career" has it inside.
    var namesRRSP: Bool {
        let k = Catalog.key(name)
        return k.contains("rrsp") || k.split(separator: " ").contains("reer")
    }
}

/// One pay, from a statement or worked out ahead.
public struct PayStatement: Codable, Hashable, Sendable, Identifiable {
    /// A QPIP line: the statement is from a Quebec employer, wherever you live.
    public var hasQPIP: Bool { items.contains { $0.kind == .qpip } }
    public var id: UUID
    public var payDate: Day
    public var from: Day?
    public var to: Day?
    public var items: [PayItem]
    /// What was deposited.
    public var net: Cents
    /// The statement PDF, in the app's documents folder.
    public var document: String?
    public var note: String

    public init(id: UUID = UUID(), payDate: Day, from: Day? = nil, to: Day? = nil, items: [PayItem], net: Cents,
                document: String? = nil, note: String = "") {
        self.id = id; self.payDate = payDate; self.from = from; self.to = to; self.items = items; self.net = net
        self.document = document; self.note = note
    }

    public func total(_ kind: PayItemKind) -> Cents { items.filter { $0.kind == kind }.reduce(0) { $0 + $1.amount } }
    public var gross: Cents { total(.earning) }
    /// Gross pay without a bonus or back pay: what the next pay can be expected to have.
    public var regularGross: Cents { items.filter { $0.kind == .earning && !$0.isOneTimePay }.reduce(0) { $0 + $1.amount } }
    /// Regular pay less any taken back (unpaid leave): what RRSP taken off this pay is a share of.
    var contributionBase: Cents { items.filter { $0.kind == .earning && (!$0.isOneTimePay || $0.amount < 0) }.reduce(0) { $0 + $1.amount } }
    /// Has a bonus, back pay or pay taken back, even when they cancel out: its RRSP isn't a share of regular pay alone.
    var hasOneTimePay: Bool { items.contains { $0.isOneTimePay && $0.amount != 0 } }
    /// Only a bonus or back pay: it says nothing about a regular pay.
    var isOnlyOneTime: Bool { gross > 0 && regularGross == 0 }
    /// Whether it can be a pay day's: one with only a bonus or back pay never is, as that day's regular pay is still to come.
    public var isForAPayDay: Bool { !isOnlyOneTime }
    /// How many days a statement's pay date can be from its pay day or deposit: a pay moved off a weekend or holiday.
    public static let nearDays = 4
    func isNear(_ d: Day) -> Bool { abs(payDate.days(until: d)) <= Self.nearDays }
    public var deductions: Cents { items.filter(\.kind.isDeduction).reduce(0) { $0 + $1.amount } }
    public var benefits: Cents { total(.benefit) }
    /// Gross less everything taken off: what should have been deposited.
    public var computedNet: Cents { gross - deductions }
    /// The second pay of the month (benefit premiums often come off only that one).
    public var isMonthEnd: Bool { payDate.day > 20 }
    public var statutory: Cents { items.filter(\.kind.isStatutory).reduce(0) { $0 + $1.amount } }
}

public struct SalaryStep: Codable, Hashable, Sendable {
    public var from: Day
    /// Gross pay per period.
    public var gross: Cents
    public init(from: Day, gross: Cents) { self.from = from; self.gross = gross }
}

public struct PayrollProfile: Codable, Hashable, Sendable {
    public var employer: String
    /// The recurring item the pay is deposited by.
    public var ruleID: UUID?
    public var periodsPerYear: Int
    /// Gross pay per period, and when it changed.
    public var salary: [SalaryStep]
    /// Your RRSP contribution as a share of gross pay.
    public var rrspRate: Double
    /// Your employer's match, as a share of gross pay.
    public var employerRRSPRate: Double
    public var statements: [PayStatement]
    /// Where this job's tax is withheld: Quebec for a Quebec employer, whose statements have QPIP, wherever you
    /// live; otherwise where you live.
    public func employment(_ home: Province) -> Province {
        statements.contains(where: \.hasQPIP) ? .quebec : home
    }
    /// For the year-end estimate: income outside this job (interest, say) and RRSP contributions you make yourself.
    public var otherIncome: Cents
    public var extraRRSP: Cents
    /// From your last notice of assessment.
    public var rrspRoom: Cents?
    public var rrspRoomYear: Int?
    /// Where the RRSP contributions taken from each pay go (yours and your employer's). Set, the forecast puts them in
    /// on each pay day until your last day at the job.
    public var rrspAccountID: UUID? = nil
    /// The raise you expect each year (0.025: 2.5%), from `raiseMonth` (January when not set). Forecast pays grow by it
    /// after your last known salary. Nil: no raises.
    public var yearlyRaise: Double? = nil
    public var raiseMonth: Int? = nil
    /// The month the yearly raise lands, 1–12: January when not set.
    public var raiseMonthNumber: Int { min(max(raiseMonth ?? 1, 1), 12) }

    /// The first day a yearly raise lands after `day`, or after the job starts (`startsOn`) if that's later, as
    /// `forecastSalary` counts them: after a recorded raise, the yearly ones start again from it.
    public func nextYearlyRaise(after day: Day, startsOn: Day? = nil) -> Day {
        let from = max(day, startsOn ?? day)
        let first = Day(from.year, raiseMonthNumber, 1)
        return first > from ? first : first.adding(months: 12)
    }

    public init(employer: String, ruleID: UUID? = nil, periodsPerYear: Int = 24, salary: [SalaryStep] = [],
                rrspRate: Double = 0, employerRRSPRate: Double = 0, statements: [PayStatement] = [],
                otherIncome: Cents = 0, extraRRSP: Cents = 0) {
        self.employer = employer; self.ruleID = ruleID; self.periodsPerYear = periodsPerYear; self.salary = salary
        self.rrspRate = rrspRate; self.employerRRSPRate = employerRRSPRate; self.statements = statements
        self.otherIncome = otherIncome; self.extraRRSP = extraRRSP
    }

    public func gross(on d: Day) -> Cents {
        salary.sorted { $0.from < $1.from }.last { $0.from <= d }?.gross ?? salary.first?.gross ?? 0
    }

    /// Gross pay for a forecast pay: the salary then, with a raise for each raise month since it was set.
    /// A job that starts later (`startsOn`) pays the salary as set when it starts; raises come after that.
    public func forecastGross(on d: Day, startsOn: Day? = nil) -> Cents { forecastSalary(on: d, startsOn: startsOn).gross }

    /// The same, with where it comes from: the salary as set (`base`, from `set`) and how many raises are on it.
    /// Yearly raises count from the newest of: when the salary was set, when the job starts, and the newest statement
    /// with regular pay by then (a statement showing the same pay after a raise month says it didn't come). Before a
    /// raise you've recorded, pays stay at the salary they're on: the one you know of takes the place of the yearly
    /// ones expected until it. From it, the yearly raise goes on.
    /// `paidDays` is `regularPayDays`, passed in by a forecast of many pays so it's worked out once.
    func forecastSalary(on d: Day, startsOn: Day? = nil, paidDays: [Day]? = nil) -> (gross: Cents, base: Cents, set: Day?, raises: Int) {
        let base = gross(on: d)
        let set = salary.sorted { $0.from < $1.from }.last { $0.from <= d }?.from ?? salary.first?.from
        let paid = paidDays ?? regularPayDays
        guard let raise = yearlyRaise, raise != 0, !hasRaise(after: d, known: known(paid)) else { return (base, base, set, 0) }
        let start = set ?? d
        let seen = paid.last { $0 <= d }
        let from = max(start, startsOn ?? start, seen ?? start)
        let month = raiseMonthNumber
        var n = 0
        for y in from.year...max(from.year, d.year) {
            let r = Day(y, month, 1)
            if r > from && r <= d { n += 1 }
        }
        return (n == 0 ? base : Self.raised(base, by: raise, times: n), base, set, n)
    }

    /// `base` after `n` yearly raises of `raise`, kept between nothing and `largestRaisedGross` (or `base`, if it's
    /// more), so a large raise over a long forecast stops growing instead of running out of whole cents (#349). A cut
    /// of all of it or more leaves nothing, every year after.
    public static func raised(_ base: Cents, by raise: Double, times n: Int) -> Cents {
        let most = max(base, largestRaisedGross)
        let grown = Double(base) * pow(max(1 + raise, 0), Double(n))
        // Compared in Double, but the most is returned as it is: as a Double it can round past every whole cent.
        guard !grown.isNaN, grown < Double(most) else { return grown.isNaN ? 0 : most }
        return Cents(max(grown, 0).rounded())
    }

    /// Where what's known of the salary ends and raises you've recorded begin: the newest statement with regular pay,
    /// or for a job without statements the gross set for it.
    public var salaryKnownOn: Day? { known(regularPayDays) }

    /// The pay days of statements with regular pay, oldest first.
    var regularPayDays: [Day] { statements.filter { $0.regularGross > 0 }.map(\.payDate).sorted() }

    func known(_ paidDays: [Day]) -> Day? { paidDays.last ?? salary.map(\.from).min() }

    /// Raises you've recorded: salary changes after the newest statement with regular pay (for a job without
    /// statements, after the gross set for it), oldest first. A statement from on or after one's day takes over from it.
    public var raises: [SalaryStep] {
        guard let known = salaryKnownOn else { return [] }
        return salary.filter { $0.from > known }.sorted { $0.from < $1.from }
    }

    /// Whether a raise you've recorded is still to come after `d`. A later salary step learned from a statement isn't
    /// one: pays between statements still get the yearly raise.
    func hasRaise(after d: Day, known: Day?) -> Bool {
        guard let known else { return false }
        return salary.contains { $0.from > d && $0.from > known }
    }

    /// Records a raise: the gross a pay from the day it takes effect. One already on that day is replaced. A day on or
    /// before what's known of the salary isn't a raise to record: a statement from then says what it was.
    /// Also refused: one that would look like pay an older Financy took for salary (`oneTimePayClash`), which opening
    /// the file takes out.
    @discardableResult
    public mutating func recordRaise(from day: Day, gross: Cents) -> Bool {
        guard gross > 0, gross <= Self.largestRaisedGross, let known = salaryKnownOn, day > known,
              oneTimePayClash(from: day, gross: gross) == nil else { return false }
        salary.removeAll { $0.from == day }
        salary.append(SalaryStep(from: day, gross: gross))
        salary.sort { $0.from < $1.from }
        return true
    }

    /// A raise you'd recorded that the newest statement took over from at another gross: payroll may not have put it
    /// through yet. It's still in the salary, before the statement: a salary change dated after the statement before
    /// (or after the gross first set, for a job's first statement) and on no statement's day. Only the newest
    /// statement's, so the next one (a bonus on its own too) puts it away; and only once the statement's pay is the
    /// salary from its day, as filing it makes it. A raise from the statement's own day can't be told: the salary
    /// keeps one amount a day, and the statement's is it.
    public var replacedRaise: (raise: SalaryStep, statement: PayStatement)? {
        let paid = statements.filter { $0.regularGross > 0 }.sorted { $0.payDate < $1.payDate }
        guard let newest = paid.last, !statements.contains(where: { $0.payDate > newest.payDate }),
              let before = paid.dropLast().last?.payDate ?? salary.map(\.from).min() else { return nil }
        let days = Set(paid.map(\.payDate))
        guard let raise = salary.filter({ $0.from > before && $0.from <= newest.payDate && !days.contains($0.from) }).max(by: { $0.from < $1.from }),
              raise.gross != newest.regularGross, gross(on: newest.payDate) == newest.regularGross else { return nil }
        return (raise, newest)
    }

    /// The most a raise can make a pay, recorded or yearly: $10 million. Far past any salary, and small enough that
    /// decades of pays add up without running out of whole cents.
    public static let largestRaisedGross: Cents = 1_000_000_000

    /// Forgets the raise the newest statement took over from (`replacedRaise`): what the statement shows stands.
    public mutating func forgetReplacedRaise() {
        guard let r = replacedRaise?.raise else { return }
        salary.removeAll { $0 == r }
    }

    public mutating func removeRaise(from day: Day) {
        guard let known = salaryKnownOn, day > known else { return }
        salary.removeAll { $0.from == day }
    }

    /// Sets the gross a pay of a job without statements, from today: what it was paid before goes, raises you've
    /// recorded for later stay.
    public mutating func setGross(_ gross: Cents, today: Day) {
        salary.removeAll { $0.from <= today }
        salary.insert(SalaryStep(from: today, gross: gross), at: 0)
    }

    /// The statement for a pay day: on it, or within a few days (a pay moved off a weekend). `taken` are other pay
    /// days' already.
    public func statement(near d: Day, except taken: Set<UUID> = []) -> PayStatement? {
        nearest(to: d) { !taken.contains($0.id) }
    }

    /// The statement for a pay day as `statement(near:)` gives it, never one that can't be a pay day's (`isForAPayDay`).
    public func payDayStatement(near d: Day, except taken: Set<UUID> = []) -> PayStatement? {
        nearest(to: d) { $0.isForAPayDay && !taken.contains($0.id) }
    }

    /// A statement that can't be a pay day's, deposited at its net near this day: that deposit is no pay day's either.
    public func notAPayDays(_ net: Cents, near d: Day) -> PayStatement? {
        statements.first { $0.net == net && $0.isNear(d) && !$0.isForAPayDay }
    }

    private func nearest(to d: Day, where keep: (PayStatement) -> Bool) -> PayStatement? {
        statements.filter { $0.isNear(d) && keep($0) }.min { abs($0.payDate.days(until: d)) < abs($1.payDate.days(until: d)) }
    }

    /// Learns the salary and RRSP rates from the newest statement with regular pay. A bonus or back pay isn't part of
    /// the salary. RRSP taken off one is in the same line as the rest, so a statement without any sets the rates, when
    /// there is one. `recorded` are the raises you'd recorded before the statement came in (`raises` then): salary
    /// changes after it that aren't one of them, such as the gross set for a job before its first statement, go.
    public mutating func learn(keeping recorded: [SalaryStep]? = nil) {
        let paid = statements.filter { $0.regularGross > 0 }.sorted { $0.payDate > $1.payDate }
        guard let s = paid.first else { return }
        if let recorded { salary.removeAll { $0.from > s.payDate && !recorded.contains($0) } }
        let regular = s.regularGross
        // With no salary step by its day, `gross(on:)` gives a later one's (a raise you've recorded), which isn't
        // what's known on it: the statement gets its own.
        if gross(on: s.payDate) != regular || !salary.contains(where: { $0.from <= s.payDate }) {
            // Raises recorded for after it stay: a statement from on or after one's day takes over from it.
            salary.removeAll { $0.from == s.payDate }
            salary.append(SalaryStep(from: s.payDate, gross: regular))
            salary.sort { $0.from < $1.from }
        }
        let r = paid.first { !$0.hasOneTimePay } ?? s
        // Pay taken back lowers what RRSP was taken on; a bonus or back pay doesn't add to it.
        let base = Double(r.contributionBase > 0 ? r.contributionBase : r.regularGross)
        rrspRate = Double(r.total(.rrsp)) / base
        employerRRSPRate = Double(r.items.filter(\.isEmployerRRSP).reduce(0) { $0 + $1.amount }) / base
    }

    /// Puts right a job saved when a bonus or back pay was still taken for salary. Filing such a statement left a salary
    /// step of its whole gross on its pay day, and the newest statement set the rates. Nothing set by hand is touched:
    /// the gross and rates can be set only until a statement takes over, and a job with no regular pay on any statement,
    /// whose gross could be yours, is left as it is.
    mutating func takeOneTimePayOutOfSalary() {
        guard statements.contains(where: { $0.regularGross > 0 }) else { return }
        let oneTime = statements.filter { $0.gross != $0.regularGross }.sorted { $0.payDate < $1.payDate }
        guard let last = oneTime.last else { return }
        var relearn = !statements.contains { $0.payDate > last.payDate }
        for s in oneTime {
            guard let i = salary.firstIndex(where: { Self.leftByOneTimePay($0, s) }) else { continue }
            salary.remove(at: i)
            if s.regularGross > 0, gross(on: s.payDate) != s.regularGross {
                salary.insert(SalaryStep(from: s.payDate, gross: s.regularGross), at: i)
            }
            relearn = true
        }
        if relearn { learn() }
    }

    /// Pay days before which an older Financy could have taken a statement's bonus or back pay for salary. It stopped
    /// on 2026-12-10; a week on covers a statement filed before its pay day. From then, a salary step on a bonus's day
    /// at its gross is a raise you recorded, and opening the file leaves it.
    static let oneTimePayTakenForSalaryBefore = Day(2026, 12, 18)

    /// The salary step an older Financy left when it took a statement's bonus or back pay for salary: on its pay day,
    /// at its whole gross, from before it stopped.
    static func leftByOneTimePay(_ step: SalaryStep, _ s: PayStatement) -> Bool {
        s.payDate < oneTimePayTakenForSalaryBefore && s.gross != s.regularGross && step.from == s.payDate && step.gross == s.gross
    }

    /// The statement with a bonus or back pay that a raise from `day` at `gross` would look like pay taken for salary
    /// from. Opening the file takes such a step out (`takeOneTimePayOutOfSalary`), so it isn't recorded.
    public func oneTimePayClash(from day: Day, gross: Cents) -> PayStatement? {
        statements.first { Self.leftByOneTimePay(SalaryStep(from: day, gross: gross), $0) }
    }
}

// MARK: - Tables

/// One year's payroll tables (T4127): federal tax, CPP and EI, and the tax of each province and territory that has
/// its own built. The figures are in a file per year (`TaxTables2026.swift`, ...), so a new year is new data.
public struct PayrollTables: Sendable {
    public var year: Int
    public var fedThresholds: [Double], fedRates: [Double], fedK: [Double]
    public var bpafMax: Double, bpafMin: Double
    public var cea: Double
    public var ympe: Double, yampe: Double, cppExemption: Double
    public var cppRate: Double, cppBaseRate: Double, cppMax: Double, cppBaseMax: Double
    public var cpp2Rate: Double, cpp2Max: Double
    public var eiRate: Double, eiMax: Double
    /// QPP and Quebec's lower EI premium, which a job in Quebec pays in place of the CPP and EI figures above.
    public var quebec: QuebecContributions
    /// Each province's and territory's income tax for the year. Quebec isn't here: Revenu Québec has its own.
    public var provinces: [Province: ProvincialTables]
    /// The amounts people 65 or older and pensioners claim, which payroll leaves to the TD1 forms but a return counts.
    public var seniors: SeniorTables
    /// Where a province withheld with other figures for part of the year, each from its day: a change announced
    /// mid-year is withheld at a prorated rate from the first pay in July, so the year's tax comes out right.
    public var withheld: [Withholding] = []
    /// Where the household lives: whose tax `annualTax` works out.
    public var province: Province = .alberta
    /// True when the year's tables aren't published yet and last year's are used.
    public var isCarriedForward = false

    public var fedLowest: Double { fedRates[0] }
    /// Whose provincial tax `provincial` is: the household's, or Alberta's where its own isn't built.
    public var taxedBy: Province { province.rulesBuilt && provinces[province] != nil ? province : .alberta }
    /// The tax of where the household lives. Where its own rules aren't built (`Province.rulesBuilt`), Alberta's.
    public var provincial: ProvincialTables {
        provinces[taxedBy]!
    }

    public struct Withholding: Sendable {
        public var from: Day
        public var provinces: [Province: ProvincialTables]
    }

    /// Retraite Québec's QPP figures and the Canada Employment Insurance Commission's Quebec EI premium for a year.
    /// QPP's first additional contribution is the enhanced part, as CPP's is; its second is QPP2, like CPP2.
    public struct QuebecContributions: Sendable {
        public var qppRate: Double, qppBaseRate: Double, qppMax: Double, qppBaseMax: Double
        public var qpp2Rate: Double, qpp2Max: Double
        public var eiRate: Double, eiMax: Double
    }

    /// The tables for a year's tax, for a household or job in `province`; a later year uses the newest published
    /// ones. Where the jobs are in Quebec (`contributions`), the pension and EI figures are QPP's and Quebec's EI.
    public static func year(_ y: Int, _ province: Province, contributions: Province? = nil) -> PayrollTables {
        var t = y <= 2026 ? y2026 : y2027
        t.province = province
        t.isCarriedForward = y > 2027
        if (contributions ?? province) == .quebec {
            let q = t.quebec
            (t.cppRate, t.cppBaseRate, t.cppMax, t.cppBaseMax) = (q.qppRate, q.qppBaseRate, q.qppMax, q.qppBaseMax)
            (t.cpp2Rate, t.cpp2Max, t.eiRate, t.eiMax) = (q.qpp2Rate, q.qpp2Max, q.eiRate, q.eiMax)
        }
        return t
    }

    /// The tables an employer withholds with on a pay date: the year's, with any part-year figures in force then.
    public static func withholding(on payDate: Day, _ province: Province) -> PayrollTables {
        var t = year(payDate.year, province)
        if !t.isCarriedForward, let w = t.withheld.last(where: { $0.from <= payDate }) {
            t.provinces.merge(w.provinces) { $1 }
        }
        return t
    }

    static func bracket(_ income: Double, _ th: [Double], _ rates: [Double], _ k: [Double]) -> Double {
        let i = th.lastIndex { income >= $0 } ?? 0
        return rates[i] * income - k[i]
    }

    /// The federal basic personal amount: the full amount up to the fourth bracket, falling to the minimum at the fifth.
    public func bpaf(income: Double) -> Double {
        let lo = fedThresholds[3], hi = fedThresholds[4]
        guard income > lo else { return bpafMax }
        return bpafMax - (bpafMax - bpafMin) * min(1, (income - lo) / (hi - lo))
    }

    /// Federal and provincial tax on a year's taxable income, with the credits for CPP (base part) and EI.
    /// `claims`: amounts claimed beside the basic personal amount (the age and pension income amounts, say), which
    /// T4127 counts in the claim amount on the TD1 forms (TC and TCP).
    public func annualTax(taxable a: Double, cppBase: Double, ei: Double, employment: Double,
                          claims: (federal: Double, provincial: Double) = (0, 0)) -> (federal: Double, provincial: Double) {
        let k1 = fedLowest * (bpaf(income: a) + claims.federal)
        let k2 = fedLowest * (min(cppBase, cppBaseMax) + min(ei, eiMax))
        let k4 = min(fedLowest * max(employment, 0), fedLowest * cea)
        let fed = max(0, Self.bracket(a, fedThresholds, fedRates, fedK) - k1 - k2 - k4)
        return (fed, provincialTax(taxable: a, cppBase: cppBase, ei: ei, employment: employment, claim: claims.provincial))
    }

    /// Tax on a year's income as the return works it out for someone without pay from a job (in retirement, say): the
    /// brackets less the basic personal amount and, from 65, the age amount, and the pension income amount on what
    /// qualifies. In the province's own rules, so Ontario's surtax and reduction, British Columbia's reduction and
    /// Alberta's supplemental credit all count; Quebec gets Alberta's (`taxedBy`).
    public func returnTax(taxable: Double, pensionIncome: Double, age: Int) -> Double {
        guard taxable > 0 else { return 0 }
        let fed = seniors.federal.claim(income: taxable, pensionIncome: pensionIncome, age: age)
        let prov = seniors.provinces[taxedBy]!.claim(income: taxable, pensionIncome: pensionIncome, age: age)
        let t = annualTax(taxable: taxable, cppBase: 0, ei: 0, employment: 0, claims: (fed, prov))
        return t.federal + t.provincial
    }

    /// The province's or territory's tax (T4127 steps 4 and 5): its brackets less its credits for the basic personal
    /// amount, CPP and EI, and the rules only some have.
    func provincialTax(taxable a: Double, cppBase: Double, ei: Double, employment: Double, claim: Double = 0) -> Double {
        let p = provincial, low = p.lowest
        let k1p = low * (p.basicAmount(income: a, federal: bpaf(income: a)) + claim)
        let k2p = low * (min(cppBase, cppBaseMax) + min(ei, eiMax))
        let k4p = p.employmentAmount.map { min(low * max(employment, 0), low * $0) } ?? 0
        let k5p = p.supplementalFrom.map { max(0, (k1p + k2p - $0) * 0.25) } ?? 0
        let t4 = max(0, Self.bracket(a, p.thresholds, p.rates, p.k) - k1p - k2p - k4p - k5p)
        let v1 = p.surtax.reduce(0) { $0 + $1.rate * max(0, t4 - $1.over) }
        let v2 = p.healthPremium ? ProvincialTables.ontarioHealthPremium(a) : 0
        var s = 0.0
        switch p.reduction {
        case .britishColumbia(let amount, let from, let to, let rate)?:
            s = a > to ? 0 : min(t4, max(0, amount - max(0, a - from) * rate))
        case .ontario(let amount)?: s = max(0, min(t4 + v1, 2 * amount - (t4 + v1)))
        case nil: break
        }
        return max(0, t4 + v1 + v2 - s)
    }
}

/// What people 65 or older and pensioners claim on a return, from the TD1 forms: the age amount, less 15% of net
/// income above `ageFrom`; Saskatchewan's senior supplementary amount; and the pension income amount, up to the
/// pension income that qualifies (from a pension plan, or an RRSP or RRIF from 65; not CPP or OAS).
public struct SeniorAmounts: Sendable, Equatable {
    public var age: Double, ageFrom: Double, pension: Double
    /// Saskatchewan's, for everyone 65 or older whatever their income.
    public var supplementary: Double = 0

    /// What's claimed at a net income, with that much pension income, at an age on December 31.
    public func claim(income: Double, pensionIncome: Double, age years: Int) -> Double {
        let old = years >= 65 ? max(0, age - 0.15 * max(0, income - ageFrom)) + supplementary : 0
        return old + min(max(pensionIncome, 0), pension)
    }
}

/// A year's amounts for people 65 or older and pensioners: the federal ones, and each province's and territory's.
public struct SeniorTables: Sendable {
    public var federal: SeniorAmounts
    public var provinces: [Province: SeniorAmounts]
}

/// A province's or territory's income tax for a year: its brackets (T4127 table 8.1), its basic personal amount
/// (table 8.2), and the rules only some have (step 5). Credits are at its lowest rate.
public struct ProvincialTables: Sendable {
    public var thresholds: [Double], rates: [Double], k: [Double]
    /// The basic personal amount, which is what's claimed when the provincial TD1 isn't filled in.
    public var basic: BasicAmount
    /// Alberta's supplemental credit (K5P): a quarter of the basic, CPP and EI credits above this much.
    public var supplementalFrom: Double? = nil
    /// Yukon's credit for the Canada employment amount (K4P).
    public var employmentAmount: Double? = nil
    /// Ontario's surtax (V1): a rate on basic provincial tax above each amount.
    public var surtax: [Surtax] = []
    /// Ontario's health premium (V2), on taxable income.
    public var healthPremium = false
    /// A tax reduction for lower incomes (S).
    public var reduction: Reduction? = nil

    public var lowest: Double { rates[0] }

    /// These tables with a change: for figures that differ for part of a year (`PayrollTables.withheld`).
    func with(_ change: (inout ProvincialTables) -> Void) -> ProvincialTables {
        var t = self
        change(&t)
        return t
    }

    public enum BasicAmount: Sendable {
        case fixed(Double)
        /// Manitoba's: the full amount up to `from` of income, falling evenly to nothing at `to`.
        case phasedOut(Double, from: Double, to: Double)
        /// Yukon's: the same as the federal one at that income.
        case federal
    }

    public struct Surtax: Sendable {
        public var over: Double, rate: Double
    }

    public enum Reduction: Sendable {
        /// British Columbia's: up to `amount`, less `rate` of income above `from`, and none above `to`.
        case britishColumbia(amount: Double, from: Double, to: Double, rate: Double)
        /// Ontario's: twice `amount` less the basic tax and surtax, and no more than them.
        case ontario(amount: Double)
    }

    /// The basic personal amount at this income, given the federal one there.
    public func basicAmount(income a: Double, federal: Double) -> Double {
        switch basic {
        case .fixed(let amount): return amount
        case .federal: return federal
        case .phasedOut(let full, let from, let to):
            guard a > from else { return full }
            guard a < to else { return 0 }
            return ((full - (a - from) * (full / (to - from))) * 100).rounded() / 100
        }
    }

    /// The Ontario Health Premium on a year's taxable income.
    static func ontarioHealthPremium(_ a: Double) -> Double {
        switch a {
        case ...20_000: 0
        case ...36_000: min(300, 0.06 * (a - 20_000))
        case ...48_000: min(450, 300 + 0.06 * (a - 36_000))
        case ...72_000: min(600, 450 + 0.25 * (a - 48_000))
        case ...200_000: min(750, 600 + 0.25 * (a - 72_000))
        default: min(900, 750 + 0.25 * (a - 200_000))
        }
    }
}

// MARK: - Calculator

/// What's been paid in so far this year.
public struct PayYearToDate: Hashable, Sendable {
    public var cpp: Cents = 0, cpp2: Cents = 0, ei: Cents = 0
    public var pensionable: Cents = 0
    public init() {}

    /// Counts a pay in. A statement's own year-to-date figures win, so the year is right even without its earlier statements.
    mutating func add(_ s: PayStatement) {
        func sum(_ kinds: [PayItemKind], current: Cents, this: Cents) -> Cents {
            let items = s.items.filter { kinds.contains($0.kind) }
            if !items.isEmpty, items.allSatisfy({ $0.yearToDate != nil }) { return items.reduce(0) { $0 + $1.yearToDate! } }
            return current + this
        }
        cpp = sum([.cpp], current: cpp, this: s.total(.cpp))
        cpp2 = sum([.cpp2], current: cpp2, this: s.total(.cpp2))
        ei = sum([.ei], current: ei, this: s.total(.ei))
        pensionable = sum([.earning, .benefit], current: pensionable, this: s.gross + s.benefits)
    }
}

/// How `PayrollEngine.statutory` worked out one pay's income tax, CPP, CPP2 and EI. In dollars, as worked out, before
/// each amount is rounded to the cent; the rounded amounts are `tax`, `cpp`, `cpp2` and `ei`.
public struct StatutoryWorking: Hashable, Sendable {
    public var periods: Int
    /// Pay and taxable benefits this pay: what CPP is on.
    public var pensionable: Double
    /// RRSP taken off and your employer's match: they come off taxable income.
    public var rrsp: Double
    public var cppRate: Double
    /// The base part of `cppRate`, whose year counts for a tax credit; the rest is the enhanced part.
    public var cppBaseRate: Double
    /// The year's basic exemption, spread over its pays.
    public var cppExemption: Double
    /// CPP at its rate, before the year's maximum.
    public var cppUncapped: Double
    /// What was left of the year's maximum before this pay.
    public var cppLeft: Double, cppMax: Double
    public var cpp2Rate: Double
    /// What this pay brings the year past the first ceiling (`ympe`): what CPP2 is on.
    public var cpp2Earnings: Double
    public var cpp2Left: Double, cpp2Max: Double, ympe: Double
    /// The second ceiling: CPP2 is on the year's pay between `ympe` and this.
    public var yampe: Double
    public var eiRate: Double
    /// Pay and the benefits EI counts.
    public var insurable: Double
    public var eiLeft: Double, eiMax: Double
    /// The enhanced part of CPP, and CPP2: they come off taxable income.
    public var enhancedCPP: Double
    /// Taxable income for the year, as if every pay were like this one.
    public var taxable: Double
    /// The year's CPP (base part) and EI the tax credits are worked out on.
    public var cppCredit: Double, eiCredit: Double
    /// The year's federal and provincial tax on `taxable`, after the credits, cut to the cent.
    public var federal: Double, provincial: Double
    /// Whose provincial tax it is.
    public var taxedBy: Province
    public var tax: Cents, cpp: Cents, cpp2: Cents, ei: Cents
}

/// A forecast pay, with how each line was worked out: a projected pay stub.
public struct ForecastWorking: Sendable {
    /// One line of the stub, as a sum where it is one: `base` (less `less`) × `rate` = `amount`.
    public struct Line: Hashable, Sendable {
        public var name: String
        public var kind: PayItemKind
        public var amount: Cents
        /// Where it comes from, in a few words.
        public var note: String
        public var base: Cents? = nil
        public var less: Cents? = nil
        /// "5.75%", or "1.025" for a raise ("1.025²" for two).
        public var rate: String? = nil
    }
    /// A year's taxable income cut into one tax's brackets, as a picture of where the tax comes from. The slices add
    /// to within about a dollar of the tax on the brackets the CRA's formula gives (its constants are whole dollars),
    /// so `tax` is the exact figure after credits.
    public struct Brackets: Hashable, Sendable {
        public struct Slice: Hashable, Sendable {
            public var from: Double, to: Double, rate: Double
            public var tax: Double { (to - from) * rate }
        }
        public var province: Province?
        public var slices: [Slice]
        /// The year's tax after credits (and, for a province, its own rules), cut to the cent.
        public var tax: Double
        /// The bracket rate the next dollar falls in: the one whose threshold the income has reached, which at a
        /// threshold exactly is the next bracket up, not the last slice.
        public var topRate: Double
        /// What the next dollar of taxable income adds to this tax, credits and the province's own rules included.
        public var marginal: Double
        /// A province whose tax has more than brackets less credits: a surtax, a health premium or a reduction.
        public var ownRules: Bool
        public var onBrackets: Double { slices.reduce(0) { $0 + $1.tax } }
    }
    public var pay: PayStatement
    /// The pay's lines in its order, with CPP, EI and income tax there even when they're nothing this pay.
    public var lines: [Line]
    /// CPP and EI paid this year before this pay: statements, and forecasts for pays without one.
    public var yearToDate: PayYearToDate
    public var statutory: StatutoryWorking
    public var federal: Brackets, provincial: Brackets
    /// Where the tax is withheld for this job.
    public var employment: Province
    public var tablesCarriedForward: Bool
    /// Taxable income this pay: the year's ÷ pays.
    public var taxablePerPay: Double { statutory.taxable / Double(statutory.periods) }
    /// Federal and provincial together on the next dollar of taxable income, and on the average one.
    public var marginalRate: Double { federal.marginal + provincial.marginal }
    public var averageRate: Double { statutory.taxable > 0 ? (statutory.federal + statutory.provincial) / statutory.taxable : 0 }
}

public enum PayrollEngine {
    /// Dollars to cents, half a cent up. Nudged by far less than any real fraction of a cent first, only enough
    /// that a binary fraction doesn't turn a half cent into just under one: 1.63% of $1,250 is $20.375, held as
    /// $20.374999…, while 1.63% of $1,000.92 is $16.314996 and still rounds down.
    public static func c(_ d: Double) -> Cents {
        let x = d * 100, nudge = max(1e-9, x.magnitude * 1e-12)
        return Cents((x < 0 ? x - nudge : x + nudge).rounded())
    }
    public static func d(_ c: Cents) -> Double { Double(c) / 100 }

    /// Income tax, CPP, CPP2 and EI on one pay, the way payroll works them out (T4127 option 1).
    /// - Parameters:
    ///   - gross: pay, in cash.
    ///   - benefits: taxable benefits this pay; `insurable` of them count for EI.
    ///   - rrsp: RRSP contributions taken off or made by your employer this pay; they come off taxable income.
    public static func statutory(gross: Cents, benefits: Cents, insurable: Cents, rrsp: Cents, ytd: PayYearToDate,
                                 periods: Int, tables t: PayrollTables) -> (tax: Cents, cpp: Cents, cpp2: Cents, ei: Cents) {
        let w = statutoryWorking(gross: gross, benefits: benefits, insurable: insurable, rrsp: rrsp, ytd: ytd, periods: periods, tables: t)
        return (w.tax, w.cpp, w.cpp2, w.ei)
    }

    /// The same, with the figures on the way: what a projected pay stub shows to explain each line.
    public static func statutoryWorking(gross: Cents, benefits: Cents, insurable: Cents, rrsp: Cents, ytd: PayYearToDate,
                                        periods: Int, tables t: PayrollTables) -> StatutoryWorking {
        let p = Double(periods)
        let pi = d(gross + benefits)
        let cppUncapped = t.cppRate * (pi - t.cppExemption / p)
        let cpp = max(0, min(t.cppMax - d(ytd.cpp), cppUncapped))
        let w = max(d(ytd.pensionable), t.ympe)
        let cpp2Earnings = max(0, d(ytd.pensionable) + pi - w)
        let cpp2 = max(0, min(t.cpp2Max - d(ytd.cpp2), cpp2Earnings * t.cpp2Rate))
        let insured = d(gross + insurable)
        let ei = max(0, min(t.eiMax - d(ytd.ei), t.eiRate * insured))
        let cppC = d(c(cpp)), cpp2C = d(c(cpp2)), eiC = d(c(ei))
        // The enhanced part of CPP, and CPP2, come off taxable income.
        let f5 = cppC * ((t.cppRate - t.cppBaseRate) / t.cppRate) + cpp2C
        let a = p * (pi - d(rrsp) - f5)
        // Credits for CPP and EI count the year's whole contribution, so they hold once the maximum is reached.
        let cppBase = min(max(p * cppC, d(ytd.cpp) + cppC) * (t.cppBaseRate / t.cppRate), t.cppBaseMax)
        let eiYear = min(max(p * eiC, d(ytd.ei) + eiC), t.eiMax)
        let (fed, prov) = t.annualTax(taxable: a, cppBase: cppBase, ei: eiYear, employment: a)
        // Each year's tax is cut to the cent, then each part spread over the year's pays: this matches the statements
        // more often than rounding the total (16 of the 20 in 2026 to the cent, the rest within a cent).
        let fedYear = (fed * 100).rounded(.down) / 100, provYear = (prov * 100).rounded(.down) / 100
        return StatutoryWorking(periods: periods, pensionable: pi, rrsp: d(rrsp), cppRate: t.cppRate, cppBaseRate: t.cppBaseRate,
                                cppExemption: t.cppExemption / p,
                                cppUncapped: max(0, cppUncapped), cppLeft: max(0, t.cppMax - d(ytd.cpp)), cppMax: t.cppMax,
                                cpp2Rate: t.cpp2Rate, cpp2Earnings: cpp2Earnings, cpp2Left: max(0, t.cpp2Max - d(ytd.cpp2)),
                                cpp2Max: t.cpp2Max, ympe: t.ympe, yampe: t.yampe, eiRate: t.eiRate, insurable: insured,
                                eiLeft: max(0, t.eiMax - d(ytd.ei)), eiMax: t.eiMax, enhancedCPP: f5, taxable: a,
                                cppCredit: cppBase, eiCredit: eiYear, federal: fedYear, provincial: provYear, taxedBy: t.taxedBy,
                                tax: c(fedYear / p) + c(provYear / p), cpp: c(cppC), cpp2: c(cpp2C), ei: c(eiC))
    }

    /// A job's statements as future pays are worked out from them, newest first. Finding the ones with only a bonus or
    /// back pay goes by the name of every line, which is slow, so it's done once for all of a job's pays.
    struct PastPays {
        /// Without the ones with only a bonus or back pay.
        let regular: [PayStatement]
        /// The ones that say what QPIP is now: one with only a bonus or back pay does when it has none.
        let qpip: [PayStatement]
        /// The pay days of the ones with regular pay, oldest first: where the salary is known to, for raises.
        let paidDays: [Day]

        init(_ p: PayrollProfile) {
            let all = p.statements.map { (statement: $0, isOnlyOneTime: $0.isOnlyOneTime) }
            regular = all.filter { !$0.isOnlyOneTime }.map(\.statement).sorted { $0.payDate > $1.payDate }
            qpip = all.filter { !$0.isOnlyOneTime || $0.statement.total(.qpip) == 0 }.map(\.statement).sorted { $0.payDate > $1.payDate }
            paidDays = p.regularPayDays
        }
    }

    /// The newest statement of the same kind (mid-month or month-end), as the pattern for a future pay. One with only a
    /// bonus or back pay isn't a pattern: it often has none of the usual deductions.
    static func pattern(_ past: PastPays, monthEnd: Bool) -> [PayStatement] {
        let same = past.regular.filter { $0.isMonthEnd == monthEnd }
        return same.isEmpty ? past.regular : same
    }

    /// QPIP on a pay with no statement. It isn't worked out yet, so it's what the newest statement up to that pay in
    /// its year had: unlike a benefit premium it's on every pay, and it stops for the rest of the year once the year's
    /// maximum is reached, so a newer statement without it means none until January. A pay before any statement of
    /// its year, or in a later year, has it at what it last was. A bonus on its own has its own amount of it, so that
    /// isn't carried, but one without any means the maximum too.
    static func qpip(_ past: PastPays, payDate: Day) -> [PayItem] {
        func premiums(_ s: PayStatement) -> [PayItem] {
            s.items.filter { $0.kind == .qpip && $0.amount > 0 }.map { PayItem(name: $0.name, kind: .qpip, amount: $0.amount) }
        }
        // The newest statement of the pay's year up to that pay; before any, what the job last took.
        if let last = past.qpip.first(where: { $0.payDate.year == payDate.year && $0.payDate <= payDate }) { return premiums(last) }
        return past.qpip.lazy.map(premiums).first { !$0.isEmpty } ?? []
    }

    /// A future pay: gross from the salary, RRSP at its rates, deductions and benefits as on the last pays of the
    /// same kind (a benefit counts only if it was on the last two), and statutory deductions worked out.
    public static func forecast(_ p: PayrollProfile, payDate: Day, ytd: PayYearToDate, startsOn: Day? = nil, province: Province) -> PayStatement {
        forecast(p, past: PastPays(p), payDate: payDate, ytd: ytd, startsOn: startsOn, province: province)
    }

    /// The same, with what the job's statements say already worked out.
    static func forecast(_ p: PayrollProfile, past: PastPays, payDate: Day, ytd: PayYearToDate, startsOn: Day?, province: Province) -> PayStatement {
        forecastParts(p, past: past, payDate: payDate, ytd: ytd, startsOn: startsOn, province: province).pay
    }

    /// A forecast pay and what it was worked out from, for explaining it (`working`).
    struct ForecastParts {
        var pay: PayStatement
        var salary: (gross: Cents, base: Cents, set: Day?, raises: Int)
        /// The statements its deductions and benefits come from, newest first.
        var recent: [PayStatement]
        var statutory: StatutoryWorking
        var tables: PayrollTables
    }

    static func forecastParts(_ p: PayrollProfile, past: PastPays, payDate: Day, ytd: PayYearToDate, startsOn: Day?, province: Province) -> ForecastParts {
        let salary = p.forecastSalary(on: payDate, startsOn: startsOn, paidDays: past.paidDays)
        let gross = salary.gross
        let recent = pattern(past, monthEnd: payDate.day > 20)
        var items: [PayItem] = [PayItem(name: recent.first?.items.first { $0.kind == .earning && !$0.isOneTimePay }?.name ?? "Regular",
                                        kind: .earning, amount: gross)]
        let rrsp = c(d(gross) * p.rrspRate)
        if rrsp > 0 { items.append(PayItem(name: recent.first?.items.first { $0.kind == .rrsp }?.name ?? "RRSP", kind: .rrsp, amount: rrsp)) }
        if let last = recent.first {
            for i in last.items where i.kind == .deduction && i.amount > 0 {
                items.append(PayItem(name: i.name, kind: .deduction, amount: i.amount))
            }
            for i in last.items where i.kind == .benefit && i.amount > 0 && !i.isEmployerRRSP {
                let again = recent.count < 2 || recent[1].items.contains { $0.kind == .benefit && Catalog.key($0.name) == Catalog.key(i.name) && $0.amount > 0 }
                if again { items.append(PayItem(name: i.name, kind: .benefit, amount: i.amount)) }
            }
        }
        items += qpip(past, payDate: payDate)
        let match = c(d(gross) * p.employerRRSPRate)
        if match > 0 {
            items.append(PayItem(name: recent.first?.items.first(where: \.isEmployerRRSP)?.name ?? "Employer RRSP", kind: .benefit, amount: match))
        }
        let benefits = items.filter { $0.kind == .benefit }
        let tables = PayrollTables.withholding(on: payDate, p.employment(province))
        let s = statutoryWorking(gross: gross, benefits: benefits.reduce(0) { $0 + $1.amount },
                                 insurable: benefits.filter(\.isInsurable).reduce(0) { $0 + $1.amount },
                                 rrsp: rrsp + match, ytd: ytd, periods: p.periodsPerYear, tables: tables)
        let names = recent.first?.items ?? []
        func name(_ k: PayItemKind, _ fallback: String) -> String { names.first { $0.kind == k }?.name ?? fallback }
        for (k, amount, fallback) in [(PayItemKind.incomeTax, s.tax, "Income tax"), (.cpp, s.cpp, "CPP"), (.cpp2, s.cpp2, "CPP2"), (.ei, s.ei, "EI")]
        where amount > 0 {
            items.append(PayItem(name: name(k, fallback), kind: k, amount: amount))
        }
        let order: [PayItemKind] = [.earning, .incomeTax, .cpp, .cpp2, .ei, .qpip, .rrsp, .deduction, .benefit]
        items.sort { order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)! }
        var out = PayStatement(payDate: payDate, items: items, net: 0)
        out.net = out.computedNet
        return ForecastParts(pay: out, salary: salary, recent: recent, statutory: s, tables: tables)
    }

    static let lineOrder: [PayItemKind] = [.earning, .incomeTax, .cpp, .cpp2, .ei, .qpip, .rrsp, .deduction, .benefit]

    /// The projected pay stub for a forecast pay: each line with what it's worked out on, and the year's tax in brackets.
    static func working(_ f: ForecastParts, _ p: PayrollProfile, ytd: PayYearToDate, province: Province) -> ForecastWorking {
        let s = f.statutory, pay = f.pay
        let none = p.statements.isEmpty
        let last = f.recent.first
        let monthEnd = pay.payDate.day > 20
        func m(_ dollars: Double) -> String { Money.format(c(dollars), decimals: false) }
        let benefits = s.pensionable - d(pay.gross)
        typealias Line = ForecastWorking.Line

        func line(_ i: PayItem) -> Line {
            var l = Line(name: i.name, kind: i.kind, amount: i.amount, note: "")
            switch i.kind {
            case .earning:
                if none { l.note = "the gross set for this job" }
                else if let set = f.salary.set, p.statements.contains(where: { $0.payDate == set && $0.regularGross > 0 }) {
                    l.note = "salary on your \(set.medium) statement"
                } else if let set = f.salary.set, p.raises.contains(where: { $0.from == set }) {
                    l.note = "the raise you recorded from \(set.medium)"
                } else { l.note = "salary" + (f.salary.set.map { " from \($0.medium)" } ?? "") }
                if f.salary.raises > 0, let raise = p.yearlyRaise {
                    let month = Day(2000, p.raiseMonthNumber, 1).monthName
                    l.note += f.salary.raises == 1 ? ", raised in \(month)" : ", raised each \(month)"
                    l.base = f.salary.base
                    l.rate = factor(max(1 + raise, 0), power: f.salary.raises, on: d(f.salary.base), giving: i.amount)
                }
            case .incomeTax:
                let at = p.employment(province)
                l.note = at == s.taxedBy ? "federal and \(s.taxedBy.name)" : "federal and \(s.taxedBy.name)'s: \(at.name)'s own aren't built yet"
            case .cpp:
                if i.amount == 0 && s.cppLeft == 0 { l.note = "this year's \(m(s.cppMax)) maximum is paid" }
                else if c(s.cppUncapped) > i.amount { l.note = "the rest of this year's \(m(s.cppMax)) maximum" }
                else {
                    l.note = i.amount == 0 ? "under the \(Money.format(c(s.cppExemption))) exemption a pay, so none"
                        : (benefits > 0.004 ? "pay and benefits" : "pay") + ", less the exemption"
                    l.base = c(s.pensionable); l.less = c(s.cppExemption)
                    l.rate = pct(s.cppRate, on: d(c(s.pensionable) - c(s.cppExemption)), giving: i.amount)
                }
            case .cpp2:
                if i.amount == 0 && s.cpp2Left == 0 { l.note = "this year's \(m(s.cpp2Max)) maximum is paid" }
                else if c(s.cpp2Earnings * s.cpp2Rate) > i.amount { l.note = "the rest of this year's \(m(s.cpp2Max)) maximum" }
                else { l.note = "this year's pay past \(m(s.ympe))"; l.base = c(s.cpp2Earnings); l.rate = pct(s.cpp2Rate, on: d(c(s.cpp2Earnings)), giving: i.amount) }
            case .ei:
                if i.amount == 0 && s.eiLeft == 0 { l.note = "this year's \(m(s.eiMax)) maximum is paid" }
                else if c(s.eiRate * s.insurable) > i.amount { l.note = "the rest of this year's \(m(s.eiMax)) maximum" }
                else { l.note = s.insurable > d(pay.gross) + 0.004 ? "pay and insurable benefits" : "pay"; l.base = c(s.insurable); l.rate = pct(s.eiRate, on: d(c(s.insurable)), giving: i.amount) }
            case .qpip:
                l.note = "carried from your statements, not worked out"
            case .rrsp:
                l.note = none ? "the rate set for this job" : "the rate on your statements"
                l.base = pay.gross; l.rate = pct(p.rrspRate, on: d(pay.gross), giving: i.amount)
            case .deduction:
                if let last {
                    l.note = last.isMonthEnd == monthEnd ? "as on your last \(monthEnd ? "month-end" : "mid-month") statement, \(last.payDate.medium)"
                        : "as on your newest statement, \(last.payDate.medium)"
                }
            case .benefit:
                if i.isEmployerRRSP { l.note = "your employer's match"; l.base = pay.gross; l.rate = pct(p.employerRRSPRate, on: d(pay.gross), giving: i.amount) }
                else { l.note = f.recent.count < 2 ? (last.map { "as on your \($0.payDate.medium) statement" } ?? "") : "as on your last two statements" }
            }
            // A sum is shown only when it's true as shown: no rate gives the amount from the base shown (pay under
            // CPP's exemption, say), no sum.
            if l.rate == nil { l.base = nil; l.less = nil }
            return l
        }

        var lines = pay.items.map(line)
        // CPP, EI and income tax are there even at nothing (CPP2 once its maximum is paid): why is the point.
        let names = last?.items ?? []
        for (k, fallback, show) in [(PayItemKind.incomeTax, "Income tax", true), (.cpp, "CPP", true), (.cpp2, "CPP2", s.cpp2Left == 0), (.ei, "EI", true)]
        where show && !lines.contains(where: { $0.kind == k }) {
            lines.append(line(PayItem(name: names.first { $0.kind == k }?.name ?? fallback, kind: k, amount: 0)))
        }
        lines = lines.enumerated().sorted { a, b in
            let x = lineOrder.firstIndex(of: a.element.kind)!, y = lineOrder.firstIndex(of: b.element.kind)!
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)

        func brackets(_ th: [Double], _ rates: [Double]) -> [ForecastWorking.Brackets.Slice] {
            th.indices.compactMap { i in
                let to = min(s.taxable, i + 1 < th.count ? th[i + 1] : .infinity)
                return to > th[i] ? .init(from: th[i], to: to, rate: rates[i]) : nil
            }
        }
        func top(_ th: [Double], _ rates: [Double]) -> Double { rates[th.lastIndex { s.taxable >= $0 } ?? 0] }
        let t = f.tables, pt = t.provincial
        // The next $100 of taxable income through the same formula, with the same CPP and EI credits: what the
        // brackets, credits that fall away, a surtax or a health premium make of it.
        func tax(_ a: Double) -> (federal: Double, provincial: Double) {
            t.annualTax(taxable: a, cppBase: s.cppCredit, ei: s.eiCredit, employment: a)
        }
        let now = tax(s.taxable), next = tax(s.taxable + 100)
        return ForecastWorking(pay: pay, lines: lines, yearToDate: ytd, statutory: s,
                               federal: .init(province: nil, slices: brackets(t.fedThresholds, t.fedRates), tax: s.federal,
                                              topRate: top(t.fedThresholds, t.fedRates), marginal: (next.federal - now.federal) / 100, ownRules: false),
                               provincial: .init(province: s.taxedBy, slices: brackets(pt.thresholds, pt.rates), tax: s.provincial,
                                                 topRate: top(pt.thresholds, pt.rates), marginal: (next.provincial - now.provincial) / 100,
                                                 ownRules: !pt.surtax.isEmpty || pt.healthPremium || pt.reduction != nil),
                               employment: p.employment(province), tablesCarriedForward: t.isCarriedForward)
    }

    /// A raise as the factor shown on the stub, "1.025" ("1.025²" for two): with as many places as it takes for the
    /// base shown times it to give the amount, so the sum on screen is true. None for a pay the raises were stopped at.
    static func factor(_ x: Double, power n: Int, on base: Double, giving amount: Cents) -> String? {
        let most = d(max(amount, PayrollProfile.largestRaisedGross))
        func gives(_ places: Int) -> Bool {
            let v = base * pow(rounded(x, places), Double(n))
            return v.isFinite && abs(v) <= most && c(v) == amount
        }
        guard let places = (3...10).first(where: gives) else { return nil }
        return trimmed(x, places) + (n == 1 ? "" : superscript(n))
    }

    /// A rate as the percentage shown on the stub, "5.75%": with as many places as it takes for the base shown times
    /// it to give the amount, so the sum on screen is true. A rate learned from a statement can need more than two.
    static func pct(_ r: Double, on base: Double, giving amount: Cents) -> String? {
        guard let places = (0...8).first(where: { c(base * rounded(r * 100, $0) / 100) == amount }) else { return nil }
        return trimmed(r * 100, places) + "%"
    }

    static func rounded(_ x: Double, _ places: Int) -> Double {
        let m = pow(10, Double(places))
        return (x * m).rounded() / m
    }

    static func trimmed(_ x: Double, _ places: Int) -> String {
        var s = String(format: "%.\(places)f", x)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    static func superscript(_ n: Int) -> String {
        let digits = ["⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹"]
        return String(n).compactMap { $0.wholeNumberValue.map { digits[$0] } }.joined()
    }

    /// Every pay from the first statement's year through `through`. `scheduled` has one for each pay day, keyed by its
    /// scheduled date: the statement where there is one, otherwise the forecast. `between` has the statements that
    /// aren't any pay day's: a bonus or back pay paid on a day of its own. A job whose only statements are those has no
    /// salary to forecast from, so its other pay days aren't there.
    public static func pays(_ p: PayrollProfile, schedule: Schedule, through: Day, calendar cal: BusinessCalendar,
                            province: Province) -> (scheduled: [Day: (pay: PayStatement, isStatement: Bool)], between: [PayStatement]) {
        let all = walk(p, schedule: schedule, through: through, calendar: cal, province: province, explaining: nil)
        return (all.scheduled, all.between)
    }

    /// The projected pay stub for the forecast pay scheduled for `day` (its date before any move off a weekend or
    /// holiday: the key `pays` has it under), worked out in the same pass as `pays`, so it's the same pay. Nil when a
    /// statement is in for that pay, or none is scheduled that day.
    public static func working(_ p: PayrollProfile, schedule: Schedule, scheduled day: Day, calendar cal: BusinessCalendar,
                               province: Province) -> ForecastWorking? {
        // A week past it: a pay moved off a weekend or holiday is paid within a few days of when it's scheduled.
        walk(p, schedule: schedule, through: day.adding(days: 7), calendar: cal, province: province, explaining: day).working
    }

    private static func walk(_ p: PayrollProfile, schedule: Schedule, through: Day, calendar cal: BusinessCalendar, province: Province,
                             explaining: Day?) -> (scheduled: [Day: (pay: PayStatement, isStatement: Bool)], between: [PayStatement],
                                                   working: ForecastWorking?) {
        guard !p.statements.isEmpty || !p.salary.isEmpty else { return ([:], [], nil) }
        // A job without statements is worked out from its salary, from the year the item starts.
        let firstYear = p.statements.map(\.payDate.year).min() ?? schedule.start.year
        // Which statement is which pay day's comes first, so the ones left over are known.
        var days: [(date: Day, nominal: Day?, statement: PayStatement?)] = []
        var used = Set<UUID>()
        for o in schedule.occurrences(from: Day(firstYear, 1, 1), through: through, calendar: cal) {
            let s = p.payDayStatement(near: o.actual, except: used)
            if let s { used.insert(s.id) }
            days.append((s?.payDate ?? o.actual, o.nominal, s))
        }
        let between = p.statements.filter { !used.contains($0.id) && $0.payDate <= through }
        days += between.map { ($0.payDate, nil, $0) }
        // Then in date order, so each pay's CPP and EI follow from everything paid before it that year.
        days.sort { $0.date < $1.date }
        var out: [Day: (pay: PayStatement, isStatement: Bool)] = [:]
        var ytd = PayYearToDate(), year = firstYear
        // Only if a pay is forecast: one with its statement doesn't need it.
        lazy var past = PastPays(p)
        var working: ForecastWorking?
        for d in days {
            if d.date.year != year { year = d.date.year; ytd = PayYearToDate() }
            // Before the newest statement too: a pay whose statement isn't in still counts for the year.
            let pay: PayStatement
            if let s = d.statement { pay = s }
            else if p.salary.isEmpty { continue }
            else if let nominal = d.nominal, nominal == explaining {
                let parts = forecastParts(p, past: past, payDate: d.date, ytd: ytd, startsOn: schedule.start, province: province)
                working = self.working(parts, p, ytd: ytd, province: province)
                pay = parts.pay
            } else {
                pay = forecast(p, past: past, payDate: d.date, ytd: ytd, startsOn: schedule.start, province: province)
            }
            ytd.add(pay)
            if let nominal = d.nominal { out[nominal] = (pay, d.statement != nil) }
        }
        return (out, between, working)
    }
}

// MARK: - Year-end estimate

/// The year's income tax: what's owed on everything, against what's been and will be withheld.
public struct TaxYearEstimate: Hashable, Sendable {
    public var year: Int
    public var employment: Cents
    public var otherIncome: Cents
    public var rrspDeduction: Cents
    public var cppDeduction: Cents
    public var taxable: Cents
    public var federal: Cents
    /// Tax to the province or territory, `province`.
    public var provincial: Cents
    public var province: Province
    public var withheld: Cents
    public var cpp: Cents, cpp2: Cents, ei: Cents
    public var paysCounted: Int, paysForecast: Int
    public var tablesCarriedForward: Bool
    /// From Wealthsimple: interest and dividends outside registered accounts, and RRSP contributions you made yourself.
    public var wealthsimpleIncome: Cents = 0
    public var wealthsimpleRRSP: Cents = 0
    /// CPP, CPP2 and EI taken off pay beyond the year's maximums, with more than one employer: it comes back.
    public var overpaid: Cents = 0
    /// How many jobs paid in the year.
    public var jobs: Int = 1
    public var payable: Cents { federal + provincial }
    /// Positive: a refund.
    public var refund: Cents { withheld + overpaid - payable }
}

extension AppData {
    /// The deposit item your main job's pay goes to.
    public var payrollRule: RecurringRule? { rule(payroll?.ruleID) }

    /// Every job: the main one first, then the others.
    public var jobs: [PayrollProfile] { (payroll.map { [$0] } ?? []) + (otherJobs ?? []) }

    /// The job whose pay a recurring item deposits.
    public func job(forRule id: UUID?) -> PayrollProfile? {
        guard let id else { return nil }
        return jobs.first { $0.ruleID == id }
    }

    /// Recurring items that deposit a job's pay.
    public var jobRuleIDs: Set<UUID> { Set(jobs.compactMap(\.ruleID)) }

    /// Changes a job: 0 is the main one, then the others in order.
    public mutating func updateJob(_ i: Int, _ change: (inout PayrollProfile) -> Void) {
        if i == 0 {
            if payroll != nil { change(&payroll!) }
        } else if var list = otherJobs, list.indices.contains(i - 1) {
            change(&list[i - 1])
            otherJobs = list
        }
    }

    /// Adds a job, as the main one if there's none yet. Returns where it is in `jobs`.
    @discardableResult
    public mutating func addJob(_ p: PayrollProfile) -> Int {
        addPayrollCategories()
        if payroll == nil { payroll = p; return 0 }
        otherJobs = (otherJobs ?? []) + [p]
        return otherJobs!.count
    }

    /// Removes a job. Its deposit item stays, back to its own amount. Removing the main one makes the next one main,
    /// keeping the year-end figures.
    public mutating func removeJob(_ i: Int) {
        if i == 0 {
            guard let old = payroll else { return }
            if var list = otherJobs, !list.isEmpty {
                var next = list.removeFirst()
                next.otherIncome = old.otherIncome; next.extraRRSP = old.extraRRSP
                next.rrspRoom = old.rrspRoom; next.rrspRoomYear = old.rrspRoomYear
                payroll = next
                otherJobs = list.isEmpty ? nil : list
            } else {
                payroll = nil
            }
        } else if var list = otherJobs, list.indices.contains(i - 1) {
            list.remove(at: i - 1)
            otherJobs = list.isEmpty ? nil : list
        }
    }

    /// Your main job's pay for each scheduled pay day, statement or forecast, keyed by scheduled date.
    public func pays(through: Day) -> [Day: (pay: PayStatement, isStatement: Bool)] {
        payroll.map { pays(of: $0, through: through) } ?? [:]
    }

    /// A job's pay for each scheduled pay day, statement or forecast, keyed by scheduled date. A statement between pay
    /// days isn't here: `allPays` has those too.
    public func pays(of p: PayrollProfile, through: Day) -> [Day: (pay: PayStatement, isStatement: Bool)] {
        payrollPays(p, through: through).scheduled
    }

    /// Everything a job pays: each scheduled pay, and the statements between pay days (a bonus on its own, back pay).
    /// For adding up what was earned and taken off.
    public func allPays(of p: PayrollProfile, through: Day) -> [(pay: PayStatement, isStatement: Bool)] {
        let all = payrollPays(p, through: through)
        return Array(all.scheduled.values) + all.between.map { ($0, true) }
    }

    func payrollPays(_ p: PayrollProfile, through: Day) -> (scheduled: [Day: (pay: PayStatement, isStatement: Bool)], between: [PayStatement]) {
        guard let r = rule(p.ruleID) else { return ([:], []) }
        return PayrollEngine.pays(p, schedule: r.schedule, through: through, calendar: payCalendar(p, r, through: through), province: settings.home)
    }

    private func payCalendar(_ p: PayrollProfile, _ r: RecurringRule, through: Day) -> BusinessCalendar {
        let first = p.statements.map(\.payDate.year).min() ?? r.schedule.start.year
        // Down to `through` too: matching activity from years before the first statement asks about pays back then.
        return BusinessCalendar(years: (min(first, through.year) - 1)...(through.year + 1), settings: settings)
    }

    /// The projected pay stub for a job's forecast pay scheduled for `day` (its key in `pays(of:through:)`, so two pays
    /// moved onto the same business day stay apart): each line with how it was worked out. Nil when that pay has its
    /// statement, or none is scheduled that day.
    public func payWorking(of p: PayrollProfile, scheduled day: Day) -> ForecastWorking? {
        guard let r = rule(p.ruleID) else { return nil }
        return PayrollEngine.working(p, schedule: r.schedule, scheduled: day, calendar: payCalendar(p, r, through: day.adding(days: 7)),
                                     province: settings.home)
    }

    /// For an item that deposits a job's pay, the net pay of its first deposit scheduled on or after `day` (the
    /// statement's once it's in, the pay calculator's until then): what the forecast puts into the account it's paid
    /// into. After the job's last pay, that last one. Nil for an item that isn't a job's pay, or a job with no gross
    /// to work it out from.
    public func netPay(ofRule r: RecurringRule, from day: Day) -> Cents? {
        guard let job = job(forRule: r.id), !job.salary.isEmpty else { return nil }
        let pays = pays(of: job, through: max(day, r.schedule.start).adding(months: 13))
        let next = pays.filter { $0.key >= day }.min { $0.key < $1.key } ?? pays.max { $0.key < $1.key }
        return next?.value.pay.net
    }

    /// A pay as lines on its deposit: pay under Salary, and each deduction under its category (negative).
    public func payLines(_ s: PayStatement) -> [LineItem] {
        s.items.filter { $0.kind != .benefit && $0.amount != 0 }.map { i in
            let cat = i.kind.role.flatMap { categoryID(role: $0) }
            return LineItem(name: i.name, amount: i.kind.isDeduction ? -i.amount : i.amount, categoryID: cat)
        }
    }

    /// Gross pay in a pay deposit's lines (`payLines`): what was paid, less any taken back (unpaid leave) under Salary.
    /// `salary` is `categoryID(role: .salary)`, looked up once by a caller going through many deposits.
    public static func payGross(_ lines: [LineItem], salary: UUID?) -> Cents {
        lines.filter { $0.amount > 0 || ($0.categoryID != nil && $0.categoryID == salary) }.reduce(0) { $0 + $1.amount }
    }

    /// Lines the app made from a pay statement (rather than lines you wrote yourself).
    func isPayLines(_ lines: [LineItem]?) -> Bool {
        guard let lines, !lines.isEmpty else { return true }
        let ours = Set(PayItemKind.allCases.compactMap { $0.role.flatMap { categoryID(role: $0) } })
        return lines.allSatisfy { l in l.categoryID.map(ours.contains) ?? false }
    }

    /// Splits each pay deposit into its statement's lines, when the statement's net is what was deposited.
    public mutating func applyPayStatements() {
        for p in jobs { applyPayStatements(p) }
    }

    mutating func applyPayStatements(_ p: PayrollProfile) {
        guard let r = rule(p.ruleID), !p.statements.isEmpty else { return }
        for i in transactions.indices {
            let t = transactions[i]
            guard t.amount > 0, t.accountID == r.accountID, t.ruleID == r.id || t.ruleID == nil, isPayLines(t.lines) else { continue }
            // A deposit the app recorded from the forecast takes the statement's amount. It's a pay day's.
            let estimated = t.isManual && t.ruleID == r.id && t.memo == Manual.automaticMemo
            guard let s = estimated ? p.payDayStatement(near: t.date) : p.statement(near: t.date),
                  s.net == t.amount || estimated else { continue }
            transactions[i].amount = s.net
            transactions[i].lines = payLines(s)
            if transactions[i].categoryID == nil { transactions[i].categoryID = categoryID(role: .salary) ?? r.categoryID }
            if !t.isLinked {
                // A deposit of a statement that's no pay day's leaves the nearest pay day for that day's regular pay.
                let cal = BusinessCalendar(years: (s.payDate.year - 1)...(s.payDate.year + 1), settings: settings)
                let payDay = !s.isForAPayDay ? nil : r.schedule.occurrences(from: s.payDate.adding(days: -7), through: s.payDate.adding(days: 7),
                                                                             calendar: cal)
                    .min { abs($0.actual.days(until: s.payDate)) < abs($1.actual.days(until: s.payDate)) }?.nominal
                if let payDay { transactions[i].settle(.init(key: r.id, nominal: payDay)) } else { transactions[i].link(to: r.id) }
            }
            transactions[i].stopReviewIfFiled()
        }
    }

    /// Categories planned from your pay rather than a budget: income tax, CPP, EI, RRSP and benefit premiums.
    public var payrollCategories: Set<UUID> {
        guard !jobs.isEmpty else { return [] }
        return Set([CategoryRole.incomeTax, .cpp, .ei, .rrspContribution, .payrollBenefits].compactMap { categoryID(role: $0) })
    }

    /// What comes off the pays dated between these days, by category.
    public func payrollPlan(from first: Day, through last: Day) -> [UUID: Cents] {
        var out: [UUID: Cents] = [:]
        for j in jobs {
            for v in allPays(of: j, through: last.adding(days: 7)) where v.pay.payDate >= first && v.pay.payDate <= last {
                for l in payLines(v.pay) where l.amount < 0 {
                    if let c = l.categoryID { out[c, default: 0] += -l.amount }
                }
            }
        }
        return out
    }

    /// The year's tax: employment income from the statements and forecast pays, plus other income, less RRSP
    /// contributions (yours and your employer's, through payroll and on your own) and the enhanced CPP deduction.
    /// Every job counts: each employer takes CPP and EI to the maximum on its own, so with two, what's over comes back.
    public func taxEstimate(year: Int) -> TaxYearEstimate? {
        guard let p = payroll else { return nil }
        let t = PayrollTables.year(year, settings.home)
        var all: [(pay: PayStatement, isStatement: Bool)] = []
        var paying = 0
        var cpp: Cents = 0, cpp2: Cents = 0, ei: Cents = 0
        var places: Set<Province> = []
        for j in jobs {
            let these = allPays(of: j, through: Day(year, 12, 31)).filter { $0.pay.payDate.year == year }
            if !these.isEmpty { paying += 1; places.insert(j.employment(settings.home)) }
            all += these
            // One employer stops at its maximums (QPP's and Quebec's EI for a job there). Pays worked out before a
            // statement can add up to more than its year-to-date says, and that isn't paid.
            let jt = PayrollTables.year(year, j.employment(settings.home))
            cpp += min(these.reduce(0) { $0 + $1.pay.total(.cpp) }, PayrollEngine.c(jt.cppMax))
            cpp2 += min(these.reduce(0) { $0 + $1.pay.total(.cpp2) }, PayrollEngine.c(jt.cpp2Max))
            ei += min(these.reduce(0) { $0 + $1.pay.total(.ei) }, PayrollEngine.c(jt.eiMax))
        }
        // The household's tax, with the maximums, base part and credits of where the jobs are when that's one place.
        let ct = PayrollTables.year(year, settings.home, contributions: places.count == 1 ? places.first : nil)
        guard !all.isEmpty else { return nil }
        var employment: Cents = 0, rrsp: Cents = 0, withheld: Cents = 0
        for (s, _) in all {
            employment += s.gross + s.benefits
            rrsp += s.total(.rrsp) + s.items.filter(\.isEmployerRRSP).reduce(0) { $0 + $1.amount }
            withheld += s.total(.incomeTax)
        }
        // Past the maximums with two employers: the credits stop there and the rest is refunded.
        let paidCPP = cpp, paidCPP2 = cpp2, paidEI = ei
        cpp = min(cpp, PayrollEngine.c(ct.cppMax)); cpp2 = min(cpp2, PayrollEngine.c(ct.cpp2Max)); ei = min(ei, PayrollEngine.c(ct.eiMax))
        let overpaid = (paidCPP - cpp) + (paidCPP2 - cpp2) + (paidEI - ei)
        let ws = wealthsimple?.tax(year)
        rrsp += p.extraRRSP + (ws?.rrspContributions ?? 0)
        let other = p.otherIncome + (ws?.income ?? 0)
        let enhanced = PayrollEngine.c(PayrollEngine.d(cpp) * ((ct.cppRate - ct.cppBaseRate) / ct.cppRate)) + cpp2
        let taxable = max(0, employment + other - rrsp - enhanced)
        let cppBase = PayrollEngine.d(cpp) * (ct.cppBaseRate / ct.cppRate)
        let (fed, prov) = ct.annualTax(taxable: PayrollEngine.d(taxable), cppBase: cppBase, ei: PayrollEngine.d(ei),
                                    employment: PayrollEngine.d(employment))
        return TaxYearEstimate(year: year, employment: employment, otherIncome: p.otherIncome, rrspDeduction: rrsp,
                               cppDeduction: enhanced, taxable: taxable, federal: PayrollEngine.c(fed), provincial: PayrollEngine.c(prov), province: t.taxedBy,
                               withheld: withheld, cpp: cpp, cpp2: cpp2, ei: ei,
                               paysCounted: all.filter(\.isStatement).count, paysForecast: all.filter { !$0.isStatement }.count,
                               tablesCarriedForward: t.isCarriedForward,
                               wealthsimpleIncome: ws?.income ?? 0, wealthsimpleRRSP: ws?.rrspContributions ?? 0,
                               overpaid: overpaid, jobs: max(1, paying))
    }

    /// Makes sure the payroll categories exist: Salary under income, and Payroll deductions with Income tax, CPP, EI,
    /// RRSP and Benefit premiums inside it.
    public mutating func addPayrollCategories() {
        if categoryID(role: .salary) == nil {
            if let i = categories.firstIndex(where: { $0.isIncome && $0.name == "Salary" }) { categories[i].role = .salary }
            else if let income = categories.first(where: { $0.isIncome && $0.parentID == nil }),
                    let id = addCategory(name: "Salary", under: income.id),
                    let i = categories.firstIndex(where: { $0.id == id }) { categories[i].role = .salary }
        }
        let parts: [CategoryRole] = [.incomeTax, .cpp, .ei, .rrspContribution, .payrollBenefits]
        guard parts.contains(where: { categoryID(role: $0) == nil }) else { return }
        let parent: UUID
        if let p = categories.first(where: { $0.parentID == nil && $0.name == "Payroll deductions" })?.id { parent = p }
        else {
            guard let p = addCategory(name: "Payroll deductions", under: nil) else { return }
            parent = p
        }
        for role in parts where categoryID(role: role) == nil {
            guard let id = addCategory(name: role.defaultName, under: parent),
                  let i = categories.firstIndex(where: { $0.id == id }) else { continue }
            categories[i].role = role
        }
    }
}
