import Foundation

// Retirement planning: what you'd have to live on each year once you stop working, from CPP, OAS, workplace pensions
// and your savings, against what you'd like to have. Everything is in today's dollars: amounts grow with inflation
// and returns are counted above it, so a figure 30 years out means what it would buy now.
//
// The rules followed (approximately; see the notes beside each):
// - CPP: what your Statement of Contributions says you'd get at 65, or an estimate from your pay. 0.6% less for each
//   month before 65 (from 60), 0.7% more for each month after (to 70).
// - OAS: the full pension with 40 years in Canada after 18, less in proportion for fewer. 0.6% more for each month
//   started after 65 (to 70), 10% more from 75. Paid back at 15% of income above the clawback threshold.
// - Everything comes from the one forecast, run to the end of the plan: each job and other income as its recurring item
//   says (with its own end date), savings growing at each account's rate in the chosen scenario, the withdrawals your
//   plan schedules, CPP, OAS, pensions, and selling the home. The Retirement screen reads its years from it.
// - Tax: federal and the province's own brackets, with the age amount and pension income credit (and the rules only
//   some provinces have; Quebec gets Alberta's). TFSA withdrawals aren't taxed; a quarter of withdrawals from
//   non-registered accounts is counted, for the growth in them.

/// A workplace pension that pays a set amount (defined benefit), or any other income in retirement.
public struct RetirementIncome: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// A year, in today's dollars.
    public var annual: Cents
    public var fromAge: Int
    /// Nil: for life.
    public var toAge: Int?
    /// Keeps up with inflation. When it doesn't, it buys a little less each year.
    public var indexed: Bool
    public var taxable: Bool
    /// A pension (or annuity): it counts for the pension income amount, and can be split with a partner. Nil: a
    /// pension when it's taxed. False for rent, a part-time job and other income.
    public var pension: Bool? = nil
    /// The share of inflation it rises by, from today (a deferred pension too): 0.6 for a plan that adds 60% of Alberta inflation.
    /// Nil: all of it when `indexed`, none when not.
    public var indexShare: Double? = nil
    /// Where the amount comes from, such as "Pension statement, Dec 31, 2025".
    public var source: String? = nil

    public var indexation: Double { indexShare ?? (indexed ? 1 : 0) }
    /// Counts as pension income on the return: the pension income amount, and splitting with a partner.
    public var isPension: Bool { taxable && pension != false }

    public init(id: UUID = UUID(), name: String, annual: Cents, fromAge: Int, toAge: Int? = nil, indexed: Bool = true, taxable: Bool = true,
                indexShare: Double? = nil, source: String? = nil) {
        self.id = id; self.name = name; self.annual = annual; self.fromAge = fromAge; self.toAge = toAge
        self.indexed = indexed; self.taxable = taxable; self.indexShare = indexShare; self.source = source
    }
}

/// Your retirement plan: the answers the forecast needs.
public struct RetirementPlan: Codable, Hashable, Sendable {
    public var birth: Day
    public var retireAge: Int
    public var lifeExpectancy: Int
    /// What you'd like a year after tax, in today's dollars. Nil: a share of today's take-home pay (70% unless changed).
    public var goal: Cents?
    /// A year at 65, from your Statement of Contributions (My Service Canada Account). Nil: worked out from your pay.
    public var cppAt65: Cents?
    public var cppStartAge: Int
    public var oasStartAge: Int
    /// Years you'll have lived in Canada after 18, by 65.
    public var yearsInCanada: Int
    public var pensions: [RetirementIncome]
    /// The accounts saved for retirement. Nil: investment accounts and registered ones.
    public var accounts: [UUID]?
    /// Yearly inflation.
    public var inflation: Double
    /// What savings earn once you've retired, in the expected case.
    public var retirementReturn: Double
    /// Government amounts and rules of thumb, when you've changed any. Nil: the built-in ones.
    public var assumptions: RetirementAssumptions? = nil
    /// The first day you're retired: when withdrawals start, or else the day after your job's last day. Nil: your
    /// birthday at `retireAge`. Filled in by `AppData.resolvedRetirement`; not something to set directly.
    public var retireDate: Day? = nil
    /// Selling your home and renting in retirement.
    public var homeSale: HomeSale? = nil
    /// How you'll draw on savings: amounts by period. Withdrawals come in each month with tax withheld, in Cash flow and
    /// Long term too. Nil: none. Not used once `moves` is set: the plan moves money itself then.
    public var drawdown: RetirementDrawdown? = nil
    /// What you want to live on once you've stopped working, a month after tax in today's dollars, by phase. It takes
    /// the place of your open-ended recurring expenses from that day. Used when `moves` is set.
    public var spending: [SpendingPhase]? = nil
    /// How money moves by itself once you've stopped working. Set: the plan is automatic, and `drawdown` is ignored.
    public var moves: AutoMoves? = nil
    /// The old plan was switched to an automatic one and you haven't been told yet.
    public var switchedToAutomatic: Bool? = nil
    /// One forecast: nothing is replaced when you stop working. Every recurring item runs by its own dates, and the
    /// money rules in `moves` apply from today. `spending` is no longer used.
    public var oneForecast: Bool? = nil
    /// What changed when the plan became one forecast, to show once.
    public var oneForecastNotes: [String]? = nil
    /// A month if started at 60 and at 70, in today's dollars, from "Estimated Monthly CPP Benefits" (My Service
    /// Canada Account). With `cppAt65`, other starting ages fall between them.
    public var cppMonthlyAt60: Cents? = nil
    public var cppMonthlyAt70: Cents? = nil
    /// A spouse or common-law partner, taxed on their own return.
    public var partner: Partner? = nil
    /// Pension income split between you and your partner, as much as lowers your tax together (up to half of either's
    /// eligible pension income). Nil: on.
    public var splitPension: Bool? = nil

    public init(birth: Day, retireAge: Int = 65, lifeExpectancy: Int = 90, goal: Cents? = nil, cppAt65: Cents? = nil,
                cppStartAge: Int = 65, oasStartAge: Int = 65, yearsInCanada: Int = 40, pensions: [RetirementIncome] = [],
                accounts: [UUID]? = nil, inflation: Double = 0.021, retirementReturn: Double = 0.045) {
        self.birth = birth; self.retireAge = retireAge; self.lifeExpectancy = lifeExpectancy; self.goal = goal
        self.cppAt65 = cppAt65; self.cppStartAge = cppStartAge; self.oasStartAge = oasStartAge
        self.yearsInCanada = yearsInCanada; self.pensions = pensions; self.accounts = accounts
        self.inflation = inflation; self.retirementReturn = retirementReturn
    }

    public func age(on d: Day) -> Int {
        d.year - birth.year - ((d.month, d.day) < (birth.month, birth.day) ? 1 : 0)
    }

    /// Your birthday in the year you turn `age`.
    public func birthday(_ age: Int) -> Day {
        Day(birth.year + age, birth.month, min(birth.day, Day.daysIn(birth.year + age, birth.month)))
    }
    public var retireDay: Day { retireDate ?? birthday(retireAge) }
    /// The day the home's sold.
    public func saleDay(_ hs: HomeSale) -> Day { hs.date ?? birthday(hs.age) }

    /// The plan moves money by itself, from a spending figure, instead of withdrawals you schedule.
    public var isAutomatic: Bool { moves != nil }

    /// The first year a minimum has to come out of an account: a RRIF's or LIF's from next year (this year's may
    /// have been taken already), and an RRSP's the year its owner turns 72, as it has to become a RRIF by the end of
    /// the year they turn 71. Nil for the rest: a TFSA, FHSA or LIRA, or an account outside a plan.
    public func firstMinimumYear(_ r: Registration?, owner: Owner? = nil, today: Day) -> Int? {
        switch r {
        case .rrif?, .lif?: today.year + 1
        case .rrsp?: max(birthOf(owner).year + 72, today.year + 1)
        default: nil
        }
    }

    /// Whose it is, as the plan has it: your partner's only when there is one; a joint account is yours on your own.
    public func whose(_ owner: Owner?) -> Owner {
        guard partner != nil, let owner else { return .you }
        return owner
    }
    /// The birth date of an account's or income's owner (yours for a joint one).
    public func birthOf(_ owner: Owner?) -> Day { whose(owner) == .partner ? partner!.birth : birth }
    /// The age of an account's or income's owner on a day (yours for a joint one).
    public func age(of owner: Owner?, on d: Day) -> Int { whose(owner) == .partner ? partner!.age(on: d) : age(on: d) }
    /// Whose return income from it goes on, and how much of it: yours is 0, your partner's 1. A joint one is half each.
    public func returns(_ owner: Owner?) -> [(who: Int, share: Double)] {
        switch whose(owner) {
        case .you: [(0, 1)]
        case .partner: [(1, 1)]
        case .joint: [(0, 0.5), (1, 0.5)]
        }
    }

