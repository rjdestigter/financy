import Foundation
import FinanceCore

/// Bill matching's numbers by name and the review rule in one place (#257): the tax rate a bill gives, the reach
/// for a payment matched again, when two quantities are the same use, and `needsReview` once lines are set. Each is
/// compared with the expression it replaced over made-up inputs. Made-up billers only.
struct BillRuleChecks {
    /// The old choice: the rates in order, alone then with the one-off lines, the nearest the old rate, else the last.
    func oldRate(was: Double, alone: Double?, withOneOff: Double?) -> Double? {
        let rates = [alone, withOneOff].compactMap { $0 }
        return was > 0 ? rates.min(by: { abs($0 - was) < abs($1 - was) }) : rates.last
    }

    /// Every rate it had (none, negative, between the two, on either) against every pair of rates from a bill,
    /// either missing, equal, zero, and ties halfway: the same rate as before.
    func taxRateAsBefore() {
        let was = [0, -0.05, 0.05, 0.09, 0.13, 0.049, 0.051, 0.15]
        let rates: [Double?] = [nil, 0, 0.05, 0.13, 0.09, 0.051, 0.049]
        var compared = 0
        for w in was {
            for a in rates {
                for b in rates {
                    expect(BillTemplate.taxRate(was: w, alone: a, withOneOff: b) == oldRate(was: w, alone: a, withOneOff: b),
                           "was \(w), alone \(String(describing: a)), with one-off \(String(describing: b))")
                    compared += 1
                }
            }
        }
        expect(compared == 8 * 7 * 7)
        // A tie halfway keeps the rate over the template's lines alone; with no rate yet, the one-off lines count.
        expect(BillTemplate.taxRate(was: 0.09, alone: 0.05, withOneOff: 0.13) == 0.05)
        expect(BillTemplate.taxRate(was: 0, alone: 0.05, withOneOff: 0.13) == 0.13)
        expect(BillTemplate.taxRate(was: 0, alone: nil, withOneOff: nil) == nil)
    }

    /// Transactions waiting or not, with no category, a category, no lines, empty lines, lines that each have a
    /// category and lines where one hasn't, a transfer, money in and out: off Needs a category exactly as before.
    func reviewAsBefore() {
        let groceries = UUID(), home = UUID()
        let bread = LineItem(name: "Bread", amount: -2_000, categoryID: groceries)
        let lines: [[LineItem]?] = [nil, [], [bread, LineItem(name: "Bulbs", amount: -1_000, categoryID: home)],
                                    [bread, LineItem(name: "Bulbs", amount: -1_000)]]
        var compared = 0
        for waiting in [false, true] {
            for category in [nil, groceries] {
                for split in lines {
                    for transfer in [false, true] {
                        for amount: Cents in [-3_000, 0, 3_000] {
                            var t = Transaction(accountID: UUID(), date: Day(2026, 12, 31), payee: "Corner Store", amount: amount,
                                                categoryID: category, isTransfer: transfer)
                            t.lines = split
                            t.needsReview = waiting
                            let old = t.needsReview && !t.isFiled
                            t.stopReviewIfFiled()
                            expect(t.needsReview == old,
                                   "waiting \(waiting) category \(category != nil) lines \(split?.count ?? -1) transfer \(transfer)")
                            compared += 1
                        }
                    }
                }
            }
        }
        expect(compared == 2 * 2 * 4 * 2 * 3)
    }

    /// The old rule for a meter's use from usage lines' quantities, `abs(a - b) < 0.005` written out.
    func oldUse(_ q: [Double], tier: [Bool]) -> Double? {
        let metered = zip(q, tier).filter { $0.0 >= 0 }
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.005 }
        guard let first = metered.first else { return nil }
        if metered.allSatisfy({ same($0.0, first.0) }) { return first.0 }
        let tiers = metered.filter(\.1).map(\.0), whole = metered.filter { !$0.1 }.map(\.0)
        let tiered = tiers.isEmpty ? nil : tiers.reduce(0, +)
        guard let w = whole.first else { return tiered }
        guard whole.allSatisfy({ same($0, w) }), tiered.map({ same($0, w) }) ?? true else { return nil }
        return w
    }

    /// Sunny Power, two Energy tiers and Delivery per kWh on one meter, billed with quantities a hair either side of
    /// agreeing, zero included: the reading filed is the old rule's, or none where it gave none.
    func sameUseAsBefore() throws {
        func filed(_ quantities: [Double]) throws -> [Double] {
            var d = BillChecks().household { chq, cat in
                let meter = BillMeter(name: "Electricity", unit: "kWh")
                var r = RecurringRule(name: "Sunny Power", direction: .expense, amount: .fixed(10_000),
                                      schedule: Schedule(.monthly(.day(25)), start: Day(2026, 1, 1)), accountID: chq, categoryID: cat)
                r.setUpBill(BillTemplate(meters: [meter], lines: [
                    BillLine(name: "Energy tier 1", basis: .usage, meterID: meter.id, isUsage: true),
                    BillLine(name: "Energy tier 2", basis: .usage, meterID: meter.id, isUsage: true),
                    BillLine(name: "Delivery", basis: .usage, meterID: meter.id)
                ], days: 30))
                return r
            }
            let names = ["Energy tier 1", "Energy tier 2", "Delivery"]
            let lines = quantities.enumerated().map { BillFileLine(name: names[$0.offset], amount: 10.00, quantity: $0.element) }
            _ = try d.fileBill(BillFile(biller: "Sunny Power", date: Day(2026, 11, 30), lines: lines, total: Double(lines.count) * 10))
            return d.rules[0].bills?.first?.readings.map(\.amount) ?? []
        }
        expect(BillFiles.sameUseWithin == 0.005)
        let tier = [true, true, false]
        var compared = 0, none = 0
        for delta in [0, 0.001, 0.004, 0.0049, 0.005, 0.0051, 0.006, 0.01, -0.0049, -0.006] {
            for base: [Double] in [[500, 140, 640], [640, 640], [640, 640, 640], [0, 0, 0], [0, 0]] where !(base.contains(0) && delta < 0) {
                var q = base
                q[q.count - 1] += delta
                let old = oldUse(q, tier: Array(tier.prefix(q.count)))
                let now = try filed(q)
                expect(now == (old.map { [$0] } ?? []), "\(q): \(now), was \(String(describing: old))")
                compared += 1
                if old == nil { none += 1 }
            }
        }
        expect(compared >= 40 && none >= 3, "\(compared) compared, \(none) with no use")
    }

    /// A payment from a statement is looked for as far from the due day as before.
    func rematchReachAsBefore() {
        expect(AppData.rematchReach == ProjectionEngine.matchWindowDays + 10, "\(AppData.rematchReach)")
    }
}

extension BillRuleChecks: CheckList {
    static var checks: [Check] {
        [
            ("taxRateAsBefore", { BillRuleChecks().taxRateAsBefore() }),
            ("reviewAsBefore", { BillRuleChecks().reviewAsBefore() }),
            ("sameUseAsBefore", { try BillRuleChecks().sameUseAsBefore() }),
            ("rematchReachAsBefore", { BillRuleChecks().rematchReachAsBefore() }),
        ]
    }
}
