import SwiftUI
import FinanceCore

/// Editors shared by recurring rules and mortgage extra payments.

enum RecKind: String, CaseIterable, Identifiable {
    case once, weekly, biweekly, monthly, twiceMonthly, everyMonths, yearly, dates
    var id: String { rawValue }
    var label: String {
        switch self {
        case .once: "Once"
        case .weekly: "Every week"
        case .biweekly: "Every 2 weeks"
        case .monthly: "Monthly"
        case .twiceMonthly: "Twice a month"
        case .everyMonths: "Every few months"
        case .yearly: "Yearly"
        case .dates: "On specific dates"
        }
    }
    init(_ r: Recurrence) {
        switch r {
        case .once: self = .once
        case .weekly(let w, _): self = w >= 2 ? .biweekly : .weekly
        case .monthly: self = .monthly
        case .twiceMonthly: self = .twiceMonthly
        case .everyMonths: self = .everyMonths
        case .yearly: self = .yearly
        case .dates: self = .dates
        }
    }
    /// The schedule repeating this way, or once, from its date (`ScheduleForm`).
    func apply(to schedule: Schedule) -> Schedule {
        self == .once ? ScheduleForm.oneTime(schedule, on: schedule.placedOn) : ScheduleForm.repeating(schedule, as: make)
    }
    func make(start: Day) -> Recurrence {
        switch self {
        case .once: return .once(start)
        case .weekly: return .weekly(weeks: 1, anchor: start)
        case .biweekly: return .weekly(weeks: 2, anchor: start)
        case .monthly: return .monthly(.day(start.day))
        case .twiceMonthly: return .twiceMonthly(.day(15), .lastBusinessDay)
        case .everyMonths: return .everyMonths(months: 3, anchor: start)
        case .yearly: return .yearly(month: start.month, .day(start.day))
        case .dates: return .dates([start])
        }
    }
}

let monthDayOptions: [MonthDay] = (1...31).map { MonthDay.day($0) } + [.last, .lastBusinessDay]

struct MonthDayPicker: View {
    @Binding var value: MonthDay
    var body: some View {
        Picker("Day", selection: $value) {
            ForEach(monthDayOptions, id: \.self) { md in
                Text(md.label.prefix(1).uppercased() + md.label.dropFirst()).tag(md)
            }
        }
        .menuField()
    }
}

struct MonthPicker: View {
    @Binding var month: Int
    var width: CGFloat? = nil
    var body: some View {
        Picker("Month", selection: $month) {
            ForEach(1...12, id: \.self) { Text(Day(2026, $0, 1).monthName).tag($0) }
        }
        .menuField(width: width)
    }
}

struct ScheduleEditor: View {
    @Binding var schedule: Schedule
    var showCalendar = true

