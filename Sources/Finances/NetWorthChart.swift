import SwiftUI
import Charts
import FinanceCore

// Net worth month by month for the next few years: cash, investments, your home and other assets, and what you owe.
// Shown on the Plan screen when a range shorter than the whole plan is picked.

/// Totals on one day, in today's dollars.
struct WorthSnapshot: Identifiable {
    var day: Day
    var cash: Cents = 0
    var invested: Cents = 0
    var assets: Cents = 0
    var owed: Cents = 0
    var net: Cents { cash + invested + assets - owed }
    var id: Day { day }

    /// Every account on a day of a forecast, brought back to today's dollars by the plan's inflation.
    init(_ accounts: [Account], _ p: Projection, _ d: Day, inflation: Double) {
        day = d
        let f = pow(1 + inflation, max(0, Double(p.today.days(until: d)) / 365.25))
        for a in accounts {
            let b = Cents((Double(p.balance(a.id, on: d) ?? 0) / f).rounded())
            if a.kind.isCash { cash += b }
            else if a.kind == .investment { invested += b }
            else if a.kind.isAsset { assets += b }
            else if a.kind.isDebt { owed -= b }
        }
    }
}

/// The chart and its figures for 5, 10 or 20 years.
struct NetWorthSection: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    var years: Int

    var body: some View {
        let accounts = store.data.accounts
        let s = store.rateScenario
        let p = store.retirementProjection(plan, s)
        let low = store.retirementProjection(plan, .conservative), high = store.retirementProjection(plan, .optimistic)
        let days = (0...(years * 12)).map { p.today.adding(months: $0) }
        let points = days.map { WorthSnapshot(accounts, p, $0, inflation: plan.inflation) }
        let lows = days.map { WorthSnapshot(accounts, low, $0, inflation: plan.inflation).net }
        let highs = days.map { WorthSnapshot(accounts, high, $0, inflation: plan.inflation).net }
        let band = lows.last != highs.last ? days.indices.map { NetWorthChart.Band(day: days[$0], low: lows[$0], high: highs[$0]) } : []
        let hasAssets = accounts.contains { $0.kind.isAsset }
        if let now = points.first, let last = points.last {
            VStack(alignment: .leading, spacing: 16) {
                StatStrip {
                    KeyStat(label: "Net worth", value: Money.format(last.net, decimals: false),
                            note: band.isEmpty ? "Today \(Money.format(now.net, decimals: false))"
                                : "\(Money.compact(lows.last ?? 0)) to \(Money.compact(highs.last ?? 0))",
                            valueColor: last.net < 0 ? Palette.warn : Palette.ink)
                    KeyStat(label: "Cash", value: Money.format(last.cash, decimals: false), note: "Today \(Money.format(now.cash, decimals: false))",
                            valueColor: last.cash < 0 ? Palette.warn : Palette.ink)
                    KeyStat(label: "Investments", value: Money.format(last.invested, decimals: false),
                            note: "Today \(Money.format(now.invested, decimals: false))")
                    if hasAssets {
                        KeyStat(label: "Home & assets", value: Money.format(last.assets, decimals: false),
                                note: "Today \(Money.format(now.assets, decimals: false))")
                    }
                    KeyStat(label: "Owed", value: last.owed <= 0 ? "Debt-free" : Money.format(last.owed, decimals: false),
                            note: "Today \(Money.format(now.owed, decimals: false))", valueColor: last.owed <= 0 ? Palette.acc : Palette.ink)
                }
                NetWorthChart(points: points, years: years, showAssets: hasAssets, band: band).frame(height: 250)
            }
        }
    }
}

struct NetWorthChart: View {
    var points: [WorthSnapshot]
    var years: Int
    var showAssets = false
    /// Net worth with conservative and optimistic rates.
    var band: [Band] = []
    struct Band: Identifiable { var day: Day; var low: Cents; var high: Cents; var id: Day { day } }
    private let hoverState = State<Date?>(initialValue: nil)
    private var hover: Date? { get { hoverState.wrappedValue } nonmutating set { hoverState.wrappedValue = newValue } }

    struct Mark: Identifiable { var id: String; var date: Date; var series: String; var value: Double }

