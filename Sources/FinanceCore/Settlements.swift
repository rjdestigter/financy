import Foundation

/// The one reader of how scheduled payments ended: matched to a transaction, or skipped. What's saved is an item and a
/// date, so a payment's turn on its date is counted again on every read: matches in the order given, then skips.
/// Each caller passes the transactions it counts (a statement's rows count only statement rows, say).
public struct Settlements: Sendable {
    /// Matches so far, by item and date.
    private var counts: [String: Int] = [:]
    private var matched = Set<String>()
    private var skipped = Set<String>()
    /// Items and dates with a skip, whatever its turn: a transfer worked out on its day moves once a day.
    private var skippedDates = Set<String>()

    /// The payments these transactions stand for, and the skips of these items. A skip takes the next payment of its
    /// date after the matches: all matches first, then the items in order, each one's skips in the order saved.
    public init(_ transactions: some Sequence<Transaction>, skips rules: some Sequence<RecurringRule> = [RecurringRule]()) {
        for t in transactions { if let s = t.settlement { take(s.key, s.nominal) } }
        var turns = counts
        for r in rules {
            for due in r.skipped ?? [] {
                let date = Self.date(r.id, due)
                let turn = turns[date, default: 0] + 1
                turns[date] = turn
                skipped.insert(Self.key(r.id, due, turn))
                skippedDates.insert(date)
            }
        }
    }

    /// A payment's key: its item, its scheduled date, and which of that date's payments it is.
    static func key(_ item: UUID, _ nominal: Day, _ turn: Int) -> String { "\(item)|\(Occurrence.key(nominal, turn))" }
    private static func date(_ item: UUID, _ nominal: Day) -> String { "\(item)|\(nominal)" }

    /// Counts one more match on `nominal`, for a transaction being tied that isn't in the list yet, and gives its key.
    /// Skips aren't recounted behind it.
    @discardableResult
    mutating func take(_ item: UUID, _ nominal: Day) -> String {
        let date = Self.date(item, nominal)
        let turn = counts[date, default: 0] + 1
        counts[date] = turn
        let key = Self.key(item, nominal, turn)
        matched.insert(key)
        return key
    }

    /// Whether a transaction stands for the payment with this key.
    func isMatched(_ key: String) -> Bool { matched.contains(key) }
    public func isMatched(_ item: UUID, _ o: Occurrence) -> Bool { matched.contains(Self.key(item, o.nominal, o.turn)) }

    /// Whether a skip falls on the payment with this key: matched ones don't count it.
    func isSkipped(_ key: String) -> Bool { skipped.contains(key) }
    public func isSkipped(_ item: UUID, _ o: Occurrence) -> Bool { skipped.contains(Self.key(item, o.nominal, o.turn)) }
    /// Whether the item has a skip on this date at all.
    public func isSkipped(_ item: UUID, on nominal: Day) -> Bool { skippedDates.contains(Self.date(item, nominal)) }

    /// How many transactions stand for the item's payments on this date.
    public func matches(_ item: UUID, on nominal: Day) -> Int { counts[Self.date(item, nominal), default: 0] }
}

public extension Transaction {
    /// The scheduled payment it stands for: its item and date. Nil when it's tied to no date, or to nothing.
    var settlement: Manual.Fulfilment? { ruleID.flatMap { r in fulfills.map { Manual.Fulfilment(key: r, nominal: $0) } } }
    /// Whether it stands for the item's payment on this date.
    func settles(_ item: UUID, on nominal: Day) -> Bool { ruleID == item && fulfills == nominal }
    /// Tied to a scheduled item, with or without a date (a pay deposit for no pay day has none).
    var isLinked: Bool { ruleID != nil }
}

public extension RecurringRule {
    /// How many of the dates the app recorded are kept: only recent ones matter.
    static let recordedByAppKept = 60
    /// The scheduled dates the app has recorded a payment for, so one you delete isn't recorded again.
    var recordedByApp: Set<Day> { Set(autoRecorded ?? []) }
}

public extension AppData {
    /// Every match and skip in the data.
    var settlements: Settlements { Settlements(transactions, skips: rules) }

    /// Notes that the app recorded the item's payment due on `nominal`, so it isn't recorded again once deleted.
    mutating func noteRecordedByApp(rule: UUID, nominal: Day) {
        guard let i = rules.firstIndex(where: { $0.id == rule }) else { return }
        let kept = rules[i].recordedByApp.union([nominal]).sorted().suffix(RecurringRule.recordedByAppKept)
        rules[i].setRecordedByApp(Array(kept))
    }
}
