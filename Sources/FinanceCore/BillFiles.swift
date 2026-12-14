import Foundation

// Bill files: one utility bill in a small JSON format (docs/bill-format.md), written by you, a script or Claude
// from a PDF. The app files it on the recurring item it belongs to (`RecurringRule.bills`), linking each line to
// the item's bill template by name, and refits the estimate.

/// A bill file. Amounts are in dollars, as printed.
public struct BillFile: Codable, Hashable, Sendable {
    public static let formatName = "finances-bill"
    /// Always "finances-bill".
    public var format: String
    public var version: Int
    /// Who it's from: the name of the recurring item, e.g. "Enmax" or "City of Calgary".
    public var biller: String
    /// The statement date.
    public var date: Day
    /// The days it covers.
    public var from: Day?
    public var to: Day?
    /// Use on each meter, e.g. 640 kWh.
    public var readings: [BillFileReading]?
    public var lines: [BillFileLine]
    /// The amount due for this bill's charges (not a balance carried forward).
    public var total: Double
    public var source: String?
    public var note: String?
    /// The bill itself: a PDF on this Mac, copied in when the bill is filed.
    public var document: String?

    public init(biller: String, date: Day, from: Day? = nil, to: Day? = nil, readings: [BillFileReading]? = nil,
                lines: [BillFileLine], total: Double, source: String? = nil, note: String? = nil) {
        format = BillFile.formatName; version = 1
        self.biller = biller; self.date = date; self.from = from; self.to = to; self.readings = readings
        self.lines = lines; self.total = total; self.source = source; self.note = note
    }

    public var totalCents: Cents { Receipts.cents(total) }
}

public struct BillFileReading: Codable, Hashable, Sendable {
    /// The meter's name on the template, e.g. "Electricity". May be left out when the template has one meter.
    public var meter: String?
    public var amount: Double
    /// e.g. "kWh". Only for reading the file; the meter keeps its own unit.
    public var unit: String?
    public init(meter: String? = nil, amount: Double, unit: String? = nil) { self.meter = meter; self.amount = amount; self.unit = unit }
}

public struct BillFileLine: Codable, Hashable, Sendable {
    /// As you'd call it, e.g. "Energy charge".
    public var name: String
    /// The template line it is, when its name differs, e.g. "Electricity › Energy charge" or "Energy charge".
    public var line: String?
    /// Negative for a credit.
    public var amount: Double
    public var quantity: Double?
    public var unit: String?
    public init(name: String, line: String? = nil, amount: Double, quantity: Double? = nil, unit: String? = nil) {
        self.name = name; self.line = line; self.amount = amount; self.quantity = quantity; self.unit = unit
    }
}

public enum BillFileError: LocalizedError {
    case notABill
    case unsupportedVersion(Int)
    case problems([String])
    public var errorDescription: String? {
        switch self {
        case .notABill: "It isn't a bill file."
        case .unsupportedVersion(let v): "It's bill format version \(v); this app reads version 1."
        case .problems(let p): p.joined(separator: " ")
        }
    }
}

/// What filing a bill did.
public struct BillFiling: Equatable, Sendable {
    public var ruleID: UUID
    public var ruleName: String
    public var billID: UUID
    /// A bill with that date was already there and was replaced.
    public var replaced: Bool
    /// Lines that didn't match a line of the template (one-off charges, or a name to fix).
    public var unlinked: [String]
    /// What happened to its payment, when that was already recorded.
    public var payment: String? = nil
    /// The same without the payment's amount, for an assistant that hasn't been let see transactions.
    public var paymentWithoutAmounts: String? = nil
}

public enum BillFiles {
    public static func isBill(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return obj["format"] as? String == BillFile.formatName
    }

    /// Reads and checks a bill file: its lines must add up to the total, to the cent.
    public static func read(_ data: Data) throws -> BillFile {
        guard isBill(data) else { throw BillFileError.notABill }
        let b: BillFile
        do { b = try JSONDecoder().decode(BillFile.self, from: data) }
        catch { throw BillFileError.problems(["It couldn't be read: \(Receipts.describe(error))"]) }
        guard b.version == 1 else { throw BillFileError.unsupportedVersion(b.version) }
        if let past = Receipts.pastLargest([b.total] + b.lines.map(\.amount)) { throw BillFileError.problems([past]) }
        var problems: [String] = []
        if b.biller.trimmingCharacters(in: .whitespaces).isEmpty { problems.append("It has no biller.") }
        if b.lines.isEmpty { problems.append("It has no lines.") }
        let sum = b.lines.reduce(0) { $0 + Receipts.cents($1.amount) }
        if sum != b.totalCents {
            problems.append("Its lines add up to \(Money.format(sum)), not the total of \(Money.format(b.totalCents)).")
        }
        if let f = b.from, let t = b.to, t < f { problems.append("Its period ends before it starts.") }
        if !problems.isEmpty { throw BillFileError.problems(problems) }
        return b
    }

    /// Quantities on a bill's lines less than this apart are the same use: less than half a hundredth, as printed.
    public static let sameUseWithin = 0.005

