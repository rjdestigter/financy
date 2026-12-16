import Foundation

public enum Compounding: String, Codable, CaseIterable, Sendable {
    case semiAnnual, monthly, daily
    public var label: String {
        switch self {
        case .semiAnnual: "Semi-annual (Canadian fixed)"
        case .monthly: "Monthly (variable)"
        case .daily: "Daily"
        }
    }
}

/// A regular payment amount and the date it took effect.
public struct PaymentChange: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var from: Day
    /// Full amount leaving the bank account, including property tax.
    public var amount: Cents
    /// The part of the payment that goes to the property tax account.
    public var taxPortion: Cents
    public var note: String

    public init(id: UUID = UUID(), from: Day, amount: Cents, taxPortion: Cents, note: String = "") {
        self.id = id; self.from = from; self.amount = amount; self.taxPortion = taxPortion; self.note = note
    }
}

/// A recurring (or one-off) extra payment straight to principal.
public struct ExtraPaymentPlan: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var amount: AmountRule
    public var schedule: Schedule
    public var enabled: Bool
    /// Lowercased description text that identifies this payment in imports.
    public var matchText: [String]

    public init(id: UUID = UUID(), name: String, amount: AmountRule, schedule: Schedule, enabled: Bool = true,
                matchText: [String] = []) {
        self.id = id; self.name = name; self.amount = amount; self.schedule = schedule
        self.enabled = enabled; self.matchText = matchText
    }
}

/// The interest owed on a mortgage balance's day as the forecast before it had it, kept with the balance and day it was
/// worked out for: near payoff the balance alone can't say which extra payments settled the interest.
public struct BalanceInterest: Codable, Hashable, Sendable {
    /// Cents of interest built up since the last regular payment and not yet paid.
    public var owed: Double
    public var balance: Cents
    public var day: Day

    public init(owed: Double, balance: Cents, day: Day) { self.owed = owed; self.balance = balance; self.day = day }

    /// Below this many cents apart, a figure worked out is the one the balance alone gives, so it isn't kept.
    public static let sameAsGuess = 0.000_001
}

public struct MortgageConfig: Codable, Hashable, Sendable {
    public var accountID: UUID
    public var payFromAccountID: UUID
    /// Stable id so imported payments can be matched to the regular payment.
    public var paymentRuleID: UUID
    /// Amount owed (positive) after the payment on `balanceDate`.
    public var balance: Cents
    public var balanceDate: Day
    /// The day that balance was known, when it was given as of a later day than the payment it's held after.
    public var balanceKnown: Day?
    /// The interest owed on `balanceDate`, when the balance alone would give the wrong figure; ignored once the balance
    /// or its day no longer match.
    public var balanceInterest: BalanceInterest?
    public var annualRate: Double
    public var compounding: Compounding
    public var daysPerYear: Int
    public var payments: [PaymentChange]
    public var paymentSchedule: Schedule
    public var originalAmount: Cents
    public var termName: String
    public var termStart: Day?
    public var renewalDate: Day?
    public var prepaymentLimitPerYear: Cents?
    public var extras: [ExtraPaymentPlan]
    public var paymentMatchText: [String]

    public init(accountID: UUID, payFromAccountID: UUID, paymentRuleID: UUID = UUID(), balance: Cents, balanceDate: Day,
                annualRate: Double, compounding: Compounding = .semiAnnual, daysPerYear: Int = 365,
                payments: [PaymentChange], paymentSchedule: Schedule, originalAmount: Cents, termName: String,
                termStart: Day?, renewalDate: Day?, prepaymentLimitPerYear: Cents? = nil,
                extras: [ExtraPaymentPlan] = [], paymentMatchText: [String] = [], balanceKnown: Day? = nil,
                balanceInterest: BalanceInterest? = nil) {
        self.accountID = accountID; self.payFromAccountID = payFromAccountID; self.paymentRuleID = paymentRuleID
        self.balance = balance; self.balanceDate = balanceDate; self.annualRate = annualRate
        self.compounding = compounding; self.daysPerYear = daysPerYear; self.payments = payments
        self.paymentSchedule = paymentSchedule; self.originalAmount = originalAmount; self.termName = termName
        self.termStart = termStart; self.renewalDate = renewalDate
        self.prepaymentLimitPerYear = prepaymentLimitPerYear; self.extras = extras; self.paymentMatchText = paymentMatchText
        self.balanceKnown = balanceKnown; self.balanceInterest = balanceInterest
    }

