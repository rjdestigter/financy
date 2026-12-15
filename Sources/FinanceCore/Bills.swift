import Foundation

// Utility bills: a recurring item (power, water, internet) can carry a breakdown of how its bill is worked out,
// and the bills you've received. The forecast uses a received bill's exact amount for the payment it's due on,
// and otherwise estimates each line from the template: usage by season, daily charges by the days a bill covers.

/// Something metered on a bill, e.g. electricity in kWh.
public struct BillMeter: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var unit: String
    /// Typical use on the bill paid in each month, January first.
    public var usage: [Double]

    public init(id: UUID = UUID(), name: String, unit: String, usage: [Double] = Array(repeating: 0, count: 12)) {
        self.id = id; self.name = name; self.unit = unit; self.usage = usage
    }

    public func usage(month: Int) -> Double { usage.indices.contains(month - 1) ? usage[month - 1] : 0 }
}

/// How a line on the bill is worked out.
public enum BillBasis: String, Codable, CaseIterable, Sendable {
    /// So much per unit used (energy, water).
    case usage
    /// So much per day of the billing period (administration, basic service).
    case daily
    /// A daily part and a per-unit part (distribution, transmission).
    case dailyAndUsage
    /// The same on each bill (internet, a promotion).
    case fixed
    /// A percentage of the other lines (GST).
    case tax

    public var label: String {
        switch self {
        case .usage: "Per unit used"
        case .daily: "Per day"
        case .dailyAndUsage: "Per day and per unit"
        case .fixed: "Same each bill"
        case .tax: "Tax on the other lines"
        }
    }
    public var needsMeter: Bool { self == .usage || self == .dailyAndUsage }
}

/// One line of a bill's breakdown.
public struct BillLine: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var basis: BillBasis
    /// Nil: filed under the recurring item's category.
    public var categoryID: UUID?
    /// The meter a usage charge reads. On other lines, the meter whose part of the bill it's in (some bills list
    /// electricity's charges, then gas's); a tax applies to the lines of its meter, or to all of them without one.
    public var meterID: UUID?
    /// Cents per unit.
    public var perUnit: Double
    /// Cents per day.
    public var perDay: Double
    /// Cents per bill (per term, for an item paid for a term: a yearly policy's premium); negative for a credit.
    public var fixed: Cents
    /// For tax: the fraction, e.g. 0.05.
    public var rate: Double
    /// Counted as paying for what you use, rather than delivery and fees, in the bill history.
    public var isUsage: Bool
    /// Left off bills paid after this day, e.g. a promotion that ends.
    public var ends: Day?
    /// Taxes on the bill don't apply to it, e.g. a phone payment that carries its own GST.
    public var untaxed: Bool? = nil
    public var isTaxed: Bool { untaxed != true && basis != .tax }

    public init(id: UUID = UUID(), name: String, basis: BillBasis, categoryID: UUID? = nil, meterID: UUID? = nil,
                perUnit: Double = 0, perDay: Double = 0, fixed: Cents = 0, rate: Double = 0, isUsage: Bool = false,
                ends: Day? = nil) {
        self.id = id; self.name = name; self.basis = basis; self.categoryID = categoryID; self.meterID = meterID
        self.perUnit = perUnit; self.perDay = perDay; self.fixed = fixed; self.rate = rate; self.isUsage = isUsage
        self.ends = ends
    }

    /// e.g. "12.39¢/kWh + 33¢/day".
    public func rateText(unit: String?) -> String {
        let u = unit ?? "unit"
        func cents(_ c: Double) -> String {
            abs(c) >= 100 ? Money.format(Int((c).rounded())) : "\(c.formatted(.number.precision(.significantDigits(1...4))))¢"
        }
        switch basis {
        case .usage: return "\(cents(perUnit))/\(u)"
        case .daily: return "\(cents(perDay))/day"
        case .dailyAndUsage: return "\(cents(perDay))/day + \(cents(perUnit))/\(u)"
        case .fixed: return Money.format(fixed)
        case .tax: return "\((rate * 100).formatted(.number.precision(.fractionLength(0...2))))%"
        }
    }
}