    var body: some View {
        let kind = Binding<RecKind>(get: { RecKind(schedule.recurrence) },
                                    set: { schedule = $0.apply(to: schedule) })
        VStack(alignment: .leading, spacing: 16) {
            FieldGrid {
                Field(label: "Repeats") {
                    Picker("Repeats", selection: kind) { ForEach(RecKind.allCases) { Text($0.label).tag($0) } }.menuField()
                }
                switch schedule.recurrence {
                case .once(let d):
                    // One date: it's also the start, and stays on the day picked.
                    Field(label: "Date") {
                        DayPicker(title: "Date", day: Binding(get: { d }, set: { schedule = ScheduleForm.oneTime(schedule, on: $0) }))
                    }
                case .monthly(let m):
                    Field(label: "On the") { MonthDayPicker(value: Binding(get: { m }, set: { schedule.recurrence = .monthly($0) })) }
                case .twiceMonthly(let a, let b):
                    Field(label: "First payment") { MonthDayPicker(value: Binding(get: { a }, set: { schedule.recurrence = .twiceMonthly($0, b) })) }
                    Field(label: "Second payment") { MonthDayPicker(value: Binding(get: { b }, set: { schedule.recurrence = .twiceMonthly(a, $0) })) }
                case .weekly(let w, let anchor):
                    Field(label: "Counting from", hint: "Any date it happened on") {
                        DayPicker(title: "From", day: Binding(get: { anchor }, set: { schedule.recurrence = .weekly(weeks: w, anchor: $0) }))
                    }
                case .yearly(let m, let md):
                    Field(label: "Month") { MonthPicker(month: Binding(get: { m }, set: { schedule.recurrence = .yearly(month: $0, md) })) }
                    Field(label: "Day") { MonthDayPicker(value: Binding(get: { md }, set: { schedule.recurrence = .yearly(month: m, $0) })) }
                case .everyMonths(let n, let anchor):
                    Field(label: "Every") {
                        // Only lengths that divide a year, so it's paid a whole number of times a year (`perYear`).
                        Picker("Every", selection: Binding(get: { n }, set: { schedule.recurrence = .everyMonths(months: $0, anchor: anchor) })) {
                            ForEach([2, 3, 4, 6], id: \.self) { Text("\($0) months").tag($0) }
                        }
                        .menuField()
                    }
                    Field(label: "Counting from", hint: "Any date it's due on") {
                        DayPicker(title: "From", day: Binding(get: { anchor }, set: { schedule.recurrence = .everyMonths(months: n, anchor: $0) }))
                    }
                case .dates:
                    EmptyView()
                }
                if ScheduleForm.showsRepeating(schedule) {
                    Field(label: "On a weekend or holiday") {
                        Picker("Shift", selection: $schedule.shift) { ForEach(Shift.allCases, id: \.self) { Text($0.label).tag($0) } }
                            .menuField()
                    }
                    if showCalendar && schedule.shift != .keep {
                        Field(label: "Which holidays", hint: "Banks and payroll close on different days. Settings lists them.") {
                            Picker("Holidays", selection: $schedule.calendar) {
                                Text("Bank holidays").tag(CalendarKind.bank)
                                Text("Payroll holidays").tag(CalendarKind.payroll)
                            }
                            .menuField()
                        }
                    }
                    Field(label: "Starts") { DayPicker(title: "Starts", day: $schedule.start) }
                    Field(label: "Ends") {
                        HStack(spacing: 8) {
                            Picker("Ends", selection: Binding<Int>(
                                get: { if case .on = schedule.end { 1 } else if case .after = schedule.end { 2 } else { 0 } },
                                set: { schedule.end = $0 == 1 ? .on(schedule.start.adding(months: 12))
                                    : $0 == 2 ? .after(count: 12) : .never })) {
                                Text("Never").tag(0); Text("On a date").tag(1); Text("After a number of times").tag(2)
                            }
                            .menuField()
                            if case .on(let d) = schedule.end {
                                DayPicker(title: "End date", day: Binding(get: { d }, set: { schedule.end = .on($0) }))
                            }
                            if case .after(let n) = schedule.end {
                                Stepper("\(n)×", value: Binding(get: { n }, set: { schedule.end = .after(count: max(1, $0)) }),
                                        in: 1...600)
                                    .monospacedDigit().fixedSize()
                            }
                        }
                    }
                }
            }
            if case .dates(let ds) = schedule.recurrence {
                Field(label: "Dates") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(ds.enumerated()), id: \.offset) { i, d in
                            HStack(spacing: 8) {
                                DayPicker(title: "Date \(i + 1)", day: Binding(get: { d }, set: { var x = ds; x[i] = $0; schedule.recurrence = .dates(x) }))
                                RemoveButton(disabled: ds.count == 1) { var x = ds; x.remove(at: i); schedule.recurrence = .dates(x) }
                            }
                        }
                        LinkButton(title: "Add a date", systemImage: "plus") {
                            schedule.recurrence = .dates(ds + [(ds.last ?? schedule.start).adding(months: 1)])
                        }
                    }
                }
            }
        }
    }
}

struct RemoveButton: View {
    var disabled = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle").font(.system(size: 13)).foregroundStyle(disabled ? Palette.faint.opacity(0.5) : Palette.mute)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(disabled).help("Remove")
    }
}

