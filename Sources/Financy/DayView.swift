import SwiftUI
import FinanceCore

/// How much time Calendar shows at once.
enum CalendarSpan: String, CaseIterable {
    case day, week, month
    var label: String { rawValue.capitalized }
}

/// A day, a week or a month at a glance: what happened (or is expected), where every balance ends up, and where the money went.
struct DayView: View {
    @Environment(Store.self) private var store
    private let showTransfersState = State<Bool>(initialValue: true)
    private var showTransfers: Bool { get { showTransfersState.wrappedValue } nonmutating set { showTransfersState.wrappedValue = newValue } }
    private let pickingState = State<Bool>(initialValue: false)
    private var picking: Bool { get { pickingState.wrappedValue } nonmutating set { pickingState.wrappedValue = newValue } }

    var day: Day { store.snapshotDay ?? store.today }
    var span: CalendarSpan { store.snapshotSpan }
    var weekStart: Day { day.startOfWeek(firstWeekday: store.firstWeekday) }
    var start: Day {
        switch span {
        case .day: day
        case .week: weekStart
        case .month: day.firstOfMonth
        }
    }
    var end: Day {
        switch span {
        case .day: day
        case .week: weekStart.adding(days: 6)
        case .month: day.lastOfMonth
        }
    }
    /// The first day of the day, week or month `n` along from this one.
    func start(moved n: Int) -> Day {
        switch span {
        case .day: start.adding(days: n)
        case .week: start.adding(days: 7 * n)
        case .month: start.adding(months: n)
        }
    }