    /// Your partner's name, or "Your partner" when it's not filled in.
    public var partnerName: String {
        let n = partner?.name.trimmingCharacters(in: .whitespaces) ?? ""
        return n.isEmpty ? "Your partner" : n
    }
    /// What an item paid to your partner is called: "Sam's CPP".
    public func partnerItem(_ name: String) -> String { "\(partnerName)'s \(name)" }

    /// Your partner as a plan of their own, for their CPP, OAS and pensions: their birth date and government
    /// pensions, with the plan's inflation and built-in figures.
    public var partnerPlan: RetirementPlan? {
        guard let p = partner else { return nil }
        var q = RetirementPlan(birth: p.birth, retireAge: retireAge, lifeExpectancy: lifeExpectancy, cppAt65: p.cppAt65 ?? 0,
                               cppStartAge: p.cppStartAge, oasStartAge: p.oasStartAge, yearsInCanada: p.yearsInCanada,
                               pensions: p.pensions, inflation: inflation, retirementReturn: retirementReturn)
        q.assumptions = assumptions
        return q
    }

    /// The spending phases in order: the one from the day the plan takes over first, then by age.
    public var phases: [SpendingPhase] {
        (spending ?? []).sorted { ($0.fromAge ?? Int.min) < ($1.fromAge ?? Int.min) }
    }

    /// The phase you're in at an age.
    public func phase(at age: Int) -> SpendingPhase? {
        let all = phases
        return all.last { ($0.fromAge ?? Int.min) <= age } ?? all.first
    }

    public var rules: RetirementAssumptions {
        get { assumptions ?? RetirementAssumptions() }
        set { assumptions = newValue == RetirementAssumptions() ? nil : newValue }
    }
}

/// A spouse or common-law partner in the retirement plan. Their CPP, OAS and pensions are paid by their age and taxed
/// on their own return, along with what comes out of accounts marked theirs and income items marked theirs.
public struct Partner: Codable, Hashable, Sendable {
    public var name: String
    public var birth: Day
    /// CPP a year if started at 65, in today's dollars, from their Service Canada statement. Nil: none.
    public var cppAt65: Cents?
    public var cppStartAge: Int
    public var oasStartAge: Int
    /// Years in Canada after 18, for OAS (40 for the full amount).
    public var yearsInCanada: Int
    public var pensions: [RetirementIncome]

    public init(name: String, birth: Day, cppAt65: Cents? = nil, cppStartAge: Int = 65, oasStartAge: Int = 65,
                yearsInCanada: Int = 40, pensions: [RetirementIncome] = []) {
        self.name = name; self.birth = birth; self.cppAt65 = cppAt65; self.cppStartAge = cppStartAge
        self.oasStartAge = oasStartAge; self.yearsInCanada = yearsInCanada; self.pensions = pensions
    }

    public func age(on d: Day) -> Int {
        d.year - birth.year - ((d.month, d.day) < (birth.month, birth.day) ? 1 : 0)
    }
}

/// Who in a household gets OAS, which sets how GIS and the provincial supplements are worked out.
public enum Pensioners: Sendable {
    /// No partner.
    case single
    /// A couple, both getting OAS.
    case both
    /// A couple, only this one getting OAS.
    case one
}

/// GIS and the main provincial supplements for seniors with low income, a month for each person who gets them, in
/// today's dollars. None of them is taxed. Each goes by the year before's income: income for tax less OAS (a
/// couple's together), less part of any pay.
public enum SeniorsSupplements {
    /// GIS for October to December 2026, in the Old Age Security Act's two parts (s. 12 and 12.1): a base, less half
    /// the "monthly base income", and a top-up, less a quarter of it above $2,000 a year (a couple's: $4,000). Fitted
    /// to the published maximums ($1,138.90 single, $685.56 each for a couple) and checked against Ontario's GAINS
    /// rate tables, which list GIS by income.
    static let gisBase = (single: 962.49, couple: 635.57)
    static let gisTopUp = (single: 176.41, couple: 49.99)
    /// The full OAS a month at 65 to 74 (October to December 2026): half of it comes off a couple's monthly base
    /// income when only one gets OAS.
    static let oasFull = 762.50

    /// The Act's "monthly base income": a single person's income a month; half a couple's; and with a partner who
    /// doesn't get OAS, half the couple's less half the full OAS.
    public static func baseIncome(_ income: Double, _ who: Pensioners) -> Double {
        switch who {
        case .single: max(0, income) / 12
        case .both: max(0, income) / 24
        case .one: max(0, max(0, income) / 24 - oasFull / 2)
        }
    }

    /// GIS a month, by last year's income for GIS (a couple's together).
    public static func gis(income: Double, _ who: Pensioners) -> Double {
        let base = who == .both ? gisBase.couple : gisBase.single, topUp = who == .both ? gisTopUp.couple : gisTopUp.single
        let from = who == .single ? 2_000.0 : 4_000.0, share = who == .single ? 12.0 : 24.0
        return max(0, base - baseIncome(income, who) / 2) + max(0, topUp - max(0, income - from) / share / 4)
    }

    /// Income for GIS from one person's pay: the first $5,000 and half the next $10,000 don't count.
    public static func payExempt(_ pay: Double) -> Double {
        min(5_000, max(0, pay)) + min(5_000, max(0, pay - 5_000) / 2)
    }

    /// The province's own supplement a month, where it's built: its name and amount. `income` is the income for GIS;
    /// `albertaIncome` is Alberta's, where only up to $3,600 of pay doesn't count.
    /// - Alberta Seniors Benefit (rates from July 1, 2026): for anyone getting OAS, $3,946 a year single less 17.14% of
    ///   income, or $5,918 for a couple both getting OAS less 17.17% of theirs, at home or renting. A senior whose
    ///   partner isn't 65 yet has rates of their own that aren't published, so it's left out.
    /// - Ontario GAINS (July 2026 to June 2027): with GIS, $92 less a quarter of the monthly base income.
    /// - Saskatchewan Seniors Income Plan (rates from July 1, 2023, income levels October 1, 2026): with GIS, $360 single,
    ///   $325 each for a couple both on OAS and $360 with a partner who isn't, down in a straight line to nothing at
    ///   $4,560, $7,440 and $11,808 a year. Only the ends are published.
    public static func provincial(_ p: Province, income: Double, albertaIncome: Double, _ who: Pensioners,
                                  gis: Double) -> (name: String, monthly: Double)? {
        switch p {
        case .alberta:
            let yearly: Double? = switch who {
            case .single: 3_946 - 0.1714 * max(0, albertaIncome)
            case .both: (5_918 - 0.1717 * max(0, albertaIncome)) / 2
            case .one: nil
            }
            return yearly.map { ("Alberta Seniors Benefit", max(0, $0) / 12) }
        case .ontario:
            guard gis > 0 else { return nil }
            return ("Ontario GAINS", max(0, 92 - baseIncome(income, who) / 4))
        case .saskatchewan:
            guard gis > 0 else { return nil }
            let (most, zero): (Double, Double) = switch who {
            case .single: (360, 4_560)
            case .both: (325, 7_440)
            case .one: (360, 11_808)
            }
            return ("Saskatchewan Seniors Income Plan", most * max(0, 1 - max(0, income) / zero))
        default:
            return nil
        }
    }
}

/// One stretch of what you want to live on: an amount a month after tax, in today's dollars, from an age.
public struct SpendingPhase: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// From your birthday at this age. Nil: from the day the plan takes over (the day after your last day of work).
    public var fromAge: Int?
    public var monthly: Cents

    public init(id: UUID = UUID(), name: String, fromAge: Int? = nil, monthly: Cents) {
        self.id = id; self.name = name; self.fromAge = fromAge; self.monthly = monthly
    }
}

