import SwiftUI
import Charts
import FinanceCore

/// The item catalogue: what you buy, how often, and what it costs over time.
struct ItemsView: View {
    @Environment(Store.self) private var store
    private let searchState = State<String>(initialValue: "")
    private var search: String { get { searchState.wrappedValue } nonmutating set { searchState.wrappedValue = newValue } }
    private let openState = State<UUID?>(initialValue: nil)
    private var open: UUID? { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }
    private let showAllUnlinkedState = State<Bool>(initialValue: false)
    private var showAllUnlinked: Bool { get { showAllUnlinkedState.wrappedValue } nonmutating set { showAllUnlinkedState.wrappedValue = newValue } }
    private let kindState = State<SpendingPeriod.Kind>(initialValue: .month)
    private var kind: SpendingPeriod.Kind { get { kindState.wrappedValue } nonmutating set { kindState.wrappedValue = newValue } }
    private let offsetState = State<Int>(initialValue: 0)
    private var offset: Int { get { offsetState.wrappedValue } nonmutating set { offsetState.wrappedValue = newValue } }
    /// The order a test copy starts in, for a picture of it: FINANCES_ITEMS=top for most spent, price for price change.
    private static var askedOrder: ItemList.Order {
        guard Store.isTestCopy else { return .recent }
        return switch ProcessInfo.processInfo.environment["FINANCES_ITEMS"] {
        case "top": .mostSpent
        case "price": .priceChange
        default: .recent
        }
    }
    private let orderState = State<ItemList.Order>(initialValue: askedOrder)
    private var order: ItemList.Order { get { orderState.wrappedValue } nonmutating set { orderState.wrappedValue = newValue } }
    private let categoryState = State<ItemList.CategoryFilter>(initialValue: .all)
    /// The category picked, while it's still there.
    private var category: ItemList.CategoryFilter {
        get { categoryState.wrappedValue.current(in: store.data) } nonmutating set { categoryState.wrappedValue = newValue }
    }

    var period: SpendingPeriod { SpendingPeriod(kind, containing: store.today).moved(by: offset) }
    /// "December 2026 so far" while the period is still going.
    func name(_ p: SpendingPeriod) -> String { p.contains(store.today) ? "\(p.name) so far" : p.name }

    var body: some View {
        let d = store.data
        let p = period
        let spending = d.itemSpending(in: p)
        let inPeriod = Dictionary(spending.items.map { ($0.itemID, $0) }, uniquingKeysWith: { a, _ in a })
        let catalogued = spending.total - spending.notInCatalogue
        let list = ItemList(search: search, category: category, order: order)
        let histories = d.itemHistories()
        let rows = list.rows(histories, spending: spending, in: d)
        let narrowed = list.isNarrowed(in: d)
        let unlinked = d.unlinkedLines()
        let bought = spending.bought

        Page(maxWidth: 1000) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Input(placeholder: "Search items", text: searchState.projectedValue).frame(maxWidth: 320)
                    Spacer()
                    Button("Add an item") {
                        var id: UUID?
                        store.change { id = $0.addItem(name: search.isEmpty ? "New item" : search) }
                        // A new item has nothing spent yet, so it's only listed by when it was bought.
                        open = id; search = ""; category = .all; order = .recent
                    }
                    .buttonStyle(.borderedProminent)
                }
                HStack(spacing: 12) {
                    categoryPicker
                    Picker("Order", selection: orderState.projectedValue) {
                        Text("Recently bought").tag(ItemList.Order.recent)
                        Text("Most spent").tag(ItemList.Order.mostSpent)
                        Text("Price up or down").tag(ItemList.Order.priceChange)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("Most spent lists what you spent the most on in \(name(p)) first. "
                          + "Price up or down lists the biggest price change first, whichever way it went.")
                }
            }

            StatStrip {
                KeyStat(label: "Items", value: "\(d.catalog.count)", note: "\(histories.filter { !$0.purchases.isEmpty }.count) bought")
                KeyStat(label: name(p), value: Money.format(catalogued, decimals: false),
                        note: "\(bought) purchase\(bought == 1 ? "" : "s") of catalogued items")
                KeyStat(label: "Not in the catalogue", value: "\(unlinked.count)", note: "Lines on your transactions")
            }

