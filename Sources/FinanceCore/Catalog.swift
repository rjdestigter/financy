import Foundation

// The item catalogue: the things you buy, each with the ways it's written on receipts. Lines on transactions
// link to an item (`LineItem.itemID`), which gives each item a history of what you paid and how often.

public struct CatalogItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// What you call it, e.g. "Milk 2% 4L".
    public var name: String
    /// Where its lines are filed when they don't say.
    public var categoryID: UUID?
    /// What a quantity counts, e.g. "jug", "kg".
    public var unit: String?
    /// Other ways it's written, e.g. "KS MLK 2% 4L". Matched without case, spaces or punctuation.
    public var aliases: [String]
    public var note: String

    public init(id: UUID = UUID(), name: String, categoryID: UUID? = nil, unit: String? = nil, aliases: [String] = [],
                note: String = "") {
        self.id = id; self.name = name; self.categoryID = categoryID; self.unit = unit; self.aliases = aliases; self.note = note
    }
}

public enum Catalog {
    /// Line names that are taxes, never items.
    public static let taxNames: Set<String> = ["gst", "pst", "hst", "qst", "tax", "taxes", "sales tax", "gst hst", "gst pst"]

    /// How text is compared: lower case, letters, digits, % and . only, single spaces.
    public static func key(_ text: String) -> String {
        let kept = text.lowercased().map { c -> Character in
            c.isLetter || c.isNumber || c == "%" || c == "." ? c : " "
        }
        return String(kept).split(separator: " ").joined(separator: " ")
    }
}

/// One time an item was bought, or returned.
public struct Purchase: Identifiable, Hashable, Sendable {
    public var date: Day
    public var payee: String
    public var transactionID: UUID
    public var line: LineItem
    /// What it added to what was spent on the item: negative when money came back.
    public var cost: Cents
    public var isReturn: Bool { cost < 0 }
    public var id: UUID { line.id }
    /// Per unit when the line has a quantity, otherwise the line's amount. Positive for a return too.
    public var unitPrice: Double { abs(line.unitPrice ?? Double(line.amount)) }
}

/// Lines on transactions that aren't linked to an item, grouped by how they're written.
public struct UnlinkedLine: Identifiable, Hashable, Sendable {
    public var key: String
    public var name: String
    public var count: Int
    public var total: Cents
    public var last: Day
    public var categoryID: UUID?
    public var id: String { key }
}

/// What was spent on each catalogue item in a period, and on lines that aren't linked to one, from the lines recorded.
public struct ItemSpending: Sendable {
    public struct Row: Identifiable, Hashable, Sendable {
        public var itemID: UUID
        /// Less what came back in the period.
        public var spent: Cents
        public var bought: Int
        public var returned: Int
        public var id: UUID { itemID }
    }

    public var period: SpendingPeriod
    /// Items bought or returned in the period, most spent first.
    public var items: [Row]
    /// Lines in the period that aren't linked to an item, less what came back. Taxes and bill lines aren't counted.
    public var notInCatalogue: Cents
    /// What the period's item lines came to, catalogued or not.
    public var total: Cents { items.reduce(notInCatalogue) { $0 + $1.spent } }
    public var bought: Int { items.reduce(0) { $0 + $1.bought } }
}

extension Transaction {
    /// What a line cost. Lines go the same way as their transaction, so one on a refund is money back.
    func cost(of line: LineItem) -> Cents { amount > 0 ? -line.amount : line.amount }
}

extension AppData {
    public var catalog: [CatalogItem] { items ?? [] }

    public func item(_ id: UUID?) -> CatalogItem? { id.flatMap { i in catalog.first { $0.id == i } } }

    /// The item this text names: its name or one of its aliases.
    public func item(matching text: String) -> CatalogItem? {
        let k = Catalog.key(text)
        guard !k.isEmpty else { return nil }
        return catalog.first { c in Catalog.key(c.name) == k || c.aliases.contains { Catalog.key($0) == k } }
    }

    @discardableResult
    public mutating func addItem(name: String, categoryID: UUID? = nil, unit: String? = nil, aliases: [String] = []) -> UUID {
        if let existing = item(matching: name) { return existing.id }
        let c = CatalogItem(name: name.trimmingCharacters(in: .whitespaces), categoryID: categoryID,
                            unit: unit.flatMap { $0.isEmpty ? nil : $0 },
                            aliases: aliases.filter { Catalog.key($0) != Catalog.key(name) })
        items = catalog + [c]
        linkLines()
        return c.id
    }