    /// Interest rate per day. Canadian fixed mortgages compound semi-annually,
    /// so the daily rate is (1 + r/2)^(1/(days/2)) − 1.
    public var dailyRate: Double {
        let r = annualRate, n = Double(daysPerYear)
        switch compounding {
        case .semiAnnual: return pow(1 + r / 2, 2 / n) - 1
        case .monthly: return pow(1 + r / 12, 12 / n) - 1
        case .daily: return r / n
        }
    }

    public var effectiveAnnualRate: Double { pow(1 + dailyRate, Double(daysPerYear)) - 1 }

    /// The interest owed on `balanceDate` since the last regular payment, in cents: `balanceInterest` when it's for this
    /// balance and day, else worked out on the balance and the extra payments since. None before the first regular payment.
    public func interestOwedAtBalance(calendar: BusinessCalendar) -> Double {
        let b = balanceDate
        let paid = paymentSchedule.occurrences(from: b.adding(months: -Self.nextPaymentMonths), through: b, calendar: calendar)
        guard let r = paid.map(\.actual).max(), r < b else { return 0 }
        let since = extras.filter(\.enabled).flatMap { p in
            p.schedule.occurrences(from: r.adding(days: 1), through: b, calendar: calendar)
                .map { (day: $0.actual, amount: Double(p.amount.amount(on: $0.nominal))) }
        }.sorted { $0.day < $1.day }
        func owed(from s: Day, _ extras: ArraySlice<(day: Day, amount: Double)>) -> Double {
            Double(balance) * Double(s.days(until: b)) + extras.reduce(0) { $0 + $1.amount * Double(s.days(until: $1.day)) }
        }
        // A fact about that day: an extra switched off or a new rate since doesn't change it.
        if let kept = balanceInterest, kept.balance == balance, kept.day == b, kept.owed.isFinite, kept.owed >= 0 { return kept.owed }
        // An extra that paid off what was owed settled the interest up to it, as `project` has it: the last one that
        // could have is where the interest starts. What it took is i = rate × (owed before it × days + earlier extras).
        // Near payoff the balance alone can't always tell which extras did that, as with two in one period.
        for i in since.indices.reversed() {
            let e = since[i], after = Double(balance) + since[(i + 1)...].reduce(0) { $0 + $1.amount }
            let days = Double(r.days(until: e.day))
            let earlier = since[..<i].reduce(0) { $0 + $1.amount * Double(r.days(until: $1.day)) }
            let took = dailyRate * ((after + e.amount) * days + earlier) / (1 + dailyRate * days)
            if took <= e.amount, after <= took.rounded() { return dailyRate * owed(from: e.day, since[(i + 1)...]) }
        }
        return dailyRate * owed(from: r, since[...])
    }

    public func payment(on d: Day) -> PaymentChange? {
        payments.sorted { $0.from < $1.from }.last { $0.from <= d } ?? payments.first
    }
    public var currentPayment: PaymentChange? { payments.max { $0.from < $1.from } }
}

public struct MortgageRow: Hashable, Sendable {
    public enum Kind: Sendable {
        case regular, extra
        /// Same-day order in the schedule: the regular payment first.
        var order: Int { self == .regular ? 0 : 1 }
    }
    public var date: Day
    /// The date it was due, before any weekend or holiday move: with `turn`, which scheduled payment this is.
    public var nominal: Day
    public var kind: Kind
    /// Amount leaving the bank account.
    public var payment: Cents
    public var interest: Cents
    public var tax: Cents
    public var principal: Cents
    public var balance: Cents
    /// Cents of interest built up and not yet paid, after this row.
    public var interestOwed: Double
    public var planName: String?
    public var movedReason: String?
    /// The extra payment plan an extra row is for: names can repeat.
    public var planID: UUID? = nil
}

public struct MortgageProjection: Sendable {
    public var rows: [MortgageRow]
    public var payoffDate: Day?
    public var totalInterest: Cents
    public var extrasByYear: [Int: Cents]
    /// Balance at the end of each month, keyed by first-of-month.
    public var monthEndBalances: [(month: Day, balance: Cents)]

    /// What leaves the bank for the regular payment `o`: the scheduled amount until it's paid off, its own row in the
    /// schedule on the payoff day, and nil once there's no regular payment to make.
    public func regularPayment(for o: Occurrence, scheduled: Cents) -> Cents? {
        guard let payoffDate, o.actual >= payoffDate else { return scheduled }
        guard o.actual == payoffDate else { return nil }
        return rows.filter { $0.kind == .regular && $0.nominal == o.nominal }.dropFirst(o.turn - 1).first?.payment
    }