    var body: some View {
        let s = store.snapshot(from: start, through: end)
        Page(spacing: 28) {
            header(s)
            if span == .month {
                MonthGrid(days: s.days, firstWeekday: store.firstWeekday, today: store.today) { store.openDay($0, span: .day) }
            } else {
                // The strip of days always shows the week the day is in.
                let week = span == .week ? s : store.snapshot(from: weekStart, through: weekStart.adding(days: 6))
                WeekStrip(days: week.days, selected: span == .week ? nil : day, today: store.today) { store.openDay($0, span: .day) }
            }
            if !s.lows.isEmpty { lowNotice(s) }
            if s.beyondForecast {
                Notice(text: "The forecast goes as far as \(store.forecastEnd.medium), so there are no balances past that.", warn: false)
            }
            stats(s)
            HStack(alignment: .top, spacing: 48) {
                movements(s).frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: Metrics.sectionGap) {
                    SnapshotBalances(snapshot: s, span: span)
                    if !s.spending.isEmpty { SnapshotSpending(spending: s.spending) }
                }
                .frame(width: 320)
            }
        }
        .navigationTitle("Calendar")
        .navigationSubtitle(span == .month ? start.monthNameYear : span == .week ? "Week of \(start.medium)" : day.medium)
    }

    // MARK: Header

    @ViewBuilder func header(_ s: PeriodSnapshot) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Typo.hero).foregroundStyle(Palette.ink)
                Text(when(s)).font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            Spacer(minLength: 16)
            Picker("Show", selection: Binding(get: { span }, set: { store.snapshotSpan = $0 })) {
                ForEach(CalendarSpan.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Show one day, or the whole week or month it's in")
            HStack(spacing: 6) {
                Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 14) }
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Previous \(span.rawValue) (⌘[)")
                Button("Today") { store.openDay(store.today) }
                    .keyboardShortcut("t", modifiers: .command)
                    .disabled(store.today >= start && store.today <= end && (span != .day || day == store.today))
                    .help("Go to today (⌘T)")
                Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 14) }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(start(moved: 1) > store.forecastEnd)
                    .help("Next \(span.rawValue) (⌘])")
            }
            Button { picking = true } label: { Image(systemName: "calendar") }
                .help("Pick a date")
                .popover(isPresented: pickingState.projectedValue, arrowEdge: .bottom) {
                    DateJumper(day: day) { picking = false }
                }
        }
    }

    func step(_ n: Int) {
        // By month, keep the day of the month so switching back to Day lands somewhere sensible.
        let to = span == .month ? day.adding(months: n) : day.adding(days: n * (span == .week ? 7 : 1))
        // Only going forward stops at the forecast's end. The last month's grid has days past it, and going back
        // from one of those should still move one step.
        store.openDay(n > 0 ? min(to, store.forecastEnd) : to)
    }

    var title: String {
        let thisYear = day.year == store.today.year
        if span == .month { return start.monthNameYear }
        if span == .week {
            let a = start.date.formatted(.dateTime.month(.abbreviated).day())
            let b = end.month == start.month ? end.date.formatted(.dateTime.day()) : end.date.formatted(.dateTime.month(.abbreviated).day())
            return "\(a) – \(b)" + (thisYear && end.year == store.today.year ? "" : ", \(end.year)")
        }
        return thisYear ? day.date.formatted(.dateTime.weekday(.wide).month(.wide).day())
            : day.date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
    }

    /// "Today", "3 days ago · from your statements", "In 2 weeks · forecast".
    func when(_ s: PeriodSnapshot) -> String {
        let t = store.today
        if span == .month {
            if s.containsToday { return "This month · what's happened so far, then what's expected" }
            let m = abs(monthsBetween(store.today, start))
            let away = m < 24 ? "\(m) months" : "\(m / 12) years"
            let n = m == 1 ? (s.isPast ? "Last month" : "Next month") : s.isPast ? "\(away) ago" : "In \(away)"
            return n + (s.isPast ? " · from your statements" : " · forecast")
        }
        if span == .week {
            if s.containsToday { return "This week · what's happened so far, then what's expected" }
            let w = abs(weekStart.days(until: t.startOfWeek(firstWeekday: store.firstWeekday))) / 7
            let n = w == 1 ? (s.isPast ? "Last week" : "Next week") : s.isPast ? "\(distance(w * 7)) ago" : "In \(distance(w * 7))"
            return n + (s.isPast ? " · from your statements" : " · forecast")
        }
        let n = t.days(until: day)
        switch n {
        case 0: return "Today · what's happened so far, then what's still expected"
        case 1: return "Tomorrow · forecast"
        case -1: return "Yesterday · from your statements"
        case ..<0: return "\(distance(-n)) ago · from your statements"
        default: return "In \(distance(n)) · forecast"
        }
    }

    func distance(_ days: Int) -> String {
        switch days {
        case ..<14: return "\(days) days"
        case ..<60: return "\(days / 7) weeks"
        case ..<730: let m = max(2, Int((Double(days) / 30.44).rounded())); return "\(m) months"
        default: return "\(Int((Double(days) / Day.daysPerYear).rounded())) years"
        }
    }

    // MARK: Numbers

    @ViewBuilder func stats(_ s: PeriodSnapshot) -> some View {
        let closings = s.balances.map(\.closing)
        let openings = s.balances.map(\.opening)
        StatStrip {
            if let c = s.cashClosing {
                KeyStat(label: "Cash at end of \(span.rawValue)", value: Money.format(c, decimals: false),
                        note: s.cashOpening.map { changeNote(c - $0) },
                        valueColor: c < 0 ? Palette.warn : Palette.ink)
            }
            KeyStat(label: "Money in", value: Money.format(s.moneyIn, decimals: false),
                    valueColor: s.moneyIn > 0 ? Palette.acc : Palette.ink)
            KeyStat(label: "Money out", value: Money.format(s.moneyOut, decimals: false))
            if !closings.contains(where: { $0 == nil }) {
                let worth = closings.reduce(0) { $0 + ($1 ?? 0) }
                let before: Cents? = openings.contains(where: { $0 == nil }) ? nil : openings.reduce(0) { $0 + ($1 ?? 0) }
                KeyStat(label: "Net worth", value: Money.format(worth, decimals: false), note: before.map { changeNote(worth - $0) })
            }
        }
        .help("Moves between your own accounts and investment growth aren't counted in money in and out.")
    }

    func changeNote(_ c: Cents) -> String {
        c == 0 ? "No change" : "\(Money.format(c, sign: true, decimals: false)) \(span == .day ? "on the day" : "over the \(span.rawValue)")"
    }

    @ViewBuilder func lowNotice(_ s: PeriodSnapshot) -> some View {
        let lines = s.lows.map { l -> String in
            let name = store.accountName(l.accountID)
            let below = l.balance < 0 ? "below zero" : "below your \(Money.format(l.alert ?? 0, decimals: false)) alert"
            return "\(name) is at \(Money.format(l.balance, decimals: false)) \(relativeDayInline(l.day, today: store.today)), \(below)."
        }
        Notice(text: lines.joined(separator: " "), warn: true, action: ("Open Cash flow", { store.open(.cashFlow, account: s.lows[0].accountID) }))
    }

    // MARK: Movements

    @ViewBuilder func movements(_ s: PeriodSnapshot) -> some View {
        let shown = s.entries.filter { showTransfers || !$0.isTransfer }
        let hidden = s.entries.count - shown.count
        let current = span == .day ? "Today" : "This \(span.rawValue)"
        let title = s.containsToday ? current : s.isPast ? "What happened" : "What's expected"
        PageSection(title: title, subtitle: subtitle(shown, hidden: hidden)) {
            Toggle("Show transfers", isOn: showTransfersState.projectedValue).toggleStyle(.checkbox).font(Typo.body)
                .help("Moves between your own accounts, such as card payments")
        } content: {
            if shown.isEmpty {
                Text(emptyText(s)).font(Typo.body).foregroundStyle(Palette.mute).padding(.vertical, 6)
            } else if span != .day {
                let byDay = Dictionary(grouping: shown, by: \.date)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(byDay.keys.sorted().enumerated()), id: \.element) { i, d in
                        DayHeader(day: d, today: store.today, summary: s.days.first { $0.day == d }) { store.openDay(d, span: .day) }
                            .padding(.top, i == 0 ? 0 : 16)
                        rows(byDay[d] ?? [])
                    }
                }
            } else if s.containsToday {
                // Today: what's gone through, then what's still to come.
                let done = shown.filter { $0.kind == .recorded }
                let expected = shown.filter { $0.kind != .recorded }
                VStack(alignment: .leading, spacing: 0) {
                    if !done.isEmpty {
                        GroupLabel(text: "Gone through").padding(.bottom, 4)
                        rows(done)
                    }
                    if !expected.isEmpty {
                        GroupLabel(text: "Still expected").padding(.top, done.isEmpty ? 0 : 16).padding(.bottom, 4)
                        rows(expected)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) { rows(shown) }
            }
        }
    }

    func rows(_ es: [PeriodSnapshot.Entry]) -> some View {
        ForEach(Array(es.enumerated()), id: \.element.id) { i, e in
            SnapshotRow(entry: e).separated(i > 0)
        }
    }

    func subtitle(_ shown: [PeriodSnapshot.Entry], hidden: Int) -> String {
        let n = shown.filter { $0.kind != .skipped }.count
        var parts = ["\(n) \(n == 1 ? "item" : "items")"]
        if hidden > 0 { parts.append("\(hidden) transfer\(hidden == 1 ? "" : "s") hidden") }
        return parts.joined(separator: " · ")
    }

    func emptyText(_ s: PeriodSnapshot) -> String {
        let when = switch span {
        case .day: relativeDayInline(day, today: store.today)
        case .week: "this week"
        case .month: "in \(start.monthName)"
        }
        if s.isPast { return "Nothing in your statements \(when)." }
        if s.isFuture { return "Nothing expected \(when)." }
        return "Nothing has gone through or is expected \(when)."
    }
}

