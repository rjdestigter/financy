import SwiftUI
import AppKit
import FinanceCore

// The app's visual language, in one place.
//
// Colour: the light and dark palettes from the design canvas. Surfaces are flat; the accent marks
// meaning (money in, the selected thing, the primary action) and orange is reserved for problems.
// Type: the macOS text styles. Body 13, secondary 12, labels 11, nothing under 10.
// Space: a 4-point grid. 8 inside a group, 12–16 between related things, 24–40 between sections.

// MARK: - Colour

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// A colour that follows the window's appearance.
func dynamicColor(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
    })
}

enum Palette {
    /// Page background.
    static let bg = dynamicColor(0xFFFFFF, 0x1C1D1F)
    /// Sidebar and inspector panels.
    static let side = dynamicColor(0xF7F7F8, 0x222325)
    /// Primary text.
    static let ink = dynamicColor(0x1D1D1F, 0xF2F2F4)
    /// Secondary text.
    static let mute = dynamicColor(0x66666B, 0xA1A1A6)
    /// Tertiary text: axis labels, placeholders, quiet metadata.
    static let faint = dynamicColor(0x8E8E93, 0x7C7C82)
    /// Hairlines and separators.
    static let line = dynamicColor(0xE5E5EA, 0x343538)
    /// Chips, progress tracks.
    static let soft = dynamicColor(0xEBEBEE, 0x2C2D30)
    /// Row hover.
    static let hover = dynamicColor(0xF4F4F6, 0x26272A)
    /// Control borders.
    static let field = dynamicColor(0xD2D2D7, 0x48494D)
    static let acc = dynamicColor(0x0B6E5F, 0x3CC4A8)
    static let accSoft = dynamicColor(0xE2F0EC, 0x1D3A33)
    static let onAcc = dynamicColor(0xFFFFFF, 0x0B1F1B)
    static let warn = dynamicColor(0xB04A00, 0xFF9F4A)
    static let warnSoft = dynamicColor(0xFFF1E5, 0x3A2616)

    /// Category groups. Distinct in hue and lightness, readable on both backgrounds.
    static func group(_ g: String) -> Color {
        switch CategoryColorName.canonical(g) {
        case "Income": return acc
        case "Mortgage": return dynamicColor(0x4F6D8A, 0x8FAACB)
        case "Loans": return dynamicColor(0x6B7280, 0x9CA3AF)
        case "Home": return dynamicColor(0x8B5CB0, 0xB794DB)
        case "Irregular": return dynamicColor(0x7C5E3C, 0xC9A47C)
        case "Utilities": return dynamicColor(0x2F6FD0, 0x6AA3F0)
        case "Food": return dynamicColor(0xB07D12, 0xE2B54E)
        case "Gifts & donations": return dynamicColor(0xB8478C, 0xE47FBE)
        case "Health": return dynamicColor(0x5552C9, 0x9592F0)
        case "Subscriptions": return dynamicColor(0x2F8C9E, 0x62C3D6)
        case "Fees": return dynamicColor(0x8A6F5A, 0xB8A08C)
        default: return faint
        }
    }
}

/// Kept so older call sites read naturally.
enum Theme {
    static var accent: Color { Palette.acc }
    static var warn: Color { Palette.warn }
    static var warnSoft: Color { Palette.warnSoft }
    static var accentSoft: Color { Palette.accSoft }
    static func color(forGroup g: String) -> Color { Palette.group(g) }
}

extension Store {
    func dotColor(category id: UUID?, transfer: Bool = false) -> Color {
        if transfer { return Palette.faint }
        guard let c = data.category(id) else { return Palette.warn }
        return Palette.group(c.colorKey)
    }
}

// MARK: - Type

