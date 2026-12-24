import Foundation

// Which catalogue items the Items screen lists, and in what order. Search, category and order work together: an item
// has to match both the search and the category, and the order is put on what's left.

/// A catalogue item with every time it was bought or returned.
public struct ItemHistory: Identifiable, Hashable, Sendable {
    public let item: CatalogItem
    /// Bought and returned, oldest first.
    public let history: [Purchase]
    /// Bought only, oldest first.
    public let purchases: [Purchase]
    public var id: UUID { item.id }
    public var last: Purchase? { purchases.last }
    /// Less what came back for returns.
    public var spent: Cents { history.reduce(0) { $0 + $1.cost } }
    /// Last price against the first, 0.1 for 10% more. Nil when it was bought less than twice.
    public var change: Double? {
        guard purchases.count > 1, let f = purchases.first?.unitPrice, let l = purchases.last?.unitPrice, f > 0 else { return nil }
        // Not l / f - 1, which rounds a rise and a drop of the same size differently, so they wouldn't tie.
        return (l - f) / f
    }

    /// `history` oldest first.
    public init(item: CatalogItem, history: [Purchase]) {
        self.item = item; self.history = history; purchases = history.filter { !$0.isReturn }
    }
}

/// What the list is narrowed to and how it's ordered.
public struct ItemList: Hashable, Sendable {
    public enum Order: Hashable, Sendable {
        /// Most recently bought first, then the ones never bought.
        case recent
        /// Most spent in the period first. Only what was bought or returned in it is listed.
        case mostSpent
        /// Furthest from its first price first, up or down alike. Without two prices to compare, an item goes last.
        case priceChange
    }

    public enum CategoryFilter: Hashable, Sendable {
        case all
        case noCategory
        /// Filed under this category or one inside it.
        case only(UUID)

        /// The filter while its category is still there, and every category once it's been deleted.
        public func current(in data: AppData) -> CategoryFilter {
            if case .only(let id) = self, data.category(id) == nil { return .all }
            return self
        }
    }

    public var search: String
    public var category: CategoryFilter
    public var order: Order

    public init(search: String = "", category: CategoryFilter = .all, order: Order = .recent) {
        self.search = search; self.category = category; self.order = order
    }

    /// Whether there's anything to search for: spaces and punctuation alone find everything.
    public var isSearching: Bool { !Catalog.key(search).isEmpty }

    /// Whether items could be left out by the search or the category.
    public func isNarrowed(in data: AppData) -> Bool { isSearching || category.current(in: data) != .all }

    /// The items to list, in order. `histories` are `data.itemHistories()`, and `spending` the period's.
    public func rows(_ histories: [ItemHistory], spending: ItemSpending, in data: AppData) -> [ItemHistory] {
        let matching = matches(histories, in: data)
        switch order {
        case .recent:
            return matching.sorted(by: Self.boughtLater)
        case .mostSpent:
            let byID = Dictionary(matching.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return spending.items.compactMap { byID[$0.itemID] }
        case .priceChange:
            return matching.sorted { a, b in
                switch (a.change.map(abs), b.change.map(abs)) {
                case let (x?, y?) where x != y: x > y
                case (_?, nil): true
                case (nil, _?): false
                default: Self.boughtLater(a, b)
                }
            }
        }
    }

    func matches(_ histories: [ItemHistory], in data: AppData) -> [ItemHistory] {
        let key = Catalog.key(search)
        let named = key.isEmpty ? histories : histories.filter { h in
            Catalog.key(h.item.name).contains(key) || h.item.aliases.contains { Catalog.key($0).contains(key) }
        }
        switch category.current(in: data) {
        case .all:
            return named
        case .noCategory:
            // An item whose category is gone has none either.
            let known = Set(data.categories.map(\.id))
            return named.filter { h in !(h.item.categoryID.map(known.contains) ?? false) }
        case .only(let id):
            let inside = Set([id] + data.descendants(of: id).map(\.id))
            return named.filter { h in h.item.categoryID.map(inside.contains) ?? false }
        }
    }

    private static func boughtLater(_ a: ItemHistory, _ b: ItemHistory) -> Bool {
        switch (a.last?.date, b.last?.date) {
        case let (x?, y?) where x != y: x > y
        case (_?, nil): true
        case (nil, _?): false
        default: a.item.name > b.item.name
        }
    }
}

extension ItemSpending {
    /// What was spent in the period on these items together.
    public func spent(on rows: [ItemHistory]) -> Cents {
        let ids = Set(rows.map(\.id))
        return items.reduce(0) { ids.contains($1.itemID) ? $0 + $1.spent : $0 }
    }
}

extension AppData {
    /// Every catalogue item with its purchases and returns, in the catalogue's order: one read of the transactions for
    /// all of them, where `history(of:)` reads them all for one item.
    public func itemHistories() -> [ItemHistory] {
        var bought: [UUID: [Purchase]] = [:]
        for t in transactions {
            for l in t.lines ?? [] {
                if let id = l.itemID { bought[id, default: []].append(purchase(of: l, on: t)) }
            }
        }
        return catalog.map { ItemHistory(item: $0, history: (bought[$0.id] ?? []).sorted { $0.date < $1.date }) }
    }

    /// The categories the list can usefully be narrowed to, in the order they're shown: those with items in them. One
    /// that only holds another with the same items is left out. `keeping` is the one picked, listed whatever is in it.
    public func itemCategories(keeping: ItemList.CategoryFilter = .all) -> [Category] {
        var filed: [UUID: Int] = [:]
        for i in catalog { if let id = i.categoryID { filed[id, default: 0] += 1 } }
        func count(_ id: UUID) -> Int { (filed[id] ?? 0) + children(of: id).reduce(0) { $0 + count($1.id) } }
        return categoriesInTreeOrder().map(\.category).filter { c in
            if keeping == .only(c.id) { return true }
            let all = count(c.id)
            return all > 0 && !children(of: c.id).contains { count($0.id) == all }
        }
    }

    /// Whether any item has no category, or one that's gone.
    public var hasItemsWithoutCategory: Bool { catalog.contains { category($0.categoryID) == nil } }
}