            PageSection(title: "Items", subtitle: subtitle(rows: rows, spending: spending, narrowed: narrowed)) {
                if d.catalog.isEmpty {
                    Text("Import a receipt file and its products come in as items, or add one here. Lines on split transactions with the same name link to it.")
                        .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                }
                if rows.isEmpty && narrowed && !d.catalog.isEmpty {
                    Button(clearTitle) { search = ""; category = .all }
                }
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        VStack(spacing: 0) {
                            CatalogRow(row: r, open: open == r.id, inPeriod: order == .mostSpent ? inPeriod[r.id] : nil) {
                                withAnimation(.easeOut(duration: 0.15)) { open = open == r.id ? nil : r.id }
                            }
                            if open == r.id { ItemDetail(row: r) { open = $0 } }
                        }
                        .separated(i > 0)
                    }
                    if order == .mostSpent && !narrowed && spending.notInCatalogue != 0 {
                        NotInCatalogueRow(amount: spending.notInCatalogue).separated(!rows.isEmpty)
                    }
                }
            }

            if !unlinked.isEmpty {
                PageSection(title: "Not in the catalogue yet", subtitle: "Lines on split transactions that aren't linked to an item") {
                    VStack(spacing: 0) {
                        ForEach(Array((showAllUnlinked ? unlinked : Array(unlinked.prefix(15))).enumerated()), id: \.element.id) { i, u in
                            UnlinkedRow(line: u).separated(i > 0)
                        }
                        if unlinked.count > 15 {
                            LinkButton(title: showAllUnlinked ? "Show fewer" : "Show all \(unlinked.count)") { showAllUnlinked.toggle() }
                                .padding(.top, 10)
                        }
                    }
                }
            }
        }
        .navigationTitle("Items")
        .navigationSubtitle("What you buy")
        .toolbar { toolbar }
        .onAppear { openAsked() }
    }

    /// A test copy can open on one category, by name: FINANCES_ITEMS_CATEGORY=Groceries, or "none" for No category, and
    /// with a search typed in: FINANCES_ITEMS_SEARCH=milk.
    func openAsked() {
        guard Store.isTestCopy else { return }
        let env = ProcessInfo.processInfo.environment
        if let typed = env["FINANCES_ITEMS_SEARCH"] { search = typed }
        guard let name = env["FINANCES_ITEMS_CATEGORY"] else { return }
        if name == "none" { category = .noCategory }
        else if let c = store.data.categories.first(where: { $0.name == name }) { category = .only(c.id) }
    }

    /// Every category, one with items in it, or No category.
    var categoryPicker: some View {
        Picker("Category", selection: Binding(get: { category }, set: { category = $0 })) {
            Text("All categories").tag(ItemList.CategoryFilter.all)
            Divider()
            ForEach(store.data.itemCategories(keeping: category)) { c in
                Text(store.data.path(of: c.id)).tag(ItemList.CategoryFilter.only(c.id))
            }
            if store.data.hasItemsWithoutCategory || category == .noCategory {
                Divider()
                Text("No category").tag(ItemList.CategoryFilter.noCategory)
            }
        }
        // As wide as fits: a long category name is cut short rather than pushing the order off a narrow window.
        .pickerStyle(.menu).labelsHidden().frame(maxWidth: 230, alignment: .leading)
        .help("Show every item, or the items in one category")
    }

    /// What takes away the search, the category or both, whichever left nothing to list.
    var clearTitle: String {
        guard ItemList(search: search).isSearching else { return "Show all categories" }
        return category == .all ? "Clear the search" : "Clear the search and category"
    }

    func subtitle(rows: [ItemHistory], spending: ItemSpending, narrowed: Bool) -> String {
        if store.data.catalog.isEmpty { return "Items are added from receipts, or by you" }
        let p = name(spending.period)
        if narrowed && rows.isEmpty {
            if order == .mostSpent && spending.items.isEmpty { return "None of your items were bought in \(p)" }
            return nothingListed(boughtIn: order == .mostSpent ? p : nil)
        }
        switch order {
        case .recent: return "Most recently bought first"
        case .mostSpent:
            if narrowed { return "Most spent in \(p) first · \(Money.format(spending.spent(on: rows))) on these" }
            return spending.items.isEmpty && spending.notInCatalogue == 0 ? "Nothing bought in \(p)"
                : "Most spent in \(p) first · \(Money.format(spending.total)) in all"
        case .priceChange: return "Biggest price change first, up or down. Items bought only once are last."
        }
    }

    /// Why nothing is listed: "Nothing under Food › Groceries matches “pizza”", or "Every item has a category".
    func nothingListed(boughtIn period: String?) -> String {
        let bought = period.map { " you bought in \($0)" } ?? ""
        let place: String? = switch category {
        case .all: nil
        case .noCategory: "without a category"
        case .only(let id): "under \(store.data.path(of: id))"
        }
        if ItemList(search: search).isSearching {
            return "Nothing\(bought)\(place.map { " \($0)" } ?? "") matches “\(search)”"
        }
        if category == .noCategory { return period == nil ? "Every item has a category" : "Everything\(bought) has a category" }
        return "Nothing\(bought) is \(place ?? "here")"
    }

    @ToolbarContentBuilder
    var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Show", selection: Binding(get: { kind }, set: { kind = $0; offset = 0 })) {
                Text("Month").tag(SpendingPeriod.Kind.month)
                Text("Year").tag(SpendingPeriod.Kind.year)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            ControlGroup {
                Button { offset -= 1 } label: { Label(kind == .month ? "Previous month" : "Previous year", systemImage: "chevron.left") }
                Button { offset += 1 } label: { Label(kind == .month ? "Next month" : "Next year", systemImage: "chevron.right") }
                    .disabled(offset >= 0)
            }
        }
    }
}

