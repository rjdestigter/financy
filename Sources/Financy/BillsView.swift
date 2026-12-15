import SwiftUI
import UniformTypeIdentifiers
import Charts
import FinanceCore

/// Utility bills: what each one is made of, how use and prices have moved, and how the next ones are estimated.
struct BillsView: View {
    @Environment(Store.self) private var store
    private let selectedState = State<UUID?>(initialValue: nil)
    private var selected: UUID? { get { selectedState.wrappedValue } nonmutating set { selectedState.wrappedValue = newValue } }
    private let openBillState = State<UUID?>(initialValue: nil)
    private var openBill: UUID? { get { openBillState.wrappedValue } nonmutating set { openBillState.wrappedValue = newValue } }
    private let sheetState = State<BillDraft?>(initialValue: nil)
    private var sheet: BillDraft? { get { sheetState.wrappedValue } nonmutating set { sheetState.wrappedValue = newValue } }

    var body: some View {
        let billed = store.data.rules.filter(\.hasBill)
        let current = billed.first { $0.id == (selected ?? store.focusRule) } ?? billed.first
        Group {
            if let r = current {
                page(r, billed: billed)
            } else {
                Page {
                    EmptyState(title: "No bill breakdowns yet",
                               message: "Give a scheduled bill like electricity or water a breakdown, and its forecast follows your use by season and its prices.",
                               systemImage: "bolt")
                    setUpMenu(billed: billed)
                }
            }
        }
        .navigationTitle("Bills")
        .sheet(item: sheetState.projectedValue) { BillSheet(draft: $0) }
    }