/// How a recurring bill is worked out.
public struct BillTemplate: Codable, Hashable, Sendable {
    public var meters: [BillMeter]
    public var lines: [BillLine]
    /// Days a bill usually covers, for daily charges.
    public var days: Double
    /// Refit the rates and seasonal usage from the bills each time one is added.
    public var followsBills: Bool

    public init(meters: [BillMeter] = [], lines: [BillLine] = [], days: Double = 30.4, followsBills: Bool = true) {
        self.meters = meters; self.lines = lines; self.days = days; self.followsBills = followsBills
    }

    public func meter(_ id: UUID?) -> BillMeter? { id.flatMap { i in meters.first { $0.id == i } } }

    /// The lines of a bill paid on `day`, estimated. Amounts are positive for charges, negative for credits.
    public func estimate(on day: Day) -> [LineItem] {
        var out: [LineItem] = []
        var exact: [UUID: Double] = [:]
        for l in lines where l.basis != .tax && (l.ends.map { day <= $0 } ?? true) {
            let m = meter(l.meterID)
            let used = m?.usage(month: day.month) ?? 0
            var c = 0.0
            switch l.basis {
            case .usage: c = l.perUnit * used
            case .daily: c = l.perDay * days
            case .dailyAndUsage: c = l.perDay * days + l.perUnit * used
            case .fixed: c = Double(l.fixed)
            case .tax: break
            }
            exact[l.id] = c
            out.append(LineItem(name: l.name, amount: Int(c.rounded()), categoryID: l.categoryID,
                                quantity: l.basis.needsMeter && m != nil ? used : nil, unit: l.basis.needsMeter ? m?.unit : nil,
                                billLineID: l.id))
        }
        for l in lines where l.basis == .tax && (l.ends.map { day <= $0 } ?? true) {
            let base = lines.filter { $0.isTaxed && (l.meterID == nil || $0.meterID == l.meterID) }
                .reduce(0.0) { $0 + (exact[$1.id] ?? 0) }
            out.append(LineItem(name: l.name, amount: Int((base * l.rate).rounded()), categoryID: l.categoryID, billLineID: l.id))
        }
        return out
    }

}

public struct MeterReading: Codable, Hashable, Sendable {
    public var meterID: UUID
    public var amount: Double
    public init(meterID: UUID, amount: Double) { self.meterID = meterID; self.amount = amount }
}

/// A bill you received.
public struct Bill: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// The statement date.
    public var date: Day
    /// The days it covers, when the bill says.
    public var from: Day?
    public var to: Day?
    /// What each meter used.
    public var readings: [MeterReading]
    /// Its charges, positive, and credits, negative. `billLineID` ties each to a line of the template.
    public var lines: [LineItem]
    public var note: String
    /// A copy of the bill itself (a PDF), relative to the Documents folder beside the data file.
    public var document: String? = nil

    public init(id: UUID = UUID(), date: Day, from: Day? = nil, to: Day? = nil, readings: [MeterReading] = [],
                lines: [LineItem] = [], note: String = "") {
        self.id = id; self.date = date; self.from = from; self.to = to; self.readings = readings; self.lines = lines
        self.note = note
    }

    public var total: Cents { lines.reduce(0) { $0 + $1.amount } }
    public var days: Int? { if let from, let to { from.days(until: to) + 1 } else { nil } }
    public func reading(_ meter: UUID) -> Double? { readings.first { $0.meterID == meter }?.amount }
    public func amount(of line: UUID) -> Cents? {
        let ls = lines.filter { $0.billLineID == line }
        return ls.isEmpty ? nil : ls.reduce(0) { $0 + $1.amount }
    }
}

// MARK: - Bills on a recurring item

/// What one payment of a recurring item is expected to be.
public struct ExpectedPayment: Sendable {
    /// Positive, before the direction is applied.
    public var amount: Cents
    /// The bill's lines (received or estimated), for a recurring item with a bill template.
    public var lines: [LineItem]?
    /// The bill it pays, once that bill has arrived.
    public var billID: UUID?
}

extension RecurringRule {
    /// Whether its amount comes from the bill template rather than the amount set on it.
    public var amountFromBills: Bool { hasBill && direction == .expense }

