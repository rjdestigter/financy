import SwiftUI
import FinanceCore

/// A coming pay explained for someone who isn't a payroll expert: what lands in the account and why it differs from the
/// pay before, where each dollar goes, each deduction in a sentence (open one for the detail), and the year's pays.
/// The exact worksheet, every line to the cent, is behind "Show the math".
struct PayStubView<Math: View>: View {
    let story: PayStory
    /// The account the pay is deposited to.
    var depositTo: String?
    @ViewBuilder var math: () -> Math

    private let openState = State<Set<String>>(initialValue: ["tax"])
    private var opened: Set<String> { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }
    private let mathState = State<Bool>(initialValue: false)
    private var showMath: Bool { get { mathState.wrappedValue } nonmutating set { mathState.wrappedValue = newValue } }

    static var deposited: Color { Palette.acc }
    /// A lighter shade of what's deposited: still yours.
    static var saved: Color { dynamicColor(0x8AD6C4, 0xA8E6D6) }
    static var tax: Color { dynamicColor(0x2F6FD0, 0x6AA3F0) }
    static var statutory: Color { dynamicColor(0x6B52C9, 0x9C92F0) }
    static var other: Color { dynamicColor(0xB8478C, 0xE47FBE) }

    var w: ForecastWorking { story.working }
    var pay: PayStatement { story.working.pay }
    var quebec: Bool { w.employment == .quebec }
    /// A Quebec employer's pay, withheld with another province's tables until Quebec's are built.
    var borrowedRules: Bool { w.statutory.taxedBy != w.employment }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            headline
            whereItGoes
            VStack(alignment: .leading, spacing: 0) { deductions }
            if story.year.count > 1 { yearPays }
            footer
            if showMath { math() }
        }
        .padding(.vertical, 16).padding(.horizontal, 12)
        Hairline()
    }

    // MARK: Headline

    @ViewBuilder var headline: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(pay.payDate.medium) · an estimate, " + (story.basedOn.map { "from your latest pay statement (\($0.medium))" } ?? "from the gross you set for this job"))
                .font(Typo.secondary).foregroundStyle(Palette.mute)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Money.format(pay.net)).font(.system(size: 34, weight: .semibold, design: .serif)).monospacedDigit().foregroundStyle(Palette.ink)
                Text(depositTo.map { "deposited to \($0)" } ?? "deposited").font(Typo.body).foregroundStyle(Palette.mute)
            }
            if let before = story.previous {
                let diff = pay.net - before.net
                let when = "the pay before it, \(before.payDate.medium)" + (story.previousIsEstimate ? " (also an estimate)" : "")
                Text(diff == 0 ? "The same as \(when)." : "\(Money.format(abs(diff))) \(diff > 0 ? "more" : "less") than \(when):")
                    .font(Typo.body).foregroundStyle(Palette.ink).padding(.top, 4)
                if !story.changes.isEmpty {
                    FlowLayout(spacing: 8) {
                        ForEach(story.changes, id: \.self) { c in
                            HStack(spacing: 6) {
                                Text(c.label).foregroundStyle(Palette.mute)
                                Text(Money.format(c.amount, sign: true)).fontWeight(.medium).monospacedDigit()
                                    .foregroundStyle(c.amount > 0 ? Palette.acc : Palette.warn)
                            }
                            .font(Typo.secondary)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.soft))
                        }
                    }
                }
            } else if story.basedOn == nil {
                Text("Add a pay statement from this job to include its benefits and other deductions.").font(Typo.secondary).foregroundStyle(Palette.faint)
            }
        }
    }

    // MARK: Where it goes

    var cppAndEI: String { quebec ? "QPP, EI and QPIP" : "CPP and EI" }
    var otherName: String {
        let names = Set(pay.items.filter { $0.kind == .deduction && $0.amount > 0 }.map(\.name))
        return names.count == 1 ? names.first! : "Other deductions"
    }

    @ViewBuilder var whereItGoes: some View {
        let rrsp = pay.total(.rrsp)
        let parts: [(String, Cents, Color)] = [
            ("Deposited", pay.net, Self.deposited), ("Your RRSP", rrsp, Self.saved), ("Income tax", pay.total(.incomeTax), Self.tax),
            (cppAndEI, pay.total(.cpp) + pay.total(.cpp2) + pay.total(.ei) + pay.total(.qpip), Self.statutory), (otherName, pay.total(.deduction), Self.other)
        ]
        let hundred = story.perHundred
        VStack(alignment: .leading, spacing: 8) {
            Text(rrsp > 0
                 ? "You keep \(Money.format(pay.net + rrsp)) of your \(Money.format(pay.gross)) pay: \(Money.format(pay.net)) deposited and \(Money.format(rrsp)) in your RRSP"
                 : "Of your \(Money.format(pay.gross)) pay, \(Money.format(pay.net)) is deposited")
                .font(Typo.body).foregroundStyle(Palette.ink)
            GeometryReader { geo in
                let shown = parts.filter { $0.1 > 0 }
                let total = Double(shown.reduce(0) { $0 + $1.1 })
                let room = geo.size.width - CGFloat(max(0, shown.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, p in
                        Rectangle().fill(p.2).frame(width: max(2, room * CGFloat(Double(p.1) / max(total, 1))))
                            .help("\(p.0): \(Money.format(p.1))")
                    }
                }
            }
            .frame(height: 22).clipShape(RoundedRectangle(cornerRadius: 5))
            FlowLayout(spacing: 14) {
                ForEach(Array(parts.enumerated()).filter { $0.element.1 > 0 }, id: \.offset) { i, p in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(p.2).frame(width: 9, height: 9)
                        Text("\(p.0) \(Money.format(hundred[i]))").monospacedDigit()
                    }
                }
                Text("of every $100 you earn")
            }
            .font(Typo.secondary).foregroundStyle(Palette.mute)
        }
    }

    // MARK: Each deduction

    @ViewBuilder var deductions: some View {
        let s = w.statutory
        row("tax", Self.tax, "Income tax", "A share of your year's tax, taken from each pay", pay.total(.incomeTax)) { taxDetail }
        if pay.total(.cpp) + pay.total(.cpp2) > 0 || s.cppLeft == 0 {
            row("cpp", Self.statutory, quebec ? "QPP" : "CPP",
                quebec ? "Builds your Quebec Pension Plan retirement pension" : "Builds your government pension for retirement",
                pay.total(.cpp) + pay.total(.cpp2)) { cppDetail }
        }
        if pay.total(.ei) > 0 || s.eiLeft == 0 {
            row("ei", Self.statutory, "EI", "Pays you if you lose your job, or during sick or caregiving leave" + (quebec ? "" : ", or parental leave"),
                pay.total(.ei)) { eiDetail }
        }
        if pay.total(.qpip) > 0 {
            row("qpip", Self.statutory, "QPIP", "Quebec's parental insurance: pays you during parental leave", pay.total(.qpip)) {
                para("The same as on your statements; it isn't worked out here.")
            }
        }
        if let r = pay.items.first(where: { $0.kind == .rrsp && $0.amount > 0 }) {
            row("rrsp", Self.saved, r.name, "Your retirement savings. It stays yours", pay.total(.rrsp)) { rrspDetail }
        }
        ForEach(w.lines.filter { $0.kind == .deduction && $0.amount > 0 }, id: \.name) { l in
            row("d:" + l.name, Self.other, l.name, "Taken off on your pay statements", l.amount) {
                para("The same amount as on your " + (l.note.components(separatedBy: ", ").last.map { "\($0) statement." } ?? "statements."))
            }
        }
    }

    @ViewBuilder func row<Detail: View>(_ key: String, _ color: Color, _ title: String, _ one: String, _ amount: Cents,
                                        @ViewBuilder detail: () -> Detail) -> some View {
        let isOpen = opened.contains(key)
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            Button {
                withAnimation(.easeOut(duration: 0.15)) { if isOpen { opened.remove(key) } else { opened.insert(key) } }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
                    Text(title).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                    Text(one).font(Typo.body).foregroundStyle(Palette.mute).lineLimit(1)
                    Spacer(minLength: 12)
                    MoneyText(cents: amount, weight: .regular)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                        .frame(width: 14)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isOpen ? "Hide the detail" : "Show how this is worked out")
            if isOpen {
                VStack(alignment: .leading, spacing: 8) { detail() }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.leading, 20).padding(.bottom, 12)
            }
        }
    }

    func para(_ s: String) -> some View {
        Text(s).font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true).lineSpacing(2)
    }

    static func about(_ dollars: Double) -> String { Money.format(Cents((dollars / 100).rounded() * 100) * 100, decimals: false) }
    static func whole(_ dollars: Double) -> String { Money.format(PayrollEngine.c(dollars), decimals: false) }
    static func cents(_ rate: Double) -> String {
        let c = (rate * 1000).rounded() / 10
        return (c == c.rounded() ? String(Int(c)) : String(format: "%.1f", c)) + "¢"
    }

    @ViewBuilder var taxDetail: some View {
        let s = w.statutory, p = s.periods
        if borrowedRules {
            Text("Quebec's own income tax rules aren't built in yet. This uses \(s.taxedBy.name)'s, so the tax here will be off.")
                .font(Typo.body).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true)
        } else {
            let yearPay = PayrollEngine.d(pay.gross) * Double(p)
            let notTaxed = story.notTaxedYear
            let rrspYear = PayrollEngine.d(pay.total(.rrsp)) * Double(p)
            let why = abs(notTaxed) < 50 ? ""
                : notTaxed > 0 ? " About \(Self.about(notTaxed)) of it doesn't count for income tax, \(rrspYear > notTaxed / 2 ? "mostly your RRSP" : "mostly part of your CPP")."
                : " Benefits your employer pays for you add about \(Self.about(-notTaxed)) to it for income tax."
            para("Your pay comes to about \(Self.about(yearPay)) a year.\(why) Tax on \(abs(notTaxed) < 50 ? "that" : "the rest"), \(Self.whole(s.taxable)), comes to \(Self.whole(s.federal + s.provincial)) a year at this rate. Each of your \(p) pays takes an equal share: \(Money.format(pay.total(.incomeTax))).")
            if story.taxSteps.count > 1 {
                TaxStairs(steps: story.taxSteps, color: Self.tax).frame(height: 132).padding(.vertical, 4)
                if let first = story.taxSteps.first, let last = story.taxSteps.last {
                    para("The more you earn in a year, the more tax each extra dollar pays."
                         + (first.rate == 0 ? " Your first \(Self.whole(first.to)) pays none: most of that is an amount nearly everyone gets, and the CPP and EI you pay add the rest." : "")
                         + " Your last \(Self.whole(last.to - last.from)) pays \(Self.cents(last.rate)) a dollar.")
                    if pay.total(.rrsp) > 0 || story.hundredMoreRRSPCosts < 10_000 {
                        para("On average, \(Money.format(story.perHundred[2])) of every $100 you earn goes to income tax. But your last dollars pay \(Self.cents(last.rate)) each, so putting $100 more into your RRSP lowers this pay by only \(Money.format(story.hundredMoreRRSPCosts)).")
                    }
                }
            }
        }
    }

    @ViewBuilder var cppDetail: some View {
        let s = w.statutory, y = w.yearToDate
        let paid = y.cpp + pay.total(.cpp)
        let name = quebec ? "QPP" : "CPP"
        meter(PayrollEngine.d(paid) / max(s.cppMax, 1))
        if pay.total(.cpp) > 0 {
            para("Counting this pay, you've paid \(Money.format(paid)) of this year's \(Self.whole(s.cppMax))."
                 + (story.finishes(.cpp).map { $0 == pay.payDate ? " This pay finishes it." : " Your \($0.monthDay) pay finishes it." } ?? ""))
        } else {
            para("You've paid this year's \(Self.whole(s.cppMax)) maximum.")
        }
        let second = story.paying(.cpp2)
        if !second.isEmpty {
            let days = second.map(\.pay.payDate)
            let when = days.count <= 3 ? ListFormatter.localizedString(byJoining: days.map(\.monthDay)) + " pays"
                : "pays from \(days.first!.monthDay) to \(days.last!.monthDay)"
            let total = second.reduce(0) { $0 + $1.pay.total(.cpp2) }
            para("Because you earn more than \(Self.whole(s.ympe)) a year, a second, smaller \(name) amount follows: \(Money.format(total, decimals: false)) in all, on your \(when). Then \(name) stops until January.")
        } else if story.finishes(.cpp) != nil || s.cppLeft == 0 {
            para("Then \(name) stops until January.")
        }
    }

    @ViewBuilder var eiDetail: some View {
        let s = w.statutory, paid = w.yearToDate.ei + pay.total(.ei)
        meter(PayrollEngine.d(paid) / max(s.eiMax, 1))
        if pay.total(.ei) > 0 {
            para("Counting this pay, you've paid \(Money.format(paid)) of this year's \(Self.whole(s.eiMax))."
                 + (story.finishes(.ei).map { $0 == pay.payDate ? " This pay finishes it." : " Your \($0.monthDay) pay finishes it." } ?? ""))
        } else {
            para("You've paid this year's \(Self.whole(s.eiMax)) maximum, so none comes off until January.")
        }
    }

    @ViewBuilder var rrspDetail: some View {
        let match = pay.items.filter(\.isEmployerRRSP).reduce(0) { $0 + $1.amount }
        para("No tax comes off it now; you pay tax when you take it out." + (story.rrspTaxSaving > 0 ? " That lowers this pay's tax by about \(Money.format(story.rrspTaxSaving))." : ""))
        if match > 0 { para("Your employer adds \(Money.format(match)) on top, which doesn't come out of your pay.") }
    }

    func meter(_ share: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.soft)
                Capsule().fill(Self.statutory).frame(width: geo.size.width * min(max(share, 0), 1))
            }
        }
        .frame(width: 320, height: 6)
    }

    // MARK: The year

    @ViewBuilder var yearPays: some View {
        let y = pay.payDate.year
        let t = story.yearTotals
        VStack(alignment: .leading, spacing: 8) {
            Text("Every pay in \(String(y))").font(Typo.secondaryMedium).foregroundStyle(Palette.mute)
            YearPaysChart(year: story.year, next: story.nextYear, current: story.scheduled, color: Self.deposited).frame(height: 120)
            let events = yearEvents
            if !events.isEmpty { Text(events.joined(separator: " · ")).font(Typo.secondary).foregroundStyle(Palette.mute) }
            Text("In \(String(y)) this job pays you \(Money.format(t.gross, decimals: false)) and you keep \(Money.format(t.net + t.rrsp, decimals: false))"
                 + (t.rrsp > 0 ? ": \(Money.format(t.net, decimals: false)) deposited and \(Money.format(t.rrsp, decimals: false)) in your RRSP." : "."))
                .font(Typo.body).foregroundStyle(Palette.ink)
        }
    }

    var yearEvents: [String] {
        var out: [String] = []
        let name = quebec ? "QPP" : "CPP"
        if let d = story.finishes(.ei) { out.append("EI done \(d.monthDay)") }
        if let d = story.finishes(.cpp) { out.append("\(name) done \(d.monthDay)") }
        let second = story.paying(.cpp2).map(\.pay.payDate)
        if let a = second.first, let b = second.last { out.append(a == b ? "second \(name) amount \(a.monthDay)" : "second \(name) amount \(a.monthDay) to \(b.monthDay)") }
        if let done = story.doneForTheYear, let net = story.steadyNet { out.append("from \(done.pay.payDate.monthDay): \(Money.format(net)) a pay") }
        if story.nextYear != nil, !out.isEmpty { out.append("all of it starts again in January") }
        return out
    }

    // MARK: Footer

    @ViewBuilder var footer: some View {
        let p = story.working
        let deductionNames = Set(pay.items.filter { $0.kind == .deduction }.map(\.name)).sorted()
        // Without statements, the salary and any RRSP are what was set for the job.
        let fromStatements = story.basedOn == nil ? [] : ["your salary"] + (pay.total(.rrsp) > 0 ? ["RRSP"] : []) + deductionNames
        VStack(alignment: .leading, spacing: 8) {
            Hairline()
            Text("How sure is this? Income tax, CPP and EI are worked out from \(String(pay.payDate.year))'s government rates"
                 + (fromStatements.isEmpty ? "" : "; \(ListFormatter.localizedString(byJoining: fromStatements)) come from your pay statements")
                 + (story.basedOn == nil ? (pay.total(.rrsp) > 0 ? "; your pay and RRSP are what you set" : "; your pay is the gross you set") : "")
                 + (story.raise.map { "; the \($0) is what you set" } ?? "")
                 + ". Your real pay can differ by a few dollars.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            if p.tablesCarriedForward {
                Text("\(String(pay.payDate.year))'s tax rates aren't published yet; this uses the latest ones.").font(Typo.secondary).foregroundStyle(Palette.warn)
            }
            Text("Will you owe tax or get a refund? Tax for the year, below, works that out.").font(Typo.secondary).foregroundStyle(Palette.mute)
            LinkButton(title: showMath ? "Hide the math" : "Show the math: every line worked out to the cent",
                       systemImage: showMath ? "chevron.up" : "chevron.down") {
                withAnimation(.easeOut(duration: 0.15)) { showMath.toggle() }
            }
        }
    }
}