    @ViewBuilder func page(_ r: RecurringRule, billed: [RecurringRule]) -> some View {
        let sums = r.billSummaries()
        let recent = Array(sums.suffix(12))
        let next = store.projection.items.first { if case .rule(let id) = $0.source { id == r.id } else { false } }
        let changes = r.rateChanges()
        Page {
            HStack(alignment: .center, spacing: 12) {
                Picker("Bill", selection: Binding(get: { r.id }, set: { selected = $0; openBill = nil })) {
                    ForEach(billed) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                setUpMenu(billed: billed)
                Button("Add a bill…") { sheet = BillDraft.new(for: r, today: store.today) }
                    .buttonStyle(.borderedProminent)
            }

            StatStrip {
                if let last = sums.last {
                    KeyStat(label: "Last bill", value: Money.format(last.total), note: last.bill.date.medium)
                }
                if let next {
                    KeyStat(label: next.billID == nil ? "Next, estimated" : "Next, from the bill", value: Money.format(-next.amount),
                            note: "Due \(next.date.medium)")
                }
                if !recent.isEmpty {
                    let avg = recent.reduce(0) { $0 + $1.total } / recent.count
                    KeyStat(label: "Average bill", value: Money.format(avg), note: "Last \(recent.count) bills")
                    let all = recent.reduce(0) { $0 + $1.total }
                    let use = recent.reduce(0) { $0 + $1.usage }
                    // Only for metered bills, where use is what you control.
                    if all > 0 && r.bill?.lines.contains(where: { $0.isUsage && $0.meterID != nil && $0.basis.needsMeter }) == true {
                        KeyStat(label: "Paying for what you use", value: "\(Int((Double(use) / Double(all) * 100).rounded()))%",
                                note: "The rest is delivery, fees and tax")
                    }
                }
            }

            if !changes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(changes.prefix(4)) { c in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: c.to > c.from ? "arrow.up.right" : "arrow.down.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(c.to > c.from ? Palette.warn : Palette.acc)
                            Text("\(c.line): \(price(c.from, per: c.per)) → \(price(c.to, per: c.per))")
                                .font(Typo.body).foregroundStyle(Palette.ink)
                            Text("\(c.change >= 0 ? "+" : "")\(Int((c.change * 100).rounded()))% · from the \(c.date.medium) bill")
                                .font(Typo.secondary).foregroundStyle(Palette.mute)
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
            }

            if !recent.isEmpty {
                PageSection(title: "What each bill paid for", subtitle: "Use, delivery and fees, and tax, bill by bill") {
                    BillMixChart(rows: recent).frame(height: 220)
                }
                if let meters = r.bill?.meters, !meters.isEmpty, recent.contains(where: { !$0.meters.isEmpty }) {
                    PageSection(title: "How much you used", subtitle: "With the price per unit of the usage charges") {
                        HStack(alignment: .top, spacing: 28) {
                            ForEach(meters) { m in
                                UsageChart(meter: m, rows: recent).frame(height: 190)
                            }
                        }
                    }
                }
            }

            PageSection(title: "Bills", subtitle: sums.isEmpty ? "None added yet" : "\(sums.count) bill\(sums.count == 1 ? "" : "s"), newest first") {
                BillTable(rule: r, rows: sums.reversed(), open: openBillState.projectedValue) { sheet = BillDraft.edit($0, of: r) }
            }

            PageSection(title: "How the estimate works", subtitle: estimateSubtitle(r, next: next)) {
                TemplateEditor(rule: r, next: next)
            }
        }
        .navigationSubtitle(r.name)
    }

    func estimateSubtitle(_ r: RecurringRule, next: ProjectedItem?) -> String {
        let follows = r.bill?.followsBills == true && !(r.bills ?? []).isEmpty
        return (follows ? "Rates and seasonal use are worked out from your bills each time you add one. " : "")
            + "Payments with a bill use the bill's amount; later ones use this."
    }

    func price(_ cents: Double, per: String) -> String {
        cents >= 100 ? "\(Money.format(Int(cents.rounded())))/\(per)" : "\(cents.formatted(.number.precision(.fractionLength(0...3))))¢/\(per)"
    }

    /// Set up a breakdown for another recurring expense.
    func setUpMenu(billed: [RecurringRule]) -> some View {
        let candidates = store.data.rules.filter { $0.isActive && $0.direction == .expense && !$0.hasBill }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return Menu {
            ForEach(candidates) { c in
                Button(c.name) {
                    store.change("Set up a breakdown for \(c.name).") { d in
                        guard let i = d.rules.firstIndex(where: { $0.id == c.id }) else { return }
                        d.rules[i].setUpBill(BillTemplate(lines: [BillLine(name: c.name, basis: .fixed, fixed: c.amount.typical)]))
                    }
                    selected = c.id
                }
            }
        } label: {
            Text("Set up another bill").font(Typo.secondaryMedium)
        }
        .menuStyle(.borderlessButton)
        .tint(Palette.acc)
        .fixedSize()
        .disabled(candidates.isEmpty)
    }
}

// MARK: - Charts

/// Stacked bars: what each bill paid for.
struct BillMixChart: View {
    var rows: [BillSummary]
    private let plotWidthState = State<CGFloat>(initialValue: 0)
    private var plotWidth: CGFloat { get { plotWidthState.wrappedValue } nonmutating set { plotWidthState.wrappedValue = newValue } }
    struct Part: Identifiable { var id: String; var bill: String; var date: Day; var kind: String; var cents: Cents }
    static let kinds: [(String, Color)] = [
        ("Use", dynamicColor(0x2F6FD0, 0x6AA3F0)),
        ("Delivery & fees", dynamicColor(0x9AA3AF, 0x6B7280)),
        ("Tax", dynamicColor(0xC9B48A, 0x8A7652))
    ]

    var body: some View {
        let parts = rows.flatMap { r in
            [("Use", r.usage), ("Delivery & fees", r.fees), ("Tax", r.tax)].map { k, v in
                Part(id: "\(r.id)|\(k)", bill: r.id.uuidString, date: r.bill.date, kind: k, cents: v)
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                ForEach(Self.kinds, id: \.0) { k, c in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 10)
                        Text(k).font(Typo.label).foregroundStyle(Palette.mute)
                    }
                }
            }
            Chart(parts) { p in
                BarMark(x: .value("Bill", p.bill), y: .value("Amount", Double(p.cents) / 100), width: .ratio(0.62))
                    .foregroundStyle(by: .value("Kind", p.kind))
                    .accessibilityLabel("\(p.date.medium) bill, \(p.kind)")
                    .accessibilityValue(Money.format(p.cents))
            }
            .chartPlotStyle { $0.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { plotWidth = $0 } }
            .chartForegroundStyleScale(domain: Self.kinds.map(\.0), range: Self.kinds.map(\.1))
            .chartLegend(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                    AxisValueLabel {
                        if let d = v.as(Double.self) { Text("$\(Int(d))").font(Typo.micro).foregroundStyle(Palette.faint) }
                    }
                }
            }
            .chartXAxis { BillsLabel.axis(rows.map { ($0.id, $0.bill.date) }, width: plotWidth) }
        }
    }
}