enum Typo {
    /// The one big number on a page.
    static let hero = Font.system(size: 30, weight: .bold)
    /// The one number a screen is built around, such as what's yours to spend on Budget.
    static let display = Font.system(size: 40, weight: .bold)
    /// Words next to the big number.
    static let heroAside = Font.system(size: 17, weight: .semibold)
    /// Section titles.
    static let section = Font.system(size: 15, weight: .semibold)
    /// Stat values.
    static let stat = Font.system(size: 20, weight: .semibold)
    static let bodySize: CGFloat = 13
    static let body = Font.system(size: bodySize)
    static let bodyMedium = Font.system(size: bodySize, weight: .medium)
    static let bodySemibold = Font.system(size: bodySize, weight: .semibold)
    static let secondarySize: CGFloat = 12
    static let secondary = Font.system(size: secondarySize)
    static let secondaryMedium = Font.system(size: secondarySize, weight: .medium)
    static let label = Font.system(size: 11, weight: .medium)
    static let micro = Font.system(size: 10, weight: .medium)
}

// MARK: - Layout

extension VerticalAlignment {
    /// The middle of a row's first line of text: controls beside text that may wrap stay level with its first line.
    static let firstLineCenter = VerticalAlignment(FirstLineCenter.self)

    private enum FirstLineCenter: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
}

extension View {
    /// Puts this text's first line, set at `size` points, on `.firstLineCenter`: halfway up its capitals.
    func firstLineCenter(size: CGFloat) -> some View {
        alignmentGuide(.firstLineCenter) { $0[.firstTextBaseline] - NSFont.systemFont(ofSize: size).capHeight / 2 }
    }
}

enum Metrics {
    static let pagePadding: CGFloat = 32
    static let pageTop: CGFloat = 24
    static let sectionGap: CGFloat = 40
    static let titleGap: CGFloat = 12
    static let rowHeight: CGFloat = 40
    static let compactRow: CGFloat = 32
    /// Hover backgrounds extend this far past the text on each side.
    static let rowBleed: CGFloat = 8
    static let radius: CGFloat = 7
    static let maxContent: CGFloat = 1120
}

/// A scrolling page with consistent margins and a readable maximum width.
struct Page<Content: View>: View {
    var maxWidth: CGFloat = Metrics.maxContent
    var spacing: CGFloat = Metrics.sectionGap
    @ViewBuilder var content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) { content }
                    .padding(.horizontal, Metrics.pagePadding)
                    .padding(.top, Metrics.pageTop)
                    .padding(.bottom, 56)
                    .frame(maxWidth: maxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .environment(\.pageScroll, proxy)
            }
        }
        .background(Palette.bg)
    }
}

private struct PageScrollKey: EnvironmentKey {
    static var defaultValue: ScrollViewProxy? { nil }
}

extension EnvironmentValues {
    /// Scrolls the page a view is on, to keep something the keyboard moved to in sight. Nil outside a `Page`.
    var pageScroll: ScrollViewProxy? {
        get { self[PageScrollKey.self] }
        set { self[PageScrollKey.self] = newValue }
    }
}

/// A one-pixel line in the separator colour.
struct Hairline: View {
    var vertical = false
    @Environment(\.pixelLength) private var px
    var body: some View {
        Rectangle().fill(Palette.line)
            .frame(width: vertical ? px : nil, height: vertical ? nil : px)
    }
}

/// Section title with optional subtitle and trailing accessory, no rule underneath.
struct SectionTitle<Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Typo.section).foregroundStyle(Palette.ink)
                if let subtitle { Text(subtitle).font(Typo.secondary).foregroundStyle(Palette.mute) }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A section: title, then content.
struct PageSection<Trailing: View, Content: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.titleGap) {
            SectionTitle(title: title, subtitle: subtitle) { trailing }
            content
        }
    }
}

extension PageSection where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, trailing: { EmptyView() }, content: content)
    }
}

/// Small uppercase-free label used above groups of rows and fields.
struct GroupLabel: View {
    var text: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(Typo.label).foregroundStyle(Palette.mute)
            Spacer()
            if let trailing { Text(trailing).font(Typo.label).foregroundStyle(Palette.faint).monospacedDigit() }
        }
    }
}

// MARK: - Rows

/// Hover highlight that bleeds past the text column, so text stays aligned with section titles.
struct RowChrome: ViewModifier {
    var selected = false
    var hoverable = true
    var minHeight: CGFloat = Metrics.rowHeight
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    func body(content: Content) -> some View {
        content
            .frame(minHeight: minHeight)
            .padding(.horizontal, Metrics.rowBleed)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? Palette.accSoft : hovering && hoverable ? Palette.hover : .clear)
            )
            .padding(.horizontal, -Metrics.rowBleed)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

