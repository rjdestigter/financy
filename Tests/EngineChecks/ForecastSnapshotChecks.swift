import Foundation
import FinanceCore

/// The whole forecast of the made-up households, item by item and day by day, pinned as a digest. A change to the
/// forecast's code that shouldn't move a figure (a refactor) keeps every digest. One that should re-pins them: run with
/// FORECAST_SNAPSHOT_DUMP=<folder> before and after to see what moved, then copy the new digests in.
struct ForecastSnapshotChecks {
    struct Case {
        var name: String
        var data: AppData
        var today: Day
        /// Nil: the plan's own length, as the Retirement screen forecasts it.
        var months: Int?
    }

    static let todays = [Day(2026, 12, 7), Day(2026, 12, 31), Day(2027, 2, 28)]

    /// Item count and digest, per case, taken on main before the forecast was split into steps (Quebec after its own pay rules).
    static let pinned: [String: (items: Int, digest: UInt64)] = [
        "demo 2026-12-07": (2167, 0xda833869924f593b),
        "demo plan 2026-12-07": (19928, 0x9e3c7b8d77fc6d11),
        "quebec 2026-12-07": (2166, 0xf1e3ee2dd6f7583e),
        "playToShort 2026-12-07": (2150, 0x6282230562cd4b5b),
        "playToShort plan 2026-12-07": (20354, 0x44b23c44764ce0ff),
        "sample 2026-12-07": (2157, 0xf35328e5293177e4),
        "couple plan 2026-12-07": (1955, 0x179c9f12776c82dc),
        "demo 2026-12-31": (2185, 0x4f76cec2b732f35e),
        "demo plan 2026-12-31": (19973, 0x93703be6f69be017),
        "quebec 2026-12-31": (2185, 0x4ed9119bf63baf5b),
        "playToShort 2026-12-31": (2125, 0xb8cafa6dcbc5ec68),
        "playToShort plan 2026-12-31": (20114, 0x5cfbec11db241771),
        "sample 2026-12-31": (2163, 0xa2794531c88829d6),
        "couple plan 2026-12-31": (1956, 0xa5db02ab25489a6e),
        "demo 2027-02-28": (2177, 0xb09fb1544bdb4550),
        "demo plan 2027-02-28": (19820, 0x74513ba96c236f38),
        "quebec 2027-02-28": (2176, 0xd6cccee13ee1410),
        "playToShort 2027-02-28": (2117, 0x174712f74c2c377b),
        "playToShort plan 2027-02-28": (20040, 0x825922297a37cd72),
        "sample 2027-02-28": (2158, 0x39482dd38dc4ef9d),
        "couple plan 2027-02-28": (1930, 0xa6f278ee9676f01f),
    ]

    static let households = ["demo", "quebec", "playToShort", "sample", "couple"]

    /// A household's cases: each today, over 60 months, and over its retirement plan's length when it has one.
    static func cases(_ household: String) -> [Case] {
        todays.flatMap { today -> [Case] in
            let data: AppData? = switch household {
            case "demo": Demo.make(today: today)
            case "quebec": AppStates.quebec.make(today)
            case "playToShort": AppStates.playToShort.make(today)
            case "sample": Sample.make()
            default: CoupleChecks().household(CoupleChecks().alex, CoupleChecks().sam).data
            }
            guard let data else { return [] }
            let short = household == "couple" ? [] : [Case(name: "\(household) \(today)", data: data, today: today, months: 60)]
            let plan = ["demo", "playToShort", "couple"].contains(household)
                ? [Case(name: "\(household) plan \(today)", data: data, today: today, months: nil)] : []
            return short + plan
        }
    }

    static func projection(_ c: Case) -> Projection {
        if c.months == nil, let p = c.data.playProjection(today: c.today) { return p }
        return ProjectionEngine.project(c.data, today: c.today, months: c.months ?? 60)
    }

    func unchanged(_ household: String) {
        let folder = ProcessInfo.processInfo.environment["FORECAST_SNAPSHOT_DUMP"]
        var lines: [String] = []
        for c in Self.cases(household) {
            let p = Self.projection(c)
            let text = Self.dump(p, data: c.data)
            let digest = Self.fnv1a(text)
            if let folder {
                let file = c.name.replacingOccurrences(of: " ", with: "_") + ".txt"
                try? text.write(toFile: (folder as NSString).appendingPathComponent(file), atomically: true, encoding: .utf8)
            }
            lines.append("        \"\(c.name)\": (\(p.items.count), 0x\(String(digest, radix: 16))),")
            guard let pin = Self.pinned[c.name] else { expect(false, "\(c.name) isn't pinned"); continue }
            expect(pin.items == p.items.count && pin.digest == digest,
                   "\(c.name): \(p.items.count) items, digest 0x\(String(digest, radix: 16)); "
                   + "pinned \(pin.items), 0x\(String(pin.digest, radix: 16))")
        }
        if folder != nil || Self.pinned.isEmpty { print(lines.joined(separator: "\n")) }
    }