    /// What leaves the bank for `plan`'s extra payment `o`: its planned amount until it's paid off, its own row in the
    /// schedule on the payoff day, and nil once there's nothing left to pay.
    public func extraPayment(_ plan: ExtraPaymentPlan, for o: Occurrence) -> Cents? {
        guard let payoffDate, o.actual >= payoffDate else { return plan.amount.amount(on: o.nominal) }
        guard o.actual == payoffDate else { return nil }
        return rows.first { $0.date == o.actual && $0.kind == .extra && $0.planName == plan.name }?.payment
    }
}

public enum MortgageEngine {
    /// How many years a schedule runs before it stops, paid off or not.
    public static let forecastYears = 30

    /// Projects the mortgage forward from its last known balance.
    /// Interest accrues daily on the outstanding balance and is charged on each regular payment date, and in an extra
    /// payment that pays it off, which is how a Canadian lender's numbers work out. A regular payment goes before an
    /// extra one on the same day, so the payoff day's interest and property tax are paid.
    public static func project(_ m: MortgageConfig, calendar: BusinessCalendar, includeExtras: Bool = true,
                               maxYears: Int = forecastYears) -> MortgageProjection {
        let start = m.balanceDate.adding(days: 1)
        let end = start.adding(months: maxYears * 12)
        let rate = m.dailyRate

        struct Event {
            var day, nominal: Day; var kind: MortgageRow.Kind; var amount: Cents; var name: String?; var moved: String?
            var plan: UUID? = nil
        }
        var events: [Event] = []
        for o in m.paymentSchedule.occurrences(from: start, through: end, calendar: calendar) {
            events.append(Event(day: o.actual, nominal: o.nominal, kind: .regular, amount: m.payment(on: o.actual)?.amount ?? 0, name: nil,
                                moved: o.movedReason))
        }
        if includeExtras {
            for p in m.extras where p.enabled {
                for o in p.schedule.occurrences(from: start, through: end, calendar: calendar) {
                    events.append(Event(day: o.actual, nominal: o.nominal, kind: .extra, amount: p.amount.amount(on: o.nominal),
                                        name: p.name, moved: o.movedReason, plan: p.id))
                }
            }
        }
        events.sort { ($0.day, $0.kind.order) < ($1.day, $1.kind.order) }

        var bal = Double(m.balance)            // cents, as Double for accrual
        var accrued = m.interestOwedAtBalance(calendar: calendar)
        var last = m.balanceDate
        var rows: [MortgageRow] = []
        var totalInterest = 0
        var extrasByYear: [Int: Cents] = [:]
        var payoff: Day?

        for e in events {
            guard bal > 0.5 else { break }
            accrued += bal * rate * Double(last.days(until: e.day))
            last = e.day
            if e.kind == .extra {
                let owed = Int(bal.rounded())
                // Paying it off settles the interest built up since the last regular payment.
                let paysOff = e.amount >= owed
                let charged = paysOff ? Int(accrued.rounded()) : 0
                let interest = paysOff ? min(charged, e.amount) : 0
                if paysOff { accrued = interest == charged ? 0 : accrued - Double(interest) }
                let principal = min(e.amount - interest, owed)
                bal -= Double(principal)
                totalInterest += interest
                extrasByYear[e.day.year, default: 0] += principal
                rows.append(MortgageRow(date: e.day, nominal: e.nominal, kind: .extra, payment: principal + interest,
                                        interest: interest, tax: 0, principal: principal, balance: Int(bal.rounded()),
                                        interestOwed: accrued, planName: e.name, movedReason: e.moved, planID: e.plan))
            } else {
                let interest = Int(accrued.rounded())
                accrued = 0
                let tax = m.payment(on: e.day)?.taxPortion ?? 0
                var principal = e.amount - tax - interest
                var payment = e.amount
                if Double(principal) >= bal {
                    principal = Int(bal.rounded())
                    payment = principal + interest + tax
                }
                bal -= Double(principal)
                totalInterest += interest
                rows.append(MortgageRow(date: e.day, nominal: e.nominal, kind: .regular, payment: payment, interest: interest, tax: tax,
                                        principal: principal, balance: Int(bal.rounded()), interestOwed: 0, planName: nil,
                                        movedReason: e.moved))
            }
            if bal <= 0.5 { payoff = e.day; bal = 0 }
        }

        var monthEnds: [(Day, Cents)] = [(m.balanceDate.firstOfMonth, m.balance)]
        var idx = 0
        var cur = m.balance
        var month = m.balanceDate.firstOfMonth.adding(months: 1)
        let lastMonth = (payoff ?? rows.last?.date ?? m.balanceDate).firstOfMonth.adding(months: 1)
        while month <= lastMonth {
            while idx < rows.count && rows[idx].date < month { cur = rows[idx].balance; idx += 1 }
            monthEnds.append((month, cur))
            month = month.adding(months: 1)
        }
        return MortgageProjection(rows: rows, payoffDate: payoff, totalInterest: totalInterest,
                                  extrasByYear: extrasByYear, monthEndBalances: monthEnds)
    }