    public mutating func updateItem(_ id: UUID, _ change: (inout CatalogItem) -> Void) {
        guard var list = items, let i = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[i])
        items = list
        linkLines()
    }

    /// Adds another way of writing an item and links the lines written that way.
    public mutating func addAlias(_ text: String, to id: UUID) {
        updateItem(id) { c in
            let k = Catalog.key(text)
            guard !k.isEmpty, Catalog.key(c.name) != k, !c.aliases.contains(where: { Catalog.key($0) == k }) else { return }
            c.aliases.append(text)
        }
    }

    /// Moves everything about `from` to `into`: its name and aliases become aliases, its lines link to `into`.
    public mutating func mergeItem(_ from: UUID, into: UUID) {
        guard from != into, let src = item(from), item(into) != nil else { return }
        relinkLines { $0 == from ? into : $0 }
        items = catalog.filter { $0.id != from }
        for a in [src.name] + src.aliases { addAlias(a, to: into) }
    }

    /// Removes an item; its lines stay, unlinked.
    public mutating func deleteItem(_ id: UUID) {
        relinkLines { $0 == id ? nil : $0 }
        items = catalog.filter { $0.id != id }
    }

    mutating func relinkLines(_ f: (UUID) -> UUID?) {
        for i in transactions.indices {
            guard var ls = transactions[i].lines, ls.contains(where: { $0.itemID != nil }) else { continue }
            for k in ls.indices { if let id = ls[k].itemID { ls[k].itemID = f(id) } }
            transactions[i].lines = ls
        }
    }

    /// Links every unlinked line whose name matches an item, filing it under the item's category if it has none.
    public mutating func linkLines() {
        guard !catalog.isEmpty else { return }
        for i in transactions.indices {
            guard var ls = transactions[i].lines, ls.contains(where: { $0.itemID == nil && $0.billLineID == nil }) else { continue }
            var changed = false
            for k in ls.indices where ls[k].itemID == nil && ls[k].billLineID == nil {
                guard let c = item(matching: ls[k].name) else { continue }
                ls[k].itemID = c.id
                if ls[k].categoryID == nil, let cat = c.categoryID, cat != transactions[i].categoryID { ls[k].categoryID = cat }
                changed = true
            }
            if changed { transactions[i].lines = ls }
        }
    }

    /// Every time an item was bought or returned, oldest first.
    public func history(of id: UUID) -> [Purchase] {
        transactions.flatMap { t in
            (t.lines ?? []).filter { $0.itemID == id }.map { purchase(of: $0, on: t) }
        }
        .sorted { $0.date < $1.date }
    }

    func purchase(of line: LineItem, on t: Transaction) -> Purchase {
        Purchase(date: t.date, payee: t.payee, transactionID: t.id, line: line, cost: t.cost(of: line))
    }

    /// Every time an item was bought, oldest first.
    public func purchases(of id: UUID) -> [Purchase] { history(of: id).filter { !$0.isReturn } }

    /// What each item cost in a period in these accounts, and the lines not linked to one as a single figure, so the
    /// two add up.
    public func itemSpending(in period: SpendingPeriod, accounts: AccountFilter = .all) -> ItemSpending {
        var rows: [UUID: ItemSpending.Row] = [:]
        var loose: Cents = 0
        let parts = splitPartCategories
        let names = Dictionary(catalog.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        for t in transactions where period.contains(t.date) && accounts.includes(t.accountID) {
            for l in t.lines ?? [] {
                let cost = t.cost(of: l)
                // A line still pointing at an item that's gone counts as not in the catalogue.
                if let id = l.itemID, names[id] != nil {
                    var r = rows[id] ?? ItemSpending.Row(itemID: id, spent: 0, bought: 0, returned: 0)
                    r.spent += cost
                    if cost < 0 { r.returned += 1 } else { r.bought += 1 }
                    rows[id] = r
                } else if couldBeItem(l, parts: parts) {
                    loose += cost
                }
            }
        }
        let items = rows.values.sorted { ($0.spent, names[$1.itemID] ?? "") > ($1.spent, names[$0.itemID] ?? "") }
        return ItemSpending(period: period, items: items, notInCatalogue: loose)
    }

    /// Mortgage payments and pay split into their parts (interest, principal, pay, tax) aren't purchases.
    var splitPartCategories: Set<UUID> { Set(categories.filter { $0.role != nil }.map(\.id)) }

    /// A line that could be an item: not a bill line, a tax, or a part of a split payment.
    func couldBeItem(_ l: LineItem, parts: Set<UUID>) -> Bool {
        l.billLineID == nil && !(l.categoryID.map(parts.contains) ?? false) && !Catalog.taxNames.contains(Catalog.key(l.name))
    }

    /// Lines not linked to an item (bill lines aside), most recent first.
    public func unlinkedLines() -> [UnlinkedLine] {
        var groups: [String: UnlinkedLine] = [:]
        let parts = splitPartCategories
        for t in transactions {
            for l in t.lines ?? [] where l.itemID == nil && couldBeItem(l, parts: parts) {
                let k = Catalog.key(l.name)
                // Discounts and refunds aren't things you buy, and a line without a name can't be added as one.
                let cost = t.cost(of: l)
                guard cost > 0, !k.isEmpty else { continue }
                var g = groups[k] ?? UnlinkedLine(key: k, name: l.name, count: 0, total: 0, last: t.date, categoryID: l.categoryID ?? t.categoryID)
                g.count += 1; g.total += cost
                if t.date >= g.last { g.last = t.date; g.name = l.name }
                groups[k] = g
            }
        }
        return groups.values.sorted { ($0.last, $0.count) > ($1.last, $1.count) }
    }

    /// The category, unless it's archived: hidden from the app's menus, so nothing new is filed under it.
    public func activeCategory(_ id: UUID?) -> UUID? {
        id.flatMap { category($0)?.isArchived == false ? $0 : nil }
    }

    /// A category in use from text: a path like "Food › Groceries" (or with ">"), or a name only one category has.
    /// An archived one is hidden from the app's menus, so it isn't found either way: a top-level archived group's
    /// path is its bare name, and would shadow a category in use with that name. `orArchived`, for looking back at
    /// past spending, finds one when no category in use goes by the text.
    public func categoryID(fromText text: String?, orArchived: Bool = false) -> UUID? {
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let want = text.replacingOccurrences(of: ">", with: "›").split(separator: "›")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.joined(separator: " › ")
        for archived in orArchived ? [false, true] : [false] {
            let pool = categories.filter { $0.isArchived == archived }
            if let c = pool.first(where: { path(of: $0.id).lowercased() == want }) { return c.id }
            let named = pool.filter { $0.name.lowercased() == want }
            if !named.isEmpty { return named.count == 1 ? named[0].id : nil }
        }
        return nil
    }
}
