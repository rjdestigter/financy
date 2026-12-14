import SwiftUI
import FinanceCore

/// Settings › Categories: the category tree, with an editor for the one you open.
struct CategoriesEditor: View {
    @Environment(Store.self) private var store
    private let openState = State<UUID?>(initialValue: nil)
    private var open: UUID? { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }
    private let showArchivedState = State<Bool>(initialValue: false)
    private var showArchived: Bool { get { showArchivedState.wrappedValue } nonmutating set { showArchivedState.wrappedValue = newValue } }

    var body: some View {
        let d = store.data
        let rows = d.categoriesInTreeOrder(includeArchived: showArchived)
        let archivedCount = d.categories.filter(\.isArchived).count
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.category.id) { i, row in
                VStack(alignment: .leading, spacing: 0) {
                    CategoryRowView(category: row.category, depth: row.depth, open: open == row.category.id) {
                        withAnimation(.easeOut(duration: 0.15)) { open = open == row.category.id ? nil : row.category.id }
                    }
                    if open == row.category.id {
                        CategoryDetail(id: row.category.id) { open = $0 }
                            .padding(.leading, CGFloat(row.depth - 1) * 20)
                    }
                }
                .separated(i > 0 && row.depth == 1)
            }
            HStack(spacing: 16) {
                LinkButton(title: "Add a top-level category", systemImage: "plus") {
                    var id: UUID?
                    store.editCategories { id = $0.addCategory(name: "New category", under: nil) }
                    open = id
                }
                Spacer()
                if archivedCount > 0 {
                    Toggle("Show archived (\(archivedCount))", isOn: showArchivedState.projectedValue)
                        .toggleStyle(.checkbox).font(Typo.body)
                }
            }
            .padding(.top, 10)
        }
        .onAppear(perform: takeFocus)
        .onChange(of: store.focusCategory) { _, _ in takeFocus() }
    }

    func takeFocus() {
        guard let f = store.focusCategory else { return }
        open = f
        store.focusCategory = nil
    }
}

struct CategoryRowView: View {
    @Environment(Store.self) private var store
    var category: FinanceCore.Category
    var depth: Int
    var open: Bool
    var action: () -> Void