    /// What's owed on `day`, on or after the balance's day, as the forecast has it: the balance after that day's payments
    /// and the interest built up since it was last charged, in cents.
    public static func owed(_ m: MortgageConfig, on day: Day, calendar: BusinessCalendar) -> (balance: Cents, interest: Double) {
        let atBalance = (balance: m.balance, interest: m.interestOwedAtBalance(calendar: calendar))
        guard day > m.balanceDate else { return atBalance }
        let rows = project(m, calendar: calendar, maxYears: day.year - m.balanceDate.year + 1).rows
        let last = rows.last { $0.date <= day }
        let (balance, interest, from) = last.map { ($0.balance, $0.interestOwed, $0.date) }
            ?? (atBalance.balance, atBalance.interest, m.balanceDate)
        return (balance, interest + Double(balance) * m.dailyRate * Double(from.days(until: day)))
    }

    /// Interest the bank actually charged on each regular payment, worked out from consecutive
    /// bank balances: payment − tax − drop in balance. A payment with another regular payment due between it and the
    /// balance before it (a gap in the statement) gets no figure: that drop covers more than one payment.
    public static func bankInterest(transactions: [Transaction], config m: MortgageConfig,
                                    calendar: BusinessCalendar? = nil) -> [Day: Cents] {
        let txs = transactions.filter { $0.accountID == m.accountID && $0.bankBalance != nil }
        // Bank balances are negative (owed). Order within a day: larger owed first.
        let ordered = txs.sorted { $0.date != $1.date ? $0.date < $1.date : abs($0.bankBalance!) > abs($1.bankBalance!) }
        guard let first = ordered.first?.date, let last = ordered.last?.date else { return [:] }
        let cal = calendar ?? BusinessCalendar(years: (first.year - 1)...(last.year + 1))
        let due = m.paymentSchedule.occurrences(from: first, through: last, calendar: cal).map(\.actual)
        // A statement row that took over a transfer typed in keeps only its pair: what it was for is on the side sent.
        let sent = Dictionary(transactions.filter { $0.accountID == m.payFromAccountID }.compactMap { t in t.pairID.map { ($0, t) } },
                              uniquingKeysWith: { a, _ in a })
        func isExtra(_ t: Transaction) -> Bool { m.isExtraPayment(t, from: t.pairID.flatMap { sent[$0] }) }
        var out: [Day: Cents] = [:]
        for (i, t) in ordered.enumerated() where i > 0 && !isExtra(t) {
            // Before the schedule starts, nothing says which payments were due: no figure.
            let prev = ordered[i - 1].date
            if prev < m.paymentSchedule.start { continue }
            // A payment can go through a few days off its due date, so only one due well inside the two counts.
            // An extra payment before it isn't a regular one paid off its date, so then any due after it counts.
            let from = isExtra(ordered[i - 1]) ? prev : prev.adding(days: 3)
            if due.contains(where: { $0 > from && $0 < t.date.adding(days: -3) }) { continue }
            let before = abs(ordered[i - 1].bankBalance!), after = abs(t.bankBalance!)
            let principal = before - after
            let tax = m.payment(on: t.date)?.taxPortion ?? 0
            out[t.date] = t.amount - tax - principal
        }
        return out
    }
}

extension MortgageConfig {
    /// An extra payment into the mortgage: by its payee, or by the plan it, or the side it was sent from, was paid
    /// for. A plan deleted since counts too: any it was paid for but the regular payment's.
    func isExtraPayment(_ t: Transaction, from sent: Transaction? = nil) -> Bool {
        if t.payee.lowercased().contains("principal payment") { return true }
        return [t, sent].contains { s in
            guard let s, let plan = s.ruleID else { return false }
            return extras.contains { $0.id == plan } || (s.fulfills != nil && plan != paymentRuleID)
        }
    }
}

// MARK: - Splitting a payment into interest, principal and property tax

/// What a regular mortgage payment was made of.
public struct MortgageSplit: Hashable, Sendable {
    public var interest: Cents
    public var tax: Cents
    public var principal: Cents
    public var total: Cents { interest + tax + principal }
}

