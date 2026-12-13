import SwiftUI
import FinanceCore

/// "Show the math" for one pay's CPP, CPP2 or EI, in plain words: what counts, the rate and what each part does, the
/// pays that take less or none and why, and a bar of the year against its maximum.
struct ContributionWorking: View {
    let c: PayStory.Contribution
    var quebec = false

    var name: String {
        switch c.kind {
        case .cpp: quebec ? "QPP" : "CPP"
        case .cpp2: quebec ? "QPP2" : "CPP2"
        default: "EI"
        }
    }
    var color: Color { PayStubView<EmptyView>.statutory }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if quebec {
                Text("QPP and Quebec's lower EI rate aren't built in yet. This uses CPP's and EI's rates for the rest of Canada, so it will be off.")
                    .font(Typo.secondary).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true)
            }
            sums
            YearBar(c: c, color: color, name: name)
            Text(about).font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.hover))
        .padding(.vertical, 2)
    }

    func m(_ d: Double) -> String { Money.format(PayrollEngine.c(d)) }
    func whole(_ d: Double) -> String { Money.format(PayrollEngine.c(d), decimals: false) }
    func pct(_ r: Double) -> String { (r * 100).formatted(.number.precision(.fractionLength(0...2))) + "%" }
    func money(_ d: Double, _ places: Int) -> String { "$" + d.formatted(.number.precision(.fractionLength(places))) }

    /// Places for CPP's exemption and what counts, so the sum shown gives what payroll takes: payroll uses the year's
    /// exemption over its pays to the fraction of a cent, which to the cent can be a cent off. Nil when no number of
    /// places does (a third of a cent at exactly half a cent), so the box says its sums are rounded.
    var places: Int? {
        let target = c.how == .sum ? c.amount : PayrollEngine.c(c.uncapped)
        func r(_ x: Double, _ k: Int) -> Double { (x * pow(10, Double(k))).rounded() / pow(10, Double(k)) }
        // The base part's sum too, when it's shown as one.
        let basePart = c.how == .sum ? c.parts.first { !$0.enhanced } : nil
        return (2...4).first { k in
            let counted = r(c.base - r(c.less, k), k)
            return PayrollEngine.c(counted * c.rate) == target && basePart.map { PayrollEngine.c(counted * $0.rate) == $0.amount } ?? true
        }
    }

    @ViewBuilder var sums: some View {
        switch c.how {
        case .done:
            line("You paid this year's \(whole(c.max)) maximum" + (c.reachesMax.map { " with your \($0.monthDay) pay" } ?? "")
                 + ", so this pay takes none. It starts again with your first pay in January.")
        case .nothing:
            line(nothing)
        case .sum, .rest:
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
                switch c.kind {
                case .cpp:
                    row("Pay and taxable benefits", m(c.base))
                    row("− The first \(whole(c.yearExemption)) a year doesn't count: \(whole(c.yearExemption)) ÷ \(c.periods) pays", "−" + money(c.less, places ?? 2))
                    row("Counts for \(name)", money(c.base - c.less, places ?? 2), strong: true)
                    if places == nil {
                        row("Payroll works this to a fraction of a cent, so the sums below can be a cent off what's taken.", "")
                    }
                case .cpp2:
                    row("What this pay brings your year's pay past \(whole(c.floor))", m(c.base), strong: true)
                default:
                    row("Pay and insurable benefits", m(c.base), strong: true)
                }
                if c.how == .rest {
                    row("× \(pct(c.rate)) would be", m(c.uncapped))
                    row("But only \(m(c.left)) was left of the year's \(whole(c.max)) maximum", Money.format(c.amount), strong: true)
                }
                ForEach(Array(c.parts.enumerated()), id: \.offset) { _, part in
                    // The enhanced part is what's left once the base part is rounded to the cent, so it isn't a sum
                    // of its own.
                    row(c.how == .rest ? (part.enhanced ? "Of that, the enhanced part (the rest): a bigger pension later" : "Of that, the base part: your pension")
                        : part.enhanced ? "Enhanced part (\(pct(part.rate)), the rest): a bigger pension later" : "× \(pct(part.rate)) base part: your pension",
                        Money.format(part.amount))
                }
                if c.how == .sum {
                    row(c.kind == .ei ? "× \(pct(c.rate)), or \(Money.format(PayrollEngine.c(c.rate * 100))) of every $100" : "\(name) this pay (\(pct(c.rate)))",
                        Money.format(c.amount), strong: true)
                }
            }
        }
    }

    var nothing: String {
        // Something counts, but too little to come to a cent.
        if c.uncapped > 0 { return "\(name) on this pay comes to less than half a cent, so it takes none." }
        return switch c.kind {
        case .cpp: "Your pay and taxable benefits, \(m(c.base)), are under the \(m(c.less)) of each pay \(name) skips (the first \(whole(c.yearExemption)) a year), so this pay takes none."
        case .cpp2: c.pastFloor
            ? "Your pay this year is already past \(whole(c.floor)), but this pay has no pay for \(name) to count, so none." + (c.starts.map { " It goes on with your \($0.monthDay) pay." } ?? "")
            : "\(name) is on your year's pay between \(whole(c.floor)) and \(whole(c.ceiling)), and your pay this year hasn't passed \(whole(c.floor)) yet"
                + (c.starts.map { ". It starts with your \($0.monthDay) pay." } ?? ", so none this year.")
        default: "No insurable pay this pay, so none."
        }
    }

    /// What it's for, its yearly limits, and what it does to income tax.
    var about: String {
        switch c.kind {
        case .cpp: "\(name) is on pay up to \(whole(c.ceiling)) a year, up to \(whole(c.max)). For income tax, the base part lowers your tax as a credit and the enhanced part comes off your taxable pay."
        case .cpp2: "\(name) is a second, smaller contribution on pay between \(whole(c.floor)) and \(whole(c.ceiling)) a year, up to \(whole(c.max)), for a bigger pension later. It comes off your taxable pay."
        default: "EI is on the first \(whole(c.ceiling)) of pay a year, up to \(whole(c.max)). It pays you if you lose your job, or during sick, caregiving\(quebec ? "" : " or parental") leave\(quebec ? "; in Quebec, parental leave is paid by QPIP instead" : ""). What you pay lowers your income tax as a credit."
        }
    }

    func line(_ s: String) -> some View {
        Text(s).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
    }

    func row(_ label: String, _ figure: String, strong: Bool = false) -> some View {
        GridRow {
            Text(label).font(strong ? Typo.secondaryMedium : Typo.secondary).foregroundStyle(strong ? Palette.ink : Palette.mute)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Text(figure).font(strong ? Typo.secondaryMedium : Typo.secondary).monospacedDigit().foregroundStyle(strong ? Palette.ink : Palette.mute)
                .frame(width: 100, alignment: .trailing)
        }
    }
}