struct AmountEditor: View {
    @Binding var amount: AmountRule
    var history: [Cents] = []
    /// Offers amounts by season or from a date (`ScheduleForm.showsAmountPattern`).
    var patterns = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if patterns {
                Picker("Amount", selection: Binding<Int>(
                    get: { switch amount { case .fixed: 0; case .seasonal: 1; case .steps: 2 } },
                    set: { mode in
                        let t = amount.typical
                        switch mode {
                        case 1: amount = .seasonal([SeasonPeriod(1, 6, t), SeasonPeriod(7, 12, t)])
                        case 2: amount = .steps([AmountStep(from: Day.today(), amount: t)])
                        default: amount = .fixed(t)
                        }
                    })) {
                    Text("Same each time").tag(0); Text("Changes by season").tag(1); Text("Changes on a date").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }

            switch amount {
            case .fixed(let c):
                CentsField(title: "Amount", cents: Binding(get: { c }, set: { amount = .fixed($0) })).frame(width: 160)
            case .seasonal(let ps):
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(ps.enumerated()), id: \.offset) { i, p in
                        HStack(spacing: 8) {
                            MonthPicker(month: Binding(get: { p.fromMonth }, set: { var x = ps; x[i].fromMonth = $0; amount = .seasonal(x) }), width: 130)
                            Text("to").font(Typo.secondary).foregroundStyle(Palette.mute)
                            MonthPicker(month: Binding(get: { p.toMonth }, set: { var x = ps; x[i].toMonth = $0; amount = .seasonal(x) }), width: 130)
                            CentsField(title: "Amount", cents: Binding(get: { p.amount }, set: { var x = ps; x[i].amount = $0; amount = .seasonal(x) }))
                                .frame(width: 130)
                            RemoveButton(disabled: ps.count == 1) { var x = ps; x.remove(at: i); amount = .seasonal(x) }
                        }
                    }
                    LinkButton(title: "Add a season", systemImage: "plus") {
                        let last = ps.last ?? SeasonPeriod(1, 12, 0)
                        amount = .seasonal(ps + [SeasonPeriod(last.toMonth % 12 + 1, last.toMonth % 12 + 1, last.amount)])
                    }
                    let uncovered = (1...12).filter { m in !ps.contains { $0.contains(month: m) } }
                    if !uncovered.isEmpty {
                        Text("\(uncovered.map { Day.monthNames[$0 - 1] }.joined(separator: ", ")) \(uncovered.count == 1 ? "isn't" : "aren't") covered, so \(uncovered.count == 1 ? "it uses" : "they use") the first amount.")
                            .font(Typo.secondary).foregroundStyle(Palette.warn)
                    }
                }
            case .steps(let ss):
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(ss.enumerated()), id: \.offset) { i, s in
                        HStack(spacing: 8) {
                            Text("From").font(Typo.secondary).foregroundStyle(Palette.mute).frame(width: 36, alignment: .leading)
                            DayPicker(title: "From", day: Binding(get: { s.from }, set: { var x = ss; x[i].from = $0; amount = .steps(x) }))
                            CentsField(title: "Amount", cents: Binding(get: { s.amount }, set: { var x = ss; x[i].amount = $0; amount = .steps(x) }))
                                .frame(width: 130)
                            RemoveButton(disabled: ss.count == 1) { var x = ss; x.remove(at: i); amount = .steps(x) }
                        }
                    }
                    LinkButton(title: "Add a change", systemImage: "plus") {
                        let last = ss.last ?? AmountStep(from: Day.today(), amount: 0)
                        amount = .steps(ss + [AmountStep(from: last.from.adding(months: 6), amount: last.amount)])
                    }
                }
            }
            if !history.isEmpty {
                Text("Last matched: " + history.prefix(4).map { Money.format($0) }.joined(separator: ", "))
                    .font(Typo.secondary).foregroundStyle(Palette.faint).monospacedDigit()
            }
        }
    }
}

/// Upcoming dates, highlighting ones moved off weekends and holidays.
struct NextDates: View {
    @Environment(Store.self) private var store
    var schedule: Schedule
    var amount: AmountRule
    /// Overrides `amount`, e.g. for a bill worked out from its template.
    var expected: ((Day) -> Cents)? = nil
    var count = 6

    var body: some View {
        if ScheduleForm.showsRepeating(schedule) {
            let cal = BusinessCalendar(years: (store.today.year - 1)...(store.today.year + 3), settings: store.data.settings)
            let occ = Array(schedule.occurrences(from: store.today, through: store.today.adding(months: 24), calendar: cal).prefix(count))
            VStack(alignment: .leading, spacing: 8) {
                Text("Next dates").font(Typo.secondary).foregroundStyle(Palette.mute)
                if occ.isEmpty {
                    Text("None coming up.").font(Typo.secondary).foregroundStyle(Palette.faint)
                } else {
                    FlowLayout(spacing: 6) {
                        ForEach(occ, id: \.key) { o in
                            HStack(spacing: 6) {
                                Text(o.actual.short).font(Typo.secondaryMedium)
                                Text(Money.format(expected?(o.nominal) ?? amount.amount(on: o.nominal), decimals: false))
                                    .font(Typo.secondary).monospacedDigit()
                                    .foregroundStyle(o.isMoved ? Palette.acc : Palette.mute)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(o.isMoved ? Palette.accSoft : Palette.soft))
                            .foregroundStyle(o.isMoved ? Palette.acc : Palette.ink)
                            .help(o.movedReason ?? "")
                        }
                    }
                    if occ.contains(where: \.isMoved) {
                        Text("Highlighted dates move off a weekend or holiday. Hover for why.")
                            .font(Typo.label).foregroundStyle(Palette.faint)
                    }
                }
            }
        }
    }
}

/// Simple wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > maxW && x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); w = max(w, x)
        }
        return CGSize(width: min(w, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}