extension Day {
    /// "Sep 29"
    var monthDay: String { "\(Day.monthNames[month - 1]) \(day)" }
}

/// The year's taxable income as steps of tax a dollar: the shaded area is the year's tax. The steps are labelled in
/// three blocks: the dollars with no tax, the middle ones, and the top step, each with the tax on it.
struct TaxStairs: View {
    let steps: [PayStory.TaxStep]
    var color: Color

    var body: some View {
        GeometryReader { geo in
            let top = steps.last?.to ?? 1
            let maxRate = max(steps.map(\.rate).max() ?? 0.3, 0.01)
            let left: CGFloat = 0, base = geo.size.height - 20, height = base - 26
            let x = { (v: Double) in left + CGFloat(v / top) * (geo.size.width - left) }
            let y = { (r: Double) in base - CGFloat(r / maxRate) * height }
            let outline = Path { p in
                p.move(to: CGPoint(x: x(0), y: base))
                for s in steps { p.addLine(to: CGPoint(x: x(s.from), y: y(s.rate))); p.addLine(to: CGPoint(x: x(s.to), y: y(s.rate))) }
            }
            var area = outline
            let _ = area.addLine(to: CGPoint(x: x(top), y: base))
            let _ = area.closeSubpath()
            ZStack(alignment: .topLeading) {
                area.fill(color.opacity(0.16))
                outline.stroke(color, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                Path { p in p.move(to: CGPoint(x: 0, y: base)); p.addLine(to: CGPoint(x: geo.size.width, y: base)) }.stroke(Palette.line)
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                    VStack(spacing: 1) {
                        Text(b.title).font(Typo.secondaryMedium).foregroundStyle(Palette.ink)
                        Text(b.sub).font(Typo.label).foregroundStyle(Palette.mute)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: max(0, x(b.to) - x(b.from) - 4))
                    .position(x: (x(b.from) + x(b.to)) / 2, y: base - 22)
                    if let r = b.rate {
                        Text("\(TaxStairs.cents(r)) a dollar").font(Typo.label).foregroundStyle(Palette.mute)
                            .position(x: (x(b.from) + x(b.to)) / 2, y: y(r) - 9)
                    }
                }
                Text("$0").font(Typo.label).foregroundStyle(Palette.faint).position(x: 8, y: base + 11)
                Text("\(Money.format(PayrollEngine.c(top), decimals: false)), the taxed part of your year").font(Typo.label).foregroundStyle(Palette.faint)
                    .fixedSize().frame(width: geo.size.width, alignment: .trailing).position(x: geo.size.width / 2, y: base + 11)
            }
        }
    }

