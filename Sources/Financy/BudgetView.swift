import SwiftUI
import FinanceCore

/// Sheets the Budget screen opens.
enum BudgetSheet: Identifiable {
    case close(Day)
    case build(Day)
    var id: String {
        switch self {
        case .close(let d): "close-\(d)"
        case .build(let d): "build-\(d)"
        }
    }
}

/// "Dec 31"
func monthDay(_ d: Day) -> String { "\(Day.monthNames[d.month - 1]) \(d.day)" }
func dollars(_ c: Cents) -> String { Money.format(c, decimals: false) }

struct BudgetView: View {
    @Environment(Store.self) private var store
    private let monthOffsetState = State<Int>(initialValue: 0)
    private var monthOffset: Int { get { monthOffsetState.wrappedValue } nonmutating set { monthOffsetState.wrappedValue = newValue } }
    private let untilPaydayState = State<Bool>(initialValue: false)
    private var untilPayday: Bool { get { untilPaydayState.wrappedValue } nonmutating set { untilPaydayState.wrappedValue = newValue } }
    /// Categories showing what's behind them, day to day and fixed.
    private let expandedState = State<Set<UUID>>(initialValue: [])
    private var expanded: Set<UUID> { get { expandedState.wrappedValue } nonmutating set { expandedState.wrappedValue = newValue } }
    /// The category whose plan is being changed, and the one being covered.
    private let planForState = State<UUID?>(initialValue: nil)
    private var planFor: UUID? { get { planForState.wrappedValue } nonmutating set { planForState.wrappedValue = newValue } }
    private let coverForState = State<UUID?>(initialValue: nil)
    private var coverFor: UUID? { get { coverForState.wrappedValue } nonmutating set { coverForState.wrappedValue = newValue } }
    /// "Not in your budget" lists the ones with nothing this month too, and the one being added back.
    private let outOpenState = State<Bool>(initialValue: false)
    private var outOpen: Bool { get { outOpenState.wrappedValue } nonmutating set { outOpenState.wrappedValue = newValue } }
    private let addBackState = State<UUID?>(initialValue: nil)
    private var addBack: UUID? { get { addBackState.wrappedValue } nonmutating set { addBackState.wrappedValue = newValue } }
    private let addingCategoryState = State<Bool>(initialValue: false)
    private var addingCategory: Bool { get { addingCategoryState.wrappedValue } nonmutating set { addingCategoryState.wrappedValue = newValue } }
    private let sheetState = State<BudgetSheet?>(initialValue: nil)
    private var sheet: BudgetSheet? { get { sheetState.wrappedValue } nonmutating set { sheetState.wrappedValue = newValue } }

    /// "Clear my budget…" is asking first.
    private let confirmClearState = State<Bool>(initialValue: false)
    private var confirmClear: Bool { get { confirmClearState.wrappedValue } nonmutating set { confirmClearState.wrappedValue = newValue } }

    var month: Day { store.today.firstOfMonth.adding(months: monthOffset) }