/// Bars of use for one meter, bill by bill.
struct UsageChart: View {
    var meter: BillMeter
    var rows: [BillSummary]
    private let plotWidthState = State<CGFloat>(initialValue: 0)
    private var plotWidth: CGFloat { get { plotWidthState.wrappedValue } nonmutating set { plotWidthState.wrappedValue = newValue } }
    struct Point: Identifiable { var id: UUID; var date: Day; var used: Double; var price: Double? }

    var body: some View {
        let pts = rows.compactMap { r -> Point? in
            guard let m = r.meters.first(where: { $0.meter.id == meter.id }) else { return nil }
            return Point(id: r.id, date: r.bill.date, used: m.used, price: m.price)
        }
        let total = pts.reduce(0) { $0 + $1.used }
        let prices = pts.compactMap(\.price)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(meter.name).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Text("\(fmt(total)) \(meter.unit) over \(pts.count) bills")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
                Spacer()
                if let first = prices.first, let last = prices.last {
                    Text("\(cents(first)) → \(cents(last)) per \(meter.unit)").font(Typo.secondary).foregroundStyle(Palette.mute)
                }
            }
            Chart(pts) { p in
                BarMark(x: .value("Bill", p.id.uuidString), y: .value(meter.unit, p.used), width: .ratio(0.62))
                    .foregroundStyle(BillsLabel.color(meter.unit))
                    .accessibilityLabel("\(p.date.medium) bill")
                    .accessibilityValue("\(fmt(p.used)) \(meter.unit)")
                    .annotation(position: .top, spacing: 2) {
                        Text(fmt(p.used)).font(Typo.micro).foregroundStyle(Palette.faint)
                    }
            }
            .chartYAxis(.hidden)
            .chartPlotStyle { $0.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { plotWidth = $0 } }
            .chartXAxis { BillsLabel.axis(pts.map { ($0.id, $0.date) }, width: plotWidth) }
        }
        .frame(maxWidth: .infinity)
    }

    func fmt(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...(v < 20 ? 1 : 0)))) }
    func cents(_ c: Double) -> String {
        c >= 100 ? Money.format(Int(c.rounded())) : "\(c.formatted(.number.precision(.fractionLength(1))))¢"
    }
}

enum BillsLabel {
    /// One label under each bill's bar, keyed by the bill's id, shortened to fit `width` points of plot.
    static func axis(_ bills: [(id: UUID, date: Day)], width: CGFloat) -> some AxisContent {
        let slot = bills.isEmpty ? 0 : Double(width) / Double(bills.count)
        let labels = BillAxis.labels(bills.map(\.date), slotWidth: slot)
        let byID = Dictionary(zip(bills.map(\.id.uuidString), labels), uniquingKeysWith: { a, _ in a })
        let twoLines = labels.contains { $0.year != nil }
        return AxisMarks { v in
            AxisValueLabel {
                if let id = v.as(String.self), let l = byID[id] {
                    VStack(spacing: 0) {
                        Text(l.month)
                        if twoLines { Text(l.year ?? " ") }
                    }
                    .font(Typo.micro).foregroundStyle(Palette.faint)
                }
            }
        }
    }
    /// "Oct 13".
    static func monthDay(_ d: Day) -> String { "\(Day.monthNames[d.month - 1]) \(d.day)" }

    static func color(_ unit: String) -> Color {
        switch unit.lowercased() {
        case "kwh": dynamicColor(0xB07D12, 0xE2B54E)
        case "gj": dynamicColor(0x2F6FD0, 0x6AA3F0)
        default: dynamicColor(0x2F8C9E, 0x62C3D6)
        }
    }
}

// MARK: - Bill table

struct BillTable: View {
    @Environment(Store.self) private var store
    var rule: RecurringRule
    var rows: [BillSummary]
    @Binding var open: UUID?
    var edit: (Bill) -> Void

    /// Column widths in points; with two meters the table fits beside the widest sidebar at the smallest window.
    enum Width {
        static let statement: CGFloat = 110, reading: CGFloat = 60, use: CGFloat = 70, fees: CGFloat = 100
        static let tax: CGFloat = 70, total: CGFloat = 80, chevron: CGFloat = 22
    }

    var body: some View {
        // Without room for every meter's reading, none are shown; the usage charts above carry them bill by bill.
        ViewThatFits(in: .horizontal) {
            table(readings: rule.bill?.meters ?? [])
            table(readings: [])
        }
    }