/// Works out the interest, principal and property tax in regular payments, the best way the data allows:
/// 1. the bank's own numbers, from the mortgage account's balance before and after the payment (exact);
/// 2. for payments after the last known balance, the schedule on the Mortgage screen;
/// 3. for earlier ones, worked back from the last known balance, or from a recorded payment that paid it off.
public struct MortgageSplitter: Sendable {
    let m: MortgageConfig
    let cal: BusinessCalendar
    let bank: [Day: Cents]
    /// What each recorded extra payment took from the account it's paid from, and when, by plan and due date: one
    /// entry for each time it went through, so one paid in parts lowers what's owed from each part's day.
    let paidExtras: [ExtraDue: [Paid]]
    /// Each recorded regular payment: when it was due, and what it took and when.
    let paidRegular: [(nominal: Day, paid: Paid)]
    let projection: MortgageProjection
    var rows: [MortgageRow] { projection.rows }

    struct ExtraDue: Hashable { let plan: UUID; let nominal: Day }
    struct Paid: Sendable { var amount: Cents; var date: Day }
    /// An extra payment in the months worked back: when it's due and its planned amount, and what it took if recorded.
    struct Extra { var day: Day; var amount: Cents; var paid: Paid? }

    public init(_ m: MortgageConfig, transactions: [Transaction], calendar: BusinessCalendar, through: Day? = nil) {
        self.m = m; cal = calendar
        bank = MortgageEngine.bankInterest(transactions: transactions, config: m, calendar: calendar)
        let plans = Set(m.extras.map(\.id))
        // A plan deleted since still went through: what was paid into the mortgage for it counts.
        let intoMortgage = Set(transactions.filter { $0.accountID == m.accountID }.compactMap(\.pairID))
        var paid: [ExtraDue: [Paid]] = [:]
        for t in transactions where t.accountID == m.payFromAccountID {
            guard let s = t.settlement, s.key != m.paymentRuleID,
                  plans.contains(s.key) || t.pairID.map(intoMortgage.contains) == true else { continue }
            paid[ExtraDue(plan: s.key, nominal: s.nominal), default: []].append(Paid(amount: -t.amount, date: t.date))
        }
        paidExtras = paid
        paidRegular = transactions.compactMap { t in
            guard t.accountID == m.payFromAccountID, let s = t.settlement, s.key == m.paymentRuleID, t.amount < 0 else { return nil }
            return (s.nominal, Paid(amount: -t.amount, date: t.date))
        }
        let years = max(1, m.balanceDate.year.distance(to: (through ?? m.balanceDate).year) + 1)
        projection = MortgageEngine.project(m, calendar: calendar, maxYears: min(years, 30))
    }

    /// The schedule's regular payment due on `nominal`: the second of two with `turn` 2.
    func row(due nominal: Day, turn: Int) -> MortgageRow? {
        rows.filter { $0.kind == .regular && $0.nominal == nominal }.dropFirst(turn - 1).first
    }

    /// The scheduled date (after weekend shifts) of the payment due on `nominal`.
    func actual(_ nominal: Day) -> Day {
        m.paymentSchedule.occurrences(from: nominal.adding(days: -7), through: nominal.adding(days: 7), calendar: cal)
            .first { $0.nominal == nominal }?.actual ?? nominal
    }