// MARK: - Pieces

/// Pick a date quickly, however far ahead: month and year menus, a box to type a date, a calendar for the day,
/// and jumps ahead from today.
struct DateJumper: View {
    @Environment(Store.self) private var store
    var day: Day
    var close: () -> Void

    var body: some View {
        let today = store.today
        let last = store.forecastEnd
        let first = store.data.transactions.map(\.date).min() ?? today.adding(months: -12)
        let years = Array(min(first.year, today.year - 1)...last.year)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Picker("Month", selection: Binding(get: { day.month }, set: { go(day.year, $0) })) {
                    ForEach(1...12, id: \.self) { m in Text(Day(2000, m, 1).monthName).tag(m) }
                }
                .menuField(width: 120)
                Picker("Year", selection: Binding(get: { day.year }, set: { go($0, day.month) })) {
                    ForEach(years, id: \.self) { y in Text(String(y)).tag(y) }
                }
                .menuField(width: 84)
                Spacer(minLength: 0)
                DatePicker("Date", selection: Binding(get: { day.date }, set: { pick(Day.today($0), close: false) }),
                           in: Date.distantPast...last.date, displayedComponents: .date)
                    .datePickerStyle(.field).labelsHidden().fixedSize()
                    .help("Type a date")
            }
            DatePicker("Date", selection: Binding(get: { day.date }, set: { pick(Day.today($0), close: true) }),
                       in: Date.distantPast...last.date, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                Text("Jump ahead from today").font(Typo.label).foregroundStyle(Palette.mute)
                let jumps: [(String, Day)] = [("1 month", today.adding(months: 1)), ("3 months", today.adding(months: 3)),
                                              ("6 months", today.adding(months: 6)), ("1 year", today.adding(months: 12)),
                                              ("5 years", today.adding(months: 60)), ("10 years", today.adding(months: 120))]
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(jumps, id: \.0) { label, d in
                        Button(label) { pick(d, close: true) }.frame(maxWidth: .infinity)
                            .help(d.medium)
                    }
                }
                .controlSize(.regular)
                HStack(spacing: 14) {
                    if let r = store.data.resolvedRetirement?.retireDay, r > today, r <= last {
                        LinkButton(title: "When you retire, \(r.monthYear)") { pick(r, close: true) }
                    }
                    LinkButton(title: "20 years, \(last.monthYear)") { pick(last, close: true) }
                    Spacer()
                    LinkButton(title: "Today") { pick(today, close: true) }
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    /// The same day of the month in another month or year, or its last day when it's shorter.
    func go(_ year: Int, _ month: Int) {
        pick(Day.clamped(year: year, month: month, day: day.day), close: false)
    }

    func pick(_ d: Day, close shut: Bool) {
        store.openDay(min(d, store.forecastEnd))
        if shut { close() }
    }
}

/// A sentence across the page, with an optional link.
struct Notice: View {
    var text: String
    var warn: Bool
    var action: (String, () -> Void)? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: warn ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 12)).foregroundStyle(warn ? Palette.warn : Palette.acc)
            Text(text).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action { LinkButton(title: action.0, action: action.1) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(warn ? Palette.warnSoft : Palette.accSoft))
    }
}

