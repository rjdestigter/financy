import SwiftUI
import AppKit
import FinanceCore

struct RecurringView: View {
    @Environment(Store.self) private var store
    private let selectionState = State<UUID?>(initialValue: nil)
    private var selection: UUID? { get { selectionState.wrappedValue } nonmutating set { selectionState.wrappedValue = newValue } }
    /// Everything picked, when it's more than the one shown on the right: ⌘-click adds or drops one, ⇧-click a run.
    private let pickedState = State<Set<UUID>>(initialValue: [])
    private var picked: Set<UUID> { get { pickedState.wrappedValue } nonmutating set { pickedState.wrappedValue = newValue } }
    private let confirmDeleteState = State<Bool>(initialValue: false)
    private var confirmDelete: Bool { get { confirmDeleteState.wrappedValue } nonmutating set { confirmDeleteState.wrappedValue = newValue } }

    var body: some View {
        HStack(spacing: 0) {
            ruleList.frame(width: 400)
            Hairline(vertical: true)
            Group {
                let several = store.data.rules.filter { picked.contains($0.id) }
                if several.count > 1 {
                    SeveralPicked(rules: several, delete: { confirmDelete = true }, clear: { picked = [] })
                } else if let id = selection, store.data.rules.contains(where: { $0.id == id }) {
                    RuleEditor(ruleID: id, onDelete: { selection = store.data.rules.first?.id }).id(id)
                } else {
                    EmptyState(title: "Nothing selected", message: "Pick an item on the left to change its amount, dates or weekend rule.",
                               systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.bg)
        .navigationTitle("Scheduled")
        .navigationSubtitle("\(store.data.rules.filter(\.isActive).count) active items")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Repeating Item") { addRule() }
                    Button("One-Time Item") { addRule(once: true) }
                    Divider()
                    Button("Repeating Transfer Between Accounts") { addRule(transfer: true) }
                    Button("One-Time Transfer Between Accounts") { addRule(once: true, transfer: true) }
                } label: { Label("New item", systemImage: "plus") }
                .help("Add a scheduled item: one that repeats, or one that happens once")
            }
        }
        .onDeleteCommand { if picked.count > 1 { confirmDelete = true } }
        .confirmationDialog("Delete \(picked.count) scheduled items?", isPresented: confirmDeleteState.projectedValue) {
            Button("Delete \(picked.count) Items", role: .destructive) {
                let gone = picked, before = store.data
                store.data.deleteRules(gone)
                store.notify("Deleted \(gone.count) scheduled items.", undoingTo: before)
                picked = []
                selection = store.data.rules.first?.id
            }
        } message: {
            Text("They disappear from the forecast. Transactions already matched to them stay, but lose the link.")
        }
        .onAppear(perform: takeFocus)
        .onChange(of: store.focusRule) { _, _ in takeFocus() }
    }

    func takeFocus() {
        if let f = store.focusRule {
            selection = f
            store.focusRule = nil
        } else if selection == nil {
            selection = store.data.rules.first?.id
        }
    }

    /// The list's groups, in the order shown.
    var groups: [(String, [RecurringRule])] {
        // One-time items get a group of their own, soonest first; everything else repeats.
        let oneTime = store.data.rules.filter { $0.schedule.isOneTime }.sorted { $0.schedule.placedOn < $1.schedule.placedOn }
        let repeating = store.data.rules.filter { !$0.schedule.isOneTime }
        return [
            ("Income", repeating.filter { $0.direction == .income }),
            ("Bills and payments", repeating.filter { $0.direction == .expense && !$0.isEstimate }),
            ("Transfers between your accounts", repeating.filter { $0.direction == .transfer }.sorted { ($0.name, $0.schedule.start) < ($1.name, $1.schedule.start) }),
            ("Spending estimates", repeating.filter { $0.isEstimate && $0.direction != .transfer }),
            ("One-time", oneTime)
        ]
    }