    /// The payment due on `nominal`, of `amount` (what actually went through), paid on `paid`. With two due that date,
    /// `turn` says which: the interest since the payment before is all in the first. Nil when nothing says what was owed:
    /// before an unrecorded payment that paid it off.
    public func split(nominal: Day, turn: Int = 1, amount: Cents, paid: Day? = nil) -> MortgageSplit? {
        let day = actual(nominal)
        let tax = min(max(m.payment(on: day)?.taxPortion ?? 0, 0), amount)
        func make(_ i: Cents) -> MortgageSplit {
            let interest = max(0, min(i, amount - tax))
            return MortgageSplit(interest: interest, tax: tax, principal: amount - tax - interest)
        }
        let dueThatDate = m.paymentSchedule.payments(on: nominal, calendar: cal)
        // 1. The bank's numbers, on the day it went through (or within a few days of it). There's one for a day, so it
        //    can't say what each of two payments was made of.
        for d in dueThatDate < 2 ? [paid ?? day, day] : [] {
            for off in [0, -1, 1, -2, 2, -3, 3] { if let i = bank[d.adding(days: off)] { return make(i) } }
        }
        // 2. Still to come after the last known balance, and not recorded by then: the schedule.
        let recordedBy = paidRegular.filter { $0.nominal == nominal }.dropFirst(turn - 1).first.map { $0.paid.date <= m.balanceDate }
        if day > m.balanceDate, recordedBy != true {
            if let r = row(due: nominal, turn: turn) { return make(r.interest) }
            return make(0)
        }
        // 3. Before it: work back from the balance, a month at a time. Interest is charged on each payment for the
        //    days since the one before, on what was owed each day; an extra payment in between lowers it from then on.
        //    With X owed after the month's last extra: X = after + payment − tax − interest, and
        //    interest = rate × (X × days + Σ extra × days from the month's start to it).
        let rate = m.dailyRate
        // Each payment by the day it's paid, its date due and its turn of that date: the recordings for one date in the
        // order they were made, as their splits are asked for. One recorded by the balance date is on the day it went
        // through, at what it took, after those recorded before it that day; the rest are on the schedule.
        var turns: [Day: Int] = [:]
        let byDue = Dictionary(grouping: paidRegular.indices, by: { paidRegular[$0].nominal })
        let placed = m.paymentSchedule.occurrences(from: day.adding(months: -2), through: m.balanceDate.adding(months: 1), calendar: cal)
            .sorted { ($0.actual, $0.nominal) < ($1.actual, $1.nominal) }
            .map { o -> (day: Day, scheduled: Day, nominal: Day, turn: Int, recorded: Int, paid: Paid?) in
                let turn = turns[o.nominal, default: 0] + 1
                turns[o.nominal] = turn
                let k = (byDue[o.nominal] ?? []).dropFirst(turn - 1).first.flatMap { paidRegular[$0].paid.date <= m.balanceDate ? $0 : nil }
                let by = k.map { paidRegular[$0].paid }
                return (by?.date ?? o.actual, o.actual, o.nominal, turn, k ?? paidRegular.count, by)
            }
            .filter { $0.day <= m.balanceDate }
            .sorted { ($0.day, $0.recorded, $0.nominal, $0.turn) < ($1.day, $1.recorded, $1.nominal, $1.turn) }
        let regular = placed.map(\.day)
        func index(due nominal: Day, turn: Int) -> Int? {
            placed.firstIndex { $0.nominal == nominal && $0.turn == turn } ?? placed.lastIndex { $0.nominal == nominal }
        }
        guard var i = regular.indices.last, let mine = index(due: nominal, turn: turn) else { return make(0) }
        // Each extra payment as it went through by the balance date when recorded (one due later too), as planned if
        // not (or only after). A plan switched off only stops the planned ones: what was recorded went through.
        var extras: [Extra] = []
        for p in m.extras {
            var seen: Set<Day> = []
            for o in p.schedule.occurrences(from: day.adding(months: -2), through: m.balanceDate.adding(months: 1), calendar: cal) {
                let parts = (paidExtras[ExtraDue(plan: p.id, nominal: o.nominal)] ?? []).filter { $0.date <= m.balanceDate }
                if parts.isEmpty {
                    if p.enabled, o.actual <= m.balanceDate {
                        extras.append(Extra(day: o.actual, amount: p.amount.amount(on: o.nominal), paid: nil))
                    }
                } else if seen.insert(o.nominal).inserted {
                    // Two due the same date share what was recorded for it: counted once.
                    extras += parts.map { Extra(day: $0.date, amount: $0.amount, paid: $0) }
                }
            }
        }
        // Recorded for a plan deleted since: each part as it went through by the balance date.
        let plans = Set(m.extras.map(\.id)), window = day.adding(months: -2)...m.balanceDate.adding(months: 1)
        for (due, parts) in paidExtras where !plans.contains(due.plan) && window.contains(due.nominal) {
            extras += parts.filter { $0.date <= m.balanceDate }.map { Extra(day: $0.date, amount: $0.amount, paid: $0) }
        }
        // An extra payment on a regular payment's day counts in the month that payment ends: same-day order doesn't
        // change the interest.
        func extrasIn(after a: Day, through b: Day) -> [Extra] { extras.filter { $0.day > a && $0.day <= b } }
        func total(_ ex: [Extra]) -> Double { Double(ex.reduce(0) { $0 + $1.amount }) }
        var after = Double(m.balance) + total(extrasIn(after: regular[i], through: m.balanceDate))
        var took = Dictionary(uniqueKeysWithValues: placed.indices.compactMap { k in placed[k].paid.map { (k, $0.amount) } })
        if m.balance == 0, extras.contains(where: { $0.day >= regular[mine] }) {
            // Nothing owed after an extra payment that paid it off says nothing of what was owed before: start from what
            // the latest recorded one took, on the day it went through, the interest since the last regular payment in it.
            let paidExtra = extras.indices.filter { extras[$0].paid.map { $0.date >= regular[mine] } ?? false }
            guard let off = paidExtra.max(by: { extras[$0].paid!.date < extras[$1].paid!.date }), let paid = extras[off].paid,
                  let last = regular.lastIndex(where: { $0 <= paid.date }), last >= mine else { return nil }
            extras.remove(at: off)
            // Others between the last regular payment and it, that day's too, lowered what it paid off.
            let between = extrasIn(after: regular[last], through: paid.date)
            let weighted = between.reduce(0.0) { $0 + Double($1.amount) * Double($1.day.days(until: paid.date)) }
            after = (Double(paid.amount) + total(between) + rate * weighted) / (1 + rate * Double(regular[last].days(until: paid.date)))
            extras.removeAll { $0.day > regular[last] }
            i = last
        } else if m.balance == 0 {
            // Paid off by a regular payment: the payments due after it never went through. Start from nothing owed after
            // the last one recorded by the balance date, at what it took (the last is often smaller). Property tax
            // paid on its own after the payoff pays nothing off. Of two due one date, the recordings say which it was.
            let paidOff = paidRegular.indices.filter { k in
                let r = paidRegular[k]
                return r.paid.date <= m.balanceDate && r.paid.amount > m.payment(on: actual(r.nominal))?.taxPortion ?? 0
            }
            // The last of those on its day: two recorded one day are in the order they were recorded.
            let latest = paidOff.map { paidRegular[$0].paid.date }.max()
            guard let payoff = paidOff.last(where: { paidRegular[$0].paid.date == latest }) else { return nil }
            let paidDue = paidRegular[payoff].nominal
            guard let last = index(due: paidDue, turn: paidRegular[...payoff].filter { $0.nominal == paidDue }.count),
                  last >= mine else { return nil }
            after = 0
            i = last
            took[last] = paidRegular[payoff].paid.amount
        }
        while i >= 0 {
            let d = regular[i], start = i > 0 ? regular[i - 1] : d.adding(months: -1)
            let ex = extrasIn(after: start, through: d)
            // What's due is by the schedule's date, whenever it went through.
            let this = i == mine, scheduled = m.payment(on: placed[i].scheduled)
            let pay = Double(took[i] ?? (this ? amount : scheduled?.amount ?? 0))
            let t = Double(this ? tax : min(max(scheduled?.taxPortion ?? 0, 0), Int(pay)))
            let days = Double(start.days(until: d))
            let weighted = ex.reduce(0.0) { $0 + Double($1.amount) * Double(start.days(until: $1.day)) }
            let x = (after + pay - t - rate * weighted) / (1 + rate * days)
            let interest = rate * (x * days + weighted)
            if this { return make(Int(interest.rounded())) }
            after = x + total(ex)
            i -= 1
        }
        return make(0)
    }
}