    /// Gives it a bill breakdown. What has one is a bill, so it's no longer an estimate of everyday spending.
    public mutating func setUpBill(_ template: BillTemplate) {
        bill = template
        if isEstimate { isEstimate = false; amountVaries = true }
    }

    /// The one place that says what a payment will be: the bill's total once it's arrived, otherwise the template's
    /// estimate, or for an item without a bill template, its amount. `received` is `billsByPayment(calendar:)`.
    /// `inflation`: grow the amount as `rises` says, at this rate where it follows inflation. Nil: today's amount.
    /// A bill that's arrived is never grown.
    public func expectedPayment(on nominal: Day, received: [Day: Bill], inflation: Double? = nil) -> ExpectedPayment {
        let f = inflation.flatMap { rises?.factor(on: nominal, inflation: $0) } ?? 1
        guard amountFromBills, let t = bill else {
            return ExpectedPayment(amount: Cents((Double(amount.amount(on: nominal)) * f).rounded()))
        }
        if let b = received[nominal] {
            let ls = filed(b.lines)
            return ExpectedPayment(amount: ls.reduce(0) { $0 + $1.amount }, lines: ls, billID: b.id)
        }
        var ls = t.estimate(on: nominal)
        if f != 1 { for i in ls.indices { ls[i].amount = Cents((Double(ls[i].amount) * f).rounded()) } }
        return ExpectedPayment(amount: ls.reduce(0) { $0 + $1.amount }, lines: ls)
    }

    /// A typical payment: for a bill, the average estimate over the coming year; otherwise its usual amount.
    public func typicalPayment(from today: Day) -> Cents {
        guard amountFromBills, let t = bill else { return amount.typical }
        let months = (0..<12).map { t.estimate(on: today.adding(months: $0)).reduce(0) { $0 + $1.amount } }
        return months.reduce(0, +) / 12
    }


    /// The payment each bill is paid by, as `billPaymentDays(calendar:)` says.
    public func billsByPayment(calendar cal: BusinessCalendar) -> [Day: Bill] {
        let days = billPaymentDays(calendar: cal)
        var out: [Day: Bill] = [:]
        for b in bills ?? [] { if let n = days[b.id] { out[n] = b } }
        return out
    }

    /// A bill's lines with each one filed under its template line's category, where it has none of its own.
    public func filed(_ lines: [LineItem]) -> [LineItem] {
        lines.map { l in
            var x = l
            if x.categoryID == nil, let id = l.billLineID { x.categoryID = bill?.lines.first { $0.id == id }?.categoryID }
            return x
        }
    }

    /// The payment month of each bill, for seasonal usage.
    func paymentMonths(calendar cal: BusinessCalendar) -> [UUID: Int] {
        // Every bill, even one a later bill took the payment from: its use belongs to the month it's paid in.
        let days = billPaymentDays(calendar: cal, laterWins: false)
        var out: [UUID: Int] = [:]
        for b in bills ?? [] { out[b.id] = (days[b.id] ?? b.date).month }
        return out
    }

