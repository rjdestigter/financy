import Foundation
import FinanceCore

/// Which catalogue items the Items screen lists, and in what order (`ItemList`): search, category and order together.
/// Made-up households only.
struct ItemListChecks {
    typealias Order = ItemList.Order
    typealias Filter = ItemList.CategoryFilter

    static let food = FinanceCore.Category(name: "Food", group: "Food")
    static let groceries = FinanceCore.Category(name: "Groceries", group: "Food", parentID: food.id)
    static let takeout = FinanceCore.Category(name: "Takeout", group: "Food", parentID: food.id)
    static let home = FinanceCore.Category(name: "Home", group: "Home")
    static let supplies = FinanceCore.Category(name: "Supplies", group: "Home", parentID: home.id)
    static let fees = FinanceCore.Category(name: "Fees", group: "Fees")
    static let categories = [food, groceries, takeout, home, supplies, fees]

    let visa = Account(name: "Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 1, 1))
    let december = SpendingPeriod(.month, containing: Day(2026, 12, 7))

    /// One item with what was paid for it: each price on its day, negative for a return.
    func item(_ name: String, _ category: UUID?, aliases: [String] = [], _ paid: [(Day, Cents)]) -> (CatalogItem, [(Day, Cents)]) {
        (CatalogItem(name: name, categoryID: category, aliases: aliases), paid)
    }

    func bought(_ lines: [LineItem], on day: Day, amount: Cents) -> Transaction {
        var t = Transaction(accountID: visa.id, date: day, payee: "Corner store", amount: amount)
        t.lines = lines
        return t
    }

    func household(_ items: [(CatalogItem, [(Day, Cents)])]) -> AppData {
        var data = AppData(accounts: [visa], categories: Self.categories)
        data.items = items.map(\.0)
        data.transactions = items.flatMap { i, paid in
            paid.map { day, price in
                bought([LineItem(name: i.name, amount: abs(price), itemID: i.id)], on: day, amount: -price)
            }
        }
        return data
    }

    /// Bread up 20%, milk down 30%, soap up 20% and bought later than bread, eggs the same price, a lamp bought once, a rug
    /// never bought.
    func sample() -> AppData {
        household([
            item("Bread", Self.groceries.id, [(Day(2026, 10, 3), 500), (Day(2026, 12, 2), 600)]),
            item("Milk", Self.groceries.id, aliases: ["KS MLK 2%"], [(Day(2026, 10, 3), 1_000), (Day(2026, 11, 20), 700)]),
            item("Soap", Self.supplies.id, [(Day(2026, 9, 1), 1_000), (Day(2026, 12, 5), 1_200)]),
            item("Eggs", Self.food.id, [(Day(2026, 12, 1), 450), (Day(2026, 12, 4), 450)]),
            item("Lamp", nil, [(Day(2026, 12, 6), 4_000)]),
            item("Rug", UUID(), []),
        ])
    }

    func names(_ data: AppData, search: String = "", _ category: Filter = .all, _ order: Order = .recent) -> [String] {
        ItemList(search: search, category: category, order: order)
            .rows(data.itemHistories(), spending: data.itemSpending(in: december), in: data).map(\.item.name)
    }

    /// Most recently bought first and never bought last; the same day goes by name, as the list always has.
    func recentFirst() {
        expect(names(sample()) == ["Lamp", "Soap", "Eggs", "Bread", "Milk", "Rug"], "\(names(sample()))")
        let day = Day(2026, 12, 2)
        let tied = household([item("Apples", nil, [(day, 100)]), item("Cheese", nil, [(day, 100)]), item("Butter", nil, [(day, 100)])])
        expect(names(tied) == ["Cheese", "Butter", "Apples"], "\(names(tied))")
    }

    /// Most spent in the period first. What wasn't bought in it isn't listed, and a tie goes by name.
    func mostSpentFirst() {
        let data = sample()
        expect(names(data, .all, .mostSpent) == ["Lamp", "Soap", "Eggs", "Bread"], "\(names(data, .all, .mostSpent))")
        let day = Day(2026, 12, 2)
        let tied = household([item("Cheese", nil, [(day, 300)]), item("Apples", nil, [(day, 300)]), item("Butter", nil, [(day, 900)])])
        expect(names(tied, .all, .mostSpent) == ["Butter", "Apples", "Cheese"], "\(names(tied, .all, .mostSpent))")
    }

    /// A drop ranks with a rise of the same size. A tie goes by which was bought last, no change comes after any change,
    /// and what was bought once or never is last.
    func priceChangeUpOrDown() {
        let data = sample()
        expect(names(data, .all, .priceChange) == ["Milk", "Soap", "Bread", "Eggs", "Lamp", "Rug"], "\(names(data, .all, .priceChange))")
        // 10% up and 10% down tie, whichever the dollars, so the one bought last is first.
        let even = household([
            item("Up", nil, [(Day(2026, 11, 1), 1_000), (Day(2026, 12, 1), 1_100)]),
            item("Down", nil, [(Day(2026, 11, 1), 1_000), (Day(2026, 12, 2), 900)]),
            item("Up cheap", nil, [(Day(2026, 11, 1), 500), (Day(2026, 12, 3), 550)]),
        ])
        expect(names(even, .all, .priceChange) == ["Up cheap", "Down", "Up"], "\(names(even, .all, .priceChange))")
        // A return isn't a price, so an item bought once and returned still has only one.
        let returned = household([
            item("Heater", nil, [(Day(2026, 12, 1), 8_000), (Day(2026, 12, 3), -4_000)]),
            item("Free sample", nil, [(Day(2026, 11, 1), 0), (Day(2026, 12, 6), 500)]),
            item("Fan", nil, [(Day(2026, 11, 1), 1_000), (Day(2026, 11, 2), 1_010)]),
        ])
        expect(names(returned, .all, .priceChange) == ["Fan", "Free sample", "Heater"], "\(names(returned, .all, .priceChange))")
        expect(returned.itemHistories().map(\.change).map { $0 == nil } == [true, true, false], "one price, a price of nothing, two prices")
    }

    /// No category lists the items without one and the ones whose category was deleted, and is offered only then.
    func noCategory() {
        var data = sample()
        expect(names(data, .noCategory) == ["Lamp", "Rug"], "\(names(data, .noCategory))")
        expect(data.hasItemsWithoutCategory)
        for i in data.catalog.indices where data.category(data.catalog[i].categoryID) == nil { data.items?[i].categoryID = Self.home.id }
        expect(names(data, .noCategory).isEmpty && !data.hasItemsWithoutCategory, "\(names(data, .noCategory))")
    }

    /// A category takes in the ones inside it, a deleted one stops narrowing, and every item is under one filter or the other.
    func byCategory() {
        let data = sample()
        expect(names(data, .only(Self.groceries.id)) == ["Bread", "Milk"], "\(names(data, .only(Self.groceries.id)))")
        expect(names(data, .only(Self.food.id)) == ["Eggs", "Bread", "Milk"], "\(names(data, .only(Self.food.id)))")
        expect(names(data, .only(Self.takeout.id)).isEmpty)
        let gone = Filter.only(UUID())
        expect(names(data, gone) == names(data) && gone.current(in: data) == .all, "a deleted category lists everything")
        expect(!ItemList(category: gone).isNarrowed(in: data) && ItemList(category: .noCategory).isNarrowed(in: data))
        let parts = data.topCategories.map { names(data, .only($0.id)).count }.reduce(names(data, .noCategory).count, +)
        expect(parts == data.catalog.count, "\(parts) of \(data.catalog.count)")
    }

    /// The menu lists what has items in it: Home only holds Supplies, so it's left out, unless it's the one picked.
    func categoriesOffered() {
        let data = sample()
        expect(data.itemCategories().map(\.name) == ["Food", "Groceries", "Supplies"], "\(data.itemCategories().map(\.name))")
        let keeping = data.itemCategories(keeping: .only(Self.fees.id)).map(\.name)
        expect(keeping == ["Food", "Groceries", "Supplies", "Fees"], "\(keeping)")
        expect(AppData(categories: Self.categories).itemCategories().isEmpty)
    }

    /// Search and category both have to match, in any order. The spellings on receipts count, and blanks find everything.
    func searchWithCategory() {
        let data = sample()
        for order in [Order.recent, .priceChange] {
            expect(names(data, search: "mlk", .only(Self.groceries.id), order) == ["Milk"], "\(order)")
            expect(names(data, search: "mlk", .only(Self.home.id), order).isEmpty, "\(order)")
        }
        expect(names(data, search: "MLK", .only(Self.groceries.id), .mostSpent).isEmpty, "not bought in December")
        expect(names(data, search: "a", .all, .priceChange) == ["Soap", "Bread", "Lamp"], "\(names(data, search: "a", .all, .priceChange))")
        expect(names(data, search: "a", .noCategory) == ["Lamp"], "\(names(data, search: "a", .noCategory))")
        expect(names(data, search: " - ") == names(data) && !ItemList(search: " - ").isNarrowed(in: data), "nothing to search for")
        let bread = ItemList(search: "bread").rows(data.itemHistories(), spending: data.itemSpending(in: december), in: data)
        expect(data.itemSpending(in: december).spent(on: bread) == 600, "\(data.itemSpending(in: december).spent(on: bread))")
    }

    /// An empty catalogue lists nothing, however it's narrowed or ordered.
    func emptyList() {
        for order in [Order.recent, .mostSpent, .priceChange] {
            for filter in [Filter.all, .noCategory, .only(Self.food.id)] {
                expect(names(AppData(), filter, order).isEmpty && names(AppData(), search: "milk", filter, order).isEmpty)
            }
        }
        expect(!AppData().hasItemsWithoutCategory)
    }

    /// 5,000 transactions of 8 lines each, 200 items: each has the history `history(of:)` gives it, and the whole list is
    /// worked out faster than the screen can redraw it.
    func fiveThousand() {
        let day = Day(2022, 1, 1)
        let items = (0..<200).map { CatalogItem(name: "Thing \($0)", categoryID: Self.categories[$0 % Self.categories.count].id) }
        var data = AppData(accounts: [visa], categories: Self.categories)
        data.items = items
        for i in 0..<5_000 {
            var lines: [LineItem] = []
            for k in 0..<8 {
                let price: Cents = 100 + (i * 7 + k) % 900
                lines.append(LineItem(name: "Thing", amount: price, itemID: items[(i + k * 25) % items.count].id))
            }
            data.transactions.append(bought(lines, on: day.adding(days: i % 1_800), amount: -1_000))
        }
        let spending = data.itemSpending(in: SpendingPeriod(.year, containing: Day(2026, 6, 1)))
        let list = ItemList(search: "thing", category: .only(Self.food.id), order: .priceChange)
        let start = Date()
        let rows = list.rows(data.itemHistories(), spending: spending, in: data)
        let took = Date().timeIntervalSince(start)
        expect(rows.count == 34 + 34 + 33, "Food, Groceries and Takeout: \(rows.count)")
        expect(rows.prefix(5).allSatisfy { $0.history == data.history(of: $0.id) }, "the same history either way")
        expect(took < 0.5, "took \(took) s")
        print("    5,000 transactions × 8 lines, 200 items: listed in \(Int(took * 1000)) ms")
    }
}

extension ItemListChecks: CheckList {
    static var checks: [Check] {
        [
            ("recentFirst", { ItemListChecks().recentFirst() }),
            ("mostSpentFirst", { ItemListChecks().mostSpentFirst() }),
            ("priceChangeUpOrDown", { ItemListChecks().priceChangeUpOrDown() }),
            ("noCategory", { ItemListChecks().noCategory() }),
            ("byCategory", { ItemListChecks().byCategory() }),
            ("categoriesOffered", { ItemListChecks().categoriesOffered() }),
            ("searchWithCategory", { ItemListChecks().searchWithCategory() }),
            ("emptyList", { ItemListChecks().emptyList() }),
            ("fiveThousand", { ItemListChecks().fiveThousand() }),
        ]
    }
}