    func table(readings meters: [BillMeter]) -> some View {
        // Readings left out of the columns are listed in each bill's details instead.
        let unlisted = meters.isEmpty ? rule.bill?.meters ?? [] : []
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                head("Statement", width: Width.statement, leading: true)
                ForEach(meters) { m in head(m.unit, width: Width.reading) }
                head("Use", width: Width.use); head("Delivery & fees", width: Width.fees); head("Tax", width: Width.tax)
                Spacer(minLength: 0)
                head("Total", width: Width.total)
                Color.clear.frame(width: Width.chevron, height: 1)
            }
            .padding(.horizontal, Metrics.rowBleed).padding(.bottom, 6)
            Hairline()
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                VStack(spacing: 0) {
                    Button { withAnimation(.easeOut(duration: 0.15)) { open = open == r.id ? nil : r.id } } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text(r.bill.date.medium).font(Typo.bodyMedium).foregroundStyle(Palette.ink)
                                    if r.bill.document != nil {
                                        Image(systemName: "paperclip").font(.system(size: 10)).foregroundStyle(Palette.faint).help("Has a copy of the bill")
                                    }
                                }
                                if let f = r.bill.from, let t = r.bill.to {
                                    Text("\(BillsLabel.monthDay(f)) – \(BillsLabel.monthDay(t))").font(Typo.label).foregroundStyle(Palette.faint)
                                }
                            }
                            .frame(width: Width.statement, alignment: .leading)
                            ForEach(meters) { m in
                                Text(r.bill.reading(m.id).map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? "—")
                                    .font(Typo.body).monospacedDigit().foregroundStyle(Palette.ink)
                                    .frame(width: Width.reading, alignment: .trailing)
                            }
                            MoneyText(cents: r.usage, weight: .regular, muted: true).frame(width: Width.use, alignment: .trailing)
                            MoneyText(cents: r.fees, weight: .regular, muted: true).frame(width: Width.fees, alignment: .trailing)
                            MoneyText(cents: r.tax, weight: .regular, muted: true).frame(width: Width.tax, alignment: .trailing)
                            Spacer(minLength: 0)
                            MoneyText(cents: r.total).frame(width: Width.total, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                                .rotationEffect(.degrees(open == r.id ? 90 : 0)).frame(width: Width.chevron)
                        }
                        .rowChrome(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    if open == r.id { lines(r.bill, readings: unlisted) }
                }
                .separated(i > 0)
            }
        }
    }

    func head(_ t: String, width: CGFloat, leading: Bool = false) -> some View {
        Text(t).font(Typo.label).foregroundStyle(Palette.faint).frame(width: width, alignment: leading ? .leading : .trailing)
    }

    /// Keeps a copy of the bill's PDF with it.
    func attach(_ b: Bill) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .png, .jpeg, .heic]
        panel.message = "Choose the \(rule.name) bill dated \(b.date.medium)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = try store.documents.store(url, biller: rule.name, date: b.date)
            store.change("Attached \(url.lastPathComponent) to the \(b.date.medium) bill.") { d in
                guard let i = d.rules.firstIndex(where: { $0.id == rule.id }), let k = d.rules[i].bills?.firstIndex(where: { $0.id == b.id }) else { return }
                d.rules[i].bills?[k].document = rel
            }
        } catch {
            store.notify("Couldn't attach it: \(error.localizedDescription)")
        }
    }

    func lines(_ b: Bill, readings meters: [BillMeter]) -> some View {
        let read = meters.compactMap { m in
            b.reading(m.id).map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) \(m.unit)" }
        }
        return VStack(alignment: .leading, spacing: 0) {
            if !read.isEmpty {
                Text("Readings: " + read.joined(separator: " · ")).font(Typo.label).foregroundStyle(Palette.faint)
                    .frame(minHeight: 24)
            }
            ForEach(rule.filed(b.lines)) { l in
                HStack(spacing: 10) {
                    Dot(color: store.dotColor(category: l.categoryID ?? rule.categoryID), size: 6)
                    Text(l.name).font(Typo.secondary).foregroundStyle(Palette.ink)
                    if let q = l.quantityText {
                        Text(q + (l.unitPrice.map { " @ \($0 < 100 ? "\($0.formatted(.number.precision(.fractionLength(0...3))))¢" : Money.format(Int($0.rounded())))" } ?? ""))
                            .font(Typo.label).foregroundStyle(Palette.faint)
                    }
                    Spacer()
                    MoneyText(cents: l.amount, weight: .regular, muted: true, size: 12)
                }
                .frame(minHeight: 24)
            }
            HStack(spacing: 14) {
                if !b.note.isEmpty { Text(b.note).font(Typo.label).foregroundStyle(Palette.faint) }
                Spacer()
                if let doc = b.document {
                    LinkButton(title: "Open the bill", systemImage: "doc.richtext") {
                        let url = store.documents.url(doc)
                        if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.open(url) }
                        else { store.notify("The copy of this bill is missing (\(doc)). Attach it again.") }
                    }
                    .help("Opens your copy of the bill in Preview")
                }
                LinkButton(title: b.document == nil ? "Attach the PDF…" : "Replace the PDF…", systemImage: "paperclip") { attach(b) }
                LinkButton(title: "Edit this bill", systemImage: "pencil") { edit(b) }
                LinkButton(title: "Delete", systemImage: "trash") {
                    store.change("Deleted the \(b.date.medium) bill.") { $0.deleteBill(b.id, rule: rule.id) }
                }
            }
            .padding(.top, 6)
        }
        .padding(.leading, 28).padding(.trailing, 40).padding(.bottom, 12)
    }
}