extension AppData {
    /// The categories a mortgage payment is split into: interest, principal, property tax.
    public var mortgageSplitCategories: (interest: UUID?, principal: UUID?, tax: UUID?) {
        (categoryID(role: .mortgageInterest), categoryID(role: .mortgagePrincipal), categoryID(role: .propertyTax))
    }

    /// A payment's split as lines, each under its category.
    public func mortgageLines(_ s: MortgageSplit) -> [LineItem] {
        let c = mortgageSplitCategories
        var out = [LineItem(name: "Interest", amount: s.interest, categoryID: c.interest),
                   LineItem(name: "Principal", amount: s.principal, categoryID: c.principal)]
        if s.tax != 0 { out.append(LineItem(name: "Property tax", amount: s.tax, categoryID: c.tax)) }
        return out.filter { $0.amount != 0 }
    }

    /// Lines the app made by splitting a mortgage payment (rather than lines you wrote yourself).
    func isMortgageSplit(_ lines: [LineItem]?) -> Bool {
        guard let lines, !lines.isEmpty else { return true }
        let c = mortgageSplitCategories
        let ours = Set([c.interest, c.principal, c.tax].compactMap { $0 })
        return lines.allSatisfy { l in l.categoryID.map(ours.contains) ?? ["Interest", "Principal", "Property tax"].contains(l.name) }
    }