    /// A click on a row: alone it shows the item; with ⌘ it adds or drops it; with ⇧ it takes the run from the last one.
    func pick(_ id: UUID) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        let order = groups.flatMap { $0.1.map(\.id) }
        if flags.contains(.command) {
            var all = picked.isEmpty ? Set([selection].compactMap { $0 }) : picked
            if all.contains(id) { all.remove(id) } else { all.insert(id) }
            picked = all
            if all.count == 1 { selection = all.first }
        } else if flags.contains(.shift), let from = selection.flatMap({ order.firstIndex(of: $0) }), let to = order.firstIndex(of: id) {
            picked = Set(order[min(from, to)...max(from, to)])
        } else {
            picked = []
            selection = id
        }
    }

    var ruleList: some View {
        let p = store.projection
        let groups = groups
        let mortgagePayment = store.data.mortgage?.currentPayment?.amount ?? 0
        let monthly = store.data.scheduledPerMonth(p, today: store.today)
        let monthlyOut = monthly.out + mortgagePayment
        let monthlyIn = monthly.income
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    StatStrip {
                        KeyStat(label: "In each month", value: "≈ \(Money.compact(monthlyIn))", valueColor: Palette.acc)
                        KeyStat(label: "Out each month", value: "≈ \(Money.compact(monthlyOut))", note: "Incl. mortgage")
                    }
                    .padding(.bottom, 8)
                    ForEach(groups, id: \.0) { title, rules in
                        if !rules.isEmpty {
                            GroupLabel(text: title, trailing: "\(rules.count)")
                                .padding(.top, 22).padding(.bottom, 6)
                            ForEach(Array(rules.enumerated()), id: \.element.id) { i, r in
                                RuleRow(rule: r, summary: summary(r), next: p.next(ofRule: r.id), selected: picked.count > 1 ? picked.contains(r.id) : selection == r.id) { pick(r.id) }
                                    .separated(i > 0 && selection != r.id && selection != rules[i - 1].id)
                                    .id(r.id)
                            }
                        }
                    }
                    let planned = planItems
                    if !planned.isEmpty {
                        GroupLabel(text: "From your pay and retirement plan", trailing: "\(planned.count)")
                            .padding(.top, 22).padding(.bottom, 4)
                        Text("Made from your settings rather than set up here, so they change when those do.")
                            .font(Typo.secondary).foregroundStyle(Palette.faint).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                        ForEach(Array(planned.enumerated()), id: \.offset) { i, item in
                            PlanItemRow(item: item).separated(i > 0)
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 32)
            }
            .onChange(of: selection) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: nil) } }
            }
        }
    }

    func summary(_ r: RecurringRule) -> String {
        var parts = [r.schedule.recurrence.label]
        // When it runs, for anything that hasn't started or has an end: several can share a name.
        if !r.schedule.isOneTime {
            let later = r.schedule.start > store.today
            if case .on(let e) = r.schedule.end { parts.insert(later ? "\(r.schedule.start.monthYear) to \(e.monthYear)" : "To \(e.monthYear)", at: 0) }
            else if later { parts.insert("From \(r.schedule.start.monthYear)", at: 0) }
        }
        if let j = store.data.job(forRule: r.id) { parts.append(j.statements.isEmpty ? "worked out on Pay" : "from your pay statements") }
        else if r.amountFromBills { parts.append("from its bills") }
        else if case .seasonal = r.amount { parts.append("varies by season") }
        else if case .steps = r.amount { parts.append("changes over time") }
        else if r.amountVaries == true { parts.append("amount varies") }
        if store.data.account(r.accountID)?.kind == .creditCard || r.direction == .transfer {
            parts.append(r.direction == .transfer ? "to \(store.accountName(r.toAccountID))" : store.accountName(r.accountID))
        }
        if let rise = r.rises {
            parts.append(rise.rate.map { "rises \(PercentField.render($0))% a year" } ?? "rises with inflation")
        }
        if r.recordsAutomatically { parts.append("records automatically") }
        if store.data.retirement?.homeSale?.stops.contains(r.id) == true { parts.append("stops when your home's sold") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// What the forecast puts in from Pay and Retirement rather than from a recurring item.
    var planItems: [PlanItem] {
        let data = store.data
        var out: [PlanItem] = []
        for pay in data.jobs {
            guard let a = pay.rrspAccountID.flatMap(data.account) else { continue }
            let per = Cents((Double(pay.gross(on: store.today)) * (pay.rrspRate + pay.employerRRSPRate)).rounded())
            guard per > 0 else { continue }
            let end: Day? = data.rule(pay.ruleID).flatMap { if case .on(let d) = $0.schedule.end { d } else { nil } }
            out.append(PlanItem(name: "Payroll RRSP contribution" + (data.jobs.count > 1 ? ", \(pay.employer)" : ""),
                                detail: "Each pay into \(a.name), yours and your employer's" + (end.map { ", until \($0.medium)" } ?? ""),
                                amount: per, screen: .pay))
        }
        guard let plan = data.resolvedRetirement else { return out }
        do {
            let b = data.retirementBenefits(plan, today: store.today)
            let cppAge = max(plan.cppStartAge, plan.retireAge), oasAge = max(plan.oasStartAge, plan.retireAge)
            out.append(PlanItem(name: "CPP", detail: "Monthly from \(plan.birthday(plan.cppStartAge).monthYear), at \(plan.cppStartAge), today's dollars", amount: Money.cents(b.cpp(cppAge) / 12), screen: .retirement))
            out.append(PlanItem(name: "OAS", detail: "Monthly from \(plan.birthday(plan.oasStartAge).monthYear), at \(plan.oasStartAge), today's dollars", amount: Money.cents(b.oas(oasAge) / 12), screen: .retirement))
            for pen in plan.pensions {
                out.append(PlanItem(name: pen.name, detail: "Monthly from \(plan.birthday(max(pen.fromAge, plan.retireAge)).monthYear), at \(pen.fromAge)", amount: pen.annual / 12, screen: .retirement))
            }
        }
        if let pb = data.partnerBenefits(plan, today: store.today), let p = plan.partner {
            let pp = pb.plan, name = plan.partnerName
            if (p.cppAt65 ?? 0) > 0 {
                out.append(PlanItem(name: plan.partnerItem("CPP"), detail: "Monthly from \(pp.birthday(p.cppStartAge).monthYear), at \(name)'s \(p.cppStartAge), today's dollars",
                                    amount: Money.cents(pb.cpp(p.cppStartAge) / 12), screen: .retirement))
            }
            out.append(PlanItem(name: plan.partnerItem("OAS"), detail: "Monthly from \(pp.birthday(p.oasStartAge).monthYear), at \(name)'s \(p.oasStartAge), today's dollars",
                                amount: Money.cents(pb.oas(min(max(p.oasStartAge, 65), 70)) / 12), screen: .retirement))
            for pen in p.pensions {
                out.append(PlanItem(name: plan.partnerItem(pen.name), detail: "Monthly from \(pp.birthday(pen.fromAge).monthYear), at \(name)'s \(pen.fromAge)",
                                    amount: pen.annual / 12, screen: .retirement))
            }
        }
        if let hs = plan.homeSale, let home = data.account(hs.homeAccountID) {
            out.append(PlanItem(name: "Sell \(home.name)", detail: "Once, \(plan.saleDay(hs).medium), at \(plan.age(on: plan.saleDay(hs)))", amount: nil, screen: .retirement))
            if hs.rentMonthly > 0 {
                out.append(PlanItem(name: "Rent", detail: "Monthly after the sale, today's dollars, rising with inflation", amount: -hs.rentMonthly, screen: .retirement))
            }
        }
        return out
    }

    func addRule(once: Bool = false, transfer: Bool = false) {
        guard let acct = store.mainAccount else { return }
        // A transfer needs somewhere to go: the first other account of yours that holds money.
        let other = store.data.accounts.first { $0.id != acct.id && [.savings, .investment, .chequing].contains($0.kind) }
        let monthly = Schedule(.monthly(.day(1)), start: store.today)
        var r = RecurringRule(name: transfer ? "New transfer" : "New item", direction: transfer && other != nil ? .transfer : .expense, amount: .fixed(0),
                              schedule: once ? ScheduleForm.oneTime(monthly, on: store.today.adding(months: 1)) : monthly, accountID: acct.id)
        if transfer { r.toAccountID = other?.id }
        store.data.rules.append(r)
        selection = r.id
    }
}

/// Shown on the right when more than one item is picked.
struct SeveralPicked: View {
    @Environment(Store.self) private var store
    var rules: [RecurringRule]
    var delete: () -> Void
    var clear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(rules.count) items picked").font(Typo.hero).foregroundStyle(Palette.ink)
            Text("⌘-click adds or drops one. ⇧-click takes everything from the last one you clicked.")
                .font(Typo.secondary).foregroundStyle(Palette.mute)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rules.prefix(14).enumerated()), id: \.element.id) { i, r in
                    HStack {
                        Text(r.name).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                        Spacer(minLength: 12)
                        Text(r.schedule.isOneTime ? r.schedule.placedOn.medium
                             : { if case .on(let e) = r.schedule.end { return "\(r.schedule.start.monthYear) to \(e.monthYear)" } else { return "from \(r.schedule.start.monthYear)" } }())
                            .font(Typo.secondary).foregroundStyle(Palette.mute)
                    }
                    .frame(minHeight: 28).separated(i > 0)
                }
                if rules.count > 14 { Text("and \(rules.count - 14) more").font(Typo.secondary).foregroundStyle(Palette.mute).padding(.top, 6) }
            }
            .frame(maxWidth: 520)
            HStack(spacing: 10) {
                Button("Delete \(rules.count) Items…", role: .destructive, action: delete)
                Button("Clear Selection", action: clear)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct PlanItem {
    var name: String
    var detail: String
    var amount: Cents?
    var screen: Screen
}

/// A row for something the forecast makes from Pay or Retirement: read-only, with a way there.
struct PlanItemRow: View {
    @Environment(Store.self) private var store
    var item: PlanItem

    var body: some View {
        Button { store.open(item.screen) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.screen == .pay ? "banknote" : "sun.horizon").font(.system(size: 11)).foregroundStyle(Palette.faint)
                    .frame(width: 14).padding(.top, 3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(item.detail).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(2).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 4) {
                    if let a = item.amount { MoneyText(cents: a, sign: true) }
                    Text(item.screen == .pay ? "Pay ›" : "Plan ›").font(Typo.label).foregroundStyle(Palette.faint)
                }
            }
            .padding(.vertical, 10)
            .rowChrome(selected: false, minHeight: 50)
        }
        .buttonStyle(.plain)
        .help("Change it on \(item.screen == .pay ? "Pay" : "Plan")")
    }
}