    var body: some View {
        let m = month
        let b = BudgetEngine.month(store.data, projection: store.projection, month: m)
        let pace = BudgetEngine.pace(b, today: store.today)
        let payday = BudgetEngine.untilPayday(store.data, projection: store.projection, in: b, today: store.today)

        Page(maxWidth: Metrics.maxContent, spacing: 24) {
            if monthOffset == 0 { closeLastMonthPrompt }

            HStack(alignment: .bottom, spacing: 28) {
                Group {
                    if untilPayday, let payday { paydayHero(b, payday) } else { monthHero(b, pace) }
                }
                .frame(minWidth: 340, maxWidth: .infinity, alignment: .leading)
                chart(b, pace).frame(minWidth: 340, maxWidth: .infinity)
            }

            sum(b)

            // One list, a section for each kind of money: day to day first, as only it takes plans and covering.
            dayToDay(b, pace)
            unfiledCard
            if !b.notInBudget.isEmpty { notInBudget(b.notInBudget, b: b, canPlan: b.canCover(today: store.today)) }
            setAside(b)
            fixed(b)
        }
        .navigationTitle("Budget")
        .navigationSubtitle(m.monthNameYear)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if payday != nil {
                    Picker("Show", selection: untilPaydayState.projectedValue) {
                        Text("Month").tag(false)
                        Text("Until payday").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("What's yours to spend for the whole month, or only until your next pay")
                }
                ControlGroup {
                    Button { monthOffset -= 1 } label: { Label("Previous month", systemImage: "chevron.left") }
                    Button { monthOffset += 1 } label: { Label("Next month", systemImage: "chevron.right") }
                }
                Button("This month") { monthOffset = 0 }.disabled(monthOffset == 0)
            }
        }
        .onAppear {
            if let m = store.budgetMonth {
                store.budgetMonth = nil
                monthOffset = (m.year - store.today.year) * 12 + (m.month - store.today.month)
            }
            if store.budgetUntilPayday {
                store.budgetUntilPayday = false
                untilPayday = true
            }
            // The first-run setup was left with Build my budget.
            guard store.buildBudget else { return }
            store.buildBudget = false
            monthOffset = 0
            sheet = .build(store.today.firstOfMonth)
        }
        .confirmationDialog("Clear your day-to-day plans?", isPresented: confirmClearState.projectedValue) {
            Button("Clear my budget", role: .destructive) { clearBudget() }
        } message: {
            Text(clearMessage)
        }
        .sheet(item: sheetState.projectedValue) { s in
            switch s {
            case .close(let d): CloseMonthSheet(month: d)
            case .build(let d): BuildBudgetSheet(month: d)
            }
        }
    }

    // MARK: Top

    func monthHero(_ b: BudgetMonth, _ pace: BudgetPace) -> some View {
        let finished = store.today > b.month.lastOfMonth
        let closed = store.data.budgetBook?.closing(b.month)
        // A closed month shows what was left before it moved.
        let left = closed?.leftover ?? b.left
        let aside = left >= 0 ? (finished ? "left over" : "left") : "over"
        let line = closed.map { c -> (text: String, warn: Bool) in
            c.leftover >= 0 ? ("\(b.month.monthName) finished \(dollars(c.leftover)) under plan.", false)
                : ("\(b.month.monthName) finished \(dollars(-c.leftover)) over plan.", true)
        } ?? paceSentence(b, pace)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Yours to spend in \(b.month.monthName)").font(Typo.body).foregroundStyle(Palette.mute)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(dollars(abs(left))).font(Typo.display).tracking(-0.6).monospacedDigit()
                    .foregroundStyle(left >= 0 ? Palette.ink : Palette.warn)
                Text(aside).font(Typo.heroAside).foregroundStyle(Palette.mute)
            }
            .padding(.top, 6)
            HeroLine(text: line.text, color: line.warn ? Palette.warn : Palette.acc, strong: true).padding(.top, 12)
            if let closed {
                HeroLine(text: closed.leftover == 0 ? "Closed." : closed.leftover > 0 ? "Closed: it went to \(closed.destination)."
                         : "Closed: \(closed.destination) covered it.", color: Palette.field)
                    .padding(.top, 6)
                // A late purchase or refund since it closed moves on to the month after (#229). That month may be
                // closed too, and have taken it into its own close, so this names only where it went first.
                if b.sinceClosing != 0 {
                    let to = b.month.adding(months: 1).monthName
                    HeroLine(text: b.sinceClosing < 0
                             ? "Since you closed it: \(dollars(-b.sinceClosing)) more spent, carried into \(to)."
                             : "Since you closed it: \(dollars(b.sinceClosing)) came back, carried into \(to).",
                             color: b.sinceClosing < 0 ? Palette.warn : Palette.field)
                        .padding(.top, 6)
                }
            } else if finished {
                if b.left != 0 {
                    HStack(spacing: 8) {
                        HeroLine(text: b.left > 0 ? "Decide where the \(dollars(b.left)) goes." : "Decide what covers it.",
                                 color: Palette.field)
                        LinkButton(title: "Close \(b.month.monthName)") { sheet = .close(b.month) }
                    }
                    .padding(.top, 6)
                }
            } else if monthOffset == 0 {
                cashLine(b, through: b.month.lastOfMonth).padding(.top, 6)
            }
        }
    }

    func paydayHero(_ b: BudgetMonth, _ u: UntilPayday) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Yours to spend until payday, \(u.payday.short)").font(Typo.body).foregroundStyle(Palette.mute)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(dollars(u.toSpend)).font(Typo.display).tracking(-0.6).monospacedDigit().foregroundStyle(Palette.ink)
                Text("for \(u.days) \(u.days == 1 ? "day" : "days")").font(Typo.heroAside).foregroundStyle(Palette.mute)
            }
            .padding(.top, 6)
            HeroLine(text: "About \(dollars(u.perDay)) a day. \(beforePayday(u))", color: Palette.acc, strong: true)
                .padding(.top, 12)
            HeroLine(text: "Your \(dollars(u.pay)) pay lands \(relativeDayInline(u.payday, today: store.today)). "
                     + "\(b.month.monthName)'s plan picks up from there.", color: Palette.field)
                .padding(.top, 6)
            cashLine(b, through: min(u.payday, b.month.lastOfMonth)).padding(.top, 6)
        }
    }

    /// What goes out before payday that's already counted.
    func beforePayday(_ u: UntilPayday) -> String {
        var parts = u.goingOut.prefix(2).map { "\($0.name) (\(dollars($0.amount)))" }
        let saving = u.toSavings
        if saving > 0 { parts.append("the \(dollars(saving)) to savings") }
        if parts.isEmpty { return "Nothing fixed goes out before then." }
        let list = parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        return "\(list.prefix(1).uppercased() + list.dropFirst()) \(parts.count == 1 && saving == 0 ? "goes" : "go") out before then and \(parts.count == 1 && saving == 0 ? "is" : "are") already counted."
    }

    func paceSentence(_ b: BudgetMonth, _ p: BudgetPace) -> (text: String, warn: Bool) {
        let end = monthDay(b.month.lastOfMonth)
        let week = dollars(p.perWeek)
        switch p.status {
        case .over(let by):
            return ("\(dollars(by)) more is spent and scheduled than you have this month. Cover it from a category with room, or from next month.", true)
        case .fast(_, let mostly):
            let most = mostly.map { ", mostly in \($0)" } ?? ""
            return ("A bit ahead of pace\(most). About \(week) a week gets you to \(end) on plan.", true)
        case .slow:
            return ("Under pace so far. About \(week) a week gets you to \(end) on plan.", false)
        case .onPace:
            return ("On pace. About \(week) a week gets you to \(end) on plan.", false)
        case .ahead:
            return ("Planned from your schedule and your budget. Nothing's spent yet.", false)
        case .finished(let left):
            return left >= 0 ? ("\(b.month.monthName) finished \(dollars(left)) under plan.", false)
                : ("\(b.month.monthName) finished \(dollars(-left)) over plan.", true)
        case .nothingToSpend:
            return ("Bills and what's set aside take everything coming in this month, so there's nothing left for day to day.", true)
        }
    }

    /// Whether the plan fits the main chequing account's money through `end`: its lowest point on the forecast,
    /// against its low-balance alert, and what fixes it when it doesn't.
    @ViewBuilder func cashLine(_ b: BudgetMonth, through end: Day) -> some View {
        if let a = store.mainAccount,
           let c = BudgetEngine.cashCheck(store.data, projection: store.projection, account: a, through: end, today: store.today) {
            let when = relativeDayInline(c.low.day, today: store.today)
            let low = "\(dollars(c.low.balance)) \(when)"
            let under = c.isAlert ? "under your \(dollars(c.floor)) alert" : "below zero"
            let span = end < b.month.lastOfMonth ? "before payday" : "this month"
            switch c.status {
            case .fits:
                HeroLine(text: c.isAlert ? "Your plan fits: \(a.name)'s lowest point \(span) is \(low), above your \(dollars(c.floor)) alert."
                         : "Your plan fits: \(a.name)'s lowest point \(span) is \(low).", color: Palette.field)
            case .tooMuch(let trim):
                VStack(alignment: .leading, spacing: 4) {
                    HeroLine(text: "Your plan is \(dollars(trim)) too much for \(a.name): it would drop to \(low), \(under).",
                             color: Palette.warn)
                    LinkButton(title: "Plan \(dollars(trim)) less for \(b.month.monthName)") { planLess(trim, b) }
                        .padding(.leading, 16)
                }
            case .atPace:
                HeroLine(text: "At the pace you're spending, \(a.name) would drop to \(low), \(under).", color: Palette.warn)
            case .notFromSpending:
                VStack(alignment: .leading, spacing: 4) {
                    HeroLine(text: "\(a.name) drops to \(low), \(under), even with nothing more spent day to day.", color: Palette.warn)
                    LinkButton(title: "See why in Cash flow") { store.open(.cashFlow, account: a.id) }.padding(.leading, 16)
                }
            case .notPlannedYet:
                VStack(alignment: .leading, spacing: 4) {
                    HeroLine(text: "\(a.name) would drop to \(low), \(under). Planning less doesn't help: below your spending "
                             + "estimate, Cash flow still counts the rest of it. Lower the estimate if your plans are the whole story.",
                             color: Palette.warn)
                    LinkButton(title: "Open Scheduled") { store.open(.recurring) }.padding(.leading, 16)
                }
            case .noPlan:
                HeroLine(text: "On the forecast, which spends your spending estimate until you plan day to day here, "
                         + "\(a.name)'s lowest point \(span) is \(low).",
                         color: c.low.balance < c.floor ? Palette.warn : Palette.field)
            }
        }
    }

    /// Takes `amount` off this month's day-to-day plans, from each in proportion to what can come off it.
    func planLess(_ amount: Cents, _ b: BudgetMonth) {
        var preview = store.data
        let cuts = preview.planLess(amount, in: b.month, envelopes: b.envelopes)
        guard !cuts.isEmpty else { return }
        let list = cuts.prefix(3).map { "\($0.name) \(dollars($0.cut))" }.joined(separator: ", ") + (cuts.count > 3 ? " and others" : "")
        store.change("Planned \(dollars(amount)) less for \(b.month.monthName): \(list).") {
            $0.planLess(amount, in: b.month, envelopes: b.envelopes)
        }
    }

    func chart(_ b: BudgetMonth, _ pace: BudgetPace) -> some View {
        let shown = store.today > b.month.lastOfMonth ? b.daysInMonth : min(pace.dayOfMonth, b.daysInMonth)
        var running: Cents = 0
        var cumulative: [Cents] = []
        for d in b.spentByDay.prefix(shown) { running += d; cumulative.append(running) }
        let current = monthOffset == 0
        let warm: Bool
        switch pace.status {
        case .over, .fast: warm = true
        case .finished(let left): warm = left < 0
        default: warm = false
        }
        // A closed month is drawn against its plan before what was left, and what's changed since, moved out of it.
        let plan = b.yoursToSpend + (store.data.budgetBook?.closing(b.month)?.leftover ?? 0) + b.sinceClosing
        return PaceChart(cumulative: cumulative, days: b.daysInMonth, plan: plan,
                         today: current ? pace.dayOfMonth : nil, color: warm ? Palette.warn : Palette.acc,
                         spentLabel: "\(dollars(running)) spent",
                         paceLabel: current && b.yoursToSpend > 0 ? "\(dollars(pace.expectedByToday)) on pace" : nil,
                         planLabel: "\(dollars(plan)) plan",
                         startLabel: monthDay(b.month), endLabel: monthDay(b.month.lastOfMonth))
    }

    /// Coming in, less bills and what's set aside, is yours to spend.
    func sum(_ b: BudgetMonth) -> some View {
        let toCome = store.today > b.month.lastOfMonth ? 0 : b.fixed - b.fixedPaid
        let spentNote = b.carried == 0 ? "\(dollars(b.dayToDaySpent)) spent so far"
            : "\(Money.format(b.carried, sign: true, decimals: false)) from other months"
        return VStack(spacing: 0) {
            Hairline()
            StatStrip {
                KeyStat(label: "Coming in", value: dollars(b.income),
                        note: "\(dollars(b.incomeReceived)) in · \(dollars(b.incomeExpected)) to come")
                KeyStat(label: "− Bills and fixed", value: dollars(b.fixed),
                        note: toCome > 0 ? "\(dollars(b.fixedPaid)) paid · \(dollars(toCome)) to come"
                            : b.fixedPaid > 0 ? "\(dollars(b.fixedPaid)) paid" : "Planned by your schedule")
                KeyStat(label: "− Set aside", value: dollars(b.setAside),
                        note: "\(dollars(b.savingsTotal)) savings · \(dollars(b.forLater)) for later")
                KeyStat(label: "= Yours to spend", value: dollars(b.yoursToSpend), note: spentNote,
                        valueColor: b.yoursToSpend >= 0 ? Palette.acc : Palette.warn)
            }
            .padding(.vertical, 12)
            Hairline()
        }
    }

    // MARK: Day to day

    func dayToDay(_ b: BudgetMonth, _ pace: BudgetPace) -> some View {
        let rows = b.inBudget
        let out = b.notInBudget
        let current = monthOffset == 0
        let fraction: Double? = current ? Double(pace.dayOfMonth) / Double(b.daysInMonth) : nil
        let canCover = b.canCover(today: store.today)
        let planned = b.dayToDayPlanned
        let what = "Spending you decide as you go. This is the part you plan."
        return VStack(alignment: .leading, spacing: 10) {
            BudgetSectionTitle(title: BudgetKind.dayToDay.label,
                               subtitle: current ? what + " The bar is spent; the tick is where you'd be on pace today." : what) {
                HStack(spacing: 16) {
                    LinkButton(title: "Edit categories") { store.openCategories() }
                        .help("Open Settings at Categories")
                    if store.today <= b.month.lastOfMonth {
                        LinkButton(title: "Build from what you spend") { sheet = .build(b.month) }
                    }
                }
            }
            spendFrom
            if planned == 0 && (!rows.isEmpty || !out.isEmpty) && monthOffset >= 0 {
                Card(fill: Palette.accSoft) {
                    Text("Nothing's planned for day to day yet").font(Typo.bodySemibold)
                    Text("Financy can suggest a plan from what you've spent in the last three months. You only check the amounts.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    Button("Build my budget") { sheet = .build(b.month) }.buttonStyle(.borderedProminent).padding(.top, 2)
                }
            }
            VStack(spacing: 0) {
                BudgetColumnHeaders(bar: "Spent", first: "Planned", second: "Left")
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, e in
                    VStack(spacing: 0) {
                        dayRow(e, b: b, tick: fraction, canCover: canCover)
                        if let line = b.elsewhereLine(for: e) { elsewhereLine(line) }
                        if expanded.contains(e.id) {
                            if e.sharing > 0 && canCover { sharingLine(e) }
                            BudgetEntriesList(month: b.month, categories: Set(e.categories), trailingInset: 0)
                        }
                    }
                    .separated(i > 0)
                }
                if b.uncategorizedSpent + b.uncategorizedScheduled > 0 {
                    noCategoryRow(b).separated(!rows.isEmpty)
                }
                if canCover {
                    HStack {
                        LinkButton(title: "Add a category", systemImage: "plus") { addingCategory = true }
                            .popover(isPresented: addingCategoryState.projectedValue, arrowEdge: .bottom) {
                                AddCategoryPopover(month: b.month) { addingCategory = false }
                            }
                        Spacer()
                    }
                    .frame(minHeight: 40)
                    .separated(!rows.isEmpty || b.uncategorizedSpent + b.uncategorizedScheduled > 0)
                }
                yoursToSpendRow(b)
            }
            if monthOffset >= 0 && !store.data.dayToDayPlans(from: store.today).isEmpty {
                HStack {
                    Spacer()
                    LinkButton(title: "Clear my budget…") { confirmClear = true }
                        .help("Take every day-to-day plan back to nothing from this month on, and start over")
                }
                .padding(.top, 4)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Spending with no category, counted as day to day until it's filed: what's spent and what's to come.
    func noCategoryRow(_ b: BudgetMonth) -> some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                StatusGlyph(kind: .review)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No category yet").font(Typo.bodyMedium).foregroundStyle(Palette.ink)
                    Text("Counted as day to day until it's filed").font(Typo.secondary).foregroundStyle(Palette.mute)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // A payment scheduled with no category is counted too: say what's spent and what's to come.
            VStack(alignment: .leading, spacing: 2) {
                if b.uncategorizedScheduled > 0 {
                    if b.uncategorizedSpent > 0 { Text("\(dollars(b.uncategorizedSpent)) spent") }
                    Text("\(dollars(b.uncategorizedScheduled)) scheduled")
                }
            }
            .font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
            .frame(width: BudgetColumns.bar, alignment: .leading)
            Text("–").font(Typo.body).foregroundStyle(Palette.faint).frame(width: BudgetColumns.first, alignment: .trailing)
                .accessibilityHidden(true)
            Text(Money.format(-(b.uncategorizedSpent + b.uncategorizedScheduled), decimals: false)).font(Typo.body).monospacedDigit()
                .foregroundStyle(Palette.mute).frame(width: BudgetColumns.second, alignment: .trailing)
                .accessibilityLabel("Comes off what's left \(dollars(b.uncategorizedSpent + b.uncategorizedScheduled))")
        }
        .frame(minHeight: 46)
    }

    /// Day to day's last row: what's yours to spend this month, and what's left of it. Only day to day has these; the
    /// sections below aren't added in. A closed month shows what was left when it closed, as the top does.
    func yoursToSpendRow(_ b: BudgetMonth) -> some View {
        let closed = store.data.budgetBook?.closing(b.month)
        let plan = b.yoursToSpend + (closed?.leftover ?? 0) + b.sinceClosing
        let left = closed?.leftover ?? b.left
        let planned = b.dayToDayPlanned
        // Against the amount shown, so what closing moved out doesn't read as plans being more than you have.
        let unplanned = plan - planned
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Yours to spend").font(Typo.bodySemibold)
                Group {
                    if unplanned < 0 {
                        Text("\(dollars(planned)) planned · \(dollars(-unplanned)) more than you have").foregroundStyle(Palette.warn)
                    } else if unplanned > 0 && planned > 0 {
                        Text("\(dollars(planned)) planned · \(dollars(unplanned)) not planned yet").foregroundStyle(Palette.mute)
                    } else {
                        Text("\(dollars(planned)) planned").foregroundStyle(Palette.mute)
                    }
                }
                .font(Typo.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(dollars(b.dayToDaySpent)) spent").font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                .frame(width: BudgetColumns.bar, alignment: .leading)
            Text(dollars(plan)).font(Typo.bodySemibold).monospacedDigit().frame(width: BudgetColumns.first, alignment: .trailing)
                .accessibilityLabel("Yours to spend \(dollars(plan))")
            Text(Money.format(left, decimals: false)).font(Typo.bodySemibold).monospacedDigit()
                .foregroundStyle(left < 0 ? Palette.warn : Palette.ink).frame(width: BudgetColumns.second, alignment: .trailing)
                .accessibilityLabel("Left \(Money.format(left, decimals: false))")
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { Rectangle().fill(Palette.field).frame(height: 1) }
    }

    // MARK: Clearing

    /// What the forecast spends day to day once the plans are gone: what covering left on them, the spending estimates
    /// on Scheduled, or nothing.
    var afterClearing: String {
        var cleared = store.data
        cleared.clearDayToDayPlans(from: store.today)
        switch BudgetEngine.afterClearing(cleared, today: store.today) {
        case .stillPlanned(let left):
            return "What covering and closing moved into this month's plans stays on them, so Cash flow and the Calendar "
                + "keep following your budget for that \(dollars(left))."
        case .estimates(let perMonth):
            return "Cash flow and the Calendar go back to your \(dollars(perMonth))-a-month spending estimate on Scheduled."
        case .nothing:
            return "There's no day-to-day spending estimate running on Scheduled, so Cash flow and the Calendar will have no "
                + "day-to-day spending and look better than they should. Build a new budget, or add an estimate on Scheduled."
        }
    }

    var clearMessage: String {
        let from = store.today.firstOfMonth.monthName
        return "Every day-to-day plan goes back to nothing from \(from) on, months you planned on their own included. "
            + "Categories, transactions, scheduled payments, bills, money set aside and plans for past months stay as "
            + "they are.\n\n\(afterClearing)\n\nUndo in the banner brings every plan back."
    }

    func clearBudget() {
        let from = store.today.firstOfMonth
        let note = afterClearing
        let count = store.data.dayToDayPlans(from: from).count
        guard count > 0 else { return }
        store.change("Cleared \(count) day-to-day \(count == 1 ? "plan" : "plans") from \(from.monthName) on. \(note)") {
            $0.clearDayToDayPlans(from: from)
        }
    }

    /// The account the forecast takes day-to-day spending from. It shows the app's pick until you choose one, and
    /// then stays on yours whatever happens to the spending estimates on Scheduled.
    @ViewBuilder var spendFrom: some View {
        let accounts = store.data.accounts.filter(BudgetEngine.canSpendFrom)
        if !accounts.isEmpty {
            let current = BudgetEngine.spendingAccount(store.data, projection: store.projection)
            let selection = Binding<UUID?>(get: { current }, set: { id in
                guard let id, id != store.data.settings.budgetAccountID else { return }
                store.change("Day-to-day spending comes out of \(store.accountName(id)) in the forecast.") {
                    $0.settings.budgetAccountID = id
                }
            })
            let chosen = current != nil && current == store.data.settings.budgetAccountID
            HStack(spacing: 6) {
                Text("Spend from").font(Typo.body).foregroundStyle(Palette.ink)
                Picker("Spend from", selection: selection) {
                    if current == nil { Text("Choose an account").tag(UUID?.none) }
                    // Financy's pick can be an account spending can't be chosen from, when the estimate is on one.
                    if let c = current, let a = store.data.account(c), !accounts.contains(where: { $0.id == c }) {
                        Text(a.name).tag(Optional(c)).selectionDisabled()
                    }
                    ForEach(accounts) { a in Text(a.name).tag(Optional(a.id)) }
                }
                .menuField().fixedSize()
                Text(chosen ? "Cash flow and the Calendar take day-to-day spending from here."
                     : "Financy's pick until you choose one. Then it stays, whatever you change on Scheduled.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            .help("The account Cash flow and the Calendar take your day-to-day plans from")
        }
    }

    /// One day-to-day plan: a category, with any inside it that share its plan.
    func dayRow(_ e: BudgetEnvelope, b: BudgetMonth, tick: Double?, canCover: Bool) -> some View {
        let n = e.node
        let c = n.category
        var top = c
        while let p = top.parentID.flatMap({ store.data.category($0) }) { top = p }
        let color = Palette.group(top.colorKey)
        let left = e.left
        let parent = c.parentID.flatMap { store.data.category($0)?.name }
        var detail: [String] = []
        if let parent { detail.append(parent) }
        if e.sharing > 0 { detail.append("\(e.sharing) inside") }
        if e.spent == 0 && e.scheduled == 0 { detail.append(c.name == "Cushion" ? "For what you didn't see coming" : "Nothing yet") }
        if e.spent != 0 { detail.append("\(dollars(e.spent)) spent") }
        if e.scheduled != 0 { detail.append("\(dollars(e.scheduled)) to come") }
        let open = expanded.contains(n.id)
        return HStack(spacing: 16) {
            Button { toggle(n.id) } label: {
                HStack(spacing: 10) {
                    Dot(color: color)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(c.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.faint)
                                .rotationEffect(.degrees(open ? 90 : 0))
                        }
                        Text(detail.joined(separator: " · ")).font(Typo.secondary).foregroundStyle(Palette.mute)
                            .monospacedDigit().lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide what's behind \(c.name)" : "Show what's behind \(c.name) this month")

            ProgressBar(spent: e.spent, scheduled: e.scheduled, planned: e.planned, color: color, height: 6, tick: tick)
                .frame(width: BudgetColumns.bar)

            // The popover also opens here for a category inside that's given a plan of its own.
            PlanButton(amount: n.ownPlanned) { planFor = n.id }
                .accessibilityLabel("Planned \(dollars(n.ownPlanned))")
                .frame(width: BudgetColumns.first, alignment: .trailing)
                .popover(isPresented: Binding(get: { planFor.map(e.categories.contains) ?? false },
                                              set: { if !$0 { planFor = nil } }), arrowEdge: .bottom) {
                    if let id = planFor, id != n.id, let sub = store.data.category(id) {
                        PlanEditor(category: sub, month: b.month, current: 0, title: "Give \(sub.name) its own plan") { planFor = nil }
                    } else {
                        PlanEditor(category: c, month: b.month, current: n.ownPlanned) { planFor = nil }
                    }
                }

            Group {
                if left < 0 {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(dollars(-left)) over").font(Typo.bodyMedium).foregroundStyle(Palette.warn).monospacedDigit()
                        if canCover, e.takesCovering {
                            LinkButton(title: "Cover it") { coverFor = n.id }
                        } else if canCover, let auto = n.auto {
                            Text(auto.setBy).font(Typo.secondary).foregroundStyle(Palette.mute)
                                .help("\(c.name)'s plan comes from \(auto.from), so covering wouldn't change it.")
                        }
                    }
                } else {
                    Text(dollars(left)).font(Typo.body).foregroundStyle(Palette.mute).monospacedDigit()
                        .accessibilityLabel("Left \(dollars(left))")
                }
            }
            .frame(width: BudgetColumns.second, alignment: .trailing)
            .popover(isPresented: popover(coverForState, n.id), arrowEdge: .bottom) {
                CoverPopover(envelope: e, budget: b) { coverFor = nil }
            }
        }
        .frame(minHeight: 50)
        .contextMenu {
            if canCover {
                ForEach(e.categories.dropFirst().compactMap { store.data.category($0) }) { sub in
                    Button("Give \(sub.name) its own plan…") { planFor = sub.id }
                }
            }
        }
    }

    /// Under an open row whose plan others share: which they are, and a way to give one a plan of its own.
    /// Under a row, the categories inside it that show in another section, so none seems to vanish. Always shown, and
    /// wrapped rather than cut off: in a past month, where there's no "Add a category", it's what says where they are.
    func elsewhereLine(_ line: String) -> some View {
        Text(line).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 18).padding(.bottom, 6)
    }

    func sharingLine(_ e: BudgetEnvelope) -> some View {
        let subs = e.categories.dropFirst().compactMap { store.data.category($0) }
        let names = subs.map(\.name)
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return HStack(spacing: 8) {
            Text("\(list) \(names.count == 1 ? "shares" : "share") \(e.node.category.name)'s plan.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
            if subs.count == 1 {
                LinkButton(title: "Give it its own plan") { planFor = subs[0].id }
            } else {
                Menu("Give one its own plan") {
                    ForEach(subs) { sub in Button(sub.name) { planFor = sub.id } }
                }
                .menuStyle(.borderlessButton).fixedSize().font(Typo.secondaryMedium)
            }
            Spacer()
        }
        .padding(.leading, 18).padding(.bottom, 6)
    }

    // MARK: Not in your budget

    /// The day-to-day categories with no plan. What's spent in them still comes off what's left, so those with money
    /// this month are listed; the rest wait behind a link, so a new household's list doesn't push the others down.
    func notInBudget(_ out: NotInBudget, b: BudgetMonth, canPlan: Bool) -> some View {
        let active = out.categories.filter { $0.ownSpent != 0 || $0.ownScheduled != 0 }
        let quiet = out.categories.filter { $0.ownSpent == 0 && $0.ownScheduled == 0 }
        let shown = active + (outOpen ? quiet : [])
        return VStack(alignment: .leading, spacing: 10) {
            BudgetSectionTitle(title: "Not in your budget",
                               subtitle: "Day-to-day spending with no plan. It still comes out of what's left.") { EmptyView() }
            VStack(spacing: 0) {
                BudgetColumnHeaders(bar: "", first: "", second: "Spent")
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, n in
                    notInBudgetRow(n, b: b, canPlan: canPlan).separated(i > 0)
                }
                if !quiet.isEmpty {
                    HStack {
                        LinkButton(title: outOpen ? "Hide the ones with nothing this month"
                                   : "Show \(quiet.count) more with nothing this month") {
                            withAnimation(.easeOut(duration: 0.15)) { outOpen.toggle() }
                        }
                        Spacer()
                    }
                    .frame(minHeight: 40)
                    .separated(!shown.isEmpty)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// One category with no plan, with what's spent in it and Add to budget.
    func notInBudgetRow(_ n: BudgetNode, b: BudgetMonth, canPlan: Bool) -> some View {
        let c = n.category
        var detail: [String] = []
        if let parent = c.parentID.flatMap({ store.data.category($0)?.name }) { detail.append(parent) }
        if n.ownSpent != 0 { detail.append("\(dollars(n.ownSpent)) spent") }
        if n.ownScheduled != 0 { detail.append("\(dollars(n.ownScheduled)) to come") }
        if n.ownSpent == 0 && n.ownScheduled == 0 { detail.append("Nothing this month") }
        return HStack(spacing: 16) {
            HStack(spacing: 10) {
                Dot(color: groupColor(c))
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(detail.joined(separator: " · ")).font(Typo.secondary).foregroundStyle(Palette.mute)
                        .monospacedDigit().lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                if canPlan {
                    LinkButton(title: "Add to budget", systemImage: "plus") { addBack = n.id }
                        .help("Give \(c.name) a plan")
                        .popover(isPresented: popover(addBackState, n.id), arrowEdge: .bottom) {
                            PlanEditor(category: c, month: b.month, current: n.ownPlanned, start: suggestedPlan(c, before: b.month),
                                       title: "Add \(c.name) to your budget") { addBack = nil }
                        }
                }
                Spacer(minLength: 0)
            }
            .frame(width: BudgetColumns.bar + 16 + BudgetColumns.first)
            // Only what's spent: the detail line says what's to come, which comes off what's left too.
            Text(Money.format(-n.ownSpent, decimals: false)).font(Typo.body).monospacedDigit()
                .foregroundStyle(Palette.mute).frame(width: BudgetColumns.second, alignment: .trailing)
                .accessibilityLabel("Spent \(dollars(n.ownSpent))")
        }
        .frame(minHeight: 46)
    }

    /// The colour of the group a category is in.
    func groupColor(_ c: FinanceCore.Category) -> Color {
        var top = c
        while let p = top.parentID.flatMap({ store.data.category($0) }) { top = p }
        return Palette.group(top.colorKey)
    }

    /// What a category added back starts at: its last three months on average, rounded up to the next $10.
    func suggestedPlan(_ c: FinanceCore.Category, before month: Day) -> Cents {
        let avg = BudgetEngine.history(store.data, categories: [c.id], before: month, today: store.today).lastThreeAverage ?? 0
        return max(0, (avg + 999) / 1_000 * 1_000)
    }

    func popover(_ state: State<UUID?>, _ id: UUID) -> Binding<Bool> {
        Binding(get: { state.wrappedValue == id }, set: { if !$0 { state.wrappedValue = nil } })
    }

    func toggle(_ id: UUID) {
        withAnimation(.easeOut(duration: 0.15)) { if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) } }
    }

    // MARK: Set aside

    /// Transfers into savings, then each pot: what's put away this month, and what's in it.
    func setAside(_ b: BudgetMonth) -> some View {
        let pots = BudgetEngine.pots(store.data, projection: store.projection, month: min(b.month, store.today.firstOfMonth))
        return VStack(alignment: .leading, spacing: 10) {
            BudgetSectionTitle(title: BudgetKind.setAside.label,
                               subtitle: "Put away each month for savings and for costs that come once or twice a year.") { EmptyView() }
            VStack(spacing: 0) {
                BudgetColumnHeaders(bar: "", first: "This month", second: "In the pot")
                if b.savings.isEmpty && pots.isEmpty {
                    Text("Transfers you schedule into savings, and categories marked irregular, are set aside here before day to day.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                }
                ForEach(Array(b.savings.enumerated()), id: \.element.id) { i, s in
                    savingsRow(s).separated(i > 0)
                }
                ForEach(Array(pots.enumerated()), id: \.element.id) { i, pot in
                    potRow(pot, month: b.month).separated(i > 0 || !b.savings.isEmpty)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    func savingsRow(_ s: SavingsLine) -> some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                Dot(color: Palette.acc)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                    Text("\(s.done ? "Moved" : "Moves") \(monthDay(s.date))\(s.toAccountID.map { " to \(store.accountName($0))" } ?? "")")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: BudgetColumns.bar, height: 1)
            Text(dollars(s.amount)).font(Typo.body).monospacedDigit().frame(width: BudgetColumns.first, alignment: .trailing)
                .accessibilityLabel("This month \(dollars(s.amount))")
            Text("—").font(Typo.body).foregroundStyle(Palette.faint).frame(width: BudgetColumns.second, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 50)
    }

    /// A pot: its plan this month, which you click to change, and its balance, toward what it's next paid out for.
    func potRow(_ pot: BudgetPot, month: Day) -> some View {
        let color = Palette.group(pot.category.colorKey)
        let thisMonth = store.data.planned(pot.category, in: month)
        let status: (text: String, warn: Bool) = {
            if pot.balance < 0 { return ("\(dollars(-pot.balance)) more spent than set aside", true) }
            if pot.balance == 0 && pot.monthly == 0 && thisMonth == 0 && pot.target == nil { return ("Nothing set aside yet", false) }
            guard let due = pot.due, pot.target != nil else { return ("\(dollars(pot.monthly)) a month", false) }
            let when = "Due \(monthDay(due))"
            if pot.short == 0 { return ("\(when) · on track", false) }
            let fix = pot.neededMonthly.map { " \(dollars($0)) a month would cover it." } ?? ""
            return ("\(when) · \(dollars(pot.short)) short.\(fix)", true)
        }()
        let fraction: Double = pot.target.map { $0 > 0 ? Double(max(pot.balance, 0)) / Double($0) : 0 } ?? 0
        var detail = [status.text]
        if pot.spentThisMonth > 0 { detail.append("\(dollars(pot.spentThisMonth)) spent from it this month") }
        return HStack(spacing: 16) {
            HStack(spacing: 10) {
                Dot(color: color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pot.category.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(detail.joined(separator: " · ")).font(Typo.secondary)
                        .foregroundStyle(status.warn ? Palette.warn : Palette.mute).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if pot.target != nil {
                    ProgressBar(spent: Cents(fraction * 1000), scheduled: 0, planned: 1000,
                                color: status.warn ? Palette.warn : color, height: 6)
                } else {
                    Color.clear.frame(height: 1)
                }
            }
            .frame(width: BudgetColumns.bar)
            PlanButton(amount: thisMonth) { planFor = pot.id }
                .accessibilityLabel("This month \(dollars(thisMonth))")
                .help("Change what's set aside for \(pot.category.name) each month")
                .frame(width: BudgetColumns.first, alignment: .trailing)
                .popover(isPresented: popover(planForState, pot.id), arrowEdge: .bottom) {
                    PlanEditor(category: pot.category, month: month, current: thisMonth) { planFor = nil }
                }
            VStack(alignment: .trailing, spacing: 1) {
                Text(dollars(pot.balance)).font(Typo.body).monospacedDigit()
                    .foregroundStyle(pot.balance < 0 ? Palette.warn : Palette.ink)
                if let target = pot.target {
                    Text("of \(dollars(target))").font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                }
            }
            .frame(width: BudgetColumns.second, alignment: .trailing)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("In the pot \(dollars(pot.balance))\(pot.target.map { " of \(dollars($0))" } ?? "")")
        }
        .frame(minHeight: 50)
    }

    // MARK: Bills and fixed

    /// The categories your schedule plans: paid this month and still to come. Nothing to plan or cover here. In a month
    /// that's over, what was counted but not paid shows as not used, so the rows still add up to the strip above.
    func fixed(_ b: BudgetMonth) -> some View {
        let rows = BudgetEngine.fixedRows(store.data, projection: store.projection, in: b)
        let bills = BudgetEngine.fixedPayments(store.data, projection: store.projection, in: b)
        let paid = bills.filter(\.isPaid).count
        let over = BudgetEngine.billsOver(store.data, month: b.month, categories: b.fixedCategories)
        let ids = Set(rows.map(\.id))
        let unplaced = over.filter { o in o.categoryID.map { !ids.contains($0) } ?? true }
        let finished = store.today > b.month.lastOfMonth
        return VStack(alignment: .leading, spacing: 10) {
            BudgetSectionTitle(title: BudgetKind.fixed.label,
                               subtitle: "Already spoken for. Your schedule sets these, so there's nothing to plan.") {
                if !bills.isEmpty {
                    Text("\(paid) of \(bills.count) paid").font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                }
            }
            VStack(spacing: 0) {
                BudgetColumnHeaders(bar: "", first: "Paid", second: finished ? "Not used" : "To come")
                if rows.isEmpty {
                    Text("Nothing scheduled with a category this month. Bills you schedule plan themselves here.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                    VStack(alignment: .leading, spacing: 0) {
                        fixedRow(r, finished: finished)
                        let tags = over.filter { $0.categoryID == r.id }
                        if !tags.isEmpty { overTags(tags).padding(.leading, 18).padding(.bottom, 8) }
                        if expanded.contains(r.id) {
                            BudgetEntriesList(month: b.month, categories: [r.id], trailingInset: 0)
                        }
                    }
                    .separated(i > 0)
                }
                if !unplaced.isEmpty { overTags(unplaced).padding(.vertical, 8).separated(!rows.isEmpty) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    func fixedRow(_ r: BudgetFixedRow, finished: Bool) -> some View {
        let n = r.node
        var detail: [String] = []
        switch r.setBy {
        case .auto(let a): detail.append(a.setBy)
        case .movedByYou: detail.append("Moved here by you")
        case .payments(let count): detail.append(count == 1 ? "Set by its payment" : "Set by its payments")
        case .ownPlan: detail.append("Planned at \(dollars(n.ownPlanned))")
        }
        if let next = r.next { detail.append("next \(monthDay(next))") }
        let open = expanded.contains(n.id)
        return HStack(spacing: 16) {
            Button { toggle(n.id) } label: {
                HStack(spacing: 10) {
                    Dot(color: groupColor(n.category))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(r.path).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.faint)
                                .rotationEffect(.degrees(open ? 90 : 0))
                        }
                        Text(detail.joined(separator: " · ")).font(Typo.secondary).foregroundStyle(Palette.mute)
                            .monospacedDigit().lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide the payments behind \(n.category.name)" : "Show the payments behind \(n.category.name) this month")
            HStack {
                // A category you moved can go back, even one its bills or the mortgage would plan anyway.
                if n.category.budgetKind == .fixed {
                    LinkButton(title: "Move back") {
                        store.change("\(n.category.name) is back where Financy puts it.") { $0.setBudgetKind(n.id, nil) }
                    }
                    .help("Put \(n.category.name) back where Financy puts it")
                }
                Spacer(minLength: 0)
            }
            .frame(width: BudgetColumns.bar)
            Text(r.paid == 0 ? "—" : dollars(r.paid)).font(Typo.body).monospacedDigit()
                .foregroundStyle(r.paid == 0 ? Palette.faint : Palette.ink).frame(width: BudgetColumns.first, alignment: .trailing)
                .accessibilityLabel("Paid \(dollars(r.paid))")
            Text(r.toCome == 0 ? "—" : Money.format(r.toCome, decimals: false)).font(Typo.body).monospacedDigit()
                .foregroundStyle(r.toCome == 0 || finished ? Palette.faint : Palette.ink)
                .frame(width: BudgetColumns.second, alignment: .trailing)
                .accessibilityLabel("\(finished ? "Not used" : "To come") \(Money.format(r.toCome, decimals: false))")
        }
        .frame(minHeight: 50)
    }

    /// Bills that came in over what the schedule had them at: up to three, then how many more.
    func overTags(_ over: [BillOverrun]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(over.prefix(3)) { o in
                Tag(text: "\(o.name) came in \(dollars(o.over)) over its estimate", tone: .warn)
                    .help("Paid \(dollars(o.paid)) on the bill due \(monthDay(o.due)), scheduled at \(dollars(o.expected))")
            }
            if over.count > 3 {
                Text("\(over.count - 3) more came in over their estimates").font(Typo.secondary).foregroundStyle(Palette.warn)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder var unfiledCard: some View {
        let items = BudgetEngine.unfiled(store.data, month: month)
        if !items.isEmpty {
            let total = items.reduce(0) { $0 + $1.amount }
            Card(fill: Palette.warnSoft, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(items.count) \(items.count == 1 ? "needs" : "need") a category").font(Typo.bodySemibold)
                    Spacer()
                    Text(Money.format(total)).font(Typo.bodySemibold).monospacedDigit()
                }
                ForEach(items.prefix(3)) { u in
                    let t = u.transaction
                    let guess = u.suggestion.flatMap { store.data.category($0) }
                    HStack(spacing: 8) {
                        Text("\(t.payee) \(Money.format(u.amount))\(guess.map { " · \($0.name)?" } ?? "")")
                            .font(Typo.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        if let guess {
                            Button("Yes") {
                                store.change("Filed \(t.payee) under \(guess.name).") { $0.file(t.id, under: guess.id) }
                            }
                            .buttonStyle(.borderedProminent).controlSize(.small)
                            .help("File it under \(store.data.path(of: guess.id)), like last time")
                        }
                        Button(guess == nil ? "Choose…" : "Other…") { store.edit(t.id) }.controlSize(.small)
                    }
                }
                if items.count > 3 {
                    LinkButton(title: "Sort out the rest") { store.open(.importRules) }
                }
            }
        }
    }

    /// Last month, if it hasn't been closed yet.
    @ViewBuilder var closeLastMonthPrompt: some View {
        let last = store.today.firstOfMonth.adding(months: -1)
        let lb = BudgetEngine.month(store.data, projection: store.projection, month: last)
        if !store.data.isClosed(last) && lb.dayToDaySpent > 0 && lb.dayToDayPlanned > 0 && lb.left != 0 {
            HStack(spacing: 12) {
                Image(systemName: lb.left > 0 ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(lb.left > 0 ? Palette.acc : Palette.warn)
                Text(lb.left > 0 ? "\(last.monthName) is done: you finished \(dollars(lb.left)) under plan. Decide where it goes."
                     : "\(last.monthName) is done: it went \(dollars(-lb.left)) over plan. Decide what covers it.")
                    .font(Typo.body)
                Spacer()
                Button("Close \(last.monthName)") { sheet = .close(last) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10).fill(lb.left > 0 ? Palette.accSoft : Palette.warnSoft))
        }
    }
}

/// A line under the big number, with a dot in front.
struct HeroLine: View {
    var text: String
    var color: Color
    var strong = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Dot(color: color).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(text).font(Typo.body).foregroundStyle(strong ? Palette.ink : Palette.mute)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A planned amount you click to change, in a box so it looks like it can be changed.
struct PlanButton: View {
    var amount: Cents
    var action: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }
    var body: some View {
        Button(action: action) {
            Text(dollars(amount)).font(Typo.body).monospacedDigit().foregroundStyle(Palette.ink)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .frame(minWidth: 52, alignment: .trailing)
                .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Palette.hover : Palette.bg))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(hovering ? Palette.faint : Palette.field))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Change the plan")
    }
}

/// The transactions, split lines and scheduled items behind a budget row.
struct BudgetEntriesList: View {
    @Environment(Store.self) private var store
    var month: Day
    var categories: Set<UUID>
    var trailingInset: CGFloat = 226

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
        .padding(.leading, 18).padding(.trailing, trailingInset).padding(.bottom, 10)
    }
}

/// The Budget's columns, the same in every section so the figures line up.
enum BudgetColumns {
    static let bar: CGFloat = 180
    static let first: CGFloat = 80
    static let second: CGFloat = 110
}

/// A section's title on the Budget, read out as a heading, with what the section is for.
struct BudgetSectionTitle<Trailing: View>: View {
    var title: String
    var subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Typo.section).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

/// A section's column headings: the name, then the bar's column and the two figures. Hidden from VoiceOver, which
/// reads each figure with its own label.
struct BudgetColumnHeaders: View {
    var name = "Category"
    var bar: String
    var first: String
    var second: String

    var body: some View {
        HStack(spacing: 16) {
            ColumnHeader(text: name)
            ColumnHeader(text: bar).frame(width: BudgetColumns.bar)
            ColumnHeader(text: first, alignment: .trailing).frame(width: BudgetColumns.first)
            ColumnHeader(text: second, alignment: .trailing).frame(width: BudgetColumns.second)
        }
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityHidden(true)
    }
}