extension View {
    func rowChrome(selected: Bool = false, hoverable: Bool = true, minHeight: CGFloat = Metrics.rowHeight) -> some View {
        modifier(RowChrome(selected: selected, hoverable: hoverable, minHeight: minHeight))
    }

    /// Adds a hairline above every row but the first.
    func separated(_ show: Bool) -> some View {
        overlay(alignment: .top) { if show { Hairline() } }
    }
}

/// Column header text for tables.
struct ColumnHeader: View {
    var text: String
    var alignment: Alignment = .leading
    var body: some View {
        Text(text).font(Typo.label).foregroundStyle(Palette.faint).frame(maxWidth: .infinity, alignment: alignment)
    }
}

// MARK: - Money

/// Dollars at full size, cents smaller and quieter. Money in is accent-coloured when `sign` is on.
struct MoneyText: View {
    var cents: Cents
    var sign = false
    var weight: Font.Weight = .semibold
    var muted = false
    var size: CGFloat = 13
    var decimals = true
    var color: Color? = nil

    var body: some View {
        let s = Money.format(cents, sign: sign, decimals: decimals)
        let parts = s.split(separator: ".", maxSplits: 1)
        let tint: Color = color ?? (muted ? Palette.mute : (cents > 0 && sign ? Palette.acc : Palette.ink))
        (Text(String(parts[0])).font(.system(size: size, weight: weight))
         + Text(parts.count > 1 ? "." + parts[1] : "").font(.system(size: max(10, size * 0.78), weight: .regular))
            .foregroundColor(muted ? Palette.faint : Palette.mute))
            .foregroundColor(tint)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Small pieces

struct Dot: View {
    var color: Color
    var size: CGFloat = 8
    var body: some View { Circle().fill(color).frame(width: size, height: size) }
}

/// Filled = cleared, dashed = scheduled, dotted accent = estimate, orange ring = needs review.
struct StatusGlyph: View {
    enum Kind { case cleared, scheduled, estimate, review }
    var kind: Kind
    var body: some View {
        Group {
            switch kind {
            case .cleared: Circle().fill(Palette.mute)
            case .scheduled: Circle().strokeBorder(Palette.mute, style: StrokeStyle(lineWidth: 1.25, dash: [2.2, 1.6]))
            case .estimate: Circle().strokeBorder(Palette.acc, style: StrokeStyle(lineWidth: 1.5, dash: [0.8, 1.8]))
            case .review: Circle().strokeBorder(Palette.warn, lineWidth: 1.5)
            }
        }
        .frame(width: 9, height: 9)
        .help(label)
        .accessibilityLabel(label)
    }
    var label: String {
        switch kind {
        case .cleared: "Cleared"
        case .scheduled: "Scheduled"
        case .estimate: "Estimate"
        case .review: "Needs a category"
        }
    }
}

/// A small rounded label.
struct Tag: View {
    enum Tone { case neutral, accent, warn }
    var text: String
    var tone: Tone = .neutral
    var body: some View {
        Text(text)
            .font(Typo.label)
            .lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(Capsule().fill(tone == .warn ? Palette.warnSoft : tone == .accent ? Palette.accSoft : Palette.soft))
            .foregroundStyle(tone == .warn ? Palette.warn : tone == .accent ? Palette.acc : Palette.mute)
    }
}

/// A label, a value and an optional note, for rows of key numbers.
struct KeyStat: View {
    var label: String
    var value: String
    var note: String? = nil
    var valueColor: Color = Palette.ink
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
            Text(value).font(Typo.stat).foregroundStyle(valueColor).monospacedDigit().lineLimit(1)
            if let note {
                // The note wraps to the column's width and asks for none of its own, so only the label and figure
                // decide how many stats fit on a row.
                Text(note).font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                    .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Key numbers side by side with hairlines between them, in fewer per row when their figures wouldn't fit.
struct StatStrip<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Group(subviews: content) { subviews in
            StatStripLayout {
                ForEach(Array(subviews.enumerated()), id: \.offset) { i, v in
                    if i > 0 { Hairline(vertical: true).layoutValue(key: StatStripLayout.IsHairline.self, value: true) }
                    v
                }
            }
        }
    }
}

/// Equal columns of key numbers, as many per row as `StatColumns` says fit whole. Rows are top-aligned, so the
/// figures on a row stay level.
struct StatStripLayout: Layout {
    /// Space either side of the hairline between two stats.
    static let sidePadding: CGFloat = 20
    /// How tall the hairline between two stats is, from the top of the row.
    static let hairlineHeight: CGFloat = 48
    /// Space between rows when the strip takes more than one.
    static let rowSpacing: CGFloat = 16
    /// Room a hairline and its padding take between two columns.
    static var gap: CGFloat { sidePadding * 2 + 1 }

    /// Marks the hairlines among the subviews.
    struct IsHairline: LayoutValueKey { static let defaultValue = false }

    private struct Arrangement { var columns: Int; var columnWidth: CGFloat; var rowHeights: [CGFloat] }

    private func arrange(_ stats: [LayoutSubview], width proposed: CGFloat?) -> (Arrangement, width: CGFloat) {
        let natural = stats.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let n = stats.count
        let width = proposed.flatMap { $0.isFinite ? $0 : nil } ?? natural * CGFloat(n) + Self.gap * CGFloat(max(n - 1, 0))
        let c = StatColumns.perRow(count: n, natural: Double(natural), width: Double(width), gap: Double(Self.gap))
        let cw = max((width - Self.gap * CGFloat(c - 1)) / CGFloat(c), 0)
        let heights = stride(from: 0, to: n, by: c).map { start in
            stats[start..<min(start + c, n)].map { $0.sizeThatFits(ProposedViewSize(width: cw, height: nil)).height }.max() ?? 0
        }
        return (Arrangement(columns: c, columnWidth: cw, rowHeights: heights), width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (a, width) = arrange(subviews.filter { !$0[IsHairline.self] }, width: proposal.width)
        return CGSize(width: width, height: a.rowHeights.reduce(0, +) + Self.rowSpacing * CGFloat(max(a.rowHeights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let stats = subviews.filter { !$0[IsHairline.self] }, hairlines = subviews.filter { $0[IsHairline.self] }
        let (a, _) = arrange(stats, width: bounds.width)
        var rowTops: [CGFloat] = [], y = bounds.minY
        for h in a.rowHeights { rowTops.append(y); y += h + Self.rowSpacing }
        func origin(_ i: Int) -> CGPoint {
            CGPoint(x: bounds.minX + CGFloat(i % a.columns) * (a.columnWidth + Self.gap), y: rowTops[i / a.columns])
        }
        for (i, s) in stats.enumerated() {
            s.place(at: origin(i), proposal: ProposedViewSize(width: a.columnWidth, height: a.rowHeights[i / a.columns]))
        }
        // The hairline after stat i shows only when the next stat is on the same row.
        for (i, h) in hairlines.enumerated() {
            let sameRow = (i + 1) % a.columns != 0
            let o = origin(i)
            h.place(at: CGPoint(x: o.x + a.columnWidth + Self.sidePadding, y: o.y),
                    proposal: sameRow ? ProposedViewSize(width: nil, height: Self.hairlineHeight) : .zero)
        }
    }
}

/// A plain text button in the accent colour.
struct LinkButton: View {
    var title: String
    var systemImage: String? = nil
    var action: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 11, weight: .semibold)) }
                Text(title)
            }
            .font(Typo.secondaryMedium)
            .foregroundStyle(Palette.acc.opacity(hovering ? 0.75 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Label above a control, with an optional hint underneath.
struct Field<Content: View>: View {
    var label: String
    var hint: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Typo.secondary).foregroundStyle(Palette.mute)
            content
            if let hint { Text(hint).font(Typo.label).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Two columns of fields.
struct FieldGrid<Content: View>: View {
    var columns = 2
    @ViewBuilder var content: Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .topLeading), count: columns),
                  alignment: .leading, spacing: 16) { content }
    }
}

/// Text field with the app's input chrome.
struct Input: View {
    var placeholder: String
    @Binding var text: String
    var monospaced = false
    var axis: Axis = .horizontal
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Palette.faint), axis: axis)
            .textFieldStyle(.plain)
            .font(monospaced ? .system(size: 12, design: .monospaced) : Typo.body)
            .focused($focused)
            .inputChrome(focused: focused)
    }
}