struct RuleRow: View {
    @Environment(Store.self) private var store
    var rule: RecurringRule
    var summary: String
    /// Its next payment in the forecast.
    var next: ProjectedItem?
    var selected: Bool
    var action: () -> Void

    var body: some View {
        // Counted on top of your budget though it looks like day-to-day spending: why, and the two choices.
        if let why = store.projection.budgetSpending?.countedOnTop[rule.id] {
            VStack(alignment: .leading, spacing: 0) {
                row
                CountedOnTopNote(rule: rule, why: why).padding(.leading, 20).padding(.bottom, 10)
            }
            .rowChrome(selected: selected, hoverable: false, minHeight: 50)
        } else {
            row.rowChrome(selected: selected, minHeight: 50)
        }
    }

    var row: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Dot(color: store.dotColor(category: rule.categoryID, transfer: rule.direction == .transfer && rule.categoryID == nil))
                    .opacity(rule.isActive ? 1 : 0.4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.name).font(Typo.bodyMedium).foregroundStyle(rule.isActive ? Palette.ink : Palette.mute).lineLimit(1)
                    Text(summary).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    // Pay worked out on Pay: the net pay of the deposit the forecast has next.
                    let typical = store.data.netPay(ofRule: rule, from: next?.nominal ?? store.today) ?? rule.typicalPayment(from: store.today)
                    if rule.wholeBalance == true {
                        Text("Everything in it").font(Typo.bodyMedium).foregroundStyle(Palette.mute)
                    } else if rule.asNeeded == true {
                        Text("As needed").font(Typo.bodyMedium).foregroundStyle(Palette.mute)
                    } else {
                        MoneyText(cents: rule.direction == .income ? typical : -typical, sign: true,
                                  muted: !rule.isActive)
                    }
                    // A spending estimate your budget stands in for isn't forecast, except in a month with no plan of its
                    // own; while the plans come to less, the rest of it is still counted.
                    let spending = store.projection.budgetSpending
                    let budgeted = spending?.replaced.contains(rule.id) == true && next == nil
                    let part = budgeted && (spending?.notPlannedPerMonth ?? 0) > 0
                    Text(part ? "Your budget plans part of this" : budgeted ? "Your budget plans this"
                         : rule.isActive ? next.map { relativeDay($0.date, today: store.today) } ?? "—" : "Paused")
                        .font(Typo.label).foregroundStyle(Palette.faint)
                        .help(part ? "Your Budget's day-to-day plans come to less than your spending estimate, so Cash flow still "
                              + "counts the rest of it. Lower or pause the estimate if your plans are the whole story."
                              : budgeted ? "Cash flow spends your Budget's day-to-day plan instead of this estimate" : "")
                }
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Why Cash flow counts a repeating expense on top of your budget's day-to-day plans though it looks like day-to-day
/// spending (`BudgetSpending.countedOnTop`), with the two choices: let the budget plan it, or keep both.
struct CountedOnTopNote: View {
    @Environment(Store.self) private var store
    var rule: RecurringRule
    var why: CountedOnTop

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(Palette.warn)
                Text(why.text(today: store.today)).font(Typo.secondary).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if why.needsCategory {
                    // Filed under a bill or set aside: it takes a day-to-day category for the budget to plan it.
                    Menu("Let the Budget Plan This") {
                        Section("File it under") {
                            ForEach(store.projection.budgetSpending?.dayToDayCategories ?? [], id: \.self) { c in
                                Button(store.data.path(of: c)) { letBudgetPlan(category: c) }
                            }
                        }
                    }
                    .controlSize(.small).fixedSize()
                } else {
                    Button("Let the Budget Plan This") { letBudgetPlan(category: nil) }.controlSize(.small)
                }
                Button("Keep Both", action: keepBoth).controlSize(.small)
            }
            .padding(.leading, 17)
            .help("Let the budget plan it: Cash flow spends your day-to-day plans instead of it. Keep both: it's counted as well, and this stops asking.")
        }
    }

    func letBudgetPlan(category: UUID?) {
        let before = store.data
        var after = before
        guard let done = after.letBudgetPlan(rule.id, why, today: store.today, category: category), !done.isEmpty else { return }
        store.data = after
        store.notify("Your budget plans \(rule.name) now: \(done.joined(separator: ", and ")). Cash flow spends your day-to-day plans instead of it.",
                     undoingTo: before)
    }

    func keepBoth() {
        store.change("Kept \(rule.name) on top of your budget. To be asked again, untick “Count it on top of my budget without asking” on the item.") { d in
            if let i = d.rules.firstIndex(where: { $0.id == rule.id }) { d.rules[i].keptWithBudget = true }
        }
    }
}