    /// The template with its rates and seasonal usage worked out from the bills received.
    ///
    /// - Usage per meter for each payment month is the average of the bills paid that month; months with no bill
    ///   are filled in from the months either side.
    /// - Per-unit and per-day lines take the latest bill's rate, so a new price shows up straight away.
    /// - A line with a daily and a per-unit part is fitted to the last year of bills.
    /// - Lines the same each bill take the average of the last three; taxes the latest bill's percentage. On an item
    ///   paid for a term (`paysForATerm`), they're the same each term instead: the latest term's, scaled to a whole term.
    public func fittedBill(calendar cal: BusinessCalendar) -> BillTemplate? {
        guard var t = bill else { return nil }
        let bs = (bills ?? []).sorted { $0.date < $1.date }
        guard !bs.isEmpty else { return t }
        let months = paymentMonths(calendar: cal)
        let recent = Array(bs.suffix(12))

        for i in t.meters.indices {
            let id = t.meters[i].id
            var sums = [Double](repeating: 0, count: 12), counts = [Int](repeating: 0, count: 12)
            for b in bs {
                guard let r = b.reading(id), let m = months[b.id] else { continue }
                sums[m - 1] += r; counts[m - 1] += 1
            }
            guard counts.contains(where: { $0 > 0 }) else { continue }
            let known = (0..<12).map { counts[$0] > 0 ? sums[$0] / Double(counts[$0]) : Double.nan }
            var u = known
            for k in 0..<12 where known[k].isNaN {
                var p = k, n = k, dp = 0, dn = 0
                repeat { p = (p + 11) % 12; dp += 1 } while known[p].isNaN && dp < 12
                repeat { n = (n + 1) % 12; dn += 1 } while known[n].isNaN && dn < 12
                // In between the nearest months with a bill, weighted towards the nearer one.
                u[k] = (known[p] * Double(dn) + known[n] * Double(dp)) / Double(dp + dn)
            }
            t.meters[i].usage = u.map { ($0 * 100).rounded() / 100 }
        }
        // An item paid for a term compares like with like: a bill for a part term doesn't set the term's length.
        let typicalDays = recent.filter(coversWholeTerm).compactMap(\.days)
        if !typicalDays.isEmpty { t.days = Double(typicalDays.reduce(0, +)) / Double(typicalDays.count) }

        for i in t.lines.indices {
            let l = t.lines[i]
            let have = bs.filter { $0.amount(of: l.id) != nil }
            guard let latest = have.last, let amt = latest.amount(of: l.id) else { continue }
            let days = Double(latest.days ?? Int(t.days.rounded()))
            let used = l.meterID.flatMap { latest.reading($0) }
            switch l.basis {
            case .usage:
                if let used, used > 0 { t.lines[i].perUnit = round4(Double(amt) / used) }
            case .daily:
                t.lines[i].perDay = round4(Double(amt) / days)
            case .dailyAndUsage:
                let pts: [(d: Double, u: Double, y: Double)] = recent.compactMap { b in
                    guard let a = b.amount(of: l.id), let m = l.meterID, let u = b.reading(m), let d = b.days else { return nil }
                    return (Double(d), u, Double(a))
                }
                if let (pd, pu) = fit(pts), pd >= 0, pu >= 0 {
                    t.lines[i].perDay = round4(pd); t.lines[i].perUnit = round4(pu)
                } else {
                    t.lines[i].perDay = round4(Double(amt) / days); t.lines[i].perUnit = 0
                }
            case .fixed where paysForATerm:
                // Fixed for the term: the latest term's price (a renewal is a new price for the whole term), with a
                // bill for a part term scaled to a whole one.
                t.lines[i].fixed = wholeTerm(amt, on: latest)
            case .fixed:
                let last3 = have.suffix(3).compactMap { $0.amount(of: l.id) }
                t.lines[i].fixed = last3.reduce(0, +) / max(last3.count, 1)
            case .tax:
                let base = latest.lines.filter { x in
                    guard let lid = x.billLineID, let tl = t.lines.first(where: { $0.id == lid }), tl.isTaxed else { return false }
                    return l.meterID == nil || tl.meterID == l.meterID
                }.reduce(0) { $0 + $1.amount }
                func rate(_ b: Cents) -> Double? { b > 0 ? (Double(amt) / Double(b) * 1000).rounded() / 1000 : nil }
                // A line not on the template (a one-off fee) may or may not have been taxed: the bill doesn't say. The
                // rate that's nearer the one it had is taken, so a one-off line doesn't move it (#201). With no rate
                // yet, the line counts as taxed, as most such fees on a utility bill are. A tax on one meter's lines takes
                // them in too when there's only that meter.
                let oneOff = l.meterID != nil && t.meters.count > 1 ? 0 : latest.lines.filter { $0.billLineID == nil }.reduce(0) { $0 + $1.amount }
                let alone = rate(base), withOneOff = oneOff == 0 ? nil : rate(base + oneOff)
                if let r = BillTemplate.taxRate(was: l.rate, alone: alone, withOneOff: withOneOff) { t.lines[i].rate = r }
            }
        }
        return t
    }