extension View {
    func inputChrome(focused: Bool) -> some View {
        self
            .padding(.horizontal, 10).padding(.vertical, 5)
            .frame(minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.bg))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? Palette.acc : Palette.field, lineWidth: focused ? 1.5 : 1))
    }
}

/// Text field bound to a cents value, edited as dollars.
struct CentsField: View {
    var title: String
    @Binding var cents: Cents
    var chrome = true
    private let textState = State<String>(initialValue: "")
    private var text: String { get { textState.wrappedValue } nonmutating set { textState.wrappedValue = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: textState.projectedValue, prompt: Text("0.00").foregroundColor(Palette.faint))
            .textFieldStyle(.plain)
            .font(Typo.body)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .focused($focused)
            .onAppear { text = Self.render(cents) }
            .onChange(of: cents) { _, v in if !focused { text = Self.render(v) } }
            // Pass each keystroke on, so a button pressed right after typing sees the new amount
            // (clicking a button doesn't end editing first). An empty field counts as zero.
            .onChange(of: text) { _, t in
                guard focused else { return }
                let v = t.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : FieldNumber.cents(t)
                if let v, v != cents { cents = v }
            }
            .onSubmit(commit)
            .onChange(of: focused) { _, f in if !f { commit() } }
            .modifier(OptionalChrome(on: chrome, focused: focused))
            .accessibilityLabel(title)
    }
    private func commit() {
        if let v = FieldNumber.cents(text) { cents = v }
        text = Self.render(cents)
    }
    static func render(_ c: Cents) -> String { FieldNumber.text(cents: c) }
}

