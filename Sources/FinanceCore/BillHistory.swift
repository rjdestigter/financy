import Foundation

// What the Bills screen sums up for a biller, worked out once for the screen and for get_bills.

/// A biller's bills with the figures the Bills screen puts above them.
public struct BillHistory: Sendable {
    /// How many of the latest bills the average, the share for use and the charts cover.
    public static let recentCount = 12
    /// The most price changes shown, the latest.
    public static let changesShown = 4

    /// Every bill, oldest first.
    public let bills: [BillSummary]
    /// The latest `recentCount` of them, oldest first.
    public let recent: [BillSummary]
    /// Every price change between bills, newest first.
    public let changes: [RateChange]
    /// Use on each of the template's meters over the recent bills.
    public let use: [MeterHistory]
    /// Whether what's used is metered, so the share paid for it is something the person controls.
    private let isMetered: Bool

    /// One meter's use and price, bill by bill.
    public struct MeterHistory: Identifiable, Sendable {
        public struct Point: Identifiable, Sendable {
            /// The bill's id.
            public var id: UUID
            public var date: Day
            public var used: Double
            /// Cents per unit.
            public var price: Double?
        }
        public var meter: BillMeter
        public var points: [Point]
        public var id: UUID { meter.id }
        public var total: Double { points.reduce(0) { $0 + $1.used } }
        /// The first and last price per unit in the stretch, in cents.
        public var prices: (first: Double, last: Double)? {
            let all = points.compactMap(\.price)
            return all.first.flatMap { f in all.last.map { (f, $0) } }
        }
    }

    public init(_ rule: RecurringRule) {
        bills = rule.billSummaries()
        let recent = Array(bills.suffix(Self.recentCount))
        self.recent = recent
        changes = rule.rateChanges()
        use = (rule.bill?.meters ?? []).map { m in
            MeterHistory(meter: m, points: recent.compactMap { b in
                b.meters.first { $0.meter.id == m.id }.map { .init(id: b.id, date: b.bill.date, used: $0.used, price: $0.price) }
            })
        }
        isMetered = rule.bill?.lines.contains { $0.isUsage && $0.meterID != nil && $0.basis.needsMeter } == true
    }

    public var last: BillSummary? { bills.last }
    /// The recent bills' average total.
    public var average: Cents? { recent.isEmpty ? nil : recent.reduce(0) { $0 + $1.total } / recent.count }
    /// The part of the recent bills that paid for use, 0.4 for 40%; the rest is delivery, fees and tax. Only for a
    /// metered bill.
    public var useShare: Double? {
        let all = recent.reduce(0) { $0 + $1.total }
        guard isMetered, all > 0 else { return nil }
        return Double(recent.reduce(0) { $0 + $1.usage }) / Double(all)
    }
    /// A share or a change as the screen prints it: a whole percent, a half rounded away from zero.
    public static func wholePercent(_ share: Double) -> Int { Int((share * 100).rounded()) }
}

extension Projection {
    /// The next payment the forecast has for a recurring item.
    public func nextPayment(of rule: UUID) -> ProjectedItem? { items.first { $0.source == .rule(rule) } }

    /// The payment a biller's estimate is shown for: the next one without a bill yet, or else the next one. The estimate
    /// goes by its nominal day; its date is when it's due, after a move off a weekend or by hand.
    public func paymentToEstimate(of rule: UUID) -> ProjectedItem? {
        items.first { $0.source == .rule(rule) && $0.billID == nil } ?? nextPayment(of: rule)
    }
}