    func round4(_ x: Double) -> Double { (x * 10_000).rounded() / 10_000 }

    /// Least squares for y = a·d + b·u.
    func fit(_ pts: [(d: Double, u: Double, y: Double)]) -> (Double, Double)? {
        guard pts.count >= 3 else { return nil }
        var sdd = 0.0, suu = 0.0, sdu = 0.0, sdy = 0.0, suy = 0.0
        for p in pts { sdd += p.d * p.d; suu += p.u * p.u; sdu += p.d * p.u; sdy += p.d * p.y; suy += p.u * p.y }
        let det = sdd * suu - sdu * sdu
        guard abs(det) > 1e-9 else { return nil }
        return ((sdy * suu - suy * sdu) / det, (suy * sdd - sdy * sdu) / det)
    }
}

extension BillTemplate {
    /// A tax line's rate from a bill: of the rate over the template's lines `alone` and the rate `withOneOff` lines
    /// added, the one nearer the rate it `was`, `alone` on a tie. With no rate yet, the one-off lines count as taxed.
    public static func taxRate(was: Double, alone: Double?, withOneOff: Double?) -> Double? {
        guard was > 0 else { return withOneOff ?? alone }
        return [alone, withOneOff].compactMap { $0 }.min { abs($0 - was) < abs($1 - was) }
    }
}

extension AppData {
    /// How far from its due day a statement payment is tried again once the bill is in: wider than the import's own
    /// window, so no payment `Importer.match` would give that day is left out.
    public static let rematchReach = ProjectionEngine.matchWindowDays + 10

    /// Refits every bill template set to follow its bills.
    public mutating func refreshBillEstimates() {
        let years = rules.flatMap { ($0.bills ?? []).map(\.date.year) }
        guard let lo = years.min(), let hi = years.max() else { return }
        let cal = BusinessCalendar(years: (lo - 1)...(hi + 1), settings: settings)
        for i in rules.indices where rules[i].bill?.followsBills == true && !(rules[i].bills ?? []).isEmpty {
            if let t = rules[i].fittedBill(calendar: cal) { rules[i].bill = t }
        }
    }

    /// Adds or replaces a bill, refits the estimate, and brings its payment up to date if it's already recorded.
    /// Returns what happened to that payment, if anything.
    @discardableResult
    public mutating func saveBill(_ bill: Bill, rule: UUID) -> String? { saveBillNoting(bill, rule: rule)?.text }

    /// What happened to a bill's payment, said two ways: with its amounts, for the person's own screen, and without
    /// them, for an assistant that hasn't been let see balances and transactions.
    struct BillPaymentNote: Sendable {
        var text: String
        var withoutAmounts: String
        init(_ text: String, withoutAmounts: String? = nil) { self.text = text; self.withoutAmounts = withoutAmounts ?? text }
    }

    /// `saveBill`, saying what happened to the payment both ways. Given `followTermOn` (today), the newest bill for a
    /// whole term moves the payment to the day its term starts (`RecurringRule.termSchedule`), by `changeSchedule`, so a
    /// payment already recorded or skipped for the old date moves with it and isn't expected again.
    mutating func saveBillNoting(_ bill: Bill, rule: UUID, followTermOn today: Day? = nil) -> BillPaymentNote? {
        guard let i = rules.firstIndex(where: { $0.id == rule }) else { return nil }
        var bs = rules[i].bills ?? []
        if let k = bs.firstIndex(where: { $0.id == bill.id }) { bs[k] = bill } else { bs.append(bill) }
        rules[i].bills = bs.sorted { $0.date < $1.date }
        // Only a bill for a whole term says when terms start: one for a change part way through doesn't.
        // The term's start through `termStart`, so one misread far from the bill's date moves nothing.
        if let today, let from = rules[i].termStart(bill.date, bill.from), rules[i].bills?.last?.id == bill.id, rules[i].coversWholeTerm(bill),
           let moved = rules[i].termSchedule(startingOn: from, calendar: BusinessCalendar(years: (from.year - 1)...(from.year + 1), settings: settings)) {
            changeSchedule(of: rule, to: moved, today: today, nearest: true)
        }
        refreshBillEstimates()
        return applyBillToPayment(bill.id, rule: rule)
    }