/// "Rises each year": grows a recurring amount in the forecast, with inflation or by a rate of your own.
struct RiseControls: View {
    @Environment(Store.self) private var store
    @Binding var rule: RecurringRule

    enum Mode: Hashable { case none, inflation, custom }

    var body: some View {
        let r = rule, today = store.today, inflation = store.data.inflationRate
        let mode: Mode = r.rises == nil ? .none : r.rises?.rate == nil ? .inflation : .custom
        Field(label: "Rises each year", hint: hint(r, today: today, inflation: inflation)) {
            HStack(spacing: 8) {
                Picker("Rises each year", selection: Binding(get: { mode }, set: { m in
                    switch m {
                    case .none: rule.rises = nil
                    case .inflation: rule.rises = AmountRise(rate: nil, from: r.rises?.from ?? today)
                    case .custom: rule.rises = AmountRise(rate: r.rises?.rate ?? inflation, from: r.rises?.from ?? today)
                    }
                })) {
                    Text("Stays the same").tag(Mode.none)
                    Text("With inflation (\(PercentField.render(inflation))%)").tag(Mode.inflation)
                    Text("By a rate I set").tag(Mode.custom)
                }
                .menuField(width: 200)
                if mode == .custom {
                    PercentField(value: Binding(get: { r.rises?.rate ?? 0 }, set: { rule.rises?.rate = $0 }))
                        .frame(width: 80)
                }
            }
        }
    }