    /// A meter's use from the quantities on a bill's lines charged by what it used, in its unit, zero included:
    /// - all the same (energy and delivery both per kWh): that quantity;
    /// - otherwise the lines for what you use (`isUsage`) are prices in tiers, added up, and the others (delivery,
    ///   transmission) charge on the whole use. Those must agree.
    /// Nil when no line gives one, or when they don't agree: then only a reading says.
    static func use(of m: BillMeter, in lines: [LineItem], template t: BillTemplate) -> Double? {
        let metered = lines.compactMap { x -> (q: Double, tier: Bool)? in
            guard let q = x.quantity, q >= 0, let tl = t.lines.first(where: { $0.id == x.billLineID }), tl.basis.needsMeter,
                  tl.meterID == m.id, x.unit.map({ Catalog.key($0) == Catalog.key(m.unit) }) ?? true else { return nil }
            return (q, tl.isUsage)
        }
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < sameUseWithin }
        guard let first = metered.first else { return nil }
        if metered.allSatisfy({ same($0.q, first.q) }) { return first.q }
        let tiers = metered.filter(\.tier).map(\.q), whole = metered.filter { !$0.tier }.map(\.q)
        let tiered = tiers.isEmpty ? nil : tiers.reduce(0, +)
        guard let w = whole.first else { return tiered }
        guard whole.allSatisfy({ same($0, w) }), tiered.map({ same($0, w) }) ?? true else { return nil }
        return w
    }

    public static func encode(_ b: BillFile) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(b)
    }
}

extension AppData {
    /// The recurring item a bill is from: the same name, or failing that the only billed item whose name
    /// contains the biller's (or the other way round).
    public func billRule(for biller: String) -> RecurringRule? {
        let k = Catalog.key(biller)
        guard !k.isEmpty else { return nil }
        if let r = rules.first(where: { Catalog.key($0.name) == k }) { return r }
        let near = rules.filter { $0.hasBill && (Catalog.key($0.name).contains(k) || k.contains(Catalog.key($0.name))) }
        return near.count == 1 ? near[0] : nil
    }

    /// Checks a bill file against the data without filing it: the problems that would stop it.
    public func billProblems(_ b: BillFile) -> [String] {
        guard let r = billRule(for: b.biller) else {
            let names = rules.filter(\.hasBill).map(\.name)
            return ["No scheduled item is called “\(b.biller)”." + (names.isEmpty ? "" : " Items with a bill template: \(names.joined(separator: ", ")).")]
        }
        guard let t = r.bill, !t.lines.isEmpty else {
            return ["\(r.name) has no bill template yet; set one up on the Bills screen first."]
        }
        var out: [String] = []
        for reading in b.readings ?? [] {
            if meter(for: reading, in: t) == nil {
                out.append("\(r.name) has no meter called “\(reading.meter ?? "")” (it has \(t.meters.map(\.name).joined(separator: ", ")).")
            }
        }
        return out
    }

    func meter(for reading: BillFileReading, in t: BillTemplate) -> BillMeter? {
        guard let name = reading.meter, !name.isEmpty else { return t.meters.count == 1 ? t.meters[0] : nil }
        let k = Catalog.key(name)
        return t.meters.first { Catalog.key($0.name) == k || Catalog.key($0.unit) == k }
    }

    /// The template line a bill line is: by `line`, then by `name`; "Meter › Line" picks among lines of the same name.
    func templateLine(for l: BillFileLine, in t: BillTemplate) -> BillLine? {
        for text in [l.line, l.name].compactMap({ $0 }) {
            let parts = text.replacingOccurrences(of: ">", with: "›").split(separator: "›").map { Catalog.key(String($0)) }
            guard let last = parts.last, !last.isEmpty else { continue }
            var cands = t.lines.filter { Catalog.key($0.name) == last }
            if parts.count > 1 {
                let m = parts[parts.count - 2]
                cands = cands.filter { line in t.meters.first { $0.id == line.meterID }.map { Catalog.key($0.name) == m } ?? false }
            }
            if cands.count == 1 { return cands[0] }
        }
        return nil
    }

    /// Files a bill on its recurring item, replacing one with the same date, and refits the estimate. Given
    /// `followTermOn` (today), a bill for a whole term moves the payment to the day its term starts.
    public mutating func fileBill(_ b: BillFile, document: String? = nil, followTermOn today: Day? = nil) throws -> BillFiling {
        let problems = billProblems(b)
        guard problems.isEmpty, let r = billRule(for: b.biller), let t = r.bill else { throw BillFileError.problems(problems) }
        var readings = (b.readings ?? []).compactMap { x in meter(for: x, in: t).map { MeterReading(meterID: $0.id, amount: x.amount) } }
        var unlinked: [String] = []
        let lines = b.lines.map { l -> LineItem in
            let tl = templateLine(for: l, in: t)
            if tl == nil { unlinked.append(l.name) }
            let unit = l.unit ?? (l.quantity != nil ? tl?.meterID.flatMap { id in t.meters.first { $0.id == id }?.unit } : nil)
            return LineItem(name: tl?.name ?? l.name, amount: Receipts.cents(l.amount), quantity: l.quantity, unit: unit, billLineID: tl?.id)
        }
        // A meter the bill gives no reading for: its use is what its usage lines say they charged for (#202).
        for m in t.meters where !readings.contains(where: { $0.meterID == m.id }) {
            if let used = BillFiles.use(of: m, in: lines, template: t) { readings.append(MeterReading(meterID: m.id, amount: used)) }
        }
        let existing = (r.bills ?? []).first { $0.date == b.date }
        var bill = Bill(id: existing?.id ?? UUID(), date: b.date, from: b.from, to: b.to, readings: readings, lines: lines,
                        note: [b.note, b.source.map { "From \($0)" }].compactMap { $0 }.joined(separator: " · "))
        if bill.note.isEmpty, let n = existing?.note { bill.note = n }
        bill.document = document ?? existing?.document
        let payment = saveBillNoting(bill, rule: r.id, followTermOn: today)
        return BillFiling(ruleID: r.id, ruleName: r.name, billID: bill.id, replaced: existing != nil, unlinked: unlinked,
                          payment: payment?.text, paymentWithoutAmounts: payment?.withoutAmounts)
    }
}