    /// The payment a bill is due on, when it's already been recorded (from a statement, by itself or by you), takes
    /// the bill's lines. If its amount isn't the bill's, it's corrected only when the app recorded it from the
    /// estimate; a payment from a statement or typed in by you keeps its amount, and then its lines too.
    ///
    /// A payment from a statement that the import left unmatched, being too far off the estimate, is matched again
    /// now that the bill's amount is known, as it would have been had the bill come first.
    mutating func applyBillToPayment(_ billID: UUID, rule: UUID) -> BillPaymentNote? {
        guard let r = rules.first(where: { $0.id == rule }), let bill = r.bills?.first(where: { $0.id == billID }) else { return nil }
        let cal = BusinessCalendar(years: (bill.date.year - 1)...(bill.date.year + 1), settings: settings)
        guard let nominal = r.billsByPayment(calendar: cal).first(where: { $0.value.id == billID })?.key else { return nil }
        var linked = false
        var found = transactions.firstIndex(where: { $0.settles(rule, on: nominal) && !$0.isTransfer })
        if found == nil, let k = unmatchedPayment(of: r, due: nominal, calendar: cal) {
            transactions[k].settle(.init(key: rule, nominal: nominal))
            if transactions[k].categoryID == nil { transactions[k].categoryID = r.categoryID }
            transactions[k].stopReviewIfFiled()
            found = k; linked = true
        }
        guard let k = found else { return nil }
        let t = transactions[k]
        let lines = r.filed(bill.lines)
        let paid = -t.amount
        let account = self.account(t.accountID)?.name ?? "the account"
        let when = "the \(t.date.medium) payment from \(account)"
        if linked {
            guard paid == bill.total else {
                let matched = "Also matched \(when) to this bill. It was", bills = "the bill's \(Money.format(bill.total))"
                return BillPaymentNote("\(matched) \(Money.format(paid)), not \(bills), so it's left as it is.",
                                       withoutAmounts: "\(matched) a different amount from the bill, so it's left as it is.")
            }
            transactions[k].lines = lines
            // The bill's lines aren't a receipt's: removing a receipt leaves them.
            transactions[k].receiptID = nil
            // Lines that each have a category file it, as when it's imported after the bill.
            transactions[k].stopReviewIfFiled()
            return BillPaymentNote("Also matched \(when) to this bill and split it into the bill's \(lines.count) lines.")
        }
        if paid == bill.total {
            guard t.lines != lines else { return nil }
            transactions[k].lines = lines
            // The bill's lines aren't a receipt's: removing a receipt leaves them.
            transactions[k].receiptID = nil
            transactions[k].stopReviewIfFiled()
            return BillPaymentNote("Also split \(when) into the bill's \(lines.count) lines.")
        }
        let autoRecorded = t.isManual && r.recordedByApp.contains(nominal)
        if autoRecorded {
            transactions[k].amount = -bill.total
            transactions[k].lines = lines
            // The bill's lines aren't a receipt's: removing a receipt leaves them.
            transactions[k].receiptID = nil
            transactions[k].stopReviewIfFiled()
            let corrected = "Also corrected \(when), which was recorded from the estimate"
            return BillPaymentNote("\(corrected): \(Money.format(paid)) → \(Money.format(bill.total)), split into the bill's lines.",
                                   withoutAmounts: "\(corrected), to the bill's amount, split into the bill's lines.")
        }
        let When = when.prefix(1).uppercased() + when.dropFirst()
        return BillPaymentNote("\(When) was \(Money.format(paid)), not the bill's \(Money.format(bill.total)), so it's left as it is.",
                               withoutAmounts: "\(When) was a different amount from the bill, so it's left as it is.")
    }