/// Text field bound to a rate stored as a fraction (0.0275), edited as a percentage (2.75).
/// Like `CentsField`, each keystroke is passed on, so a button pressed right after typing sees it.
struct PercentField: View {
    @Binding var value: Double
    /// Shown when empty, e.g. the rate used when none is set.
    var prompt = "0.00"
    /// Zero shows as empty, for a rate that's optional.
    var blankWhenZero = false
    private let textState = State<String>(initialValue: "")
    private var text: String { get { textState.wrappedValue } nonmutating set { textState.wrappedValue = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: textState.projectedValue, prompt: Text(prompt).foregroundColor(Palette.faint))
                .textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit()
                .focused($focused)
                .onAppear { text = shown(value) }
                .onChange(of: value) { _, v in if !focused { text = shown(v) } }
                .onChange(of: text) { _, t in
                    guard focused else { return }
                    let v = Self.parse(t)
                    if let v, v != value { value = v }
                }
                .onChange(of: focused) { _, f in if !f { text = shown(value) } }
            Text("%").foregroundStyle(Palette.mute)
        }
        .font(Typo.body)
        .inputChrome(focused: focused)
    }

    func shown(_ v: Double) -> String { blankWhenZero && v == 0 ? "" : Self.render(v) }

    static func parse(_ t: String) -> Double? {
        let s = t.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return 0 }
        return FieldNumber.read(s, thousands: false).map { $0 / 100 }
    }
    static func render(_ v: Double) -> String {
        FieldNumber.text(v * 100, decimals: 2...3)
    }
}

private struct OptionalChrome: ViewModifier {
    var on: Bool
    var focused: Bool
    func body(content: Content) -> some View {
        if on { content.inputChrome(focused: focused) } else { content }
    }
}

/// Date picker bound to a `Day`.
struct DayPicker: View {
    var title: String
    @Binding var day: Day
    var body: some View {
        DatePicker(title, selection: Binding(get: { day.date }, set: { day = Day.today($0) }), displayedComponents: .date)
            .datePickerStyle(.field)
            .labelsHidden()
            .fixedSize()
    }
}