/// How money moves by itself once you've stopped working. Three rules, set once: keep a cushion in the everyday account,
/// put anything above it away, and when it runs short take from your other accounts in an order.
public struct AutoMoves: Codable, Hashable, Sendable {
    /// Always left in the everyday account, in today's dollars.
    public var cushion: Cents
    /// The everyday account: where income lands and spending comes from. Nil: the first chequing account.
    public var accountID: UUID?
    /// Where anything above the cushion goes. Nil: it stays in the everyday account.
    public var extraInto: UUID?
    /// Which accounts to take from, first to last. Nil: other chequing, savings, investments outside a plan, RRSPs,
    /// then TFSAs (so tax-free money lasts longest). Accounts not listed come after, in that order.
    public var order: [UUID]?
    /// Accounts never taken from.
    public var skip: [UUID]?
    /// The day of the month money's moved.
    public var day: Int
    /// Extra is put away from now on, not only once you've stopped working. Until then nothing's taken back from
    /// savings, so only what the everyday account won't need before then goes. Nil: never chosen (an older plan).
    public var extraFromNow: Bool?
    /// Nothing is moved by rule: every move between accounts is a scheduled transfer of yours, and the forecast only
    /// flags where an account goes short or cash piles up. Only the cushion is still used, to tell what piling up is.
    public var scheduled: Bool?

    public init(cushion: Cents, accountID: UUID? = nil, extraInto: UUID? = nil, order: [UUID]? = nil, skip: [UUID]? = nil, day: Int = 1,
                extraFromNow: Bool? = nil) {
        self.cushion = cushion; self.accountID = accountID; self.extraInto = extraInto
        self.order = order; self.skip = skip; self.day = day; self.extraFromNow = extraFromNow
    }
}

/// Selling your home in retirement and renting instead (a retirement home, say).
public struct HomeSale: Codable, Hashable, Sendable {
    /// The Home asset account; its forecast value is the price.
    public var homeAccountID: UUID
    /// Sold on your birthday at this age.
    public var age: Int
    /// Agent's commission, legal fees and moving, as a share of the price.
    public var sellingCosts: Double
    /// Where what's left goes. Nil: the drawdown account (or the first chequing account).
    public var intoAccountID: UUID?
    /// Rent a month from then, in today's dollars, rising with inflation. Zero: none.
    public var rentMonthly: Cents
    /// Recurring items that stop when the home's sold (property tax, utilities, home insurance).
    public var stops: [UUID]
    /// The day it's sold. Nil (an older plan): your birthday at `age`.
    public var date: Day? = nil

    public init(homeAccountID: UUID, age: Int = 80, sellingCosts: Double = 0.05, intoAccountID: UUID? = nil,
                rentMonthly: Cents = 0, stops: [UUID] = []) {
        self.homeAccountID = homeAccountID; self.age = age; self.sellingCosts = sellingCosts
        self.intoAccountID = intoAccountID; self.rentMonthly = rentMonthly; self.stops = stops
    }
}

/// What selling the home comes to, worked out from the forecast.
public struct HomeSaleOutcome: Hashable, Sendable {
    public var date: Day
    public var price: Cents
    public var costs: Cents
    public var mortgageLeft: Cents
    public var proceeds: Cents
    /// Proceeds in today's dollars.
    public var proceedsToday: Cents
    public var intoAccountID: UUID?
}

/// One stretch of withdrawals: from a day, an amount a month (before tax, today's dollars) until the next period starts.
/// Zero stops them.
public struct DrawdownPeriod: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var from: Day
    public var monthly: Cents
    public init(id: UUID = UUID(), from: Day, monthly: Cents) { self.id = id; self.from = from; self.monthly = monthly }
}

/// Drawing on savings in retirement: amounts by period, from your retirement accounts in turn, into a cash account.
public struct RetirementDrawdown: Codable, Hashable, Sendable {
    /// Before periods: one amount from the day you retired. Kept so older files open; `periods` replaces it.
    public var monthly: Cents
    /// The withdrawals, by when each amount starts. Nil only in a file from before periods (see `AppData.migrate`).
    public var periods: [DrawdownPeriod]? = nil
    /// Goes up with inflation each year, so it keeps buying the same. Otherwise the same dollars every month.
    public var risesWithInflation: Bool
    /// Where it's paid. Nil: the first chequing account.
    public var intoAccountID: UUID?
    /// Which accounts to draw on first. Nil: non-registered, then RRSPs, then TFSAs (so tax-free money lasts longest),
    /// biggest first within each.
    public var order: [UUID]?
    /// The day of the month it's paid.
    public var day: Int
    /// The bank holds back tax from each RRSP withdrawal (10% up to $5,000, 20% to $15,000, 30% above), and the rest
    /// of the year's tax is settled on April 30.
    public var withholdTax: Bool

    public init(periods: [DrawdownPeriod], risesWithInflation: Bool = true, intoAccountID: UUID? = nil, order: [UUID]? = nil,
                day: Int = 1, withholdTax: Bool = true) {
        self.monthly = periods.first?.monthly ?? 0; self.periods = periods
        self.risesWithInflation = risesWithInflation; self.intoAccountID = intoAccountID
        self.order = order; self.day = day; self.withholdTax = withholdTax
    }

    /// The periods in order.
    public var schedule: [DrawdownPeriod] { (periods ?? []).sorted { $0.from < $1.from } }
    /// The period a day falls in, if any.
    public func period(on d: Day) -> DrawdownPeriod? { schedule.last { $0.from <= d } }
    /// When withdrawals first start (a period with an amount).
    public var starts: Day? { schedule.first { $0.monthly > 0 }?.from }

    /// Tax the bank holds back from one RRSP withdrawal (outside Quebec).
    public static func withholding(_ gross: Cents) -> Cents {
        let rate = gross <= 500_000 ? 0.10 : gross <= 1_500_000 ? 0.20 : 0.30
        return Cents((Double(gross) * rate).rounded())
    }

    /// The RRSP withdrawal that leaves `net` after the bank's held back its tax: the smallest one that does.
    public static func grossFor(net: Cents) -> Cents {
        guard net > 0 else { return 0 }
        for (rate, most) in [(0.10, 500_000), (0.20, 1_500_000), (0.30, Cents.max)] {
            var gross = Cents((Double(net) / (1 - rate)).rounded(.up))
            guard gross <= most else { continue }
            // Rounding can leave it a cent short.
            while gross - withholding(gross) < net { gross += 1 }
            if gross <= most { return gross }
        }
        return Cents((Double(net) / 0.7).rounded(.up))
    }

    /// The same when the first `untaxed` of it has nothing held back: what's still owing of a RRIF's yearly minimum.
    public static func grossFor(net: Cents, untaxed: Cents) -> Cents {
        let free = max(0, untaxed)
        return net <= free ? max(0, net) : free + grossFor(net: net - free)
    }
}

/// The figures the forecast takes as given. Each can be changed on the Retirement screen; the defaults are for 2026.
public struct RetirementAssumptions: Codable, Hashable, Sendable {
    /// The most CPP pays a year at 65 (canada.ca, 2026).
    public var cppMaxAt65: Cents = 1_809_180
    /// Full OAS a year from 65 (canada.ca, late 2026).
    public var oasFull: Cents = 915_000
    /// OAS is paid back at 15% of net income above this (2026).
    public var oasClawbackFrom: Cents = 9_532_300
    /// The goal when you haven't set one: this share of today's take-home pay.
    public var goalShare: Double = 0.7
    /// For the CPP estimate without a statement: the age you started working, and your pay over a career against today's.
    public var careerStartAge: Int = 22
    public var careerPayShare: Double = 0.85
    /// The return once retired in the conservative and optimistic cases, against the expected one.
    public var conservativeChange: Double = -0.015
    public var optimisticChange: Double = 0.01

    public init() {}
}

/// Government rules the forecast follows. The amounts come from `RetirementAssumptions`; the rules themselves are law.
public enum RetirementRules {
    /// One person's year on their own return, in today's dollars.
    public struct ReturnYear: Hashable, Sendable {
        /// Everything taxed, pay included.
        public var income: Double
        /// Pension income: for the pension income amount, and what can be split with a partner.
        public var pension: Double
        /// OAS paid, for the clawback.
        public var oas: Double
        /// Pay whose tax came off each pay: it sets the bracket the rest falls in, and isn't billed again.
        public var settled: Double
        public var age: Int
        public init(income: Double, pension: Double = 0, oas: Double = 0, settled: Double = 0, age: Int) {
            self.income = income; self.pension = pension; self.oas = oas; self.settled = settled; self.age = age
        }
    }

