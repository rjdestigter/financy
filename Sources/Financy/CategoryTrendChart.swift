import SwiftUI
import Charts
import FinanceCore

/// A category's spending in each of the last twelve months, with its average and the same month a year earlier.
struct CategoryTrendChart: View {
    var trend: CategoryTrend

    var body: some View {
        // A category whose purchases and refunds cancel out still shows its months, at $0.
        if !trend.months.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                GroupLabel(text: "Month by month")
                chart.frame(height: 130)
                Text(summary).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Every month gets its place on the axis, so a month with nothing spent shows as an empty slot, not a gap.
    /// Slots are keyed by year and month, and labelled with the month's short name.
    var chart: some View {
        let keys = trend.months.map(key)
        let names = Dictionary(uniqueKeysWithValues: trend.months.map { (key($0), label($0)) })
        return Chart {
            ForEach(trend.months, id: \.month) { m in
                BarMark(x: .value("Month", key(m)), y: .value("Spent", Double(m.spent) / 100))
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
        .chartXScale(domain: keys)
        .chartXAxis {
            AxisMarks { v in
                AxisValueLabel { Text(v.as(String.self).flatMap { names[$0] } ?? "").font(Typo.micro).foregroundStyle(Palette.faint) }
            }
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

    /// "2026-01": one slot per month, whatever the months are called.
    func key(_ m: CategoryTrend.Month) -> String { "\(m.month.year)-\(m.month.month)" }

    /// The month's short name in the Mac's language: "Jan", "juin".
    func label(_ m: CategoryTrend.Month) -> String { m.month.date.formatted(.dateTime.month(.abbreviated)) }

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
