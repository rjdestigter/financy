import Foundation

/// Money leaving an account: the rules it leaves by, and what has left each account so far.
///
/// Everything the forecast takes out of an account is asked for here, so a rule holds for every kind of transfer at
/// once: what's a withdrawal, a LIRA being locked in, a LIF's yearly maximum, a RRIF's yearly minimum, and the tax the
/// bank holds back. Looking ahead asks a copy, so it gets the same answer the day itself will.
public struct MoneyOut {
    /// What was taken out of an account, and the tax held back from it.
    public struct Taken {
        public var gross: Cents
        public var held: Cents = 0
        /// It counts toward the year's income (see `Way`).
        public var isWithdrawal = false
        /// Why it's less than was asked for.
        public var cut: Cut?
        /// What arrives.
        public var net: Cents { gross - held }
        /// What a transfer says when tax is held back from it.
        public var note: String? { held > 0 ? "\(Money.format(gross)) less tax held back" : nil }
    }

    /// What has to come out of each RRIF (and LIF, and RRSP from 72) in a year.
    private var minimum: [UUID: [Int: Cents]] = [:]
    /// The most that can come out of each LIF in a year.
    private var maximum: [UUID: [Int: Cents]] = [:]
    /// What has come out so far in a year, of accounts whose withdrawals are taxed.
    private var drawn: [UUID: [Int: Cents]] = [:]
    /// Your own scheduled withdrawals in each year, and the part of them that has happened. They count toward that
    /// year's minimum whenever they fall.
    private var scheduled: [UUID: [Int: Cents]] = [:]
    private var scheduledSoFar: [UUID: [Int: Cents]] = [:]

    /// What can keep a withdrawal below what was asked for.
    public enum Cut: Sendable { case empty, yearlyMaximum }

    /// What money leaving one account for another is.
    public enum Way: Sendable {
        /// Out of an RRSP, RRIF, LIF or FHSA, wherever it goes, or out of investments outside a plan into a bank account.
        case withdrawal
        /// Between your own accounts with nothing to count: from an RRSP to a RRIF, or from chequing to savings.
        case move
        /// Not possible: a LIRA is locked in until it's moved to a LIF.
        case nowhere
    }

    /// What money leaving `a` for `b` is. Nil: it pays for something.
    public static func way(from a: Account, to b: Account?) -> Way {
        if a.registration?.isLockedIn == true { return b?.registration == .lif || b?.registration == .lira ? .move : .nowhere }
        if a.taxedWithdrawals { return b?.taxedWithdrawals == true ? .move : .withdrawal }
        return b?.kind.isCash == true ? .withdrawal : .move
    }

    public init() {}

    // MARK: Taking money out

    /// Takes `wanted` out of `a` for `b`, or as much of it as there is and the year's maximum still allows. Tax is held
    /// back from a withdrawal from an RRSP, RRIF, LIF or FHSA, on what's beyond the year's minimum. `announced`: what
    /// was counted on for it with `schedule`, which is put right here. A bank account can go below zero, which is how a forecast says it's short.
    public mutating func take(_ wanted: Cents, from a: Account, to b: Account?, holding balance: Cents, year: Int,
                              announced: Cents? = nil) -> Taken {
        let way = Self.way(from: a, to: b)
        guard way != .nowhere else { return Taken(gross: 0) }
        var taken = Taken(gross: wanted, isWithdrawal: way == .withdrawal)
        if a.stopsAtZero, taken.gross > max(0, balance) { taken.gross = max(0, balance); taken.cut = .empty }
        guard way == .withdrawal else { return taken }
        if let room = room(a, year), taken.gross > room { taken.gross = room; taken.cut = .yearlyMaximum }
        if let announced {
            schedule(taken.gross - announced, from: a.id, year: year)
            scheduledSoFar[a.id, default: [:]][year, default: 0] += taken.gross
        }
        guard a.taxedWithdrawals else { return taken }
        let owing = stillOwing(a, year)
        drawn[a.id, default: [:]][year, default: 0] += taken.gross
        taken.held = RetirementDrawdown.withholding(taken.gross - min(taken.gross, owing))
        return taken
    }