/// A popup menu with no label, sized to its content or to a width.
extension View {
    /// A popup with no label. Fills its column unless given a width.
    func menuField(width: CGFloat? = nil) -> some View {
        self.labelsHidden().pickerStyle(.menu)
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// Centered empty state with an optional action.
struct EmptyState: View {
    var title: String
    var message: String
    var systemImage: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage).font(.system(size: 28, weight: .regular)).foregroundStyle(Palette.faint)
            Text(title).font(Typo.section).foregroundStyle(Palette.ink)
            Text(message).font(Typo.secondary).foregroundStyle(Palette.mute).multilineTextAlignment(.center).frame(maxWidth: 320)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.borderedProminent).padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.bg)
    }
}

/// Progress against a plan: solid is spent, lighter is still scheduled, orange once over. A tick, when given, marks
/// where spending would be on pace today, as a fraction of the plan.
struct ProgressBar: View {
    var spent: Cents
    var scheduled: Cents
    var planned: Cents
    var color: Color = Palette.ink
    var height: CGFloat = 6
    var tick: Double? = nil

    var body: some View {
        GeometryReader { g in
            let total = max(planned, spent + scheduled, 1)
            let over = spent + scheduled > planned && planned > 0
            let tint = over ? Palette.warn : color
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.soft)
                HStack(spacing: 0) {
                    Rectangle().fill(tint).frame(width: w * CGFloat(max(spent, 0)) / CGFloat(total))
                    Rectangle().fill(tint.opacity(0.35)).frame(width: w * CGFloat(max(scheduled, 0)) / CGFloat(total))
                }
                .clipShape(Capsule())
                if over {
                    // Where the plan ends.
                    Rectangle().fill(Palette.bg).frame(width: 2).offset(x: w * CGFloat(planned) / CGFloat(total) - 1)
                }
                if let tick, planned > 0 {
                    let x = w * CGFloat(Double(planned) * min(max(tick, 0), 1)) / CGFloat(total)
                    RoundedRectangle(cornerRadius: 1).fill(Palette.ink.opacity(0.5)).frame(width: 2, height: height + 8)
                        .offset(x: x - 1)
                }
            }
        }
        .frame(height: height)
    }
}

/// A box around a group of related things, beside the main content.
struct Card<Content: View>: View {
    /// Filled instead of outlined, for something that needs doing.
    var fill: Color? = nil
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(fill ?? Color.clear))
            .overlay { if fill == nil { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line) } }
    }
}