// MARK: - Template editor

struct TemplateEditor: View {
    /// A month's typical-use field: its usual width, and the least it shares the row down to.
    static let monthField: (min: CGFloat, ideal: CGFloat) = (44, 52)
    @Environment(Store.self) private var store
    var rule: RecurringRule
    var next: ProjectedItem?
    private let openState = State<UUID?>(initialValue: nil)
    private var open: UUID? { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }

    var body: some View {
        let t = rule.bill ?? BillTemplate()
        // The first payment the estimate is for: the next one without a bill yet.
        let estDay = store.projection.items.first { it in
            if case .rule(let id) = it.source { id == rule.id && it.billID == nil } else { false }
        }?.nominal ?? next?.nominal ?? store.today
        let est = t.estimate(on: estDay)
        VStack(alignment: .leading, spacing: 18) {
            if !t.meters.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    GroupLabel(text: "Typical use on the bill paid each month")
                    // Each meter's name sits above its twelve months, so the year stays on one line in a narrow window.
                    Grid(alignment: .trailing, horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow {
                            ForEach(0..<12, id: \.self) { m in
                                Text(Day.monthNames[m]).font(Typo.label).foregroundStyle(m + 1 == estDay.month ? Palette.acc : Palette.faint)
                            }
                        }
                        ForEach(t.meters) { m in
                            GridRow {
                                Text("\(m.name) (\(m.unit))").font(Typo.secondary).foregroundStyle(Palette.mute)
                                    .gridCellColumns(12).gridCellAnchor(.leading).padding(.top, 4)
                            }
                            GridRow {
                                ForEach(0..<12, id: \.self) { k in
                                    NumberField(value: Binding(get: { m.usage(month: k + 1) }, set: { v in
                                        // Typing in your own figure stops the bills overwriting it.
                                        edit { tt in
                                            if let i = tt.meters.firstIndex(where: { $0.id == m.id }) { tt.meters[i].usage[k] = max(v, 0) }
                                            tt.followsBills = false
                                        }
                                    }), digits: m.unit.lowercased() == "kwh" ? 0 : 1)
                                    .frame(minWidth: Self.monthField.min, idealWidth: Self.monthField.ideal, maxWidth: Self.monthField.ideal)
                                }
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    GroupLabel(text: "Lines · the next bill (\(estDay.medium))")
                    Spacer()
                    MoneyText(cents: est.reduce(0) { $0 + $1.amount }).padding(.trailing, 30)
                }
                .padding(.bottom, 6)
                ForEach(Array(t.lines.enumerated()), id: \.element.id) { i, l in
                    VStack(alignment: .leading, spacing: 0) {
                        Button { withAnimation(.easeOut(duration: 0.15)) { open = open == l.id ? nil : l.id } } label: {
                            HStack(spacing: 10) {
                                Dot(color: store.dotColor(category: l.categoryID ?? rule.categoryID), size: 7)
                                Text(l.name).font(Typo.body).foregroundStyle(Palette.ink)
                                if l.ends.map({ estDay > $0 }) == true { Tag(text: "Ended \(l.ends!.medium)") }
                                else if let e = l.ends { Tag(text: "Until \(e.medium)", tone: .warn) }
                                Text(l.rateText(unit: t.meter(l.meterID)?.unit)).font(Typo.secondary).foregroundStyle(Palette.mute)
                                Spacer()
                                Text(l.basis == .tax ? "Tax" : l.isUsage ? "Use" : "Delivery & fees")
                                    .font(Typo.label).foregroundStyle(Palette.faint)
                                MoneyText(cents: est.first { $0.billLineID == l.id }?.amount ?? 0, weight: .regular, muted: true)
                                    .frame(width: 80, alignment: .trailing)
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                                    .rotationEffect(.degrees(open == l.id ? 90 : 0)).frame(width: 20)
                            }
                            .rowChrome(minHeight: 36)
                        }
                        .buttonStyle(.plain)
                        if open == l.id { LineEditor(rule: rule, line: l) { edit($0) } }
                    }
                    .separated(i > 0)
                }
            }

            HStack(spacing: 16) {
                LinkButton(title: "Add a line", systemImage: "plus") {
                    let l = BillLine(name: "New charge", basis: .fixed)
                    edit { $0.lines.append(l) }
                    open = l.id
                }
                LinkButton(title: "Add a meter", systemImage: "gauge.with.dots.needle.33percent") {
                    edit { $0.meters.append(BillMeter(name: "Meter", unit: "units")) }
                }
                Spacer()
                Toggle("Work out rates and use from the bills", isOn: Binding(get: { t.followsBills }, set: { v in
                    store.change { d in
                        guard let i = d.rules.firstIndex(where: { $0.id == rule.id }) else { return }
                        d.rules[i].bill?.followsBills = v
                        if v { d.refreshBillEstimates() }
                    }
                }))
                .toggleStyle(.checkbox).font(Typo.body)
                .help("Off: the rates and use stay as you set them here")
                Button("Remove breakdown", role: .destructive) {
                    store.change("Removed the breakdown for \(rule.name); its bills are kept.") { d in
                        if let i = d.rules.firstIndex(where: { $0.id == rule.id }) { d.rules[i].bill?.lines = [] }
                    }
                }
            }
        }
    }

    /// Changes the template.
    func edit(_ f: (inout BillTemplate) -> Void) {
        store.change { d in
            guard let i = d.rules.firstIndex(where: { $0.id == rule.id }), var t = d.rules[i].bill else { return }
            f(&t)
            d.rules[i].bill = t
        }
    }
}

/// Everything about one line of the template.
struct LineEditor: View {
    @Environment(Store.self) private var store
    var rule: RecurringRule
    var line: BillLine
    var edit: ((inout BillTemplate) -> Void) -> Void