    static func cents(_ rate: Double) -> String {
        let c = (rate * 1000).rounded() / 10
        return (c == c.rounded() ? String(Int(c)) : String(format: "%.1f", c)) + "¢"
    }

    /// No tax first (if any), the top step last, and what's between in one block.
    var blocks: [(from: Double, to: Double, title: String, sub: String, rate: Double?)] {
        guard let first = steps.first, let last = steps.last else { return [] }
        func m(_ d: Double) -> String { Money.format(PayrollEngine.c(d), decimals: false) }
        var out: [(from: Double, to: Double, title: String, sub: String, rate: Double?)] = []
        var middleFrom = first.from
        if first.rate == 0 {
            out.append((first.from, first.to, "No income tax", "first \(m(first.to - first.from))", nil))
            middleFrom = first.to
        }
        let middle = steps.filter { $0.from >= middleFrom && $0.to <= last.from }
        if !middle.isEmpty {
            let tax = middle.reduce(0) { $0 + $1.tax }
            let rate = middle.max { ($0.to - $0.from) < ($1.to - $1.from) }?.rate
            out.append((middleFrom, last.from, "\(m(tax)) tax", "on the next \(m(last.from - middleFrom))", rate))
        }
        if last.rate > 0 {
            out.append((last.from, last.to, "\(m(last.tax)) tax", "on the last \(m(last.to - last.from))", last.rate))
        }
        return out
    }
}