    func hint(_ r: RecurringRule, today: Day, inflation: Double) -> String {
        guard let rise = r.rises else {
            return "The forecast keeps today's amount for good. For spending that follows prices (groceries, utilities, insurance), have it rise with inflation."
        }
        let now = r.typicalPayment(from: today)
        let later = [10, 20, 30].map { y -> String in
            let d = Day(today.year + y, today.month, 1)
            return "\(Money.format(Cents((Double(now) * rise.factor(on: d, inflation: inflation)).rounded()), decimals: false)) in \(d.year)"
        }
        let start = rise.from.year < today.year ? " The amount is in \(rise.from.year) dollars." : ""
        var real = ""
        if let rate = rise.rate, abs(rate - inflation) > 0.0001 {
            // A rate of its own grows faster or slower than prices: say what that comes to in today's dollars.
            let d = Day(today.year + 30, today.month, 1)
            let r = Double(now) * rise.factor(on: d, inflation: inflation) / pow(1 + inflation, Double(d.year - rise.from.year))
            real = " With inflation at \(PercentField.render(inflation))%, that's \(Money.format(Cents(r.rounded()), decimals: false)) in today's dollars by \(d.year), against \(Money.format(now, decimals: false)) now."
        }
        return "Up each January 1 in the forecast: \(later.joined(separator: ", ")).\(start)\(real)"
    }
}