    /// A payment from a statement near the payment due on `nominal` that nothing is matched to and you haven't split,
    /// which the import's matching (`Importer.match`) now gives to that payment, the nearest first. Near counts from
    /// the nearer of the day it was planned for and the day you moved it to, as the import does.
    func unmatchedPayment(of r: RecurringRule, due nominal: Day, calendar cal: BusinessCalendar) -> Int? {
        let reach = Self.rematchReach
        let o = r.occurrence(due: nominal, calendar: cal)
        func away(_ i: Int) -> Int { o?.daysAway(from: transactions[i].date) ?? abs(transactions[i].date.days(until: nominal)) }
        let near = transactions.indices.filter { i in
            let t = transactions[i]
            return t.accountID == r.accountID && !t.isLinked && !t.isTransfer && !t.isManual && !t.isSplit && away(i) <= reach
        }.sorted { away($0) < away($1) }
        for i in near {
            var t = transactions[i]
            Importer.match(&t, in: self, calendar: cal, already: transactions.filter { !$0.isManual && $0.id != t.id })
            if t.ruleID == r.id && t.fulfills == nominal { return i }
        }
        return nil
    }

    public mutating func deleteBill(_ id: UUID, rule: UUID) {
        guard let i = rules.firstIndex(where: { $0.id == rule }) else { return }
        rules[i].bills?.removeAll { $0.id == id }
        refreshBillEstimates()
    }
}

// MARK: - History

/// One bill, summed up for the history.
public struct BillSummary: Identifiable, Hashable, Sendable {
    public var bill: Bill
    public var usage: Cents
    public var fees: Cents
    public var tax: Cents
    /// Use and the all-in price per unit (usage lines only), by meter.
    public var meters: [MeterUse]
    public var id: UUID { bill.id }
    public var total: Cents { usage + fees + tax }

    public struct MeterUse: Hashable, Sendable {
        public var meter: BillMeter
        public var used: Double
        /// Cents per unit for the usage lines on this meter.
        public var price: Double?
    }
}

/// A price on the bill that changed from one bill to the next.
public struct RateChange: Identifiable, Hashable, Sendable {
    public var line: String
    public var date: Day
    public var from: Double
    public var to: Double
    /// e.g. "kWh", or "day".
    public var per: String
    public var id: String { "\(line)|\(date)" }
    public var change: Double { from == 0 ? 0 : to / from - 1 }
}

extension RecurringRule {
    public func billSummaries() -> [BillSummary] {
        guard let t = bill else { return [] }
        let kind = Dictionary(uniqueKeysWithValues: t.lines.map { ($0.id, $0) })
        return (bills ?? []).sorted { $0.date < $1.date }.map { b in
            var usage = 0, fees = 0, tax = 0
            for l in b.lines {
                guard let tl = l.billLineID.flatMap({ kind[$0] }) else { fees += l.amount; continue }
                if tl.basis == .tax { tax += l.amount } else if tl.isUsage { usage += l.amount } else { fees += l.amount }
            }
            let meters = t.meters.compactMap { m -> BillSummary.MeterUse? in
                guard let used = b.reading(m.id) else { return nil }
                let cost = b.lines.filter { l in l.billLineID.flatMap { kind[$0] }.map { $0.isUsage && $0.meterID == m.id } ?? false }
                    .reduce(0) { $0 + $1.amount }
                return .init(meter: m, used: used, price: used > 0 && cost > 0 ? Double(cost) / used : nil)
            }
            return BillSummary(bill: b, usage: usage, fees: fees, tax: tax, meters: meters)
        }
    }

    /// Unit prices on the bills (per kWh, per day…) that changed by more than 1%, newest first. Lines under $5 are
    /// left out: rounded to the cent, their price per unit is too rough to compare.
    public func rateChanges() -> [RateChange] {
        var last: [String: Double] = [:]
        var out: [RateChange] = []
        for b in (bills ?? []).sorted(by: { $0.date < $1.date }) {
            for l in b.lines {
                guard let q = l.quantity, q > 0, let u = l.unit, !u.isEmpty, abs(l.amount) >= 500 else { continue }
                let price = (Double(l.amount) / q * 10_000).rounded() / 10_000
                let key = "\(l.name)|\(u)"
                if let prev = last[key], abs(price - prev) / max(abs(prev), 0.0001) > 0.01 {
                    out.append(RateChange(line: l.name, date: b.date, from: prev, to: price, per: u))
                }
                last[key] = price
            }
        }
        return out.reversed()
    }
}