    static let series: [(String, Color)] = [
        ("Net worth", Palette.acc),
        ("Cash", dynamicColor(0x2F6FD0, 0x6AA3F0)),
        ("Investments", dynamicColor(0x8B5CB0, 0xB794DB)),
        ("Home & assets", dynamicColor(0xB07D12, 0xE2B54E)),
        ("Owed", dynamicColor(0xB04A00, 0xFF9F4A))
    ]

    var body: some View {
        let marks = points.flatMap { s in
            ([("Net worth", s.net), ("Cash", s.cash), ("Investments", s.invested)]
             + (showAssets ? [("Home & assets", s.assets)] : []) + [("Owed", s.owed)]).map { name, v in
                Mark(id: "\(name)|\(s.day)", date: s.day.date, series: name, value: Double(v) / 100)
            }
        }
        let hovered = hover.flatMap { h in points.min { abs($0.day.date.timeIntervalSince(h)) < abs($1.day.date.timeIntervalSince(h)) } }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                ForEach(Self.series.filter { showAssets || $0.0 != "Home & assets" }, id: \.0) { name, color in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 14, height: name == "Net worth" ? 3 : 2)
                        Text(name).font(Typo.label).foregroundStyle(Palette.mute)
                    }
                }
            }
            Chart {
                ForEach(band) { b in
                    AreaMark(x: .value("Date", b.day.date), yStart: .value("Low", Double(b.low) / 100), yEnd: .value("High", Double(b.high) / 100))
                        .foregroundStyle(Palette.acc.opacity(0.14))
                }
                ForEach(marks) { m in
                    LineMark(x: .value("Date", m.date), y: .value("Amount", m.value), series: .value("Series", m.series))
                        .foregroundStyle(Self.color(m.series))
                        .lineStyle(StrokeStyle(lineWidth: m.series == "Net worth" ? 2.5 : 1.5, lineCap: .round, lineJoin: .round))
                }
                RuleMark(y: .value("Zero", 0)).foregroundStyle(Palette.mute.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                if let h = hovered {
                    RuleMark(x: .value("Hover", h.day.date)).foregroundStyle(Palette.ink.opacity(0.25))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, spacing: 6, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            NetWorthTooltip(snapshot: h, showAssets: showAssets)
                        }
                }
            }
            .chartLegend(.hidden)
            .chartXScale(domain: (points.first?.day.date ?? Date())...(points.last?.day.date ?? Date()))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                    AxisValueLabel {
                        if let d = v.as(Double.self) { Text(Money.compact(Int(d * 100))).font(Typo.micro).foregroundStyle(Palette.faint) }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .year, count: years > 10 ? 2 : 1)) { _ in
                    AxisValueLabel(format: .dateTime.year(), centered: false).font(Typo.micro).foregroundStyle(Palette.faint)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let loc):
                                guard let frame = proxy.plotFrame else { return }
                                hover = proxy.value(atX: loc.x - geo[frame].origin.x, as: Date.self)
                            case .ended:
                                hover = nil
                            }
                        }
                }
            }
            .accessibilityLabel("Net worth, cash, investments\(showAssets ? ", assets" : "") and debt over \(years) years")
        }
    }

    static func color(_ series: String) -> Color { Self.series.first { $0.0 == series }?.1 ?? Palette.ink }
}

/// Shown inside a chart annotation, so it reads nothing from the environment.
struct NetWorthTooltip: View {
    var snapshot: WorthSnapshot
    var showAssets = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(snapshot.day.monthYear).font(Typo.label).foregroundStyle(Palette.mute)
            ForEach([("Net worth", snapshot.net), ("Cash", snapshot.cash), ("Investments", snapshot.invested)]
                    + (showAssets ? [("Home & assets", snapshot.assets)] : []) + [("Owed", snapshot.owed)],
                    id: \.0) { name, v in
                HStack(spacing: 8) {
                    Circle().fill(NetWorthChart.color(name)).frame(width: 7, height: 7)
                    Text(name).font(Typo.secondary).foregroundStyle(Palette.ink)
                    Spacer(minLength: 8)
                    MoneyText(cents: v, weight: name == "Net worth" ? .semibold : .medium, size: 12, decimals: false)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(width: 200, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.bg))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}