/// Spending through a month, against an even pace up to the plan: dashed grey is the even pace, the solid line is
/// what's been spent, and a dashed line in the accent colour runs from today to the plan at the month's end.
struct PaceChart: View {
    /// The running total at the end of each day so far.
    var cumulative: [Cents]
    var days: Int
    var plan: Cents
    /// Day of the month today is, when the month is under way.
    var today: Int?
    var color: Color = Palette.acc
    var spentLabel: String
    var paceLabel: String?
    var planLabel: String
    var startLabel: String
    var endLabel: String

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let left: CGFloat = 2, right = w - 6, top: CGFloat = 22, bottom = h - 24
            let peak = max(plan, cumulative.max() ?? 0, 1)
            let x = { (day: Int) -> CGFloat in left + (right - left) * CGFloat(day) / CGFloat(max(days, 1)) }
            let y = { (v: Cents) -> CGFloat in bottom - (bottom - top) * CGFloat(max(v, 0)) / CGFloat(peak) }
            let last = cumulative.count
            let end = CGPoint(x: x(last), y: y(cumulative.last ?? 0))
            let planPoint = CGPoint(x: x(days), y: y(plan))
            // Labels sit to the right of today until it's late in the month.
            let labelsLeft = CGFloat(last) / CGFloat(max(days, 1)) > 0.7
            ZStack(alignment: .topLeading) {
                Path { p in p.move(to: CGPoint(x: left, y: bottom)); p.addLine(to: CGPoint(x: right, y: bottom)) }
                    .stroke(Palette.line)
                if plan > 0 {
                    Path { p in p.move(to: CGPoint(x: left, y: bottom)); p.addLine(to: planPoint) }
                        .stroke(Palette.faint, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                if let today {
                    Path { p in p.move(to: CGPoint(x: x(today), y: top - 10)); p.addLine(to: CGPoint(x: x(today), y: bottom)) }
                        .stroke(Palette.ink.opacity(0.18))
                    if plan > 0 && last < days {
                        Path { p in p.move(to: end); p.addLine(to: planPoint) }
                            .stroke(Palette.acc.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    }
                }
                if last > 0 {
                    Path { p in
                        p.move(to: CGPoint(x: left, y: bottom))
                        for (i, v) in cumulative.enumerated() { p.addLine(to: CGPoint(x: x(i + 1), y: y(v))) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    if let today, plan > 0 {
                        let paceY = y(plan * today / max(days, 1))
                        Circle().fill(Palette.bg).overlay(Circle().stroke(Palette.faint, lineWidth: 1.5))
                            .frame(width: 6, height: 6).position(x: x(today), y: paceY)
                    }
                    Circle().fill(color).frame(width: 9, height: 9).position(end)
                }
                if plan > 0 { Circle().fill(Palette.acc).frame(width: 7, height: 7).position(planPoint) }

                Text(planLabel).font(Typo.secondary).foregroundStyle(Palette.acc).monospacedDigit()
                    .frame(width: 200, alignment: .trailing).position(x: right - 100, y: 6)
                if last > 0 {
                    VStack(alignment: labelsLeft ? .trailing : .leading, spacing: 4) {
                        Text(spentLabel).font(Typo.secondaryMedium).foregroundStyle(color)
                        if let paceLabel { Text(paceLabel).font(Typo.secondary).foregroundStyle(Palette.mute) }
                    }
                    .monospacedDigit()
                    .frame(width: 150, alignment: labelsLeft ? .trailing : .leading)
                    .position(x: labelsLeft ? end.x - 85 : end.x + 85, y: min(max(end.y + 8, top + 34), bottom - 18))
                }
                Text(startLabel).font(Typo.secondary).foregroundStyle(Palette.mute)
                    .frame(width: 80, alignment: .leading).position(x: left + 40, y: h - 8)
                if let today, today > 3 && today < days - 3 {
                    Text("Today").font(Typo.secondary).foregroundStyle(Palette.ink).position(x: x(today), y: h - 8)
                }
                Text(endLabel).font(Typo.secondary).foregroundStyle(Palette.mute)
                    .frame(width: 80, alignment: .trailing).position(x: right - 40, y: h - 8)
            }
        }
        .frame(height: 150)
        .accessibilityElement()
        .accessibilityLabel("\(spentLabel)\(paceLabel.map { ", \($0)" } ?? ""), \(planLabel)")
    }
}

/// Sentence-style date relative to today: "Today", "Tomorrow", or "Mon Dec 14".
/// For the middle of a sentence: "today", "tomorrow", or "on Wed Dec 9".
func relativeDayInline(_ d: Day, today: Day) -> String {
    let r = relativeDay(d, today: today)
    return r == d.short ? "on \(r)" : r.lowercased()
}

func relativeDay(_ d: Day, today: Day) -> String {
    switch today.days(until: d) {
    case 0: "Today"
    case 1: "Tomorrow"
    case -1: "Yesterday"
    default: d.short
    }
}

func monthsBetween(_ a: Day, _ b: Day) -> Int { (b.year - a.year) * 12 + (b.month - a.month) }
func yearsMonths(_ m: Int) -> String {
    let y = m / 12, mo = m % 12
    return [y > 0 ? "\(y) yr\(y > 1 ? "s" : "")" : nil, mo > 0 ? "\(mo) mo" : nil].compactMap { $0 }.joined(separator: " ")
}

/// Colour keys match whatever the capitalisation, so "Gifts & Donations" gets the Gifts & donations colour.
enum CategoryColorName {
    static func canonical(_ key: String) -> String {
        CategoryColors.keys.first { $0.caseInsensitiveCompare(key) == .orderedSame } ?? key
    }
    /// What the colour picker calls each key.
    static func label(_ key: String) -> String {
        switch key {
        case "Income": "Green"
        case "Mortgage": "Slate blue"
        case "Loans": "Grey"
        case "Home": "Purple"
        case "Irregular": "Brown"
        case "Utilities": "Blue"
        case "Food": "Gold"
        case "Gifts & donations": "Pink"
        case "Health": "Indigo"
        case "Subscriptions": "Teal"
        case "Fees": "Taupe"
        default: key
        }
    }
}