/// The net of each pay in the year, as steps between dots: this pay larger and filled, the next year's first pay hollow
/// and dashed, so its reset shows. The axis starts near the lowest pay, not at zero: it's the changes that matter.
struct YearPaysChart: View {
    let year: [PayStory.YearPay]
    let next: PayStory.YearPay?
    /// The opened pay's scheduled day; only that forecast stands out.
    let current: Day
    var color: Color

    var body: some View {
        GeometryReader { geo in
            let all = year.map(\.pay.net) + (next.map { [$0.pay.net] } ?? [])
            let lo = Double(all.min() ?? 0), hi = Double(all.max() ?? 1)
            let pad = max((hi - lo) * 0.15, 2_000)
            let (bottom, top) = (lo - pad, hi + pad)
            let left: CGFloat = 64, n = CGFloat(max(year.count - 1, 1)) + (next == nil ? 0 : 1)
            let x = { (i: Int) in left + 8 + CGFloat(i) / n * (geo.size.width - left - 20) }
            let y = { (c: Cents) in geo.size.height - 18 - CGFloat((Double(c) - bottom) / (top - bottom)) * (geo.size.height - 28) }
            ZStack(alignment: .topLeading) {
                ForEach([Cents(lo), Cents(hi)], id: \.self) { v in
                    Path { p in p.move(to: CGPoint(x: left, y: y(v))); p.addLine(to: CGPoint(x: geo.size.width, y: y(v))) }.stroke(Palette.line)
                    Text(Money.format(v, decimals: false)).font(Typo.label).foregroundStyle(Palette.faint)
                        .frame(width: left - 8, alignment: .trailing).position(x: (left - 8) / 2, y: y(v))
                }
                Path { p in
                    for (i, yp) in year.enumerated() {
                        let pt = CGPoint(x: x(i), y: y(yp.pay.net))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: CGPoint(x: x(i), y: y(year[i - 1].pay.net))); p.addLine(to: pt) }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                ForEach(Array(year.enumerated()), id: \.offset) { i, yp in
                    let now = !yp.isStatement && yp.scheduled == current
                    Circle().fill(now || yp.isStatement ? color : Palette.bg).overlay(Circle().stroke(color, lineWidth: 2))
                        .frame(width: now ? 11 : 6, height: now ? 11 : 6)
                        .position(x: x(i), y: y(yp.pay.net))
                        .help("\(yp.pay.payDate.medium): \(Money.format(yp.pay.net))" + (yp.isStatement ? ", from its statement" : ""))
                }
                if let next {
                    Circle().stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2])).frame(width: 7, height: 7)
                        .position(x: x(year.count), y: y(next.pay.net))
                        .help("\(next.pay.payDate.medium): \(Money.format(next.pay.net)), the first pay of \(String(next.pay.payDate.year))")
                }
                Text(year.first.map { Day.monthNames[$0.pay.payDate.month - 1] } ?? "").font(Typo.label).foregroundStyle(Palette.faint)
                    .position(x: x(0), y: geo.size.height - 5)
                if next == nil {
                    Text(year.last.map { Day.monthNames[$0.pay.payDate.month - 1] } ?? "").font(Typo.label).foregroundStyle(Palette.faint)
                        .position(x: x(year.count - 1), y: geo.size.height - 5)
                }
                if let next {
                    Text(Day.monthNames[next.pay.payDate.month - 1] + " " + String(next.pay.payDate.year)).font(Typo.label).foregroundStyle(Palette.faint)
                        .fixedSize().position(x: x(year.count), y: geo.size.height - 5)
                }
            }
        }
    }
}
