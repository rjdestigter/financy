import SwiftUI
import FinanceCore

struct BudgetView: View {
    @Environment(Store.self) private var store
    private let monthOffsetState = State<Int>(initialValue: 0)
    private var monthOffset: Int { get { monthOffsetState.wrappedValue } nonmutating set { monthOffsetState.wrappedValue = newValue } }
    /// Rows showing what's behind them.
    private let expandedState = State<Set<String>>(initialValue: [])
    private var expanded: Set<String> { get { expandedState.wrappedValue } nonmutating set { expandedState.wrappedValue = newValue } }

    var body: some View {
        let month = store.today.firstOfMonth.adding(months: monthOffset)
        let b = BudgetEngine.month(store.data, projection: store.projection, month: month)
        let monthly = b.groups.filter { !$0.category.isIrregular }
        let irregular = b.groups.filter { $0.category.isIrregular }
        // One irregular group (the usual case) doesn't need its own heading inside the section.
        let irregularRows = irregular.count == 1 && !irregular[0].children.isEmpty && !irregular[0].hasOwnActivity
            ? irregular[0].children.flatMap { rows($0, level: 0, color: Palette.group(irregular[0].category.colorKey)) }
            : irregular.flatMap { rows($0, level: 0, color: Palette.group($0.category.colorKey)) }

        Page(maxWidth: 1000) {
            VStack(alignment: .leading, spacing: 10) {
                Text(monthOffset == 0 ? "This month" : month.monthNameYear).font(Typo.secondary).foregroundStyle(Palette.mute)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Money.format(abs(b.leftToAssign), decimals: false)).font(Typo.hero).tracking(-0.4).monospacedDigit()
                        .foregroundStyle(b.leftToAssign >= 0 ? Palette.ink : Palette.warn)
                    Text(b.leftToAssign >= 0 ? "left to assign" : "more planned than coming in")
                        .font(Typo.heroAside).foregroundStyle(Palette.mute)
                }
                Text("Income for the month minus everything planned, including what's set aside for irregular costs.")
                    .font(Typo.body).foregroundStyle(Palette.mute)
            }

            StatStrip {
                KeyStat(label: "Income", value: Money.format(b.income, decimals: false),
                        note: "\(Money.format(b.incomeReceived, decimals: false)) in, \(Money.format(b.incomeExpected, decimals: false)) to come")
                KeyStat(label: "Planned", value: Money.format(b.budgeted, decimals: false))
                KeyStat(label: "Spent", value: Money.format(b.spent, decimals: false))
                KeyStat(label: "Still scheduled", value: Money.format(b.scheduled, decimals: false))
            }

            if b.uncategorizedSpent > 0 {
                HStack(spacing: 8) {
                    StatusGlyph(kind: .review)
                    Text("\(Money.format(b.uncategorizedSpent)) of spending doesn't have a category yet, so it isn't counted below.")
                        .font(Typo.body).foregroundStyle(Palette.ink)
                    LinkButton(title: "Sort it out") { store.open(.importRules) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.warnSoft))
            }

            PageSection(title: "Monthly", subtitle: "Solid is spent, light is still scheduled. Click a planned amount to change it.") {
                LinkButton(title: "Edit categories") { store.openCategories() }
            } content: {
                VStack(spacing: 0) {
                    columnHeader
                    let all = monthly.flatMap { rows($0, level: 0, color: Palette.group($0.category.colorKey)) }
                    ForEach(Array(all.enumerated()), id: \.element.id) { i, r in
                        VStack(spacing: 0) {
                            BudgetLineRow(model: r, expanded: expanded.contains(r.id)) { toggle(r.id) }
                            if expanded.contains(r.id) { BudgetEntriesList(month: month, categories: r.entryIDs) }
                        }
                        .separated(i > 0 && r.level == 0)
                    }
                }
            }