    /// Splits each recorded mortgage payment into interest, principal and property tax, and brings earlier splits up
    /// to date (a mortgage statement's balances give the bank's exact interest). Lines you wrote yourself are kept.
    public mutating func splitMortgagePayments() {
        guard let m = mortgage else { return }
        let idx = transactions.indices.filter {
            let t = transactions[$0]
            return t.settlement?.key == m.paymentRuleID && t.amount < 0 && t.accountID == m.payFromAccountID
        }
        guard !idx.isEmpty else { return }
        let last = idx.map { transactions[$0].date }.max()!
        let cal = BusinessCalendar(years: (m.balanceDate.year - 3)...(max(last.year, m.balanceDate.year) + 1), settings: settings)
        let splitter = MortgageSplitter(m, transactions: transactions, calendar: cal, through: last)
        var turns: [Day: Int] = [:]
        for i in idx {
            let t = transactions[i], nominal = t.settlement!.nominal
            turns[nominal, default: 0] += 1
            guard isMortgageSplit(t.lines) else { continue }
            // One nothing can split yet stays whole under Mortgage.
            if transactions[i].categoryID == nil { transactions[i].categoryID = categoryID(role: .mortgage) }
            if let s = splitter.split(nominal: nominal, turn: turns[nominal]!, amount: -t.amount, paid: t.date) {
                transactions[i].lines = mortgageLines(s)
            }
            transactions[i].stopReviewIfFiled()
        }
    }

    /// The mortgage payments due between these days, by category: interest, principal, property tax and extra payments.
    public func mortgagePlan(from first: Day, through last: Day) -> [UUID: Cents] {
        guard let m = mortgage else { return [:] }
        let cal = BusinessCalendar(years: (min(first.year, m.balanceDate.year) - 1)...(last.year + 1), settings: settings)
        let splitter = MortgageSplitter(m, transactions: transactions, calendar: cal, through: last)
        var out: [UUID: Cents] = [:]
        for o in m.paymentSchedule.occurrences(from: first, through: last, calendar: cal) {
            let scheduled = m.payment(on: o.actual)?.amount ?? 0
            guard let amount = splitter.projection.regularPayment(for: o, scheduled: scheduled) else { continue }
            let paid = transactions.filter { $0.settles(m.paymentRuleID, on: o.nominal) && $0.accountID == m.payFromAccountID }
                .dropFirst(o.turn - 1).first
            let total = paid.map { -$0.amount } ?? amount
            // A payment nothing can split stays whole under Mortgage.
            guard let s = splitter.split(nominal: o.nominal, turn: o.turn, amount: total, paid: paid?.date) else {
                if let c = categoryID(role: .mortgage) { out[c, default: 0] += total }
                continue
            }
            for l in mortgageLines(s) {
                if let c = l.categoryID ?? categoryID(role: .mortgage) { out[c, default: 0] += l.amount }
            }
        }
        // Extra payments: what a recorded one took, in the month it went through, as its spending counts; and what the
        // forecast takes for each one it still has to come, by the forecast's own test of which are paid.
        if let extra = categoryID(role: .extraMortgage) {
            // A recorded one went through, whatever's happened to its schedule since: turned off or deleted.
            for p in splitter.paidExtras.values.joined() where p.date >= first && p.date <= last { out[extra, default: 0] += p.amount }
            let taken = Settlements(transactions)
            for plan in m.extras where plan.enabled {
                for o in plan.schedule.occurrences(from: first, through: last, calendar: cal) where !taken.isMatched(plan.id, o) {
                    if let amount = splitter.projection.extraPayment(plan, for: o) { out[extra, default: 0] += amount }
                }
            }
        }
        return out
    }

    /// Categories planned from the mortgage schedule rather than a budget: the regular payment's parts and extra payments.
    public var mortgageCategories: Set<UUID> {
        guard mortgage != nil else { return [] }
        let c = mortgageSplitCategories
        return Set([c.interest, c.principal, c.tax, categoryID(role: .extraMortgage)].compactMap { $0 })
    }
}

extension MortgageConfig {
    /// Closed mortgages usually cap extra payments at 20% of the original amount a year: one part in this many.
    public static let usualPrepaymentParts = 5
    /// That usual yearly cap, for when the agreement's own limit isn't known.
    public var usualPrepaymentLimit: Cents { originalAmount / Self.usualPrepaymentParts }
    /// The yearly cap extra payments are checked against: the agreement's limit, else the usual one.
    public var prepaymentCap: Cents { prepaymentLimitPerYear ?? usualPrepaymentLimit }
}

extension Projection {
    /// What's owed on the mortgage at the end of today, as the Mortgage screen shows it: the last balance less the
    /// payments the forecast has made since.
    public func mortgageOwedToday(_ m: MortgageConfig) -> Cents { -(daily[m.accountID]?.first?.balance ?? -m.balance) }

    /// The interest the extra payments save against regular payments alone; nil when either never finishes.
    public var mortgageInterestSaved: Cents? {
        guard let plan = mortgage, let base = mortgageBaseline, plan.payoffDate != nil, base.payoffDate != nil else { return nil }
        return base.totalInterest - plan.totalInterest
    }
}