/// What the period's lines that aren't linked to an item came to, so the list adds up to its total.
struct NotInCatalogueRow: View {
    var amount: Cents
    var body: some View {
        HStack(spacing: 12) {
            Dot(color: Palette.faint, size: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text("Not in the catalogue").font(Typo.bodyMedium).foregroundStyle(Palette.mute).lineLimit(1)
                Text("Lines on your transactions that aren't linked to an item").font(Typo.secondary).foregroundStyle(Palette.faint)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            MoneyText(cents: amount, muted: true).frame(width: 90, alignment: .trailing)
            Color.clear.frame(width: 16)
        }
        .rowChrome(minHeight: 48)
    }
}

extension ItemHistory {
    /// "Bought 3×, last Dec 5, 2026 at Sobeys", and how often it was returned.
    var summary: String {
        let returns = history.filter(\.isReturn)
        guard let last else {
            return returns.last.map { "Returned \($0.date.medium) at \($0.payee)" } ?? "Not bought yet"
        }
        let bought = "Bought \(purchases.count)×, last \(last.date.medium) at \(last.payee)"
        return returns.isEmpty ? bought : "\(bought) · Returned \(returns.count)×"
    }
}

struct CatalogRow: View {
    @Environment(Store.self) private var store
    var row: ItemHistory
    var open: Bool
    /// When listed by what was spent in a period: that, in place of all it ever cost.
    var inPeriod: ItemSpending.Row? = nil
    var action: () -> Void

    var body: some View {
        let it = row.item
        Button(action: action) {
            HStack(spacing: 12) {
                Dot(color: store.dotColor(category: it.categoryID), size: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(it.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                    Text([store.data.category(it.categoryID).map { store.data.path(of: $0.id) } ?? "No category",
                          inPeriod.map(periodSummary) ?? row.summary].joined(separator: " · "))
                        .font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
                }
                Spacer(minLength: 12)
                if let c = row.change, abs(c) >= 0.01 {
                    Tag(text: "\(c > 0 ? "+" : "")\(Int((c * 100).rounded()))%", tone: c > 0 ? .warn : .accent)
                        .help("Last price against the first")
                }
                if let l = row.last {
                    Text(ItemPrice.text(l, unit: it.unit)).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                        .frame(width: 110, alignment: .trailing)
                }
                Group {
                    if let p = inPeriod { MoneyText(cents: p.spent) } else if row.history.isEmpty { Text("") } else { MoneyText(cents: row.spent) }
                }
                    .frame(width: 90, alignment: .trailing)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                    .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 16)
            }
            .rowChrome(minHeight: 48)
        }
        .buttonStyle(.plain)
    }