    /// Takes what `net` needs to arrive, and no more: a bill, or what's left of a loan. The tax comes on top. Less
    /// arrives when there isn't enough.
    public mutating func pay(_ net: Cents, from a: Account, to b: Account? = nil, holding balance: Cents, year: Int,
                             announced: Cents? = nil) -> Taken {
        let taxed = Self.way(from: a, to: b) == .withdrawal && a.taxedWithdrawals
        let wanted = taxed ? RetirementDrawdown.grossFor(net: net, untaxed: stillOwing(a, year)) : net
        var taken = take(wanted, from: a, to: b, holding: balance, year: year, announced: announced)
        // What has to be taken for a round amount can come out a few cents over.
        if taken.net > net { taken.held = taken.gross - net }
        return taken
    }

    /// The most that can come out of `a` with `balance` in it, for at least `net` to arrive in a bank account. Less
    /// when there isn't enough, or a LIF's yearly maximum is reached, and nothing from a LIRA.
    public func gross(for net: Cents, from a: Account, holding balance: Cents, year: Int) -> Cents {
        guard a.registration?.isLockedIn != true else { return 0 }
        let wanted = a.taxedWithdrawals ? RetirementDrawdown.grossFor(net: net, untaxed: stillOwing(a, year)) : net
        return min(balance, wanted, room(a, year) ?? balance)
    }

    /// What could still be spent from `a` with `balance` in it this year: all of it, or for a LIF what's left of its
    /// yearly maximum as it would arrive, less the tax held back beyond what's still owing of the year's minimum. The
    /// rest of a LIF can't be spent until the next maximum is set on January 1.
    public func canTake(from a: Account, holding balance: Cents, year: Int) -> Cents {
        guard let room = room(a, year) else { return balance }
        let gross = max(0, min(balance, room))
        return gross - RetirementDrawdown.withholding(gross - min(gross, stillOwing(a, year)))
    }

    /// What can still come out of `a` this year: what's left of a LIF's yearly maximum. Nil: no limit.
    private func room(_ a: Account, _ year: Int) -> Cents? {
        maximum[a.id]?[year].map { max(0, $0 - (drawn[a.id]?[year] ?? 0)) }
    }

    /// What's still to come out of the year's minimum. Nothing's held back from that.
    private func stillOwing(_ a: Account, _ year: Int) -> Cents {
        max(0, (minimum[a.id]?[year] ?? 0) - (drawn[a.id]?[year] ?? 0))
    }

    // MARK: A year's minimum and maximum

    /// Sets the year's minimum from what's in the account as the year starts, by its owner's age then.
    public mutating func setMinimum(of a: Account, holding balance: Cents, on d: Day, plan: RetirementPlan) {
        let factor = RetirementRules.rrifFactor(age: plan.age(of: a.holder, on: d))
        minimum[a.id, default: [:]][d.year] = Cents((Double(max(balance, 0)) * factor).rounded())
    }

    /// Sets a LIF's maximum for the year from what's in it as the year starts (this year's from today).
    public mutating func setMaximum(of a: Account, holding balance: Cents, on d: Day, plan: RetirementPlan) {
        let factor = RetirementRules.lifMaximumFactor(age: plan.age(of: a.holder, on: d))
        maximum[a.id, default: [:]][d.year] = Cents((Double(max(balance, 0)) * factor).rounded())
    }

    /// Announces a withdrawal of your own, so the year's minimum counts it before it happens.
    public mutating func schedule(_ gross: Cents, from a: UUID, year: Int) {
        scheduled[a, default: [:]][year, default: 0] += gross
    }

    /// What has to come out of `a` on `d` for the year's minimum to be on track: a twelfth of it for each month so
    /// far, less what you've scheduled this year and what has come out besides.
    public func minimumDue(from a: Account, on d: Day) -> Cents {
        func this(_ x: [UUID: [Int: Cents]]) -> Cents { x[a.id]?[d.year] ?? 0 }
        let year = max(0, this(minimum) - this(scheduled))
        let due = d.month == 12 ? year : Cents((Double(year) * Double(d.month) / 12).rounded())
        return due - (this(drawn) - this(scheduledSoFar))
    }
}

extension Account {
    /// Nothing more can come out once it's empty: investments, and an RRSP or the like kept as savings. Other savings can
    /// go below zero, which is how a forecast says it's short.
    var stopsAtZero: Bool { kind == .investment || taxedWithdrawals }
}

extension AppData {
    /// Whether an item would take money out of a locked-in account, so the forecast moves nothing.
    public func isLockedIn(_ r: RecurringRule) -> Bool {
        guard r.direction != .income, let from = account(r.accountID) else { return false }
        return MoneyOut.way(from: from, to: r.direction == .transfer ? account(r.toAccountID) : nil) == .nowhere
    }
}