            PageSection(title: "Irregular and annual costs",
                        subtitle: "\(Money.format(irregular.reduce(0) { $0 + $1.planned }, decimals: false)) a month set aside, so the big ones don't land all at once.") {
                VStack(spacing: 0) {
                    columnHeader
                    ForEach(Array(irregularRows.enumerated()), id: \.element.id) { i, r in
                        VStack(spacing: 0) {
                            BudgetLineRow(model: r, note: r.isHeader ? nil : "\(Money.format(r.planned * 12, decimals: false)) a year",
                                          expanded: expanded.contains(r.id)) { toggle(r.id) }
                            if expanded.contains(r.id) { BudgetEntriesList(month: month, categories: r.entryIDs) }
                        }
                        .separated(i > 0 && r.level == 0)
                    }
                }
            }
        }
        .navigationTitle("Budget")
        .navigationSubtitle(month.monthNameYear)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ControlGroup {
                    Button { monthOffset -= 1 } label: { Label("Previous month", systemImage: "chevron.left") }
                    Button { monthOffset += 1 } label: { Label("Next month", systemImage: "chevron.right") }
                }
                Button("This month") { monthOffset = 0 }.disabled(monthOffset == 0)
            }
        }
    }

    func toggle(_ id: String) {
        withAnimation(.easeOut(duration: 0.15)) { if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) } }
    }

    /// Rows for a category and what's inside it: a total row for a category with others inside it, then a
    /// "general" row for anything filed under it directly, then the ones inside.
    func rows(_ n: BudgetNode, level: Int, color: Color) -> [BudgetRowModel] {
        let c = n.category
        if n.children.isEmpty {
            return [BudgetRowModel(id: c.id.uuidString, name: c.name, color: color, planned: n.planned, spent: n.spent,
                                   sched: n.scheduled, isHeader: false, categoryID: c.id, level: level, entryIDs: [c.id],
                                   auto: n.auto)]
        }
        var out = [BudgetRowModel(id: c.id.uuidString, name: c.name, color: color, planned: n.planned, spent: n.spent,
                                  sched: n.scheduled, isHeader: true, categoryID: nil, level: level,
                                  entryIDs: Set([c.id] + store.data.descendants(of: c.id).map(\.id)))]
        if n.hasOwnActivity {
            out.append(BudgetRowModel(id: c.id.uuidString + "|own", name: "\(c.name), general", color: color,
                                      planned: n.ownPlanned, spent: n.ownSpent, sched: n.ownScheduled, isHeader: false,
                                      categoryID: c.id, level: level + 1, entryIDs: [c.id], auto: n.auto))
        }
        for child in n.children { out += rows(child, level: level + 1, color: color) }
        return out
    }

    var columnHeader: some View {
        HStack(spacing: 16) {
            ColumnHeader(text: "Category")
            Color.clear.frame(width: 220, height: 1)
            ColumnHeader(text: "Planned", alignment: .trailing).frame(width: 110)
            ColumnHeader(text: "Left", alignment: .trailing).frame(width: 90)
        }
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// One line of the budget. A total row is read-only; the others have an editable planned amount.
struct BudgetRowModel: Identifiable {
    var id: String
    var name: String
    var color: Color
    var planned: Cents
    var spent: Cents
    var sched: Cents
    var isHeader: Bool
    /// The category whose own budget this row edits; nil for a total row.
    var categoryID: UUID?
    var level: Int
    /// Categories whose transactions this row is made of, for showing what's behind it.
    var entryIDs: Set<UUID>
    /// Planned from the bills filed under it, or the mortgage schedule, so not edited here.
    var auto: BudgetNode.AutoPlan? = nil
}

struct BudgetLineRow: View {
    @Environment(Store.self) private var store
    var model: BudgetRowModel
    var note: String? = nil
    var expanded = false
    var toggle: () -> Void = {}

    var body: some View {
        let m = model
        let left = m.planned - m.spent - m.sched
        let top = m.level == 0
        HStack(spacing: 16) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    if top { Dot(color: m.color) } else { Color.clear.frame(width: 8, height: 1) }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(m.name).font(m.isHeader || top ? Typo.bodySemibold : Typo.body).foregroundStyle(Palette.ink)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.faint)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                        Text(note ?? "\(Money.format(m.spent, decimals: false)) spent · \(Money.format(m.sched, decimals: false)) scheduled")
                            .font(Typo.secondary).foregroundStyle(Palette.faint).monospacedDigit()
                    }
                }
                .padding(.leading, CGFloat(m.level) * 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Hide what's behind \(m.name)" : "Show the transactions behind \(m.name) this month")

            ProgressBar(spent: m.spent, scheduled: m.sched, planned: m.planned, color: m.color, height: top ? 6 : 4)
                .frame(width: 220)

            Group {
                if let auto = m.auto {
                    HStack(spacing: 4) {
                        Image(systemName: auto == .bills ? "bolt.fill" : auto == .mortgage ? "house.fill" : "dollarsign.circle.fill").font(.system(size: 9)).foregroundStyle(Palette.faint)
                        Text(Money.format(m.planned, decimals: false)).font(Typo.body).monospacedDigit()
                    }
                    .padding(.trailing, 9)
                    .help(auto == .bills
                          ? "From the bills paid this month: the bill once it's in, otherwise its estimate. It follows your bills, so it isn't set here."
                          : auto == .payroll
                          ? "Taken off this month's pays: from the statement once it's in, otherwise the pay calculator. It isn't set here."
                          : "From this month's mortgage payment: its \(m.name.lowercased()), from the bank's numbers once the mortgage statement is in, otherwise the schedule on the Mortgage screen. It isn't set here.")
                } else if let id = m.categoryID {
                    CentsField(title: "Planned for \(m.name)", cents: Binding(
                        get: { store.data.category(id)?.monthlyBudget ?? 0 },
                        set: { v in if let i = store.data.categories.firstIndex(where: { $0.id == id }) { store.data.categories[i].monthlyBudget = v } }))
                } else {
                    Text(Money.format(m.planned, decimals: false)).font(Typo.bodySemibold).monospacedDigit().padding(.trailing, 9)
                        .help("The total of the categories inside \(m.name)")
                }
            }
            .frame(width: 110, alignment: .trailing)

            Text(Money.format(left, decimals: false))
                .font(m.isHeader || top ? Typo.bodySemibold : Typo.body).monospacedDigit()
                .foregroundStyle(left < 0 ? Palette.warn : Palette.mute)
                .frame(width: 90, alignment: .trailing)
        }
        .frame(minHeight: top ? 50 : 42)
    }
}

