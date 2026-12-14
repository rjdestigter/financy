import SwiftUI
import FinanceCore

/// Changes a category's plan, with what was spent in past months to go by.
struct PlanEditor: View {
    @Environment(Store.self) private var store
    var category: FinanceCore.Category
    var month: Day
    var current: Cents
    /// What the field starts at, when not the current plan: a suggestion for a category being added to the budget.
    var start: Cents? = nil
    /// The popover's title, when it isn't "Plan for …": adding a category to the budget, or giving it a plan of its own.
    var title: String? = nil
    var close: () -> Void
    private let amountState = State<Cents?>(initialValue: nil)
    private var amount: Cents { get { amountState.wrappedValue ?? start ?? current } nonmutating set { amountState.wrappedValue = newValue } }
    private let onlyThisMonthState = State<Bool>(initialValue: false)
    private var onlyThisMonth: Bool { get { onlyThisMonthState.wrappedValue } nonmutating set { onlyThisMonthState.wrappedValue = newValue } }

    var body: some View {
        let ids = Set([category.id] + store.data.descendants(of: category.id).map(\.id))
        let h = BudgetEngine.history(store.data, categories: ids, before: month, today: store.today)
        let kind = store.data.budgetKind(category, auto: false, regularMonthly: 0)
        let isPot = kind == .setAside
        let b = isPot ? nil : BudgetEngine.month(store.data, projection: store.projection, month: month)
        let node = b?.allNodes.first { $0.id == category.id }
        // Only a day-to-day plan from this month on can be taken out; a past month keeps the plan it had.
        // It agrees with "Clear my budget": a category that one would clear.
        let canRemove = node?.kind == .dayToDay && month >= store.today.firstOfMonth
            && store.data.dayToDayPlans(from: month).contains(category.id)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isPot ? "Set aside for \(category.name)" : title ?? "Plan for \(category.name)").font(Typo.bodySemibold)
                Text(isPot ? "Each month, before day-to-day spending." : "For \(month.monthName) and the months after it.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            HStack(spacing: 8) {
                CentsField(title: "Plan for \(category.name)", cents: Binding(get: { amount }, set: { amount = $0 }))
                    .frame(width: 130)
                Text("a month").font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            if let b { estimateLine(b) }
            if !isPot { effect }
            if h.months.contains(where: { $0.spent != 0 }) {
                VStack(alignment: .leading, spacing: 6) {
                    GroupLabel(text: "What you spent")
                    HistoryBars(months: h.months, plan: amount)
                    suggestion("Last 3 months, on average", h.lastThreeAverage)
                    suggestion("Typical month", h.median)
                    suggestion("\(month.monthName) last year", h.sameMonthLastYear(as: month))
                }
            }
            Toggle("Only for \(month.monthName)", isOn: onlyThisMonthState.projectedValue).toggleStyle(.checkbox)
                .font(Typo.secondary)
            HStack(spacing: 8) {
                Menu("Show it under") {
                    ForEach(BudgetKind.allCases, id: \.self) { k in
                        Button(k.label) {
                            store.change("Moved \(category.name) to \(k.label).") { $0.setBudgetKind(category.id, k) }
                            close()
                        }
                        .disabled(k == kind)
                    }
                    if category.budgetKind != nil {
                        Divider()
                        Button("Where Financy puts it") {
                            store.change("\(category.name) is back where Financy puts it.") { $0.setBudgetKind(category.id, nil) }
                            close()
                        }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize().font(Typo.secondary)
                if canRemove {
                    Button("Remove from budget") { remove() }
                        .buttonStyle(.borderless).font(Typo.secondary)
                        .help("Plan nothing for \(category.name) from \(month.monthName) on. Its spending still counts against what's left.")
                }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save") {
                    let a = amount, only = onlyThisMonth
                    let scope = only ? "for \(month.monthName)" : "a month from \(month.monthName)"
                    var after = store.data
                    after.setPlan(category.id, to: a, month: month, onlyThisMonth: only)
                    store.change("Planned \(dollars(a)) for \(category.name) \(scope).\(forecastSwitchNote(store, after: after))") {
                        $0.setPlan(category.id, to: a, month: month, onlyThisMonth: only)
                    }
                    close()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    /// While the plans come to less than the spending estimates they stand in for, the forecast still spends the
    /// estimates, so planning less, or taking a category out, doesn't lower it.
    @ViewBuilder func estimateLine(_ b: BudgetMonth) -> some View {
        if let estimate = BudgetEngine.estimateStillSpent(store.data, projection: store.projection, budget: b, today: store.today,
                                                          category: category.id, from: current, to: amount, onlyThisMonth: onlyThisMonth) {
            Text("Cash flow still spends your \(dollars(estimate)) spending estimate until your plans add up to it.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Remove from budget": nothing planned from this month on, the way Build plans.
    func remove() {
        let m = month.firstOfMonth, id = category.id, name = category.name
        var after = store.data
        after.removeFromBudget(id, from: m)
        let text: String
        switch BudgetPlace.of(id, in: BudgetEngine.month(after, projection: store.projection, month: m)) {
        case .shares(let holder): text = "Took \(name) out of your budget from \(m.monthName) on. It shares \(holder)'s plan now."
        case .ownRow: text = "Took \(name) out of your budget from \(m.monthName) on. What covering or closing moved into "
            + "it for \(m.monthName) keeps it on the list this month."
        default: text = "Took \(name) out of your budget from \(m.monthName) on. It's under Not in your budget, and what's spent in it still counts against what's left."
        }
        store.change(text) { $0.removeFromBudget(id, from: m) }
        close()
    }

    /// What the plan you're typing does to your chequing account's lowest point that month.
    @ViewBuilder var effect: some View {
        if amount != current, let a = store.mainAccount,
           let e = BudgetEngine.planEffect(store.data, projection: store.projection, category: category.id, amount: amount,
                                           month: month, onlyThisMonth: onlyThisMonth, account: a.id, today: store.today) {
            let under = e.lowAfter.balance < (a.lowBalanceAlert ?? 0)
            Text(e.lowMoves ? "\(a.name)'s lowest point by \(monthDay(e.endAfter.day)): \(dollars(e.lowBefore.balance)) → \(dollars(e.lowAfter.balance)), \(monthDay(e.lowAfter.day))"
                 : "\(a.name) on \(monthDay(e.endAfter.day)): \(dollars(e.endBefore.balance)) → \(dollars(e.endAfter.balance)). Its lowest point stays \(dollars(e.lowAfter.balance)), \(monthDay(e.lowAfter.day)).")
                .font(Typo.secondary).monospacedDigit()
                .foregroundStyle(under ? Palette.warn : Palette.mute)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder func suggestion(_ label: String, _ value: Cents?) -> some View {
        if let value {
            Button { amount = max(0, (value + 999) / 1_000 * 1_000) } label: {
                HStack {
                    Text(label).foregroundStyle(Palette.mute)
                    Spacer()
                    Text(dollars(value)).monospacedDigit().foregroundStyle(Palette.ink)
                    Text("Use").foregroundStyle(Palette.acc).fontWeight(.medium)
                }
                .font(Typo.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Plan \(dollars(max(0, (value + 999) / 1_000 * 1_000))), rounded up to the next $10")
        }
    }
}

/// Adds a category from the Budget screen: its name, the group it goes in, and an optional plan, as one change. Or picks
/// one you already have with no row of its own, says where it is, and gives one sharing a plan its own.
struct AddCategoryPopover: View {
    @Environment(Store.self) private var store
    var month: Day
    var close: () -> Void
    private let choiceState = State<UUID?>(initialValue: nil)
    /// The categories you have with no row of their own, worked out once when the popover opens, not on each keystroke:
    /// finding the pots reads every month's history. Nothing changes them while it's open.
    private let choicesState = State<[BudgetAddChoice]?>(initialValue: nil)
    private var choice: UUID? { get { choiceState.wrappedValue } nonmutating set { choiceState.wrappedValue = newValue } }
    private let nameState = State<String>(initialValue: "")
    private var name: String { get { nameState.wrappedValue } nonmutating set { nameState.wrappedValue = newValue } }
    private let parentState = State<UUID?>(initialValue: nil)
    private var parent: UUID? { get { parentState.wrappedValue } nonmutating set { parentState.wrappedValue = newValue } }
    private let planState = State<Cents>(initialValue: 0)
    private var plan: Cents { get { planState.wrappedValue } nonmutating set { planState.wrappedValue = newValue } }

    typealias Place = BudgetPlace
    static func place(of id: UUID, in b: BudgetMonth) -> Place { BudgetPlace.of(id, in: b) }

    var body: some View {
        let d = store.data
        let groups = d.topCategories.filter { !$0.isIncome && !$0.isArchived }
        let group = parent.flatMap { d.category($0) }
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let planProblem: String? = plan < 0 ? "A plan can't be less than $0." : nil
        let problem = d.newCategoryProblem(name, under: parent) ?? planProblem
        // An empty name is only refused, not pointed out, until you've typed something.
        let shown = typed.isEmpty ? planProblem : problem
        let choices = choicesState.wrappedValue ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a category").font(Typo.bodySemibold)
            if !choices.isEmpty {
                Field(label: "Category") {
                    Picker("Category", selection: choiceState.projectedValue) {
                        Text("New category").tag(UUID?.none)
                        ForEach(Self.sections, id: \.title) { section in
                            let these = choices.filter(section.holds)
                            if !these.isEmpty {
                                Section(section.title) {
                                    ForEach(these) { c in Text(c.path).tag(Optional(c.id)) }
                                }
                            }
                        }
                    }
                    .menuField()
                }
            }
            if let picked = choices.first(where: { $0.id == choice }) {
                existing(picked)
            } else {
                newCategory(groups: groups, group: group, typed: typed, problem: problem, shown: shown)
            }
        }
        .padding(16)
        .frame(width: 340)
        .onAppear { if choicesState.wrappedValue == nil { choicesState.wrappedValue = existingChoices() } }
    }

    func existingChoices() -> [BudgetAddChoice] {
        let d = store.data, p = store.projection
        let pots = Set(BudgetEngine.pots(d, projection: p, month: month).map(\.id))
        return BudgetEngine.month(d, projection: p, month: month).addChoices(d, pots: pots)
    }

    /// The existing categories in the menu, grouped by where they are.
    static var sections: [(title: String, holds: (BudgetAddChoice) -> Bool)] {
        [("Sharing a plan", { $0.takesPlan }),
         ("Under \(BudgetKind.fixed.label)", { $0.place == .elsewhere(.fixed) }),
         ("Under \(BudgetKind.setAside.label)", { $0.place == .elsewhere(.setAside) })]
    }

    /// One you already have: where it is, and a plan of its own for one sharing a plan. The others' plans come from
    /// elsewhere, so there's nothing to type.
    @ViewBuilder func existing(_ c: BudgetAddChoice) -> some View {
        Text(c.note).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        if c.takesPlan {
            Field(label: "Plan a month", hint: "For \(month.monthName) and the months after it.") {
                HStack(spacing: 8) {
                    CentsField(title: "Plan a month", cents: planState.projectedValue).frame(width: 130)
                    Text("a month").font(Typo.secondary).foregroundStyle(Palette.mute)
                }
            }
            if plan < 0 {
                Text("A plan can't be less than $0.").font(Typo.secondary).foregroundStyle(Palette.warn)
            }
        }
        HStack(spacing: 8) {
            Spacer()
            if c.takesPlan {
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Give it a plan") { givePlan(c) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(plan <= 0)
            } else {
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
    }

    /// A plan of its own for one sharing a plan, from this month on, as the row's "Give it its own plan" does.
    func givePlan(_ c: BudgetAddChoice) {
        let a = plan, m = month, id = c.id, name = c.node.category.name
        var after = store.data
        after.setPlan(id, to: a, month: m, onlyThisMonth: false)
        store.change("Planned \(dollars(a)) for \(name) a month from \(m.monthName).\(forecastSwitchNote(store, after: after))") {
            $0.setPlan(id, to: a, month: m, onlyThisMonth: false)
        }
        close()
    }

    /// Today's fields for a new category: its name, the group it goes in, and an optional plan.
    @ViewBuilder func newCategory(groups: [FinanceCore.Category], group: FinanceCore.Category?, typed: String, problem: String?,
                                  shown: String?) -> some View {
        let place = preview()
        Field(label: "Name") {
            Input(placeholder: "Pet care", text: nameState.projectedValue)
        }
        Field(label: "Inside") {
            Picker("Inside", selection: parentState.projectedValue) {
                Text("Nothing, it's a group of its own").tag(UUID?.none)
                ForEach(groups) { g in Text(g.name).tag(Optional(g.id)) }
            }
            .menuField()
        }
        Field(label: "Plan a month", hint: "Optional. For \(month.monthName) and the months after it.") {
            HStack(spacing: 8) {
                CentsField(title: "Plan a month", cents: planState.projectedValue).frame(width: 130)
                Text("a month").font(Typo.secondary).foregroundStyle(Palette.mute)
            }
        }
        if let shown {
            Text(shown).font(Typo.secondary).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true)
        } else if let note = note(place, group: group, name: typed.isEmpty ? "it" : typed) {
            Text(note).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            Button("Add") { add() }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(problem != nil)
        }
    }

    /// Where it would show with what's typed so far.
    func preview() -> Place {
        var after = store.data
        guard let id = after.addCategory(name: "New category", under: parent) else { return .notInBudget }
        if plan > 0 { after.setBasePlan(id, to: plan, month: month, onlyThisMonth: false) }
        return Self.place(of: id, in: BudgetEngine.month(after, projection: store.projection, month: month))
    }

    /// Said before you add it, when it won't simply get a day-to-day row of its own.
    func note(_ place: Place, group: FinanceCore.Category?, name: String) -> String? {
        switch place {
        case .ownRow: nil
        case .elsewhere(.setAside):
            // A pot with no plan and nothing spent from it isn't listed.
            (group?.isIrregular == true ? "\(group!.name) holds irregular costs, so \(name) goes under Set aside" : "\(capitalized(name)) goes under Set aside")
                + (plan > 0 ? ", saved for a little each month." : ". Give it a plan to see its pot there.")
        case .elsewhere(let k): "\(capitalized(name)) goes under \(k.label)."
        case .shares(let holder): "With no plan, \(name) shares \(holder)'s plan."
        case .notInBudget: group.map { "\($0.name) has no plan of its own to share, so \(name) goes under Not in your budget until you give it a plan." }
            ?? "With no plan, \(name) goes under Not in your budget until you give it one."
        }
    }

    func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    func add() {
        var after = store.data
        let m = month, amount = plan
        guard let id = after.addCategory(name, under: parent, plan: amount, from: m), let c = after.category(id) else { return }
        let place = Self.place(of: id, in: BudgetEngine.month(after, projection: store.projection, month: m))
        let text: String
        switch (amount > 0, place) {
        case (true, .elsewhere(.setAside)):
            text = "Added \(c.name) with \(dollars(amount)) a month set aside from \(m.monthName)."
        case (true, _):
            text = "Added \(c.name) with \(dollars(amount)) a month from \(m.monthName).\(forecastSwitchNote(store, after: after))"
        case (false, .shares(let holder)):
            text = "Added \(c.name). It shares \(holder)'s plan until you give it one."
        case (false, .notInBudget):
            text = "Added \(c.name) under Not in your budget. Add it to the budget from there when you're ready."
        case (false, .elsewhere(.setAside)):
            text = "Added \(c.name) under Set aside. Its pot shows there once you give it a plan in Settings › Categories."
        case (false, .elsewhere(let k)):
            text = "Added \(c.name) under \(k.label)."
        case (false, .ownRow):
            text = "Added \(c.name)."
        }
        store.change(text) { $0 = after }
        close()
    }
}

/// Small bars of past months' spending, with the plan as a line across them.
struct HistoryBars: View {
    var months: [(month: Day, spent: Cents)]
    var plan: Cents
    var body: some View {
        let peak = max(months.map(\.spent).max() ?? 0, plan, 1)
        let height: CGFloat = 44
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(months.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(months[i].spent > plan && plan > 0 ? Palette.warn.opacity(0.7) : Palette.faint.opacity(0.55))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(2, height * CGFloat(max(months[i].spent, 0)) / CGFloat(peak)))
                            .help("\(months[i].month.monthNameYear): \(dollars(months[i].spent))")
                    }
                }
                if plan > 0 {
                    Rectangle().fill(Palette.acc).frame(height: 1.5).offset(y: -height * CGFloat(plan) / CGFloat(peak))
                }
            }
            .frame(height: height, alignment: .bottom)
            HStack {
                Text(monthDay(months.first?.month ?? Day.today()).components(separatedBy: " ").first ?? "")
                Spacer()
                Text(monthDay(months.last?.month ?? Day.today()).components(separatedBy: " ").first ?? "")
            }
            .font(Typo.micro).foregroundStyle(Palette.faint)
        }
    }
}

/// Moves money into a category that's gone over, from one with room or from next month.
struct CoverPopover: View {
    @Environment(Store.self) private var store
    var envelope: BudgetEnvelope
    var budget: BudgetMonth
    var close: () -> Void
    private let choiceState = State<CoverSource?>(initialValue: nil)
    private var choice: CoverSource? { get { choiceState.wrappedValue } nonmutating set { choiceState.wrappedValue = newValue } }

    var body: some View {
        let name = envelope.node.category.name
        let over = -envelope.left
        let options = budget.coverSources(for: envelope).prefix(4)
        let next = budget.month.adding(months: 1)
        let nextPlan = store.data.planned(envelope.node.category, in: next)
        let picked = choice ?? options.first.map { .category($0.id) } ?? .nextMonth
        let amount = budget.coverAmount(envelope, from: picked)
        VStack(alignment: .leading, spacing: 8) {
            Text("\(name) is \(dollars(over)) over. Cover it from…").font(Typo.bodySemibold)
            Text("Only categories with room are listed. Nothing new is made up: the money moves.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(options), id: \.id) { o in
                option(o.node.category.name, "\(dollars(o.left)) left", .category(o.id), picked)
            }
            option("\(next.monthName)'s \(name)", "\(dollars(nextPlan)) planned", .nextMonth, picked)
            HStack(spacing: 8) {
                Button("Cover \(dollars(amount))") {
                    let from = optionName(picked, next: next)
                    store.change("Covered \(dollars(amount)) of \(name) from \(from).") {
                        $0.cover(envelope.id, amount: amount, in: budget.month, from: picked)
                    }
                    close()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(amount <= 0)
                Button("Not now", action: close).keyboardShortcut(.cancelAction)
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(width: 340)
    }

    func optionName(_ s: CoverSource, next: Day) -> String {
        switch s {
        case .category(let id): store.data.category(id)?.name ?? "another category"
        case .nextMonth: "\(next.monthName)'s plan"
        }
    }

    func option(_ name: String, _ note: String, _ s: CoverSource, _ picked: CoverSource) -> some View {
        let on = s == picked
        return Button { choice = s } label: {
            HStack {
                Text(name).foregroundStyle(Palette.ink)
                Spacer()
                Text(note).foregroundStyle(Palette.mute).monospacedDigit()
            }
            .font(Typo.body)
            .padding(.horizontal, 12).frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Palette.accSoft : Palette.bg))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Palette.acc : Palette.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A month that's over: where what was left goes, or what covers the overspending.
struct CloseMonthSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var month: Day
    private let choiceState = State<CloseDestination?>(initialValue: nil)
    private var choice: CloseDestination? { get { choiceState.wrappedValue } nonmutating set { choiceState.wrappedValue = newValue } }

    struct Option: Identifiable {
        var id: String
        var name: String
        var note: String
        var destination: CloseDestination
    }

    var body: some View {
        let b = BudgetEngine.month(store.data, projection: store.projection, month: month)
        let left = b.left
        let options = choices(left: left)
        let picked = choice ?? options.first?.destination
        let diffs = b.envelopes
            .map { (name: $0.node.category.name, diff: $0.planned - $0.spent) }
            .filter { abs($0.diff) >= 2_500 }
            .sorted { abs($0.diff) > abs($1.diff) }
            .prefix(3)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Closing \(month.monthName)").font(Typo.secondary).foregroundStyle(Palette.mute)
                Text("\(month.monthName) is done").font(Typo.hero)
                Text(left >= 0 ? "You finished \(dollars(left)) under plan" : "You finished \(dollars(-left)) over plan")
                    .font(Typo.heroAside).foregroundStyle(left >= 0 ? Palette.acc : Palette.warn)
            }
            if !diffs.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(diffs), id: \.name) { d in
                        HStack {
                            Text(d.name)
                            Spacer()
                            Text(d.diff >= 0 ? "\(dollars(d.diff)) under" : "\(dollars(-d.diff)) over").monospacedDigit()
                                .foregroundStyle(d.diff >= 0 ? Palette.mute : Palette.warn)
                        }
                        .font(Typo.body).padding(.vertical, 7)
                        .overlay(alignment: .bottom) { Hairline() }
                    }
                }
            }
            Text(left >= 0 ? "Where should the \(dollars(left)) go?" : "What should cover the \(dollars(-left))?").font(Typo.section)
            VStack(spacing: 8) {
                ForEach(options) { o in
                    let on = o.destination == picked
                    Button { choice = o.destination } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(o.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink)
                            Text(o.note).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Palette.accSoft : Palette.bg))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Palette.acc : Palette.line))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Text("You can undo this from the banner.").font(Typo.secondary).foregroundStyle(Palette.faint)
            HStack {
                Spacer()
                Button("Not now") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    guard let picked else { return }
                    let name = options.first { $0.destination == picked }?.name ?? "next month"
                    store.change(left >= 0 ? "Closed \(month.monthName): \(dollars(left)) went to \(name)."
                                 : "Closed \(month.monthName): \(name) covers \(dollars(-left)).") {
                        $0.closeMonth(month, leftover: left, to: picked, label: name)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(picked == nil)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 520)
        .background(Palette.bg)
    }

    func choices(left: Cents) -> [Option] {
        store.data.closeChoices(month: month, left: left, projection: store.projection, today: store.today).map { c in
            var note: String
            switch c.kind {
            case .pot:
                note = "\(dollars(c.before)) → \(dollars(c.after))"
                if c.short > 0, let due = c.due {
                    let covers = min(c.short, left)
                    note += covers == c.short ? ". Covers the \(dollars(covers)) it was short for \(due.monthName)."
                        : ". \(dollars(covers)) of the \(dollars(c.short)) it's short for \(due.monthName)."
                }
            case .cushion:
                note = "\(dollars(c.before)) → \(dollars(c.after)) for \(store.data.firstOpenMonth(after: month).monthName)'s surprises"
            case .nextMonth:
                note = "\(dollars(c.before)) → \(dollars(c.after)) to spend"
            }
            return Option(id: c.id, name: c.name, note: note, destination: c.destination)
        }
    }
}

/// Plans day-to-day spending from the last three months, for someone starting out.
struct BuildBudgetSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var month: Day
    private let plansState = State<[UUID: Cents]?>(initialValue: nil)
    private var plans: [UUID: Cents]? { get { plansState.wrappedValue } nonmutating set { plansState.wrappedValue = newValue } }
    private let cushionState = State<Cents?>(initialValue: nil)
    private var cushion: Cents? { get { cushionState.wrappedValue } nonmutating set { cushionState.wrappedValue = newValue } }

    var body: some View {
        let b = BudgetEngine.month(store.data, projection: store.projection, month: month)
        // An existing Cushion is its own row below, not a suggestion.
        let existing = store.data.categories.first { $0.name == "Cushion" && $0.parentID == nil }
        let suggestions = BudgetEngine.suggestions(store.data, projection: store.projection, month: month)
            .filter { $0.id != existing?.id }
        let typical = suggestions.reduce(0) { $0 + $1.typical }
        let defaultCushion = max(0, min(b.yoursToSpend - typical, typical / 10)) / 1_000 * 1_000
        let current = plans ?? Dictionary(uniqueKeysWithValues: suggestions.map { ($0.id, $0.typical) })
        let cushionNow = cushion ?? existing.map { store.data.basePlan($0, in: month) } ?? defaultCushion
        let total = current.values.reduce(0, +) + cushionNow
        let fixedCount = b.allNodes.filter { $0.kind == .fixed && $0.hasOwnActivity }.count
        let end = BudgetEngine.historyEnd(before: month, today: store.projection.today)
        // From the first full month when records start part way through one (#208); with no records, nothing.
        let back = end.adding(months: -BudgetEngine.suggestionMonths)
        let from = BudgetEngine.historyStart(store.data, end: end).map { max(back, $0) } ?? end, to = end.adding(months: -1)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build my budget").font(Typo.secondary).foregroundStyle(Palette.mute)
                    Text("Here's a budget from what you already spend").font(Typo.hero)
                    let span = from < to ? "From \(from.monthName) to \(to.monthName) in your statements."
                        : from == to ? "From your \(to.monthName) statements."
                        : "Your statements don't cover a finished month yet, so there's nothing to suggest from."
                    Text(span + " Only the day-to-day amounts need a look.")
                        .font(Typo.body).foregroundStyle(Palette.mute)
                }
                StatStrip {
                    KeyStat(label: "Coming in", value: dollars(b.income))
                    KeyStat(label: "− Bills and fixed", value: dollars(b.fixed))
                    KeyStat(label: "− Set aside", value: dollars(b.setAside))
                    KeyStat(label: "= Yours to spend", value: dollars(b.yoursToSpend), valueColor: Palette.acc)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(fixedCount) bills and fixed costs, \(dollars(b.fixed)) this month").font(Typo.bodySemibold)
                    Text("They plan themselves from your schedule, so there's nothing to set.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Set aside \(dollars(b.setAside)) this month").font(Typo.bodySemibold)
                    Text("\(dollars(b.savingsTotal)) already moves to savings. \(dollars(b.forLater)) a month goes to the costs that come once or twice a year.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    SectionTitle(title: "Day to day: check these", subtitle: "Suggested from your typical month")
                        .padding(.bottom, 10)
                    HStack(spacing: 16) {
                        ColumnHeader(text: "Group")
                        ColumnHeader(text: "Typical month", alignment: .trailing).frame(width: 110)
                        ColumnHeader(text: "Plan", alignment: .trailing).frame(width: 120)
                    }
                    .padding(.bottom, 8).overlay(alignment: .bottom) { Hairline() }
                    ForEach(suggestions) { s in
                        HStack(spacing: 16) {
                            HStack(spacing: 8) {
                                Dot(color: Palette.group(s.category.colorKey))
                                Text(s.category.name).font(Typo.body)
                                if s.covers.count > 1 {
                                    Text("\(s.covers.count - 1) inside").font(Typo.secondary).foregroundStyle(Palette.faint)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(dollars(s.typical)).font(Typo.body).monospacedDigit().foregroundStyle(Palette.mute)
                                .frame(width: 110, alignment: .trailing)
                            CentsField(title: "Plan for \(s.category.name)", cents: Binding(
                                get: { current[s.id] ?? 0 },
                                set: { v in var p = current; p[s.id] = v; plans = p }))
                                .frame(width: 120)
                        }
                        .frame(minHeight: 40)
                        .overlay(alignment: .bottom) { Hairline() }
                    }
                    HStack(spacing: 16) {
                        HStack(spacing: 8) {
                            Dot(color: Palette.faint)
                            Text("Cushion").font(Typo.body)
                            Text("for surprises").font(Typo.secondary).foregroundStyle(Palette.faint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text("–").font(Typo.body).foregroundStyle(Palette.faint).frame(width: 110, alignment: .trailing)
                        CentsField(title: "Cushion", cents: Binding(get: { cushionNow }, set: { cushion = $0 }))
                            .frame(width: 120)
                    }
                    .frame(minHeight: 40)
                    HStack(spacing: 16) {
                        Text("Day to day").font(Typo.bodySemibold).frame(maxWidth: .infinity, alignment: .leading)
                        Text(dollars(typical)).font(Typo.bodySemibold).monospacedDigit().frame(width: 110, alignment: .trailing)
                        Text(dollars(total)).font(Typo.bodySemibold).monospacedDigit()
                            .foregroundStyle(total > b.yoursToSpend ? Palette.warn : Palette.ink)
                            .frame(width: 120, alignment: .trailing).padding(.trailing, 10)
                    }
                    .padding(.top, 11)
                    .overlay(alignment: .top) { Rectangle().fill(Palette.field).frame(height: 1) }
                    Text(total > b.yoursToSpend ? "That's \(dollars(total - b.yoursToSpend)) more than is yours to spend. Bring some plans down, or keep it and cover it as you go."
                         : b.yoursToSpend > total ? "\(dollars(b.yoursToSpend - total)) of what's yours to spend isn't planned. It stays in what's left."
                         : "Every dollar that's yours to spend has a plan.")
                        .font(Typo.secondary).foregroundStyle(total > b.yoursToSpend ? Palette.warn : Palette.mute)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                    Text("Categories inside a group are planned as part of it. You can split a group into its categories any time.")
                        .font(Typo.secondary).foregroundStyle(Palette.faint).padding(.top, 4)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Use this budget") {
                        let chosen = suggestions.map { ($0, current[$0.id] ?? 0) }
                        let c = cushionNow
                        var after = store.data
                        BudgetEngine.apply(chosen, cushion: c, from: month, to: &after)
                        store.change("Planned \(dollars(total)) a month for day to day.\(forecastSwitchNote(store, after: after))") {
                            BudgetEngine.apply(chosen, cushion: c, from: month, to: &$0)
                        }
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(suggestions.isEmpty)
                }
                .controlSize(.large)
            }
            .padding(28)
        }
        .frame(width: 640, height: 640)
        .background(Palette.bg)
    }
}

/// " Cash flow now follows your budget…" when a change makes the forecast spend your plan instead of your spending
/// estimate, for the change's message; otherwise nothing. It names the estimates the plans stand in for, and what of
/// them is still counted while the plans come to less. `followedBudget` says whether the forecast spent your plan
/// before the change, when `store.projection` is no longer from before it.
@MainActor func forecastSwitchNote(_ store: Store, after: AppData, followedBudget: Bool? = nil) -> String {
    guard !(followedBudget ?? (store.projection.budgetSpending != nil)),
          let s = ProjectionEngine.project(after, today: store.today, months: 1).budgetSpending, s.plannedThisMonth > 0
    else { return "" }
    if s.notPlannedPerMonth > 0 {
        return " Cash flow now follows your budget. Your plans cover \(dollars(s.plannedThisMonth)) of your "
            + "\(dollars(s.estimatePerMonth))-a-month estimate, so the other \(dollars(s.notPlannedPerMonth)) is still counted."
    }
    return s.estimatePerMonth > 0
        ? " Cash flow now spends your budget's plan instead of your \(dollars(s.estimatePerMonth))-a-month spending estimate."
        : " Cash flow now spends your budget's plan."
}