    var body: some View {
        let t = rule.bill ?? BillTemplate()
        let unit = t.meter(line.meterID)?.unit ?? "unit"
        VStack(alignment: .leading, spacing: 14) {
            FieldGrid(columns: 3) {
                Field(label: "Name") { Input(placeholder: "Name", text: bind(\.name)) }
                Field(label: "Worked out") {
                    Picker("Worked out", selection: bind(\.basis)) {
                        ForEach(BillBasis.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .menuField()
                }
                Field(label: line.basis.needsMeter ? "Meter" : line.basis == .tax ? "On the lines for" : "Part of the bill for") {
                    Picker("Meter", selection: bind(\.meterID)) {
                        Text(line.basis == .tax ? "The whole bill" : "No meter").tag(UUID?.none)
                        ForEach(t.meters) { Text("\($0.name) (\($0.unit))").tag(Optional($0.id)) }
                    }
                    .menuField()
                }
                switch line.basis {
                case .usage:
                    Field(label: "¢ per \(unit)") { NumberField(value: rate(\.perUnit), digits: 4) }
                case .daily:
                    Field(label: "¢ per day") { NumberField(value: rate(\.perDay), digits: 4) }
                case .dailyAndUsage:
                    Field(label: "¢ per day") { NumberField(value: rate(\.perDay), digits: 4) }
                    Field(label: "¢ per \(unit)") { NumberField(value: rate(\.perUnit), digits: 4) }
                case .fixed:
                    Field(label: "Each bill", hint: "Negative for a credit, like a promotion.") {
                        CentsField(title: "Each bill", cents: rate(\.fixed))
                    }
                case .tax:
                    Field(label: "Rate") { PercentField(value: rate(\.rate)) }
                }
                Field(label: "Category") {
                    Picker("Category", selection: bind(\.categoryID)) {
                        Text("Same as \(rule.name) (\(store.data.category(rule.categoryID)?.name ?? "none"))").tag(UUID?.none)
                        ForEach(store.categorySections(keeping: line.categoryID)) { s in
                            Section(s.title) { ForEach(s.choices) { Text($0.label).tag(Optional($0.id)) } }
                        }
                    }
                    .menuField()
                }
                if line.basis != .tax {
                    Field(label: "In the history, counts as") {
                        Picker("Counts as", selection: bind(\.isUsage)) {
                            Text("What you use").tag(true)
                            Text("Delivery & fees").tag(false)
                        }
                        .menuField()
                    }
                }
            }
            HStack(spacing: 14) {
                Toggle("Ends", isOn: Binding(get: { line.ends != nil }, set: { on in set { $0.ends = on ? store.today.adding(months: 1) : nil } }))
                    .toggleStyle(.checkbox).font(Typo.body)
                if let e = line.ends {
                    DayPicker(title: "Ends", day: Binding(get: { e }, set: { d in set { $0.ends = d } }))
                    Text("Left off bills paid after this, e.g. a promotion that runs out.").font(Typo.label).foregroundStyle(Palette.faint)
                }
                if line.basis != .tax {
                    Toggle("No tax on this line", isOn: Binding(get: { line.untaxed == true }, set: { v in set { $0.untaxed = v ? true : nil } }))
                        .toggleStyle(.checkbox).font(Typo.body)
                        .help("For a charge that already includes its tax, like a phone payment")
                }
                Spacer()
                Button("Delete line", role: .destructive) { edit { $0.lines.removeAll { $0.id == line.id } } }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
        .padding(.vertical, 8)
    }

    func set(_ f: (inout BillLine) -> Void) {
        edit { t in if let i = t.lines.firstIndex(where: { $0.id == line.id }) { f(&t.lines[i]) } }
    }

    func bind<T>(_ kp: WritableKeyPath<BillLine, T>) -> Binding<T> {
        Binding(get: { (rule.bill?.lines.first { $0.id == line.id } ?? line)[keyPath: kp] },
                set: { v in set { $0[keyPath: kp] = v } })
    }

    /// For a rate: typing in your own stops the bills overwriting it.
    func rate<T>(_ kp: WritableKeyPath<BillLine, T>) -> Binding<T> {
        Binding(get: { (rule.bill?.lines.first { $0.id == line.id } ?? line)[keyPath: kp] },
                set: { v in edit { t in
                    if let i = t.lines.firstIndex(where: { $0.id == line.id }) { t.lines[i][keyPath: kp] = v }
                    t.followsBills = false
                } })
    }
}

/// A plain number, edited as typed.
struct NumberField: View {
    @Binding var value: Double
    var digits = 2
    private let textState = State<String>(initialValue: "")
    private var text: String { get { textState.wrappedValue } nonmutating set { textState.wrappedValue = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: textState.projectedValue, prompt: Text("0").foregroundColor(Palette.faint))
            .textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit().font(Typo.secondary)
            .focused($focused)
            .onAppear { text = render(value) }
            .onChange(of: value) { _, v in if !focused { text = render(v) } }
            .onChange(of: text) { _, t in
                guard focused, let v = FieldNumber.read(t) else { return }
                if v != value { value = v }
            }
            .onChange(of: focused) { _, f in if !f { text = render(value) } }
            .inputChrome(focused: focused)
    }

    func render(_ v: Double) -> String { FieldNumber.text(v, decimals: 0...digits) }
}

// MARK: - Adding a bill

struct BillDraft: Identifiable {
    var id = UUID()
    var ruleID: UUID
    var billID: UUID
    var isNew: Bool
    var date: Day
    var from: Day?
    var to: Day?
    var readings: [UUID: Double]
    var lines: [LineDraft]
    var note: String
    /// The bill's PDF. The sheet doesn't show it; it's kept so saving doesn't drop it from the bill.
    var document: String?

    /// A new bill, with the template's lines estimated for the next payment, to overwrite with the real figures.
    static func new(for r: RecurringRule, today: Day) -> BillDraft {
        let t = r.bill ?? BillTemplate()
        let est = t.estimate(on: today.adding(days: 20))
        let to = today.adding(days: -14)
        return BillDraft(ruleID: r.id, billID: UUID(), isNew: true, date: today, from: to.adding(days: -Int(t.days) + 1), to: to,
                         readings: Dictionary(uniqueKeysWithValues: t.meters.map { ($0.id, $0.usage(month: today.adding(days: 20).month)) }),
                         lines: est.map(LineDraft.init), note: "")
    }

    static func edit(_ b: Bill, of r: RecurringRule) -> BillDraft {
        BillDraft(ruleID: r.id, billID: b.id, isNew: false, date: b.date, from: b.from, to: b.to,
                  readings: Dictionary(uniqueKeysWithValues: b.readings.map { ($0.meterID, $0.amount) }),
                  lines: b.lines.map(LineDraft.init), note: b.note, document: b.document)
    }

    var bill: Bill {
        var b = Bill(id: billID, date: date, from: from, to: to,
                     readings: readings.map { MeterReading(meterID: $0.key, amount: $0.value) }.sorted { $0.meterID.uuidString < $1.meterID.uuidString },
                     lines: lines.filter { !$0.isBlank }.map(\.item), note: note)
        b.document = document
        return b
    }
}

struct BillSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let draftState: State<BillDraft>
    private var draft: BillDraft { get { draftState.wrappedValue } nonmutating set { draftState.wrappedValue = newValue } }

    init(draft: BillDraft) { draftState = State(initialValue: draft) }

    var body: some View {
        let r = store.data.rule(draft.ruleID)
        let t = r?.bill ?? BillTemplate()
        let d = draftState.projectedValue
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(draft.isNew ? "Add a \(r?.name ?? "") bill" : "Edit the \(draft.date.medium) bill").font(Typo.section)
                Text(draft.isNew ? "The lines start as the estimate. Type in what the bill says; the forecast and the estimate update from it."
                     : "Changes update the forecast and the estimate.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            FieldGrid(columns: 3) {
                Field(label: "Statement date") { DayPicker(title: "Statement date", day: d.date) }
                Field(label: "Covers from") {
                    DayPicker(title: "From", day: Binding(get: { draft.from ?? draft.date }, set: { draft.from = $0 }))
                }
                Field(label: "To") {
                    DayPicker(title: "To", day: Binding(get: { draft.to ?? draft.date }, set: { draft.to = $0 }))
                }
                ForEach(t.meters) { m in
                    Field(label: "\(m.name) used (\(m.unit))") {
                        NumberField(value: Binding(get: { draft.readings[m.id] ?? 0 }, set: { draft.readings[m.id] = $0 }), digits: 3)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(draft.lines.enumerated()), id: \.element.id) { i, l in
                    HStack(spacing: 10) {
                        Input(placeholder: "Line", text: d.lines[i].name)
                        Input(placeholder: "Qty", text: d.lines[i].quantityText).frame(width: 90)
                        Text(l.unit).font(Typo.secondary).foregroundStyle(Palette.mute).frame(width: 34, alignment: .leading)
                        CentsField(title: "Amount", cents: d.lines[i].amount).frame(width: 110)
                        Button { draft.lines.remove(at: i) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).foregroundStyle(Palette.mute).help("Remove this line")
                    }
                }
                HStack {
                    LinkButton(title: "Add a line", systemImage: "plus") { draft.lines.append(LineDraft()) }
                    Spacer()
                    Text("Total").font(Typo.secondary).foregroundStyle(Palette.mute)
                    MoneyText(cents: draft.lines.reduce(0) { $0 + $1.amount }).padding(.trailing, 30)
                }
                .padding(.top, 4)
            }
            Field(label: "Note") { Input(placeholder: "Optional", text: d.note) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Add bill" : "Save") {
                    let b = draft.bill, rid = draft.ruleID
                    var note: String?
                    store.change(draft.isNew ? "Added the \(b.date.medium) bill: \(Money.format(b.total))." : nil) { note = $0.saveBill(b, rule: rid) }
                    if let note { store.message = (draft.isNew ? "Added the \(b.date.medium) bill: \(Money.format(b.total)). " : "") + note }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled(draft.lines.allSatisfy(\.isBlank))
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 720)
        .background(Palette.bg)
        .controlSize(.large)
    }
}

extension Store {
    /// Changes the data, with Undo in the banner when `message` is given (until something else changes it).
    func change(_ message: String? = nil, _ f: (inout AppData) -> Void) {
        let before = data
        var copy = data
        f(&copy)
        data = copy
        if let message { notify(message, undoingTo: before) }
    }
}