    /// A year's tax beyond what came off pay: each person's own return with their OAS clawback, added up. With two
    /// people and `split`, pension income moves from one return to the other, up to half of either's, as far as
    /// lowers the total. `moved` is how much went from the first to the second (negative: the other way).
    public static func householdTax(_ people: [ReturnYear], split: Bool, clawbackFrom: Double,
                                    in t: PayrollTables) -> (tax: Double, moved: Double) {
        func one(_ p: ReturnYear) -> Double {
            var owed = tax(taxable: p.income, pensionIncome: p.pension, age: p.age, in: t)
                + min(p.oas, max(0, p.income - clawbackFrom) * 0.15)
            if p.settled > 0 { owed -= tax(taxable: p.settled, pensionIncome: 0, age: p.age, in: t) }
            return owed
        }
        let alone = people.reduce(0) { $0 + one($1) }
        guard split, people.count == 2, people[0].pension > 0 || people[1].pension > 0 else { return (alone, 0) }
        func total(_ s: Double) -> Double {
            var a = people[0], b = people[1]
            a.income -= s; a.pension -= s; b.income += s; b.pension += s
            return one(a) + one(b)
        }
        // Tax is piecewise straight in what's moved, so a fine sweep and a finer one around the best finds its low.
        let lo = -people[1].pension / 2, hi = people[0].pension / 2, step = (hi - lo) / 100
        var best = (tax: alone, moved: 0.0)
        func look(_ s: Double) { let v = total(s); if v < best.tax - 0.005 { best = (v, s) } }
        for k in 0...100 { look(lo + step * Double(k)) }
        let around = best.moved
        for k in -20...20 { look(min(hi, max(lo, around + step * Double(k) / 20))) }
        return best
    }

    /// The share of a RRIF's (or LIF's) value at the start of a year that has to come out that year, by age then:
    /// 1 / (90 − age) to 70, then the CRA's prescribed factors ("All other RRIFs", Chart – Prescribed factors).
    public static func rrifFactor(age: Int) -> Double {
        if age <= 70 { return 1 / Double(90 - age) }
        let from71: [Double] = [0.0528, 0.0540, 0.0553, 0.0567, 0.0582, 0.0598, 0.0617, 0.0636, 0.0658, 0.0682, 0.0708, 0.0738,
                                0.0771, 0.0808, 0.0851, 0.0899, 0.0955, 0.1021, 0.1099, 0.1192, 0.1306, 0.1449, 0.1634, 0.1879]
        return age >= 95 ? 0.20 : from71[age - 71]
    }

    /// The most of a LIF's value at the start of a year that can come out that year, by age then: what a payment
    /// for each year to 90 would be at 6%, the formula most provinces and the federal rules use while long-term
    /// rates are below 6%, and all of it from 90. Some let more out when last year's returns were higher, and the
    /// first year's is cut to the months left; neither is worked out.
    public static func lifMaximumFactor(age: Int) -> Double {
        let n = 90 - age
        guard n > 1 else { return 1 }
        let v = 1 / 1.06
        return (1 - v) / (1 - pow(v, Double(n)))
    }

    /// CPP a year from `start` (60 to 70), given what it'd be at 65: 0.6% less a month before 65, 0.7% more after.
    public static func cpp(at65: Double, start: Int) -> Double {
        let months = Double((min(max(start, 60), 70) - 65) * 12)
        return at65 * (months < 0 ? 1 + 0.006 * months : 1 + 0.007 * months)
    }

    /// OAS a year at `age`, started at `start` (65 to 70), with `years` in Canada after 18: a 40th of the full amount for
    /// each year, 0.6% more for each month after 65, and 10% more from 75.
    public static func oas(age: Int, start: Int, years: Int, full: Double) -> Double {
        let s = min(max(start, 65), 70)
        guard age >= s else { return 0 }
        let base = full * min(Double(years), 40) / 40
        let deferred = base * (1 + 0.006 * Double((s - 65) * 12))
        return age >= 75 ? deferred * 1.1 : deferred
    }

    /// How the CPP estimate is made, so the screen can show it.
    public struct CPPEstimate: Hashable, Sendable {
        public var grossYearly: Double
        public var ympe: Double
        /// Career pay against the YMPE, at most 1.
        public var earningsShare: Double
        /// Years paid in, out of the 39 that count.
        public var years: Int
        public var at65: Double
    }

    /// CPP at 65 worked out from pay: the share of the maximum your career pay reaches (up to `year`'s YMPE), for the
    /// share of 39 years (47 less the 17% of low years dropped) you'll have paid in by the time you stop working or
    /// start CPP.
    public static func cppEstimate(grossYearly: Double, stopWorking: Int, start: Int, year: Int, rules a: RetirementAssumptions) -> CPPEstimate {
        let ympe = PayrollTables.year(year, .alberta).ympe
        let share = min(grossYearly * a.careerPayShare / ympe, 1)
        let years = max(0, min(stopWorking, start, 65) - a.careerStartAge)
        let at65 = Double(a.cppMaxAt65) / 100 * share * min(Double(years) / 39, 1)
        return CPPEstimate(grossYearly: grossYearly, ympe: ympe, earningsShare: share, years: min(years, 39), at65: at65)
    }

    /// Federal and provincial tax on income in retirement, with the age amount and the pension income credit, in the
    /// tables' province (`PayrollTables.returnTax`).
    public static func tax(taxable: Double, pensionIncome: Double, age: Int, in t: PayrollTables) -> Double {
        t.returnTax(taxable: taxable, pensionIncome: pensionIncome, age: age)
    }
}

/// A recurring item (or other scheduled money) going into or out of a retirement account before you retire.
public struct RetirementFlow: Hashable, Sendable, Identifiable {
    public var id: String
    public var ruleID: UUID?
    public var name: String
    public var accountID: UUID
    /// Each time, signed for the retirement account: positive in, negative out.
    public var each: Cents
    public var count: Int
    public var total: Cents
    public var first: Day
    public var last: Day
    /// The other account, for a transfer.
    public var otherAccountID: UUID?

    /// What an automatic plan puts away above the cushion before you've stopped working: a different amount each time.
    public static let extraID = "retire|away"
    public var isExtra: Bool { id == RetirementFlow.extraID }
}

/// One account saved for retirement.
public struct RetirementPot: Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var registration: Registration?
    /// Nil for the try-out extra saving.
    public var accountID: UUID?
    public var today: Cents
    public var balanceDate: Day?
    /// Yearly rate before retirement, in the scenario.
    public var rate: Double
    /// From now until you retire, as scheduled (not in today's dollars).
    public var goingIn: Cents
    public var takenOut: Cents
    public var growth: Cents
    /// On the day you retire, as scheduled, and that in today's dollars.
    public var nominalAtRetirement: Cents
    public var atRetirement: Cents
    /// How much of a withdrawal is taxed.
    public var taxedShare: Double { registration.map { $0.taxedWithdrawals ? 1 : 0 } ?? 0.25 }
}

/// A group RRSP fed through payroll with nothing scheduled to go into it, so the forecast would miss the contributions.
public struct PayrollContributionGap: Hashable, Sendable, Identifiable {
    public var accountID: UUID
    public var name: String
    /// Yours and your employer's, each pay.
    public var perPay: Cents
    public var payRuleID: UUID?
    public var id: UUID { accountID }
}

/// One year of retirement income, in today's dollars.
public struct RetirementYear: Hashable, Sendable, Identifiable {
    public var age: Int
    public var year: Int
    /// Pay and other recurring income (gross).
    public var work: Cents = 0
    public var cpp: Cents = 0
    public var oas: Cents = 0
    public var pensions: Cents = 0
    /// GIS and the province's supplement for seniors: not taxed.
    public var supplements: Cents = 0
    /// Withdrawals from savings, before tax.
    public var savings: Cents = 0
    /// What your withdrawal periods asked for that year, before tax; more than `savings` once savings run out.
    public var planned: Cents = 0
    /// Planned withdrawals savings couldn't pay (ignoring rounding: under 1% of what was planned).
    public var short: Cents { planned - savings > planned / 100 ? planned - savings : 0 }
    /// Retirement savings at the start of the year.
    public var balance: Cents = 0
    /// Everyday accounts at the start of the year: chequing, savings and credit cards outside your retirement savings,
    /// where withdrawals, CPP and OAS land and spending comes from. Below zero when they're overdrawn.
    public var cash: Cents = 0
    /// All your money: retirement savings and everyday accounts.
    public var money: Cents { balance + cash }
    public var tax: Cents = 0
    /// Rent after selling the home (today's dollars).
    public var rent: Cents = 0
    /// What goes out to live on: your spending figure, recurring expenses, mortgage and loan payments, and rent.
    public var spending: Cents = 0
    /// What an automatic plan took from each account, before tax.
    public var taken: [UUID: Cents] = [:]
    /// What it put away above the cushion.
    public var putAway: Cents = 0
    public var id: Int { age }
    public var total: Cents { work + cpp + oas + pensions + supplements + savings }
    public var afterTax: Cents { total - tax }
}

