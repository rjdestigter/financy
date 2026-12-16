import SwiftUI
import Charts
import FinanceCore

/// A category's spending in each of the last twelve months, with its average and the same month a year earlier.
struct CategoryTrendChart: View {
    var trend: CategoryTrend

    var body: some View {
        if trend.months.contains(where: { $0.spent != 0 }) {
            VStack(alignment: .leading, spacing: 8) {
                GroupLabel(text: "Month by month")
                chart.frame(height: 130)
                Text(summary).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Every month gets its place on the axis, so a month with nothing spent shows as an empty slot, not a gap.
    var chart: some View {
        let names = trend.months.map(label)
        return Chart {
            ForEach(trend.months, id: \.month) { m in
                BarMark(x: .value("Month", label(m)), y: .value("Spent", Double(m.spent) / 100))
                    .foregroundStyle(m.isUnfinished ? Palette.faint.opacity(0.45) : Palette.acc.opacity(0.7))
                    .annotation(position: .top, spacing: 2) {
                        if m.isUnfinished { Text("so far").font(Typo.micro).foregroundStyle(Palette.faint) }
                    }
            }
            if let a = trend.average {
                RuleMark(y: .value("Average", Double(a) / 100))
                    .foregroundStyle(Palette.mute)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text("average \(dollars(a))").font(Typo.micro).foregroundStyle(Palette.mute)
                    }
            }
        }
        .chartXScale(domain: names)
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel().font(Typo.micro).foregroundStyle(Palette.faint) }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(dollars(Cents(d * 100))).font(Typo.micro).foregroundStyle(Palette.faint) }
                }
            }
        }
        .accessibilityLabel("Spending by month")
        .accessibilityValue(trend.months.map { "\($0.month.monthNameYear) \(dollars($0.spent))" }.joined(separator: ", "))
    }

    /// "Jan"; the twelve months shown never repeat a name.
    func label(_ m: CategoryTrend.Month) -> String { String(m.month.monthName.prefix(3)) }

    /// What the chart says, in a sentence or two: the usual month first, then a year ago, then why the last bar is short.
    var summary: String {
        let finished = trend.months.filter { !$0.isUnfinished }.count
        var parts: [String] = []
        if let a = trend.average {
            parts.append("About \(dollars(a)) a month on average, over the last \(finished) full month\(finished == 1 ? "" : "s").")
        }
        if let y = trend.yearEarlier { parts.append("\(y.month.monthNameYear): \(dollars(y.spent)).") }
        if let u = trend.months.last, u.isUnfinished {
            parts.append("\(u.month.monthName) isn't over yet, so it's left out of the average.")
        }
        return parts.joined(separator: " ")
    }
}
