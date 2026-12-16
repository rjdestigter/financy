import Foundation

// One card payment moved to another day, just that once (Cash flow's "Move this one…"). A statement's payment is known by
// the statement's closing day, and a pay-as-you-go payment by the charge it covers, so neither changes as the payment's
// day or amount does (`CardPaymentKey`). The amount is worked out as on its usual day; only the day it's paid moves.

/// A card payment that can be moved: which one it is, its usual day, and the days it can go on.
public struct CardPaymentSlot: Hashable, Sendable {
    public var key: CardPaymentKey
    /// The day it's paid with no move.
    public var planned: Day
    /// The charge's day, the statement's closing day, or the day after the payment before it, whichever's later.
    public var earliest: Day
    /// The statement's due date, the day before the next statement closes (for one that's late), or the day before the
    /// next payment.
    public var latest: Day
    public var floor: Floor
    public var limit: Limit

    /// What `earliest` is.
    public enum Floor: Hashable, Sendable { case charge, close, previous }
    /// What `latest` is.
    public enum Limit: Hashable, Sendable { case due, nextStatement, nextPayment }

    /// Why `day` is outside the slot, if it is.
    /// Its usual day too, since a neighbour may have been moved past it.
    func refusal(_ day: Day, today: Day) -> MoveRefusal? {
        if day < today && day != planned { return .past }
        if day < earliest {
            switch floor {
            case .charge: return .beforeCharge(earliest)
            case .close: return .beforeStatement(earliest)
            case .previous: return .notAfter(earliest.adding(days: -1))
            }
        }
        guard day > latest else { return nil }
        switch limit {
        case .due: return .pastDue(latest)
        case .nextStatement: return .beforeNextStatement(latest.adding(days: 1))
        case .nextPayment: return .notBefore(latest.adding(days: 1))
        }
    }
}

public extension CardPaymentMove {
    /// How far a charge's payment can go with no later charge of the item to stop it: about a month.
    static let reachWithoutNext = 31

    /// The moves a card keeps when its habit changes: a charge's while it's still paid as you go, a statement's while the
    /// statement still closes on the same day. A move that's now out of bounds is ignored when payments are worked out.
    static func kept(_ moves: [CardPaymentMove]?, from old: CardHabit?, to new: CardHabit?) -> [CardPaymentMove]? {
        guard let moves else { return nil }
        let keep: (CardPaymentMove) -> Bool
        switch (old, new) {
        case (.payAsYouGo?, .payAsYouGo?): keep = { $0.rule != nil }
        case (.statementInFull(let a, _)?, .statementInFull(let b, _)?) where a == b: keep = { $0.statement != nil }
        default: keep = { _ in false }
        }
        let out = moves.filter(keep)
        return out.isEmpty ? nil : out
    }
}

/// Where a card's moved payments go, for `CardPayments.payments`: each key's day, once it's today or later.
struct CardMoves {
    private var tos: [CardPaymentKey: Day] = [:]

    init(_ card: Account, today: Day) {
        for m in card.movedCardPayments ?? [] where m.to >= today { if let k = m.key { tos[k] = m.to } }
    }

    private init() {}

    /// Every move saved for the card, the ones gone by too: the day each payment was meant to leave, for what a balance
    /// counts. Not for placing payments, which only moves from today on do.
    static func saved(_ card: Account) -> CardMoves {
        var out = CardMoves()
        for m in card.movedCardPayments ?? [] { if let k = m.key { out.tos[k] = m.to } }
        return out
    }

    var isEmpty: Bool { tos.isEmpty }
    /// The day the payment `key` was moved to, if it was.
    func day(_ key: CardPaymentKey) -> Day? { tos[key] }
    /// The charges whose posted amount is paid on a day of its own: item, scheduled date and the day.
    var charges: [(rule: UUID, nominal: Day, to: Day)] {
        tos.compactMap { k, to in if case .charge(let r, let d) = k { (r, d, to) } else { nil } }
            .sorted { ($0.to, $0.nominal) < ($1.to, $1.nominal) }
    }

    /// The day the payment was moved to, when that's inside its slot.
    func day(in slot: CardPaymentSlot) -> Day? {
        guard let to = tos[slot.key], to >= slot.earliest, to <= slot.latest else { return nil }
        return to
    }