/// Years in a row when your everyday accounts grow while withdrawals are paid into them, in today's dollars.
public struct CashBuildUp: Hashable, Sendable {
    public var fromAge: Int
    public var toAge: Int
    /// Growth a year, on average.
    public var perYear: Cents
    /// What they reach by `toAge`.
    public var reaches: Cents
    /// A month less withdrawn that would keep them about level, to the nearest $50.
    public var monthlyToLevel: Cents { Cents((Double(perYear) / 12 / 5_000).rounded()) * 5_000 }
}

public struct RetirementForecast: Sendable {
    public var plan: RetirementPlan
    public var scenario: RateScenario
    public var currentAge: Int
    public var pots: [RetirementPot]
    /// Money in and out of the retirement accounts until you retire, by recurring item.
    public var flows: [RetirementFlow]
    /// Withdrawals from them by recurring items after you retire, on top of the plan's own.
    public var replacedAfter: [RetirementFlow]
    public var payrollGaps: [PayrollContributionGap]
    /// From today's age to the age you plan to, read from the forecast.
    public var years: [RetirementYear]
    public var goal: Cents
    /// Take-home pay a year the default goal is a share of (nil when there are no pay statements).
    public var takeHome: Cents?
    public var cppAt65: Cents
    /// How CPP was estimated, when there's no statement amount.
    public var cppEstimate: RetirementRules.CPPEstimate?
    public var cppIsEstimate: Bool { cppEstimate != nil }
    /// A month, before tax in today's dollars, that savings on the day you retire would pay steadily until the age you
    /// plan to, at their own rates. A guide for setting withdrawals.
    public var steadyMonthly: Cents
    /// When the last income item with an end date stops.
    public var workEnds: Day?
    public var homeSale: HomeSaleOutcome?
    /// The first day a planned withdrawal couldn't be paid in full: your retirement accounts are empty.
    public var accountsEmpty: Day?
    public var accountsEmptyAt: Int? { accountsEmpty.map { plan.age(on: $0) } }
    /// The first month your money's gone: what's left in your retirement accounts doesn't cover your everyday accounts
    /// being overdrawn. Nil: it lasts to the age you plan to.
    public var runsOut: Day? = nil
    public var runsOutAt: Int? { runsOut.map { plan.age(on: $0) } }
    /// Your everyday accounts (by name), counted with your savings.
    public var cashAccounts: [String] = []
    /// The first month from when you retire that your everyday accounts are overdrawn while your retirement accounts
    /// still have money: withdrawals and other income don't cover your spending then.
    public var cashBelowZero: Day? = nil
    /// Money building up in your everyday accounts while withdrawals are paid: more comes in than you spend.
    public var buildUp: CashBuildUp? = nil
    /// The day an automatic plan takes over. Nil: the plan isn't automatic.
    public var takeover: Day? = nil
    /// An automatic plan's everyday account, by name.
    public var everyday: String? = nil
    /// After running out, the age the money's back (the home's sold, say). Nil: it doesn't come back.
    public var backAt: Int? = nil

    public var atRetirement: Cents { pots.reduce(0) { $0 + $1.atRetirement } }
    /// The most you'll have, retirement savings and everyday accounts, and when, in today's dollars.
    public var peak: RetirementYear? { years.max { $0.money < $1.money } }
    /// All your money left at the start of the last year planned to.
    public var leftAtEnd: Cents { years.last?.money ?? 0 }
    /// What's in your everyday accounts then.
    public var cashAtEnd: Cents { years.last?.cash ?? 0 }
    /// Planned withdrawals savings couldn't pay, in all.
    public var totalShort: Cents { years.reduce(0) { $0 + $1.short } }
    public var retired: [RetirementYear] { years.filter { $0.age >= plan.retireAge } }
    /// The average after-tax income a year in retirement.
    public var averageAfterTax: Cents {
        let r = retired
        return r.isEmpty ? 0 : r.reduce(0) { $0 + $1.afterTax } / Cents(r.count)
    }
    /// After-tax income in the first full year of retirement.
    public var firstYear: RetirementYear? { retired.first }
    /// Short of the goal on average (positive), or over it (negative).
    public var gap: Cents { goal - averageAfterTax }
}

extension AppData {
    /// The accounts a plan counts, given its own choice or the default.
    public func retirementAccounts(_ plan: RetirementPlan) -> [Account] {
        if let ids = plan.accounts { return accounts.filter { ids.contains($0.id) } }
        return accounts.filter { $0.kind == .investment || ($0.registration != nil && $0.kind.earns) }
    }

    /// Yearly inflation, from your retirement plan's assumptions: what recurring items set to rise with inflation grow by.
    public var inflationRate: Double { retirement?.inflation ?? 0.021 }

    /// Your last day at your job: the end date of the recurring item your pay comes in by.
    public var lastDayOfWork: Day? {
        guard retirement?.oneForecast == true else {
            guard let r = payrollRule, case .on(let d) = r.schedule.end else { return nil }
            return d
        }
        // One forecast: no job is the main one. The day the last of them ends, when they all have an end.
        var last: Day?
        for id in jobRuleIDs {
            guard let r = rule(id), r.isActive else { continue }
            guard case .on(let d) = r.schedule.end else { return nil }
            last = max(last ?? d, d)
        }
        return last
    }

    /// Sets your last day at your job (nil: no end), by setting the pay item's end date.
    public mutating func setLastDayOfWork(_ d: Day?) {
        guard let id = payroll?.ruleID, let i = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[i].schedule.end = d.map { .on($0) } ?? .never
    }

    /// The retirement plan as the rest of the app uses it, with the day you're retired filled in: when withdrawals
    /// start, or else the day after your job's last day, or else your birthday at the plan's age. It's a label for the
    /// screens; nothing stops or starts because of it. Jobs end on their own dates and withdrawals follow their periods.
    public var resolvedRetirement: RetirementPlan? {
        guard var p = retirement else { return nil }
        if p.isAutomatic {
            // An automatic plan takes over the day after your last day of work, whatever the old withdrawals said.
            p.retireDate = lastDayOfWork.map { $0.adding(days: 1) }
        } else if let first = p.drawdown?.starts {
            p.retireDate = first
        } else if let last = lastDayOfWork {
            p.retireDate = last.adding(days: 1)
        } else {
            p.retireDate = nil
        }
        p.retireAge = p.age(on: p.retireDay)
        return p
    }

    /// When work and other recurring income all stop: the latest end date among the income items that have one.
    /// Nil when none ends.
    public func workEnds(today: Day) -> Day? {
        rules.filter { $0.isActive && $0.direction == .income }.compactMap { r -> Day? in
            if case .on(let d) = r.schedule.end, d >= today { return d } else { return nil }
        }.max()
    }

    /// Plans from before withdrawal periods: the one amount becomes the first period, from the day they retired; items
    /// marked to stop at retirement get that as their end date instead.
    public mutating func migrateRetirementPlan() {
        guard var plan = retirement else {
            for i in rules.indices where rules[i].endsAtRetirement != nil { rules[i].endsAtRetirement = nil }
            return
        }
        let retired = lastDayOfWork.map { $0.adding(days: 1) } ?? plan.birthday(plan.retireAge)
        for i in rules.indices where rules[i].endsAtRetirement != nil {
            if rules[i].endsAtRetirement == true {
                let stop = retired.adding(days: -1)
                if case .on(let d) = rules[i].schedule.end, d <= stop {} else { rules[i].schedule.end = .on(stop) }
            }
            rules[i].endsAtRetirement = nil
        }
        if var d = plan.drawdown, d.periods == nil {
            d.periods = d.monthly > 0 ? [DrawdownPeriod(from: retired, monthly: d.monthly)] : []
            plan.drawdown = d
            retirement = plan
        }
    }