    // MARK: - The text a digest is taken of

    /// Every item, skipped item, short day and day's balance, with ids written by what they name in the data file, as
    /// the made-up households get new ones each time they're made.
    static func dump(_ p: Projection, data: AppData) -> String {
        let names = UUIDNames(data)
        func n(_ id: UUID?) -> String { id.map { names.name($0) } ?? "-" }
        func row(_ it: ProjectedItem) -> String {
            let lines = (it.lines ?? []).map { l in
                let quantity = l.quantity.map { "\($0)" } ?? "-"
                return "\(l.name)=\(l.amount)/\(n(l.categoryID))/\(quantity)\(l.unit ?? "")/\(n(l.billLineID))/\(n(l.itemID))"
            }
            let flags = [it.isEstimate, it.isTransfer, it.isLate, it.comesWithPay].map { $0 ? "1" : "0" }.joined()
            return [
                "\(it.date)", "\(it.nominal)", source(it.source, names), names.text(it.id), it.name, names.text(it.detail),
                n(it.accountID), "\(it.amount)", n(it.toAccountID), n(it.categoryID), flags, it.movedReason ?? "-",
                n(it.billID), lines.joined(separator: ";"),
            ].joined(separator: " | ")
        }
        var out = ["today \(p.today) through \(p.through) scenario \(p.scenario)", "items \(p.items.count)"]
        out += ordered(p.items, names).map(row)
        out.append("skipped \(p.skipped.count)")
        out += ordered(p.skipped, names).map(row)
        out.append("short " + p.shortfalls.map { "\($0)" }.joined(separator: ","))
        for a in data.accounts {
            guard let pts = p.daily[a.id] else { continue }
            out.append("daily \(n(a.id)) \(pts.first.map { "\($0.day)" } ?? "-") " + pts.map { "\($0.balance)" }.joined(separator: ","))
        }
        if let b = p.budgetSpending {
            out.append("budget \(n(b.accountID)) \(b.replaced.map(n).sorted()) \(b.estimatePerMonth) \(b.plannedThisMonth) "
                + "\(b.leftThisMonth) \(b.notPlannedPerMonth) \(b.notPlannedThisMonth) \(b.paceExtra) "
                + "\(b.firstMonthWithoutPlans.map { "\($0)" } ?? "-") \(b.countedOnTop.keys.map(n).sorted())")
        }
        if let m = p.mortgage { out.append("mortgage \(m.rows.count) \(m.payoffDate.map { "\($0)" } ?? "-")") }
        return out.joined(separator: "\n")
    }

    /// The forecast's own order, by day, money in first, then name. Items alike in all three come in an order the ids
    /// can decide, which differs each time the households are made, so those go by their text.
    static func ordered(_ items: [ProjectedItem], _ names: UUIDNames) -> [ProjectedItem] {
        let ids = items.map { names.text($0.id) }
        return items.indices.sorted { a, b in
            let x = items[a], y = items[b]
            let kx = (x.date, x.amount > 0 ? 0 : 1, x.name), ky = (y.date, y.amount > 0 ? 0 : 1, y.name)
            return kx != ky ? kx < ky : ids[a] != ids[b] ? ids[a] < ids[b] : a < b
        }.map { items[$0] }
    }

    /// Where an item comes from, without what a retirement item is (that's in its id and name).
    static func source(_ s: ProjectedItem.Source, _ names: UUIDNames) -> String {
        switch s {
        case .rule(let id): "rule \(names.name(id))"
        case .mortgagePayment: "mortgage"
        case .mortgageExtra(let id): "extra \(names.name(id))"
        case .cardPayment(let id): "card \(names.name(id))"
        case .interest(let id): "interest \(names.name(id))"
        case .retirement: "retirement"
        case .budget: "budget"
        }
    }

    /// FNV-1a, 64 bits: the same text gives the same digest in every run, unlike `Hasher`.
    static func fnv1a(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return h
    }

    /// Names each id in a data file by the order it's first met in, walking the file's arrays in order. Ids made while
    /// the forecast runs (a pay's lines) and ids only found as a dictionary's keys aren't named.
    struct UUIDNames {
        var names: [UUID: String] = [:]

        init(_ data: AppData) { walk(data) }

        private mutating func walk(_ value: Any) {
            if let id = value as? UUID {
                if names[id] == nil { names[id] = "#\(names.count)" }
                return
            }
            let m = Mirror(reflecting: value)
            if m.displayStyle == .dictionary || m.displayStyle == .set { return }
            for child in m.children { walk(child.value) }
        }

        func name(_ id: UUID) -> String { names[id] ?? "#?" }

        /// A text with each id in it named.
        func text(_ s: String) -> String {
            s.replacing(/[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/) { m in
                UUID(uuidString: String(m.output)).map(name) ?? String(m.output)
            }
        }
    }
}