/// On the screens that work out pay and tax, and on the retirement plan (`plan`): says Alberta's rules are used
/// where the province's own aren't built yet.
struct ProvinceRulesNotice: View {
    @Environment(Store.self) private var store
    var plan = false
    var body: some View {
        let home = store.data.settings.home
        if let text = plan ? home.planNotice : home.rulesNotice {
            Notice(text: text, warn: true, action: ("Settings", { store.openSettings(.provinceRules) }))
        }
    }
}

/// The seven days of a week as tiles: money in and out, and cash at the end of the day. Click one to see it.
struct WeekStrip: View {
    var days: [PeriodSnapshot.DaySummary]
    /// The day shown; nil when the whole week is.
    var selected: Day?
    var today: Day
    var pick: (Day) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(days) { d in
                DayTile(summary: d, selected: selected.map { $0 == d.day } ?? true, wholeWeek: selected == nil, today: today) { pick(d.day) }
            }
        }
    }
}

/// A month laid out in weeks. Click a day to see it.
struct MonthGrid: View {
    var days: [PeriodSnapshot.DaySummary]
    /// 1 for Monday through 7 for Sunday.
    var firstWeekday: Int
    var today: Day
    var pick: (Day) -> Void

    var body: some View {
        // Empty squares before the 1st, so it falls under its weekday.
        let blanks = days.first.map { ($0.day.weekday - firstWeekday + 7) % 7 } ?? 0
        let weekdays = (0..<7).map { Day.weekdayNames[(firstWeekday - 1 + $0) % 7] }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
            ForEach(weekdays, id: \.self) { name in
                Text(name).font(Typo.label).foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 10)
            }
            // Negative ids, so they can't be mistaken for anything else in the grid.
            ForEach(-blanks..<0, id: \.self) { _ in Color.clear.frame(height: 1) }
            ForEach(days) { d in
                DayTile(summary: d, selected: false, wholeWeek: false, today: today, compact: true) { pick(d.day) }
            }
        }
    }
}