    /// Selling the home: its forecast value then, less costs and any mortgage left.
    public func homeSaleOutcome(_ plan: RetirementPlan, today: Day, scenario: RateScenario) -> HomeSaleOutcome? {
        guard let sale = plan.homeSale, let home = account(sale.homeAccountID) else { return nil }
        let date = max(plan.saleDay(sale), today)
        let years = Double(today.days(until: date)) / 365
        let start = ProjectionEngine.currentBalance(home, transactions, today: today)
        let price = Cents((Double(start) * pow(1 + (home.rate(scenario) ?? 0), years)).rounded())
        let costs = Cents((Double(price) * sale.sellingCosts).rounded())
        var owed: Cents = 0
        if let m = mortgage {
            let mp = MortgageEngine.project(m, calendar: BusinessCalendar(years: (today.year - 1)...(date.year + 31), settings: settings))
            if mp.payoffDate.map({ $0 > date }) ?? true {
                owed = mp.rows.last { $0.date <= date }?.balance ?? m.balance
            }
        }
        let proceeds = max(0, price - costs - owed)
        let f = pow(1 + plan.inflation, max(0, years * 365 / 365.25))
        return HomeSaleOutcome(date: date, price: price, costs: costs, mortgageLeft: owed, proceeds: proceeds,
                               proceedsToday: Cents((Double(proceeds) / f).rounded()),
                               intoAccountID: homeSaleAccount(plan)?.id)
    }

    /// CPP, OAS and each pension at an age, a year in today's dollars, and how CPP at 65 was arrived at.
    public struct RetirementBenefits: Sendable {
        public var cppAt65: Double
        public var estimate: RetirementRules.CPPEstimate?
        public var plan: RetirementPlan
        public var today: Day

        public func cpp(_ age: Int) -> Double { age >= plan.cppStartAge ? cppFromStart : 0 }
        /// A year, started at the plan's age: between the statement's figures when you've typed all three.
        public var cppFromStart: Double {
            let s = min(max(plan.cppStartAge, 60), 70)
            guard let a60 = plan.cppMonthlyAt60, let a70 = plan.cppMonthlyAt70, plan.cppAt65 != nil else {
                return RetirementRules.cpp(at65: cppAt65, start: plan.cppStartAge)
            }
            let low = Double(a60) * 12 / 100, high = Double(a70) * 12 / 100
            return s <= 65 ? low + (cppAt65 - low) * Double(s - 60) / 5 : cppAt65 + (high - cppAt65) * Double(s - 65) / 5
        }
        public func oas(_ age: Int) -> Double {
            RetirementRules.oas(age: age, start: plan.oasStartAge, years: plan.yearsInCanada, full: Double(plan.rules.oasFull) / 100)
        }
        /// Each pension paid at that age. The part of inflation it doesn't keep up with is lost each year from now,
        /// including the years before it starts (a deferred pension), so it buys less by then.
        public func pensions(_ age: Int) -> [(income: RetirementIncome, amount: Double)] {
            let now = plan.age(on: today)
            return plan.pensions.filter { age >= $0.fromAge && ($0.toAge.map { age <= $0 } ?? true) }.map { pen in
                (pen, Double(pen.annual) / 100 * pow((1 + plan.inflation * pen.indexation) / (1 + plan.inflation), Double(age - now)))
            }
        }
    }

    /// Your partner's CPP, OAS and pensions, from what's typed in for them. Nil without a partner.
    public func partnerBenefits(_ plan: RetirementPlan, today: Day) -> RetirementBenefits? {
        guard let q = plan.partnerPlan else { return nil }
        return RetirementBenefits(cppAt65: Double(q.cppAt65 ?? 0) / 100, estimate: nil, plan: q, today: today)
    }

    public func retirementBenefits(_ plan: RetirementPlan, today: Day) -> RetirementBenefits {
        let estimate = plan.cppAt65 == nil
            ? RetirementRules.cppEstimate(grossYearly: Double(yearlyGross ?? 0) / 100,
                                          stopWorking: lastDayOfWork.map { plan.age(on: $0) } ?? plan.retireAge,
                                          start: plan.cppStartAge, year: today.year, rules: plan.rules)
            : nil
        return RetirementBenefits(cppAt65: plan.cppAt65.map { Double($0) / 100 } ?? estimate!.at65, estimate: estimate, plan: plan, today: today)
    }

    /// The accounts drawn on in retirement, in the order they're used.
    public func drawdownOrder(_ plan: RetirementPlan, _ d: RetirementDrawdown) -> [Account] {
        // What the home sells for is savings too, once it's in an account other than the one withdrawals are paid into.
        var all = retirementAccounts(plan)
        if let a = homeSaleAccount(plan), !all.contains(where: { $0.id == a.id }) { all.append(a) }
        let pots = all.filter { $0.id != drawdownAccount(d)?.id && $0.registration?.isLockedIn != true }
        if let order = d.order {
            return order.compactMap { id in pots.first { $0.id == id } } + pots.filter { !order.contains($0.id) }
        }
        func rank(_ a: Account) -> Int { a.registration == nil ? 0 : a.taxedWithdrawals ? 1 : 2 }
        return pots.sorted { (rank($0), -$0.balance) < (rank($1), -$1.balance) }
    }

    /// Where the money from selling the home goes: the account chosen, or else the first non-registered account saved
    /// for retirement (so withdrawals draw on it), or else the account withdrawals are paid into.
    public func homeSaleAccount(_ plan: RetirementPlan) -> Account? {
        guard let hs = plan.homeSale else { return nil }
        if let id = hs.intoAccountID, let a = account(id) { return a }
        // An automatic plan: where extra goes, or else the everyday account (and from there by the plan's own rules).
        if plan.isAutomatic { return extraAccount(plan) ?? everydayAccount(plan) }
        let into = plan.drawdown.flatMap { drawdownAccount($0) }
        return retirementAccounts(plan).first { $0.registration == nil && $0.id != into?.id }
            ?? into ?? accounts.first { $0.kind == .chequing }
    }

    public func drawdownAccount(_ d: RetirementDrawdown) -> Account? {
        d.intoAccountID.flatMap(account) ?? accounts.first { $0.kind == .chequing }
    }

    /// How far the forecast has to run for a plan: to the birthday after the age you plan to.
    public func retirementProjectionMonths(_ plan: RetirementPlan, today: Day) -> Int {
        let end = plan.birthday(plan.lifeExpectancy + 1)
        return max(12, (end.year - today.year) * 12 + (end.month - today.month) + 1)
    }

    /// Gross pay a year now, from the salary on Pay.
    public var yearlyGross: Cents? {
        guard let p = payroll, !p.salary.isEmpty else { return nil }
        let g = p.gross(on: Day.today())
        return g > 0 ? g * Cents(p.periodsPerYear) : nil
    }

    /// Take-home pay a year: the middle of the last six statements' net, so a bonus or a short pay doesn't skew it.
    public var yearlyTakeHome: Cents? {
        guard let p = payroll else { return nil }
        let nets = p.statements.sorted { $0.payDate < $1.payDate }.suffix(6).map(\.net).sorted()
        guard !nets.isEmpty else { return nil }
        return nets[nets.count / 2] * Cents(p.periodsPerYear)
    }

    /// Group RRSPs fed through payroll that nothing scheduled goes into in the next year.
    public func payrollContributionGaps(_ accounts: [Account], projection p: Projection, today: Day) -> [PayrollContributionGap] {
        guard let pay = payroll, pay.rrspAccountID == nil, let link = wealthsimple else { return [] }
        let yearOut = today.adding(days: 365)
        return accounts.compactMap { a in
            guard let ws = a.wealthsimpleID, link.throughPayroll.contains(ws) else { return nil }
            let fed = p.items.contains { it in
                guard it.date <= yearOut else { return false }
                if case .interest = it.source { return false }
                return it.toAccountID == a.id || (it.accountID == a.id && it.amount > 0 && it.toAccountID == nil)
            }
            guard !fed else { return nil }
            let per = Cents((Double(pay.gross(on: today)) * (pay.rrspRate + pay.employerRRSPRate)).rounded())
            guard per > 0 else { return nil }
            return PayrollContributionGap(accountID: a.id, name: a.name, perPay: per, payRuleID: pay.ruleID)
        }
    }

    /// Recurring items that put money into the account payroll contributions go to, each pay: once the job's
    /// contributions are in the forecast, these count them a second time.
    public func payrollContributionDuplicates() -> [RecurringRule] {
        let into = Set(jobs.compactMap(\.rrspAccountID)), pay = jobRuleIDs
        guard !into.isEmpty else { return [] }
        return rules.filter { $0.isActive && into.contains($0.accountID) && $0.direction == .income && !pay.contains($0.id) }
    }