/// The transactions, split lines and scheduled items behind a budget row.
struct BudgetEntriesList: View {
    @Environment(Store.self) private var store
    var month: Day
    var categories: Set<UUID>

    var body: some View {
        let entries = BudgetEngine.entries(store.data, projection: store.projection, month: month, categories: categories)
        VStack(alignment: .leading, spacing: 0) {
            if entries.isEmpty {
                Text("Nothing filed here in \(month.monthName).").font(Typo.secondary).foregroundStyle(Palette.faint)
                    .padding(.vertical, 8)
            }
            ForEach(entries) { e in
                Button { if let t = e.transactionID { store.edit(t) } } label: {
                    HStack(spacing: 10) {
                        StatusGlyph(kind: e.isScheduled ? .scheduled : .cleared).frame(width: 12)
                        Text(e.date.short).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                            .frame(width: 80, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.line ?? e.payee).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                            let detail = [e.line != nil ? e.payee : nil, e.quantity,
                                          categories.count > 1 ? store.data.path(of: e.categoryID) : nil].compactMap { $0 }
                            if !detail.isEmpty {
                                Text(detail.joined(separator: " · ")).font(Typo.secondary).foregroundStyle(Palette.faint).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        MoneyText(cents: -e.spent, sign: true, weight: .regular, muted: e.isScheduled)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(e.transactionID == nil)
                .help(e.transactionID == nil ? "Scheduled" : "Open this transaction")
            }
        }
        .padding(.leading, 40).padding(.trailing, 226).padding(.bottom, 10)
    }
}