struct DayTile: View {
    var summary: PeriodSnapshot.DaySummary
    var selected: Bool
    var wholeWeek: Bool
    var today: Day
    /// In the month grid, where the column says the weekday.
    var compact = false
    var pick: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        let d = summary.day
        let isToday = d == today
        let future = d > today
        Button(action: pick) {
            VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                HStack(spacing: 4) {
                    if compact {
                        Text(d.date.formatted(.dateTime.day())).font(Typo.bodySemibold).monospacedDigit()
                            .foregroundStyle(isToday ? Palette.acc : Palette.ink)
                        if isToday { Text("Today").font(Typo.micro).foregroundStyle(Palette.acc) }
                    } else {
                        Text(isToday ? "Today" : d.date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(Typo.label).foregroundStyle(isToday ? Palette.acc : Palette.mute)
                    }
                    Spacer(minLength: 0)
                    if summary.hasPay {
                        Image(systemName: "dollarsign.circle.fill").font(.system(size: 11)).foregroundStyle(Palette.acc).help("Payday")
                    }
                }
                if !compact {
                    Text(d.date.formatted(.dateTime.day()))
                        .font(.system(size: 20, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(isToday ? Palette.acc : Palette.ink)
                }
                VStack(alignment: .leading, spacing: 1) {
                    if summary.moneyIn > 0 {
                        Text("+" + Money.compact(summary.moneyIn)).foregroundStyle(Palette.acc)
                    }
                    if summary.moneyOut > 0 {
                        Text("−" + Money.compact(summary.moneyOut)).foregroundStyle(Palette.ink)
                    }
                    // A month of "Quiet" is just noise, so only the week says it.
                    if summary.moneyIn == 0 && summary.moneyOut == 0 && (summary.count > 0 || !compact) {
                        Text(summary.count > 0 ? "Transfers" : "Quiet").foregroundStyle(Palette.faint)
                    }
                }
                .font(Typo.label).monospacedDigit()
                Spacer(minLength: 0)
                if let c = summary.cash {
                    Text(Money.compact(c)).font(Typo.label).monospacedDigit()
                        .foregroundStyle(summary.low ? Palette.warn : Palette.faint)
                        .help(summary.low ? "An account ends the day below its alert" : "Cash on hand at the end of the day")
                }
            }
            .padding(compact ? 8 : 10)
            .frame(maxWidth: .infinity, minHeight: compact ? 82 : 116, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(selected && !wholeWeek ? Palette.accSoft : hovering ? Palette.hover : Palette.bg))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(selected && !wholeWeek ? Palette.acc.opacity(0.6) : Palette.line,
                              style: StrokeStyle(lineWidth: 1, dash: future ? [3, 2.5] : [])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(future ? "Show \(d.short) (forecast)" : "Show \(d.short)")
        .accessibilityLabel("\(d.medium), \(Money.format(summary.moneyIn, decimals: false)) in, \(Money.format(summary.moneyOut, decimals: false)) out")
    }
}

/// A day's heading in the week's list. Click to see just that day.
struct DayHeader: View {
    var day: Day
    var today: Day
    var summary: PeriodSnapshot.DaySummary?
    var open: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                let rel = relativeDay(day, today: today)
                Text(rel == day.short ? rel : "\(rel) · \(day.short)")
                    .font(Typo.label.weight(.semibold)).foregroundStyle(day == today ? Palette.acc : Palette.mute)
                Spacer()
                if let s = summary, let c = s.cash {
                    Text("Cash \(Money.format(c, decimals: false)) at end of day").font(Typo.label)
                        .foregroundStyle(s.low ? Palette.warn : Palette.faint).monospacedDigit()
                }
            }
            .padding(.bottom, 4)
            .opacity(hovering ? 0.7 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Show just \(day.short)")
    }
}

/// One thing that happened or is expected. Clicking opens it where it lives.
struct SnapshotRow: View {
    @Environment(Store.self) private var store
    var entry: PeriodSnapshot.Entry

    var body: some View {
        let skipped = entry.kind == .skipped
        Button(action: open) {
            HStack(spacing: 12) {
                StatusGlyph(kind: entry.kind == .recorded ? .cleared : entry.isEstimate ? .estimate : .scheduled).frame(width: 12)
                Dot(color: store.dotColor(category: entry.categoryID ?? entry.allocations.first { $0.categoryID != nil }?.categoryID,
                                          transfer: entry.isTransfer), size: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                        .strikethrough(skipped, color: Palette.faint)
                    Text(detail).font(Typo.secondary).foregroundStyle(entry.isLate ? Palette.warn : Palette.mute).lineLimit(1)
                }
                Spacer(minLength: 12)
                if entry.isPay { Tag(text: "Pay", tone: .accent) }
                if skipped { Tag(text: "Skipped") }
                MoneyText(cents: entry.amount, sign: true, weight: entry.isTransfer ? .medium : .semibold,
                          muted: entry.isTransfer || skipped || entry.isGrowth)
                    .strikethrough(skipped, color: Palette.faint)
                    .frame(minWidth: 96, alignment: .trailing)
            }
            .opacity(skipped ? 0.6 : 1)
            .rowChrome(minHeight: 44)
        }
        .buttonStyle(.plain)
        .help(helpText)
        .contextMenu {
            if let item = entry.item {
                ScheduledActions(item: item, skipped: skipped)
            } else if let id = entry.transactionID {
                Button("Edit…") { store.edit(id) }
            }
            Button("Show \(store.accountName(entry.accountID)) in Cash flow") { store.open(.cashFlow, account: entry.accountID) }
        }
    }

    var detail: String {
        let account = entry.toAccountID.map { "\(store.accountName(entry.accountID)) → \(store.accountName($0))" }
            ?? store.accountName(entry.accountID)
        var category = entry.isTransfer ? (entry.toAccountID == nil ? "Transfer" : nil) : store.data.category(entry.categoryID)?.name
        if category == nil && !entry.isTransfer {
            // Split across categories, e.g. a mortgage payment's interest, principal and property tax.
            var names: [String] = []
            for a in entry.allocations {
                if let n = store.data.category(a.categoryID)?.name, !names.contains(n) { names.append(n) }
            }
            if !names.isEmpty { category = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? "…" : "") }
        }
        // "Everyday Chequing → Car loan · Car loan" says it twice.
        if let c = category, account.hasSuffix(c) { category = nil }
        let late = entry.isLate ? entry.item.map { "Expected \($0.expectedOn.short), not in your statements yet" } : nil
        let note = entry.kind == .recorded ? (entry.detail.isEmpty ? nil : entry.detail) : entry.detail
        return [account, late ?? category, late == nil ? note : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var helpText: String {
        guard let item = entry.item else { return "Edit this transaction" }
        switch item.source {
        case .rule: return "Open this in Scheduled"
        case .cardPayment: return "Show this card in Cash flow"
        case .mortgagePayment, .mortgageExtra: return "Open Mortgage"
        case .interest: return "Show this account in Cash flow"
        case .retirement: return "Open your retirement plan"
        case .budget: return "Planned on the Budget"
        }
    }

    func open() {
        guard let item = entry.item else {
            if let id = entry.transactionID { store.edit(id) }
            return
        }
        switch item.source {
        case .rule(let id): store.open(.recurring, rule: id)
        case .cardPayment(let card): store.open(.cashFlow, account: card)
        case .mortgagePayment, .mortgageExtra: store.open(.mortgage)
        case .interest(let a): store.open(.cashFlow, account: a)
        case .retirement: store.open(.retirement)
        case .budget: store.open(.budget)
        }
    }
}

/// Every account's balance at the end of the period, grouped like the sidebar, with the change over it.
struct SnapshotBalances: View {
    @Environment(Store.self) private var store
    var snapshot: PeriodSnapshot
    var span: CalendarSpan

    var body: some View {
        let groups: [(String, [Account], Bool)] = [
            ("Cash", store.cashAccounts, false),
            ("Investments", store.investmentAccounts, false),
            ("Home & assets", store.assetAccounts, false),
            ("Credit cards owed", store.data.accounts.filter { $0.kind == .creditCard }, true),
            ("Loans owed", store.data.accounts.filter { $0.kind == .mortgage || $0.kind == .loan }, true)
        ]
        PageSection(title: "Balances",
                    subtitle: span == .day ? "At the end of the day, and the change on it"
                                           : "At the end of \(snapshot.end.short), and the change over the \(span.rawValue)") {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(groups, id: \.0) { title, accounts, owed in
                    if !accounts.isEmpty {
                        let closings = accounts.map { snapshot.balance($0.id)?.closing }
                        let total: String? = closings.contains(where: { $0 == nil }) ? nil
                            : Money.compact(closings.reduce(0) { $0 + ($1 ?? 0) } * (owed ? -1 : 1))
                        VStack(alignment: .leading, spacing: 0) {
                            GroupLabel(text: title, trailing: total).padding(.bottom, 4)
                            ForEach(accounts) { a in
                                BalanceLine(account: a, balance: snapshot.balance(a.id), owed: owed)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct BalanceLine: View {
    @Environment(Store.self) private var store
    var account: Account
    var balance: PeriodSnapshot.Balance?
    var owed: Bool

    var body: some View {
        let sign: Cents = owed ? -1 : 1
        Button {
            store.open(account.kind == .mortgage ? .mortgage : .cashFlow, account: account.id)
        } label: {
            HStack(spacing: 8) {
                Text(account.name).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 8)
                if let c = balance?.change, c != 0 {
                    Text(Money.format(c * sign, sign: true, decimals: false)).font(Typo.label).monospacedDigit()
                        .foregroundStyle(Palette.faint)
                }
                if let b = balance?.closing {
                    HStack(spacing: 2) {
                        if balance?.approximate == true { Text("≈").font(Typo.secondary).foregroundStyle(Palette.faint) }
                        MoneyText(cents: b * sign, weight: .medium, color: low(b) ? Palette.warn : nil)
                    }
                } else {
                    Text("—").font(Typo.body).foregroundStyle(Palette.faint)
                }
            }
            .rowChrome(minHeight: 30)
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    func low(_ b: Cents) -> Bool {
        account.kind.isCash && (b < 0 || account.lowBalanceAlert.map { b < $0 } ?? false)
    }

    var helpText: String {
        if balance?.closing == nil {
            return "Not known: \(account.name)'s statements don't go back that far, or it's past the forecast"
        }
        if balance?.approximate == true {
            return account.kind == .mortgage ? "Before the mortgage's last known balance, so it's that balance"
                : "From before \(account.name)'s last update, so changes in value since then aren't known"
        }
        return account.kind == .mortgage ? "Open Mortgage" : "Show \(account.name) in Cash flow"
    }
}

/// Money out by category, largest first.
struct SnapshotSpending: View {
    @Environment(Store.self) private var store
    var spending: [PeriodSnapshot.Spending]

    var body: some View {
        let top = spending.first?.amount ?? 1
        PageSection(title: "Where the money went") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(spending.prefix(8)) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Dot(color: store.dotColor(category: s.categoryID), size: 7)
                            Text(s.group).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                            Spacer(minLength: 8)
                            MoneyText(cents: s.amount, weight: .medium)
                        }
                        GeometryReader { g in
                            Capsule().fill(store.dotColor(category: s.categoryID).opacity(0.55))
                                .frame(width: max(3, g.size.width * CGFloat(s.amount) / CGFloat(max(top, 1))))
                        }
                        .frame(height: 4)
                        .padding(.leading, 15)
                    }
                }
                if spending.count > 8 {
                    let rest = spending.dropFirst(8).reduce(0) { $0 + $1.amount }
                    HStack {
                        Text("\(spending.count - 8) more").font(Typo.secondary).foregroundStyle(Palette.mute)
                        Spacer()
                        MoneyText(cents: rest, weight: .regular, muted: true)
                    }
                    .padding(.leading, 15)
                }
            }
        }
    }
}