    /// The retirement forecast in a scenario, read from `p`: the forecast for `plan` run to the end of it (see
    /// `retirementProjectionMonths`). Every year's income, withdrawals, tax and savings are what Cash flow and Long term
    /// show for those dates, in today's dollars.
    public func retirementForecast(_ plan: RetirementPlan, today: Day, projection p: Projection, scenario: RateScenario) -> RetirementForecast {
        let rules = plan.rules
        // Today's dollars, so this year's brackets and amounts.
        let taxTables = PayrollTables.year(today.year, settings.home)
        let infl = plan.inflation
        func factor(_ d: Day) -> Double { pow(1 + infl, max(0, Double(today.days(until: d)) / 365.25)) }
        /// Today's dollars on a day: what inflation will have done by then.
        func deflate(_ c: Cents, on d: Day) -> Cents { Cents((Double(c) / factor(d)).rounded()) }
        let age = plan.age(on: today)
        let retireDay = max(plan.retireDay, today)
        let potAccounts = retirementAccounts(plan)
        let potIDs = Set(potAccounts.map(\.id))
        var savingIDs = potIDs
        let automatic = plan.isAutomatic
        let scheduledMoves = plan.moves?.scheduled == true
        if automatic {
            for a in moveSources(plan) { savingIDs.insert(a.id) }
        } else if let d = plan.drawdown {
            for a in drawdownOrder(plan, d) { savingIDs.insert(a.id) }
        }
        // Accounts that income isn't counted as work income when it lands in them.
        let notIncome = automatic ? potIDs : savingIDs

        // A balance on a day, as forecast; past its end, grown at the account's rate.
        func balance(_ a: Account, _ d: Day) -> Double {
            let rate = a.rate(scenario) ?? 0
            let end = min(d, p.through)
            let b = Double(p.balance(a.id, on: end) ?? (end <= today ? a.balance : 0))
            return b * pow(1 + rate, max(0, Double(end.days(until: d)) / 365.25))
        }

        // Money in and out of them up to retiring, by recurring item; and withdrawals by recurring items after.
        var flowsByKey: [String: RetirementFlow] = [:]
        var after: [String: RetirementFlow] = [:]
        var goingIn: [UUID: Cents] = [:], takenOut: [UUID: Cents] = [:], growth: [UUID: Cents] = [:]
        for it in p.items where it.date >= today {
            let fromPot = potIDs.contains(it.accountID), toPot = it.toAccountID.map(potIDs.contains) ?? false
            guard fromPot || toPot, !(fromPot && toPot) else { continue }
            if case .interest = it.source {
                if it.date < retireDay { growth[it.accountID, default: 0] += it.amount }
                continue
            }
            // Of the plan's own items, only what it puts away before you've stopped working counts here.
            let away = it.id.hasPrefix("retire|away|")
            if case .retirement = it.source, !(away && toPot && it.date < retireDay) { continue }
            let potID = toPot ? it.toAccountID! : it.accountID
            let signed = toPot ? -it.amount : it.amount
            let key: String
            var ruleID: UUID? = nil
            if case .rule(let id) = it.source { key = id.uuidString; ruleID = id }
            else if away { key = RetirementFlow.extraID }
            else { key = it.name + potID.uuidString }
            let other = toPot ? it.accountID : it.toAccountID
            func merge(_ dict: inout [String: RetirementFlow]) {
                if var f = dict[key] {
                    f.count += 1; f.total += signed; f.last = max(f.last, it.date); f.first = min(f.first, it.date)
                    dict[key] = f
                } else {
                    dict[key] = RetirementFlow(id: key, ruleID: ruleID, name: it.name, accountID: potID, each: signed, count: 1,
                                               total: signed, first: it.date, last: it.date, otherAccountID: other)
                }
            }
            if it.date < retireDay {
                if signed > 0 { goingIn[potID, default: 0] += signed } else { takenOut[potID, default: 0] -= signed }
                merge(&flowsByKey)
            } else if signed < 0 {
                merge(&after)
            }
        }

        let pots: [RetirementPot] = potAccounts.map { a in
            let now = Cents(max(balance(a, today), 0))
            let nominal = Cents(max(balance(a, retireDay), 0).rounded())
            return RetirementPot(id: a.id, name: a.name, registration: a.registration, accountID: a.id, today: now,
                                 balanceDate: a.balanceDate, rate: a.rate(scenario) ?? 0, goingIn: goingIn[a.id] ?? 0,
                                 takenOut: takenOut[a.id] ?? 0, growth: growth[a.id] ?? 0,
                                 nominalAtRetirement: nominal, atRetirement: deflate(nominal, on: retireDay))
        }

        // Each year from the forecast's items, by your age on the day.
        let last = max(age, plan.lifeExpectancy)
        var years: [RetirementYear] = (age...last).map { RetirementYear(age: $0, year: plan.birthday($0).year) }
        // On each person's own return: yours, then your partner's.
        var taxable = [[Double]](repeating: [0, 0], count: years.count), pensionIncome = taxable, oasBy = taxable
        // Take-home pay with no job behind it: its tax is off already, so it only sets the bracket the rest falls in.
        var settledPay = taxable
        let takeHomeRules = takeHomePayIDs
        var pensionTaxed = Dictionary(plan.pensions.map { ($0.name, (taxed: $0.taxable, pension: $0.isPension)) }, uniquingKeysWith: { a, _ in a })
        for pen in plan.partner?.pensions ?? [] where pensionTaxed[plan.partnerItem(pen.name)] == nil {
            pensionTaxed[plan.partnerItem(pen.name)] = (pen.taxable, pen.isPension)
        }
        let ruleOwners = Dictionary(self.rules.map { ($0.id, $0.owner) }, uniquingKeysWith: { a, _ in a })
        let byID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var held: [String: Cents] = [:]
        for it in p.items where it.id.hasPrefix("retire|held|") { held[String(it.id.dropFirst("retire|held|".count))] = -it.amount }
        var sold: ProjectedItem?, proceeds: ProjectedItem?
        let jobRules = jobRuleIDs
        for it in p.items where it.date >= today {
            let i = plan.age(on: it.date) - age
            guard i >= 0, i < years.count else { continue }
            let real = deflate(it.amount, on: it.date)
            // Income taken out of an account goes on its owner's return.
            func fromAccount(_ gross: Cents, _ from: Account?, share taxed: Double) {
                let pension = from?.registration?.isPensionIncome == true && plan.age(of: from?.holder, on: it.date) >= 65
                for (who, share) in plan.returns(from?.holder) {
                    taxable[i][who] += Double(gross) * taxed * share
                    if pension { pensionIncome[i][who] += Double(gross) * share }
                }
            }
            let who = it.id.contains("|partner|") ? 1 : 0
            switch it.source {
            case .retirement:
                if it.id.hasPrefix("retire|draw|") {
                    let gross = deflate(-it.amount + (held[String(it.id.dropFirst("retire|draw|".count))] ?? 0), on: it.date)
                    years[i].savings += gross
                    years[i].taken[it.accountID, default: 0] += gross
                    let from = byID[it.accountID]
                    fromAccount(gross, from, share: from?.taxedShare ?? 0.25)
                } else if it.id.hasPrefix("retire|CPP|") {
                    years[i].cpp += real; taxable[i][who] += Double(real)
                } else if it.id.hasPrefix("retire|OAS|") {
                    years[i].oas += real; taxable[i][who] += Double(real); oasBy[i][who] += Double(real)
                } else if it.id.hasPrefix("retire|Rent|") {
                    years[i].rent -= real
                    years[i].spending -= real
                } else if it.id.hasPrefix("retire|Spend|") {
                    years[i].spending -= real
                } else if it.id.hasPrefix("retire|away|") {
                    years[i].putAway -= real
                } else if it.id.hasPrefix("retire|GIS|") || it.id.hasPrefix("retire|Supplement|") {
                    years[i].supplements += real
                } else if it.id.hasPrefix("retire|HomeSold|") {
                    sold = it
                } else if it.id.hasPrefix("retire|HomeSale|") {
                    proceeds = it
                } else if let kind = pensionTaxed[it.name], it.amount > 0 {
                    years[i].pensions += real
                    if kind.taxed { taxable[i][who] += Double(real) }
                    if kind.pension { pensionIncome[i][who] += Double(real) }
                }
            case .mortgagePayment, .mortgageExtra, .budget:
                years[i].spending -= real
            case .rule(let id):
                // Your own transfers between everyday money and savings, when nothing's moved by rule.
                if scheduledMoves, it.isTransfer, it.amount < 0, let to = it.toAccountID {
                    let fromSaved = savingIDs.contains(it.accountID), toSaved = savingIDs.contains(to)
                    if fromSaved && !toSaved && byID[to]?.kind.isCash == true {
                        let gross = deflate(-it.amount + (held[it.id] ?? 0), on: it.date)
                        years[i].savings += gross
                        years[i].taken[it.accountID, default: 0] += gross
                        let from = byID[it.accountID]
                        fromAccount(gross, from, share: from?.kind == .investment ? (from?.taxedShare ?? 0) : 0)
                    } else if toSaved && !fromSaved && byID[it.accountID]?.kind.isCash == true {
                        years[i].putAway -= real
                    }
                }
                // What goes out: expenses, and payments into a loan.
                if it.amount < 0, !it.isTransfer || it.toAccountID.flatMap({ byID[$0] })?.kind == .loan { years[i].spending -= real }
                guard it.amount > 0, !it.isTransfer, !notIncome.contains(it.accountID), !it.id.hasPrefix("payrollRRSP|") else { continue }
                var gross = it.amount
                if jobRules.contains(id), let lines = it.lines, !lines.isEmpty {
                    gross = lines.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
                }
                let g = deflate(gross, on: it.date)
                years[i].work += g
                for (who, share) in plan.returns(ruleOwners[id] ?? nil) {
                    if takeHomeRules.contains(id) { settledPay[i][who] += Double(g) * share } else { taxable[i][who] += Double(g) * share }
                }
            default:
                break
            }
        }
        // Over a year an automatic plan can both put money into the account extra goes to and take from it (a lumpy
        // month either way). What matters is the difference, so the year shows that.
        if automatic, let extra = extraAccount(plan)?.id {
            for i in years.indices {
                let both = min(years[i].taken[extra] ?? 0, years[i].putAway)
                guard both > 0 else { continue }
                years[i].taken[extra, default: 0] -= both
                years[i].savings -= both
                years[i].putAway -= both
            }
        }
        // What the withdrawal periods ask for each year, in today's dollars, to set against what was paid.
        if !automatic, let d = plan.drawdown {
            let periods = d.schedule
            var m = today.firstOfMonth
            let end = plan.birthday(last + 1)
            while m < end {
                let day = Day(m.year, m.month, min(d.day, Day.daysIn(m.year, m.month)))
                if day >= today, let period = periods.last(where: { $0.from <= day }), period.monthly > 0 {
                    let i = plan.age(on: day) - age
                    if i >= 0 && i < years.count {
                        let real = d.risesWithInflation ? Double(period.monthly) : Double(period.monthly) * factor(period.from) / factor(day)
                        years[i].planned += Cents(real.rounded())
                    }
                }
                m = m.adding(months: 1)
            }
        }
        let savingAccounts = accounts.filter { savingIDs.contains($0.id) }
        // Everyday accounts: where withdrawals, CPP, OAS and pay land and spending comes from.
        let cashAccounts = accounts.filter { [.chequing, .savings, .cash, .creditCard].contains($0.kind) && !savingIDs.contains($0.id) }
        func saved(_ d: Day) -> Double { savingAccounts.reduce(0.0) { $0 + max(balance($1, d), 0) } }
        func cash(_ d: Day) -> Double { cashAccounts.reduce(0.0) { $0 + balance($1, d) } }
        for i in years.indices {
            let d = i == 0 ? today : plan.birthday(years[i].age)
            years[i].balance = deflate(Cents(saved(d).rounded()), on: d)
            years[i].cash = deflate(Cents(cash(d).rounded()), on: d)
            // Each person's own return, with OAS paid back above the threshold (at most all of it), less what came off
            // pay already.
            let people = (plan.partner == nil ? [0] : [0, 1]).map { who -> RetirementRules.ReturnYear in
                let settled = settledPay[i][who] / 100
                return RetirementRules.ReturnYear(income: taxable[i][who] / 100 + settled, pension: pensionIncome[i][who] / 100,
                                                  oas: oasBy[i][who] / 100, settled: settled,
                                                  age: who == 0 ? years[i].age : plan.partner!.age(on: Day(years[i].year, 12, 31)))
            }
            let tax = RetirementRules.householdTax(people, split: plan.splitPension != false,
                                                   clawbackFrom: Double(rules.oasClawbackFrom) / 100, in: taxTables).tax
            years[i].tax = Money.cents(max(0, tax))
        }

        // A steady amount from savings on the day you retire to the age you plan to, at their own rates above inflation.
        let start = Double(pots.reduce(0) { $0 + $1.atRetirement })
        let rate = start > 0 ? pots.reduce(0.0) { $0 + Double($1.atRetirement) * $1.rate } / start : 0
        let rr = (1 + rate) / (1 + infl) - 1
        let n = Double(max(1, plan.lifeExpectancy - plan.age(on: retireDay) + 1))
        let yearly = rr == 0 ? start / n : start * rr / (1 - pow(1 + rr, -n)) / (1 + rr)
        let steady = Cents((yearly / 12 / 1_000).rounded()) * 1_000

        var sale: HomeSaleOutcome?
        if let sold, let hs = plan.homeSale {
            let price = -sold.amount, got = proceeds?.amount ?? 0
            let costs = Cents((Double(price) * hs.sellingCosts).rounded())
            sale = HomeSaleOutcome(date: sold.date, price: price, costs: costs, mortgageLeft: max(0, price - costs - got), proceeds: got,
                                   proceedsToday: deflate(got, on: sold.date), intoAccountID: proceeds?.accountID ?? hs.intoAccountID)
        }

        let benefits = retirementBenefits(plan, today: today)
        let takeHome = yearlyTakeHome
        let goal = plan.goal ?? Cents((Double(takeHome ?? 0) * rules.goalShare).rounded())
        let forecast = RetirementForecast(plan: plan, scenario: scenario, currentAge: age, pots: pots,
                                  flows: flowsByKey.values.sorted { ($0.accountID.uuidString, $0.first) < ($1.accountID.uuidString, $1.first) },
                                  replacedAfter: after.values.sorted { $0.first < $1.first },
                                  payrollGaps: payrollContributionGaps(potAccounts, projection: p, today: today),
                                  years: years, goal: goal, takeHome: takeHome, cppAt65: Money.cents(benefits.cppAt65),
                                  cppEstimate: benefits.estimate, steadyMonthly: steady, workEnds: workEnds(today: today),
                                  homeSale: sale, accountsEmpty: automatic ? nil : p.shortfalls.first)

        // When the money's gone, month by month: everyday accounts overdrawn by more than savings hold.
        var out = forecast
        out.cashAccounts = cashAccounts.filter { $0.kind != .creditCard }.map(\.name)
        if automatic {
            // An automatic plan has one way to fail: the everyday account overdrawn with nothing left to top it up from.
            out.takeover = p.takeover
            out.everyday = everydayAccount(plan)?.name
            let end = plan.birthday(last + 1)
            out.runsOut = p.shortfalls.first { $0 < end }
            if let first = out.runsOut {
                // Back once three months go by without a short day (the home's sold, or a pension's started). A few
                // good days after money lands, with the next bill sinking it again, isn't back.
                let stop = min(end, p.through)
                var last = first
                for day in p.shortfalls.sorted() where day > last && day < stop {
                    if last.days(until: day) > 90 { break }
                    last = day
                }
                if last.adding(days: 90) < stop { out.backAt = plan.age(on: last.adding(days: 1)) }
            }
            return out
        }
        var m = today.firstOfMonth.adding(months: 1)
        let stop = min(plan.birthday(last + 1), p.through)
        while m <= stop {
            let c = cash(m)
            if c < 0 {
                let s = saved(m)
                if s + c < 0 { out.runsOut = m; break }
                if out.cashBelowZero == nil && m >= retireDay { out.cashBelowZero = m }
            }
            m = m.adding(months: 1)
        }
        // The longest stretch (three years or more) of everyday accounts growing while withdrawals are paid into them.
        var best: CashBuildUp?, from: Int?
        func close(_ end: Int) {
            guard let f = from else { return }
            from = nil
            let n = end - f
            guard n >= 3, n > (best.map { $0.toAge - $0.fromAge } ?? 0) else { return }
            best = CashBuildUp(fromAge: years[f].age, toAge: years[end].age,
                               perYear: (years[end].cash - years[f].cash) / Cents(n), reaches: years[end].cash)
        }
        for i in years.indices.dropLast() {
            let y = years[i], change = years[i + 1].cash - y.cash
            if y.age >= plan.retireAge && y.savings > 0 && y.cash >= 0 && change > max(100_000, y.savings / 20) {
                if from == nil { from = i }
            } else {
                close(i)
            }
        }
        close(years.count - 1)
        out.buildUp = best
        return out
    }
}