/// The year against its maximum: what statements paid, what forecast pays before this one take, this pay, and the
/// rest of the year's forecast; a line under it says the same in words.
struct YearBar: View {
    let c: PayStory.Contribution
    let color: Color
    let name: String

    var body: some View {
        let amount = PayrollEngine.d(c.amount), after = max(0, c.yearTotal - c.before - amount)
        let parts: [(Double, Color)] = [(c.fromStatements, color), (c.fromForecasts, color.opacity(0.55)), (amount, Palette.mute),
                                        (after, color.opacity(0.22))]
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                HStack(spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                        Rectangle().fill(p.1).frame(width: max(0, g.size.width * min(p.0, c.max) / max(c.max, 1)))
                    }
                    Spacer(minLength: 0)
                }
                .background(Palette.line)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            Text(words).font(Typo.label).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    var words: String {
        func whole(_ d: Double) -> String { Money.format(PayrollEngine.c(d), decimals: false) }
        let split = c.fromStatements > 0.5 && c.fromForecasts > 0.5 ? " (\(whole(c.fromStatements)) on your statements, \(whole(c.fromForecasts)) in forecast pays)"
            : c.fromStatements > 0.5 ? " on your statements" : c.before > 0.5 ? " in forecast pays" : ""
        let before = c.before < 0.5 ? "Nothing paid yet this year" : "\(whole(c.before)) paid this year before this pay\(split)"
        // When the maximum was reached before this pay, the line above says so.
        let year = c.reachesMax.map { $0 == c.payDate ? "; this pay reaches the year's \(whole(c.max)) maximum."
            : $0 > c.payDate ? "; the year's \(whole(c.max)) maximum is reached with your \($0.monthDay) pay." : "." }
            ?? "; the year's pays come to \(whole(c.yearTotal)) of the \(whole(c.max)) maximum."
        return before + year
    }
}