    /// The payment, on the day it was moved to when that's inside the slot.
    func apply(_ p: ProjectedItem, _ slot: CardPaymentSlot) -> ProjectedItem {
        var p = p
        p.cardSlot = slot
        guard let to = day(in: slot), to != slot.planned else { return p }
        p.date = to
        p.moved = MovedPayment(planned: slot.planned, to: to)
        p.movedReason = "You moved this from \(slot.planned.short)"
        return p
    }
}

extension AppData {
    /// How far the forecast `moveCardPayment` looks in runs past the payment's key: its payment, and the next one.
    static let monthsPastKey = 3
    static let daysPerMonthAtLeast = 28
}

public extension AppData {
    /// The days a card payment in the forecast can go on, as `MoveRange` for the move sheet; nil when it can't be moved.
    /// A charge's payment moves only when the charge's item could move its own payments (not a spending estimate).
    func cardMoveRange(_ it: ProjectedItem) -> MoveRange? {
        guard case .cardPayment(let card) = it.source, let slot = it.cardSlot, account(card)?.cardHabit != nil else { return nil }
        if case .charge(let id, _) = slot.key, rule(id).map(canMovePayments) != true { return nil }
        return MoveRange(nominal: slot.planned, planned: slot.planned, current: it.date, previous: nil, next: nil,
                         lastWithoutNext: slot.latest, firstWithoutPrevious: slot.earliest, countsInBudget: false,
                         canPutBack: slot.planned >= slot.earliest && slot.planned <= slot.latest)
    }

    /// Moves the card's payment `key` to `day`, just that once; to its usual day puts it back. Refused, changing nothing,
    /// into the past, before the charge or the statement's close, past the statement's due date (unless it's already
    /// late), or onto or past the next payment.
    mutating func moveCardPayment(card: UUID, key: CardPaymentKey, to day: Day, today: Day) -> Result<PaymentMoved, MoveRefusal> {
        guard let i = accounts.firstIndex(where: { $0.id == card }), accounts[i].cardHabit != nil, accounts[i].paidFrom != nil else {
            return .failure(.notMovable)
        }
        if case .charge(let id, let nominal) = key {
            guard let r = rule(id), canMovePayments(r) else { return .failure(.notMovable) }
            let cal = BusinessCalendar(years: (nominal.year - 1)...(nominal.year + 1), settings: settings)
            let reach = ScheduleMove.shiftReach
            let charges = r.schedule.occurrences(from: nominal.adding(days: -reach), through: nominal.adding(days: reach), calendar: cal)
            if charges.filter({ $0.nominal == nominal }).count > 1 { return .failure(.sharedDate) }
        }
        let along = max(today.days(until: key.day) / Self.daysPerMonthAtLeast + Self.monthsPastKey, Self.monthsPastKey)
        guard let it = ProjectionEngine.project(self, today: today, months: along).items
            .first(where: { $0.source == .cardPayment(card) && $0.cardSlot?.key == key }), let slot = it.cardSlot else {
            return .failure(.noPayment)
        }
        if let why = slot.refusal(day, today: today) { return .failure(why) }
        var moves = (accounts[i].movedCardPayments ?? []).filter { $0.to >= today && $0.key != key }
        if day != slot.planned { moves.append(CardPaymentMove(key, to: day)) }
        accounts[i].setMovedCardPayments(moves)
        return .success(PaymentMoved(name: it.name, planned: slot.planned, was: it.date, now: day, countsInBudget: false))
    }

    /// Where the person moves a card payment themselves, for the assistant to say.
    static let cardMoveHint = "The user can move it to another day in Cash flow, with \"Move this one…\" on it."

    /// What the assistant calls a card payment: the card's, for a statement or covering a charge, never an id.
    func cardPaymentName(_ it: ProjectedItem, startingSentence: Bool = false) -> String? {
        guard case .cardPayment(let card) = it.source, let name = account(card)?.name else { return nil }
        let the = startingSentence ? "The" : "the"
        switch it.cardSlot?.key {
        case .statement(let s)?: return "\(the) \(name) payment for the statement closing \(s.medium)"
        case .charge(let id, let d)?: return "\(the) \(name) payment covering \(rule(id)?.name ?? "a charge") of \(d.medium)"
        case nil: return "\(the) \(name) payment"
        }
    }
}

extension CardPaymentKey {
    /// The day it's known by.
    var day: Day {
        switch self {
        case .statement(let s): s
        case .charge(_, let d): d
        }
    }
}