struct RuleEditor: View {
    @Environment(Store.self) private var store
    var ruleID: UUID
    var onDelete: () -> Void
    private let confirmDeleteState = State<Bool>(initialValue: false)
    private var confirmDelete: Bool { get { confirmDeleteState.wrappedValue } nonmutating set { confirmDeleteState.wrappedValue = newValue } }

    var everydayName: String {
        store.data.resolvedRetirement.flatMap { store.data.everydayAccount($0)?.name } ?? "your everyday account"
    }

    /// With a plan, a transfer to or from the everyday account can move what's needed, unless the money's locked in.
    func canBeAsNeeded(_ r: RecurringRule) -> Bool {
        guard r.direction == .transfer, !store.data.isLockedIn(r), let plan = store.data.resolvedRetirement,
              let everyday = store.data.everydayAccount(plan)?.id else { return false }
        return r.accountID == everyday || r.toAccountID == everyday
    }

    var body: some View {
        if let current = store.data.rules.first(where: { $0.id == ruleID }) {
            let rule = store.binding(\.data.rules, id: ruleID, fallback: current)
            let r = rule.wrappedValue
            let history = store.data.transactions.filter { $0.ruleID == ruleID }.sorted { $0.date > $1.date }
            Page(maxWidth: 720, spacing: 36) {
                header(rule)

                PageSection(title: "What it is") {
                    VStack(alignment: .leading, spacing: 16) {
                        FieldGrid {
                            Field(label: "Type") {
                                Picker("Type", selection: rule.direction) {
                                    Text("Income").tag(Direction.income); Text("Expense").tag(Direction.expense)
                                    Text("Transfer").tag(Direction.transfer)
                                }
                                .pickerStyle(.segmented).labelsHidden().fixedSize()
                            }
                            Field(label: "Category") {
                                Picker("Category", selection: rule.categoryID) {
                                    Text("None").tag(UUID?.none)
                                    ForEach(store.categorySections(keeping: r.categoryID)) { s in
                                        Section(s.title) { ForEach(s.choices) { Text($0.label).tag(Optional($0.id)) } }
                                    }
                                }
                                .menuField()
                            }
                            Field(label: r.direction == .income ? "Paid into" : r.direction == .transfer ? "From" : "Paid with") {
                                Picker("Account", selection: rule.accountID) {
                                    ForEach(store.data.accounts) { Text($0.name).tag($0.id) }
                                }
                                .menuField()
                            }
                            if r.direction == .income, let plan = store.data.retirement, plan.partner != nil {
                                Field(label: "Whose income", hint: "Whose tax return it goes on in the retirement plan") {
                                    Picker("Whose income", selection: rule.owner) {
                                        Text("Yours").tag(Owner?.none)
                                        Text(plan.partnerName + "'s").tag(Optional(Owner.partner))
                                        Text("Joint, half each").tag(Optional(Owner.joint))
                                    }
                                    .menuField()
                                }
                            }
                            if r.direction == .transfer {
                                Field(label: "To") {
                                    Picker("To", selection: rule.toAccountID) {
                                        Text("Choose…").tag(UUID?.none)
                                        ForEach(store.data.accounts) { Text($0.name).tag(Optional($0.id)) }
                                    }
                                    .menuField()
                                }
                            }
                        }
                        Toggle(isOn: rule.isEstimate) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("This is a spending estimate").font(Typo.body)
                                Text("A rough amount for everyday spending, not a bill."
                                     + (r.budgetPlansCanReplace ? " Once your Budget plans your everyday spending, Cash flow "
                                        + "counts that instead, so the money isn't counted twice." : ""))
                                    .font(Typo.secondary).foregroundStyle(Palette.mute)
                            }
                        }
                        .toggleStyle(.checkbox)
                        // "Keep both" on the list, and the way to take it back.
                        if r.keptWithBudget == true || store.projection.budgetSpending?.countedOnTop[r.id] != nil {
                            Toggle(isOn: Binding(get: { r.keptWithBudget == true },
                                                 set: { rule.wrappedValue.keptWithBudget = $0 ? true : nil })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Count it on top of my budget without asking").font(Typo.body)
                                    Text("Cash flow counts it as well as your budget's day-to-day plans. Unticked, the list says why and offers to let the budget plan it instead.")
                                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                        if let job = store.data.job(forRule: r.id) {
                            let end: Day? = { if case .on(let d) = r.schedule.end { d } else { nil } }()
                            Text(end.map { "Your pay from \(job.employer): it stops after your last day there, \($0.medium) (its end date below)." }
                                 ?? "Your pay from \(job.employer): give it an end date below for your last day there.")
                                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                        }
                        Toggle(isOn: Binding(get: { r.recordsAutomatically },
                                             set: { on in
                                                 rule.wrappedValue.autoRecordFrom = on ? store.today : nil
                                                 if on { store.autoRecordDue() }
                                             })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Record it automatically when it's due").font(Typo.body)
                                Text(r.recordsAutomatically
                                     ? "Each one becomes a transaction on its scheduled date, for the scheduled amount. When your statement comes in, it replaces the recorded one."
                                     : "Saves marking it as paid each time. Best for amounts that don't change, like a subscription or a transfer between your accounts.")
                                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }

                PageSection(title: "Amount") {
                    if store.data.isLockedIn(r) {
                        Text("The money in \(store.data.account(r.accountID)?.name ?? "this account") is locked in until it's moved to a LIF, so the forecast \(r.direction == .transfer ? "moves nothing" : "pays this from \(everydayName)").")
                            .font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
                    }
                    if let job = store.data.job(forRule: r.id) {
                        // Pay deposits come from the pay calculator and your statements.
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(job.statements.isEmpty
                                 ? "Worked out on Pay from \(job.employer)'s gross pay: each deposit is what's left after income tax, CPP and EI, the way payroll works them out, with raises."
                                 : "Worked out from your pay statements: each deposit is the statement's net pay once it's in, and the pay calculator's until then (tax, CPP and EI with their yearly maximums).")
                                .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            LinkButton(title: "Open Pay") { store.open(.pay, rule: r.id) }
                        }
                    } else if r.amountFromBills {
                        // A bill's payments come from its template and the bills received, not an amount set here.
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("Worked out from its bills: each payment is the bill it pays once that's in, and an estimate from the bill breakdown until then. About \(Money.format(r.typicalPayment(from: store.today))) a payment over the next year.")
                                .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            LinkButton(title: "Open in Bills") { store.open(.bills, rule: r.id) }
                        }
                    } else if r.wholeBalance == true {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("Everything in the account: on its date it moves whatever is there, so the two accounts become one. No tax is held back between RRSPs, RRIFs, LIFs and FHSAs. Out of one of them to anywhere else, it is.")
                                .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Use a Fixed Amount") { rule.wrappedValue.wholeBalance = nil }
                        }
                    } else if r.asNeeded == true {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("As needed: on each date it moves what brings \(everydayName) up to its comfortable amount for the month ahead, or takes what's above it. The forecast works out each amount; set the comfortable amount on Plan.")
                                .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Use a Fixed Amount") { rule.wrappedValue.asNeeded = nil }
                        }
                    } else {
                        AmountEditor(amount: rule.amount, history: history.map { abs($0.amount) },
                                     patterns: ScheduleForm.showsAmountPattern(r.schedule, amount: r.amount))
                        if case .fixed = r.amount, !r.isEstimate {
                            Toggle(isOn: Binding(get: { r.amountVaries == true },
                                                 set: { rule.wrappedValue.amountVaries = $0 ? true : nil })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("This is about what it comes to").font(Typo.body)
                                    Text("For a bill whose amount varies. A payment near this amount on your statement still matches.")
                                        .font(Typo.secondary).foregroundStyle(Palette.mute)
                                }
                            }
                            .toggleStyle(.checkbox).padding(.top, 12)
                        }
                        if canBeAsNeeded(r) {
                            LinkButton(title: "Make it as needed") { rule.wrappedValue.asNeeded = true; rule.wrappedValue.rises = nil }
                                .padding(.top, 8)
                        }
                    }
                    if store.data.job(forRule: r.id) == nil && r.asNeeded != true && r.wholeBalance != true
                        && ScheduleForm.showsRise(r.schedule, rises: r.rises) {
                        RiseControls(rule: rule).padding(.top, 16)
                    }
                }
                .onChange(of: r.amount) { _, _ in
                    // A new amount is in today's dollars.
                    rule.wrappedValue.restartRise(on: store.today)
                }