    /// "Bought 2× · Returned 1×" in the period.
    func periodSummary(_ p: ItemSpending.Row) -> String {
        [p.bought > 0 ? "Bought \(p.bought)×" : nil, p.returned > 0 ? "Returned \(p.returned)×" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

enum ItemPrice {
    /// "$6.49/jug", or the line's amount when there's no quantity.
    static func text(_ p: Purchase, unit: String?) -> String {
        guard p.line.quantity != nil else { return Money.format(Int(p.unitPrice)) }
        let u = p.line.unit ?? unit ?? "each"
        return "\(Money.format(Int(p.unitPrice.rounded())))/\(u)"
    }
}

/// Everything about one item.
struct ItemDetail: View {
    @Environment(Store.self) private var store
    var row: ItemHistory
    var reopen: (UUID?) -> Void
    private let aliasState = State<String>(initialValue: "")
    private var alias: String { get { aliasState.wrappedValue } nonmutating set { aliasState.wrappedValue = newValue } }

    var body: some View {
        let it = row.item
        let id = it.id
        VStack(alignment: .leading, spacing: 16) {
            FieldGrid(columns: 3) {
                Field(label: "Name") {
                    Input(placeholder: "Name", text: Binding(get: { it.name }, set: { v in store.change { $0.updateItem(id) { $0.name = v } } }))
                }
                Field(label: "Category", hint: "For its lines that don't have one") {
                    Picker("Category", selection: Binding<UUID?>(get: { it.categoryID }, set: { v in store.change { $0.updateItem(id) { $0.categoryID = v } } })) {
                        Text("None").tag(UUID?.none)
                        ForEach(store.categorySections(keeping: it.categoryID)) { s in
                            Section(s.title) { ForEach(s.choices) { Text($0.label).tag(Optional($0.id)) } }
                        }
                    }
                    .menuField()
                }
                Field(label: "Unit", hint: "e.g. jug, kg, roll") {
                    Input(placeholder: "each", text: Binding(get: { it.unit ?? "" }, set: { v in
                        store.change { $0.updateItem(id) { $0.unit = v.isEmpty ? nil : v } }
                    }))
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                GroupLabel(text: "Written on receipts as")
                FlowTags(texts: it.aliases) { a in store.change { $0.updateItem(id) { $0.aliases.removeAll { $0 == a } } } }
                HStack(spacing: 8) {
                    Input(placeholder: "Another way it's written, e.g. KS MLK 2% 4L", text: aliasState.projectedValue).frame(maxWidth: 340)
                    Button("Add") { store.change { $0.addAlias(alias, to: id) }; alias = "" }
                        .disabled(alias.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            if row.purchases.count > 1 {
                PriceChart(purchases: row.purchases, unit: it.unit).frame(height: 120)
            }
            if !row.history.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(row.history.reversed().enumerated()), id: \.element.id) { i, p in
                        Button { store.edit(p.transactionID) } label: {
                            HStack(spacing: 12) {
                                Text(p.date.medium).font(Typo.secondary).foregroundStyle(Palette.mute).frame(width: 100, alignment: .leading)
                                Text(p.payee).font(Typo.secondary).foregroundStyle(Palette.ink).lineLimit(1)
                                Spacer()
                                if let q = p.line.quantityText { Text(q).font(Typo.secondary).foregroundStyle(Palette.mute) }
                                Text(ItemPrice.text(p, unit: it.unit)).font(Typo.secondary).foregroundStyle(Palette.mute)
                                    .frame(width: 100, alignment: .trailing)
                                MoneyText(cents: p.cost, weight: .regular, size: 12).frame(width: 80, alignment: .trailing)
                            }
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open the transaction")
                        .separated(i > 0)
                    }
                }
            }

            HStack(spacing: 14) {
                Spacer()
                Menu("Merge into…") {
                    ForEach(store.data.catalog.filter { $0.id != id }.sorted { $0.name < $1.name }) { other in
                        Button(other.name) {
                            store.change("Merged \(it.name) into \(other.name).") { $0.mergeItem(id, into: other.id) }
                            reopen(other.id)
                        }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(store.data.catalog.count < 2)
                .help("For the same product under two names: its purchases and spellings move to the other item")
                Button("Delete", role: .destructive) {
                    store.change("Deleted \(it.name); its lines stay on their transactions.") { $0.deleteItem(id) }
                    reopen(nil)
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
        .padding(.vertical, 8)
    }
}

/// Small removable tags in rows that wrap.
struct FlowTags: View {
    var texts: [String]
    var remove: (String) -> Void
    var body: some View {
        if texts.isEmpty {
            Text("Only its name so far.").font(Typo.secondary).foregroundStyle(Palette.faint)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(texts, id: \.self) { t in
                        HStack(spacing: 4) {
                            Text(t).font(Typo.label)
                            Button { remove(t) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                                .buttonStyle(.plain).help("Remove")
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Palette.soft))
                        .foregroundStyle(Palette.mute)
                    }
                }
            }
        }
    }
}

/// Price per unit over time.
struct PriceChart: View {
    var purchases: [Purchase]
    var unit: String?
    var body: some View {
        Chart(purchases) { p in
            LineMark(x: .value("Date", p.date.date), y: .value("Price", p.unitPrice / 100))
                .foregroundStyle(Palette.acc).interpolationMethod(.stepEnd)
            PointMark(x: .value("Date", p.date.date), y: .value("Price", p.unitPrice / 100))
                .foregroundStyle(Palette.acc).symbolSize(24)
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(String(format: "$%.2f", d)).font(Typo.micro).foregroundStyle(Palette.faint) }
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: purchases.map(\.date.date)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day()).font(Typo.micro).foregroundStyle(Palette.faint)
            }
        }
        .accessibilityLabel("Price per \(unit ?? "purchase") over time")
    }
}

/// A line on transactions that isn't an item yet.
struct UnlinkedRow: View {
    @Environment(Store.self) private var store
    var line: UnlinkedLine

    var body: some View {
        HStack(spacing: 12) {
            Dot(color: store.dotColor(category: line.categoryID), size: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                Text("\(line.count) line\(line.count == 1 ? "" : "s"), last \(line.last.medium)").font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            Spacer()
            MoneyText(cents: line.total, weight: .regular, muted: true).frame(width: 90, alignment: .trailing)
            Menu("Same as…") {
                ForEach(store.data.catalog.sorted { $0.name < $1.name }) { c in
                    Button(c.name) { store.change("“\(line.name)” is now \(c.name).") { $0.addAlias(line.name, to: c.id) } }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .disabled(store.data.catalog.isEmpty)
            .help("It's an item you already have, written another way")
            Button("Add as an item") {
                store.change("Added \(line.name) to the catalogue.") { $0.addItem(name: line.name, categoryID: line.categoryID) }
            }
        }
        .rowChrome(minHeight: 46)
    }
}

// MARK: - Receipts on the Import screen

/// Receipts waiting for their statement, and the latest matched ones.
struct ReceiptsSection: View {
    @Environment(Store.self) private var store

    var body: some View {
        let d = store.data
        let waiting = d.waitingReceipts.sorted { $0.receipt.date > $1.receipt.date }
        let matched = (d.receipts ?? []).filter { s in s.transactionID.map { id in d.transactions.contains { $0.id == id } } ?? false }
            .sorted { $0.added > $1.added }
        if !(d.receipts ?? []).isEmpty {
            PageSection(title: "Receipts", subtitle: waiting.isEmpty ? "All matched to their transactions"
                        : "\(waiting.count) waiting for the statement with that purchase. They match when it's imported.") {
                VStack(spacing: 0) {
                    ForEach(Array(waiting.enumerated()), id: \.element.id) { i, s in
                        row(s, waiting: true).separated(i > 0)
                    }
                    ForEach(Array(matched.prefix(5).enumerated()), id: \.element.id) { i, s in
                        row(s, waiting: false).separated(i > 0 || !waiting.isEmpty)
                    }
                }
            }
        }
    }

    func row(_ s: StoredReceipt, waiting: Bool) -> some View {
        let r = s.receipt
        return HStack(spacing: 12) {
            Image(systemName: waiting ? "clock" : "checkmark.circle.fill").font(.system(size: 12))
                .foregroundStyle(waiting ? Palette.mute : Palette.acc).frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.store).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                Text("\(r.date.medium) · \(r.lines.count) line\(r.lines.count == 1 ? "" : "s") · \(s.fileName)")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
            }
            Spacer()
            MoneyText(cents: -r.totalCents, sign: true).frame(width: 90, alignment: .trailing)
            if waiting {
                Menu("Record as paid from…") {
                    // Only accounts its card is on, when it gives a card number.
                    ForEach(store.data.accounts.filter { ($0.kind.isCash || $0.kind == .creditCard) && store.data.receiptCanBeRecorded(r, in: $0.id) }) { a in
                        Button(a.name) {
                            store.change("Recorded the \(r.store) receipt from \(a.name).") { _ = $0.recordReceipt(s.id, account: a.id) }
                        }
                    }
                    if case .unknownNumber(let l4) = store.data.receiptCard(r) {
                        Text("No account has a card ending \(l4): add it to the account's card numbers in Settings")
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("For a purchase that won't be in a statement, like one paid in cash")
                Button { store.change("Removed the \(r.store) receipt.") { $0.deleteReceipt(s.id) } } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(Palette.mute).help("Remove this receipt")
            } else if let t = s.transactionID {
                LinkButton(title: "Open transaction") { store.edit(t) }
            }
        }
        .rowChrome(minHeight: 46)
    }
}