    var body: some View {
        let d = store.data
        let c = category
        let inside = d.descendants(of: c.id)
        // Categories planned from bills have no fixed budget; the Budget screen shows each month's.
        let bills = d.billCategories.union(d.mortgageCategories).union(d.payrollCategories)
        let total = ([c] + inside).filter { !bills.contains($0.id) }.reduce(0) { $0 + $1.monthlyBudget }
        let used = d.usage(of: c.id).transactions
        Button(action: action) {
            HStack(spacing: 10) {
                if depth == 1 { Dot(color: Palette.group(c.colorKey)) } else { Color.clear.frame(width: 8, height: 1) }
                Text(c.name).font(depth == 1 ? Typo.bodySemibold : Typo.body)
                    .foregroundStyle(c.isArchived ? Palette.faint : Palette.ink)
                if depth == 1 && c.isIncome { Tag(text: "Income") }
                if depth == 1 && c.isIrregular { Tag(text: "Irregular") }
                if c.isArchived { Tag(text: "Archived") }
                Spacer()
                if used > 0 {
                    Text("\(used) transaction\(used == 1 ? "" : "s")").font(Typo.label).foregroundStyle(Palette.faint)
                }
                if !c.isIncome && total > 0 {
                    Text("\(Money.format(total, decimals: false))/mo").font(Typo.secondary).foregroundStyle(Palette.mute)
                        .monospacedDigit().frame(minWidth: 70, alignment: .trailing)
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .padding(.leading, CGFloat(depth - 1) * 20)
            .rowChrome(minHeight: depth == 1 ? 40 : 34)
        }
        .buttonStyle(.plain)
    }
}

/// Everything you can change about one category.
struct CategoryDetail: View {
    @Environment(Store.self) private var store
    var id: UUID
    /// Opens another category (after adding or merging).
    var reopen: (UUID?) -> Void

    var body: some View {
        let d = store.data
        if let c = d.category(id) {
            let depth = d.depth(of: id)
            let inside = d.children(of: id)
            let usage = d.usage(of: id)
            VStack(alignment: .leading, spacing: 16) {
                FieldGrid {
                    Field(label: "Name") {
                        Input(placeholder: "Name", text: Binding(
                            get: { c.name },
                            set: { v in store.editCategories { data in
                                if let i = data.categories.firstIndex(where: { $0.id == id }) { data.categories[i].name = v }
                            } }))
                    }
                    Field(label: "Inside", hint: "Up to three levels, like Utilities › Electricity › Usage.") {
                        Picker("Inside", selection: Binding<UUID?>(
                            get: { c.parentID },
                            set: { p in store.editCategories { $0.moveCategory(id, under: p) } })) {
                            Text("Nothing (top level)").tag(UUID?.none)
                            ForEach(d.categoriesInTreeOrder(includeArchived: false).filter { d.canMove(id, under: $0.category.id) || $0.category.id == c.parentID },
                                    id: \.category.id) { row in
                                Text(d.path(of: row.category.id)).tag(Optional(row.category.id))
                            }
                        }
                        .menuField()
                    }
                    if depth == 1 {
                        Field(label: "Kind", hint: "Everything inside it is the same kind.") {
                            Picker("Kind", selection: Binding<CategoryKind>(
                                get: { c.isIncome ? .income : c.isIrregular ? .irregular : .spending },
                                set: { k in store.editCategories { $0.setKind(id, k) } })) {
                                ForEach(CategoryKind.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .menuField()
                        }
                        Field(label: "Colour") {
                            Picker("Colour", selection: Binding<String>(
                                get: { CategoryColorName.canonical(c.colorKey) },
                                set: { key in store.editCategories { data in
                                    if let i = data.categories.firstIndex(where: { $0.id == id }) { data.categories[i].colorKey = key }
                                } })) {
                                ForEach(CategoryColors.keys, id: \.self) { key in
                                    Label { Text(CategoryColorName.label(key)) } icon: {
                                        Image(systemName: "circle.fill").foregroundStyle(Palette.group(key))
                                    }
                                    .tag(key)
                                }
                            }
                            .menuField()
                        }
                    }
                    if !c.isIncome && store.data.payrollCategories.contains(id) {
                        Field(label: "Monthly budget") {
                            Text("Planned from what comes off each month's pays: the pay statement once it's in, otherwise the pay calculator.")
                                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if !c.isIncome && store.data.mortgageCategories.contains(id) {
                        Field(label: "Monthly budget") {
                            Text(c.role == .extraMortgage
                                 ? "Planned from the extra payments set on the Mortgage screen."
                                 : "Planned from each month's mortgage payment, split into interest, principal and property tax on the Mortgage screen's schedule.")
                                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if !c.isIncome && store.data.billCategories.contains(id) {
                        Field(label: "Monthly budget") {
                            Text("Planned from the bills filed under it (the bill once it's in, otherwise the estimate), so it follows your bills.")
                                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if !c.isIncome {
                        Field(label: inside.isEmpty ? "Monthly budget" : "Monthly budget for \(c.name) itself",
                              hint: inside.isEmpty
                                ? (c.isIrregular ? "\(Money.format(c.monthlyBudget * 12, decimals: false)) a year." : "From \(store.today.monthName) on; months before keep their plans. You can also change it on the Budget screen.")
                                : "For spending filed under \(c.name) directly. The budgets of the categories inside it are added to this.") {
                            CentsField(title: "Monthly budget", cents: Binding(
                                get: { store.data.category(id)?.monthlyBudget ?? 0 },
                                set: { v in store.planFromThisMonth(id, base: v) }))
                            .frame(width: 140)
                        }
                    }
                }

                Text(usageText(usage, role: c.role)).font(Typo.secondary).foregroundStyle(Palette.mute)

                HStack(spacing: 14) {
                    if depth < AppData.maxCategoryDepth {
                        LinkButton(title: "Add a category inside", systemImage: "plus") {
                            var new: UUID?
                            store.editCategories { new = $0.addCategory(name: "New category", under: id) }
                            reopen(new)
                        }
                    }
                    Spacer()
                    ControlGroup {
                        Button { store.editCategories { $0.reorderCategory(id, by: -1) } } label: { Image(systemName: "arrow.up") }
                            .help("Move up")
                        Button { store.editCategories { $0.reorderCategory(id, by: 1) } } label: { Image(systemName: "arrow.down") }
                            .help("Move down")
                    }
                    .fixedSize()
                    Menu("Merge into…") {
                        ForEach(store.categorySections()) { s in
                            Section(s.title) {
                                ForEach(s.choices.filter { $0.id != id && !d.descendants(of: id).map(\.id).contains($0.id) }) { choice in
                                    Button(choice.label) { merge(c, into: choice.id) }
                                }
                            }
                        }
                    }
                    .fixedSize()
                    .help("Move everything filed under \(c.name) to another category, then remove \(c.name)")
                    Button(c.isArchived ? "Restore" : "Archive") {
                        store.editCategories(c.isArchived ? nil : "Archived \(c.name). It's hidden from menus and the budget; past transactions keep it.") {
                            $0.setArchived(id, !c.isArchived)
                        }
                    }
                    .help(c.isArchived ? "Show it in menus and the budget again" : "Hide it from menus and the budget, keeping its history")
                    Button("Delete", role: .destructive) {
                        store.editCategories("Deleted \(c.name).") { $0.deleteCategory(id) }
                        reopen(nil)
                    }
                    .disabled(!d.canDeleteCategory(id))
                    .help(d.canDeleteCategory(id) ? "" : c.role != nil ? "The app files items under this one; you can rename it instead"
                          : !inside.isEmpty ? "Move or merge the categories inside it first"
                          : d.budgetMentions(id) ? "Money was moved to or from it on the Budget: merge or archive it instead"
                          : "Something is filed under it: merge or archive it instead")
                }
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
            .padding(.vertical, 8)
        }
    }

    func merge(_ c: FinanceCore.Category, into target: UUID) {
        let n = store.data.usage(of: c.id).total
        let targetName = store.data.path(of: target)
        store.editCategories("Merged \(c.name) into \(targetName)\(n > 0 ? ": \(n) item\(n == 1 ? "" : "s") moved" : "").") {
            $0.mergeCategory(c.id, into: target)
        }
        reopen(target)
    }

    func usageText(_ u: AppData.CategoryUsage, role: CategoryRole?) -> String {
        var parts: [String] = []
        if u.transactions > 0 { parts.append("\(u.transactions) transaction\(u.transactions == 1 ? "" : "s")") }
        if u.rules > 0 { parts.append("\(u.rules) scheduled item\(u.rules == 1 ? "" : "s")") }
        if u.payeeRules > 0 { parts.append("\(u.payeeRules) import rule\(u.payeeRules == 1 ? "" : "s")") }
        if u.items > 0 { parts.append("\(u.items) catalogue item\(u.items == 1 ? "" : "s")") }
        var text = parts.isEmpty ? "Nothing is filed under this yet." : "Used by " + listed(parts) + "."
        if let role {
            text += " The app also files \(role == .interest ? "estimated interest" : role == .mortgage ? "mortgage payments" : "extra mortgage payments") here."
        }
        return text
    }

    func listed(_ p: [String]) -> String {
        p.count <= 1 ? p.joined() : p.dropLast().joined(separator: ", ") + " and " + p.last!
    }
}