                PageSection(title: "When") {
                    VStack(alignment: .leading, spacing: 20) {
                        // New dates keep the payments already dealt with this month (#144), and say so, with Undo.
                        ScheduleEditor(schedule: Binding(get: { r.schedule }, set: { new in
                            let before = store.data
                            let moves = store.data.changeSchedule(of: ruleID, to: new, today: store.today)
                            guard !moves.isEmpty, let changed = store.data.rule(ruleID) else { return }
                            store.notify(moves.map { $0.text(for: changed) }.joined(separator: "\n"), undoingTo: before)
                        }))
                        NextDates(schedule: r.schedule, amount: r.amount, expected: nextExpected(r))
                    }
                }

                PageSection(title: "Matching your statements",
                            subtitle: "Imported transactions that contain these words are matched to this item, so they aren't counted twice.") {
                    VStack(alignment: .leading, spacing: 16) {
                        Field(label: "Description contains", hint: "Separate several with commas. Matching ignores capitals.") {
                            Input(placeholder: "e.g. enmax", text: Binding(
                                get: { r.matchText.joined(separator: ", ") },
                                set: { rule.wrappedValue.matchText = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty } }),
                                  monospaced: true)
                        }
                        Field(label: "Note") {
                            Input(placeholder: "Anything worth remembering", text: rule.note, axis: .vertical)
                        }
                        if !history.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                GroupLabel(text: "Matched so far", trailing: "\(history.count)").padding(.bottom, 4)
                                ForEach(Array(history.prefix(6).enumerated()), id: \.element.id) { j, t in
                                    HStack {
                                        Text(t.date.medium).font(Typo.secondary).foregroundStyle(Palette.mute)
                                        Text(t.payee).font(Typo.secondary).foregroundStyle(Palette.faint).lineLimit(1)
                                        Spacer()
                                        MoneyText(cents: t.amount, sign: true, weight: .medium, size: 12)
                                    }
                                    .frame(minHeight: 30)
                                    .separated(j > 0)
                                }
                            }
                        }
                    }
                }
            }
            .confirmationDialog("Delete “\(r.name)”?", isPresented: confirmDeleteState.projectedValue) {
                Button("Delete", role: .destructive) {
                    let before = store.data
                    store.data.deleteRules([ruleID])
                    store.notify("Deleted “\(r.name)”.", undoingTo: before)
                    onDelete()
                }
            } message: {
                Text("It disappears from the projection. Transactions already matched to it stay, but lose the link.")
            }
        }
    }

    /// For a bill, what each coming payment is expected to be (the bill once it's in, else the estimate).
    func nextExpected(_ r: RecurringRule) -> ((Day) -> Cents)? {
        if let job = store.data.job(forRule: r.id) {
            let pays = store.data.pays(of: job, through: max(store.today, r.schedule.start).adding(months: 18))
            return { pays[$0]?.pay.net ?? r.amount.amount(on: $0) }
        }
        guard r.amountFromBills || r.rises != nil else { return nil }
        let cal = BusinessCalendar(years: (store.today.year - 1)...(store.today.year + 3), settings: store.data.settings)
        let received = r.billsByPayment(calendar: cal)
        let inflation = store.data.inflationRate
        return { r.expectedPayment(on: $0, received: received, inflation: inflation).amount }
    }

    @ViewBuilder func header(_ rule: Binding<RecurringRule>) -> some View {
        let r = rule.wrappedValue
        let next = store.projection.next(ofRule: ruleID)
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Name", text: rule.name)
                    .textFieldStyle(.plain).font(.system(size: 22, weight: .bold))
                TextField("", text: rule.detail, prompt: Text("Add a description").foregroundColor(Palette.faint))
                    .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Palette.mute)
                if let next {
                    (Text("Next: ").foregroundColor(Palette.mute)
                     + Text("\(next.date.short), \(Money.format(next.amount, sign: true))").foregroundColor(Palette.ink)
                     + Text(next.amount > 0 ? " into \(store.accountName(next.accountID))" : " from \(store.accountName(next.accountID))")
                        .foregroundColor(Palette.mute))
                        .font(Typo.secondary).padding(.top, 6)
                } else if !r.isActive {
                    Text("Paused. It isn't part of the projection.").font(Typo.secondary).foregroundStyle(Palette.warn).padding(.top, 6)
                }
            }
            Spacer()
            HStack(spacing: 10) {
                Toggle("Active", isOn: rule.isActive).toggleStyle(.switch).controlSize(.small)
                    .help(r.isActive ? "Pause this item" : "Include this item in the projection")
                Menu {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("More")
            }
            .padding(.top, 4)
        }
    }
}
