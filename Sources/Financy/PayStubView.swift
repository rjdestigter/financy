import SwiftUI
import FinanceCore

/// A coming pay explained for someone who isn't a payroll expert: what lands in the account and why it differs from the
/// pay before, where each dollar goes, each deduction in a sentence (open one for the detail), and the year's pays.
/// The exact worksheet, every line to the cent, is behind "Show the math".
struct PayStubView<Math: View>: View {
    let story: PayStory
    /// The account the pay is deposited to.
    var depositTo: String?
    /// Whether an RRSP deduction limit for this pay's year can be entered (on Pay, in Tax for the year): then the slider says where.
    var canEnterRoom = false
    @ViewBuilder var math: () -> Math

    private let openState = State<Set<String>>(initialValue: ["tax"])
    private var opened: Set<String> { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }
    private let mathState = State<Bool>(initialValue: false)
    private var showMath: Bool { get { mathState.wrappedValue } nonmutating set { mathState.wrappedValue = newValue } }
    /// The what-if on the tax steps, in dollars a year: negative for more RRSP, positive for a raise.
    private let whatIfState = State<Double>(initialValue: 0)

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

    /// A slider from more RRSP to a raise, and what it would do, in a sentence.
    func whatIfControl(_ what: PayStory.WhatIf) -> some View {
        let range = story.whatIfRange, more = story.moreRRSPRange, p = Double(w.statutory.periods)
        let year = String(pay.payDate.year)
        func m(_ d: Double) -> String { Self.whole(abs(d)) }
        let perPay = Self.whole(abs(what.net) / p)
        // Built a piece at a time, so older compilers don't give up on one long expression.
        var sentence: String
        if what.change < 0 {
            sentence = "Put \(m(what.change)) more a year into your RRSP and you'd pay \(m(what.tax)) less income tax, so your deposits go down by only \(m(what.net)) (about \(perPay) a pay)."
        } else if what.change > 0 {
            sentence = "With a \(m(what.change)) raise your deposits go up by \(m(what.net)) a year (about \(perPay) a pay)"
            if what.rrsp >= 0.5 {
                sentence += ", and \(m(what.rrsp)) more goes into your RRSP"
                if what.matched >= 0.5 { sentence += ", with \(m(what.matched)) more from your employer" }
            }
            sentence += ". \(m(what.tax)) goes to income tax"
            sentence += what.cppAndEI >= 0.5 ? " and \(m(what.cppAndEI)) to \(cppAndEI)." : "."
        } else if more == 0 {
            sentence = "You've used your RRSP room for \(year). Slide to see what a raise would do."
        } else {
            sentence = "Slide to see what putting more into your RRSP, or a raise, would do."
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("More RRSP").font(Typo.secondary).foregroundStyle(Palette.mute)
                // Rounded as it moves rather than with a step, which would draw a tick mark at every one.
                // The RRSP end is your room left, to the dollar: rounding stops there.
                Slider(value: Binding(get: { whatIfState.wrappedValue }, set: {
                    let unit = ($0 < 0 ? more : range) >= 10_000 ? 500.0 : 100.0
                    whatIfState.wrappedValue = story.inRange(($0 / unit).rounded() * unit)
                }), in: -more...range)
                    .accessibilityLabel("More RRSP or a raise")
                    .accessibilityValue(what.change < 0 ? "\(m(what.change)) more RRSP a year" : what.change > 0 ? "A \(m(what.change)) raise a year" : "No change")
                Text("A raise").font(Typo.secondary).foregroundStyle(Palette.mute)
                if what.change != 0 { LinkButton(title: "Reset") { whatIfState.wrappedValue = 0 } }
            }
            Text(sentence).font(Typo.body).foregroundStyle(Palette.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            if let note = roomNote(year) {
                Text(note).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    /// Where the slider's RRSP end comes from: the room you have left, or where to enter your limit to get it.
    func roomNote(_ year: String) -> String? {
        guard let left = story.rrspRoomLeft else {
            return canEnterRoom ? "Enter your RRSP deduction limit below, in Tax for the year, and this stops at the room you have left." : nil
        }
        if left < 0 { return "You've put \(Self.whole(-left)) more into your RRSP for \(year) than your room allows." }
        if left > story.moreRRSPRange { return "You have \(Self.whole(left)) of RRSP room left for \(year); this goes as far as your taxable income." }
        return left > 0 ? "This goes as far as the \(Self.whole(left)) of RRSP room you have left for \(year)." : nil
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
            // With no income tax yet there's one step, still worth the chart: a raise may bring some.
            if !story.taxSteps.isEmpty {
                // Inside the slider's range as it is now: a lower pay narrows it, and the steps go only that far.
                let what = story.whatIf(story.inRange(whatIfState.wrappedValue))
                whatIfControl(what)
                TaxStairs(steps: story.taxSteps + story.stepsAbove, taxable: s.taxable, change: what.change, yearTax: s.federal + s.provincial + what.tax,
                          color: Self.tax, saved: Self.deposited, raised: Palette.warn)
                    .frame(height: 210).padding(.bottom, 4)
                if story.taxSteps.count > 1, let first = story.taxSteps.first, let last = story.taxSteps.last {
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

    /// What the numbers rest on. Built a piece at a time: as one expression, Xcode 26's compiler gives up on it.
    var howSure: String {
        let hasRRSP = pay.total(.rrsp) > 0
        // Without statements, the salary and any RRSP are what was set for the job.
        var fromStatements: [String] = []
        if story.basedOn != nil {
            fromStatements.append("your salary")
            if hasRRSP { fromStatements.append("RRSP") }
            fromStatements += Set(pay.items.filter { $0.kind == .deduction }.map(\.name)).sorted()
        }
        var text = "How sure is this? Income tax, CPP and EI are worked out from \(String(pay.payDate.year))'s government rates"
        if !fromStatements.isEmpty {
            text += "; \(ListFormatter.localizedString(byJoining: fromStatements)) come from your pay statements"
        }
        if story.basedOn == nil {
            text += hasRRSP ? "; your pay and RRSP are what you set" : "; your pay is the gross you set"
        }
        if let raise = story.raise { text += "; the \(raise) is what you set" }
        text += ". Your real pay can differ by a few dollars."
        return text
    }

    @ViewBuilder var footer: some View {
        let p = story.working
        VStack(alignment: .leading, spacing: 8) {
            Hairline()
            Text(howSure)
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

/// The year's taxable income as steps of tax a dollar: the shaded area is the year's tax. The axes give the cents a
/// dollar and the income; point at a step for its range, rate and tax; drag across the steps, or pinch, to zoom in.
/// With a what-if, the dollars more RRSP takes off are shaded as the tax they save, and a raise's as the tax it pays.
struct TaxStairs: View {
    /// From $0 to past the year's taxable income, as far as the what-if goes.
    let steps: [PayStory.TaxStep]
    /// The year's taxable income, and the what-if's change to it in dollars.
    let taxable: Double
    var change: Double = 0
    /// The year's income tax with the change.
    let yearTax: Double
    var color: Color
    var saved: Color
    var raised: Color

    private let zoomState = State<ClosedRange<Double>?>(initialValue: nil)
    private var zoom: ClosedRange<Double>? { get { zoomState.wrappedValue } nonmutating set { zoomState.wrappedValue = newValue } }
    private let hoverState = State<Double?>(initialValue: nil)
    /// The income under the pointer.
    private var hover: Double? { get { hoverState.wrappedValue } nonmutating set { hoverState.wrappedValue = newValue } }
    private let dragState = State<ClosedRange<CGFloat>?>(initialValue: nil)
    private var drag: ClosedRange<CGFloat>? { get { dragState.wrappedValue } nonmutating set { dragState.wrappedValue = newValue } }
    private let pinchState = State<ClosedRange<Double>?>(initialValue: nil)
    /// What was shown when a pinch started.
    private var pinchFrom: ClosedRange<Double>? { get { pinchState.wrappedValue } nonmutating set { pinchState.wrappedValue = newValue } }

    static let left: CGFloat = 42, right: CGFloat = 8, top: CGFloat = 22, bottom: CGFloat = 22

    var end: Double { steps.last?.to ?? taxable }
    var now: Double { taxable + change }
    /// What's shown: the zoom, inside the steps as they are now; all of them if it's past their end.
    var domain: ClosedRange<Double> {
        guard let z = zoom, z.lowerBound < end else { return 0...end }
        return z.lowerBound...max(min(z.upperBound, end), z.lowerBound + 1)
    }
    /// The top of the rate axis: a round 10¢ above the highest step.
    var topRate: Double { ((steps.map(\.rate).max() ?? 0.3) * 10 + 0.2).rounded(.up) / 10 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(readout).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
            GeometryReader { geo in
                let size = geo.size
                Canvas { ctx, size in draw(&ctx, size) }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p): hover = drag == nil && inPlot(p.x, size) ? value(p.x, size) : nil
                        case .ended: hover = nil
                        }
                    }
                    .gesture(DragGesture(minimumDistance: 4)
                        .onChanged { g in
                            let a = clamp(g.startLocation.x, size), b = clamp(g.location.x, size)
                            drag = min(a, b)...max(a, b)
                            hover = nil
                        }
                        .onEnded { _ in
                            if let d = drag, d.upperBound - d.lowerBound > 12 { show(value(d.lowerBound, size), value(d.upperBound, size)) }
                            drag = nil
                        })
                    .simultaneousGesture(MagnifyGesture()
                        .onChanged { g in
                            let from = pinchFrom ?? domain
                            if pinchFrom == nil { pinchFrom = from }
                            let share = Double((clamp(g.startLocation.x, size) - Self.left) / plotWidth(size))
                            let at = from.lowerBound + (from.upperBound - from.lowerBound) * share
                            let span = (from.upperBound - from.lowerBound) / max(g.magnification, 0.05)
                            show(at - span * share, at + span * (1 - share))
                        }
                        .onEnded { _ in pinchFrom = nil })
                    .onTapGesture(count: 2) { zoom = nil }
                    // New pay moves the steps' end: start again from all of them.
                    .onChange(of: end) { zoom = nil; pinchFrom = nil; drag = nil; hover = nil }
                    .help("Drag across the steps, or pinch, to zoom in; double-click to zoom out")
                    // What's drawn isn't read out: each step, as pointing at it says.
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Tax on each dollar of your year")
                    .accessibilityChildren {
                        ForEach(Array(steps.filter { $0.from < max(taxable, now) }.enumerated()), id: \.offset) { _, s in Text(summary(s)) }
                    }
            }
            HStack {
                Text("Drag across the steps to zoom in").font(Typo.label).foregroundStyle(Palette.faint)
                Spacer()
                if zoom != nil { LinkButton(title: "Zoom out") { zoom = nil } }
            }
        }
    }

    func plotWidth(_ size: CGSize) -> CGFloat { max(1, size.width - Self.left - Self.right) }
    func inPlot(_ x: CGFloat, _ size: CGSize) -> Bool { x >= Self.left && x <= Self.left + plotWidth(size) }
    func clamp(_ x: CGFloat, _ size: CGSize) -> CGFloat { min(max(x, Self.left), Self.left + plotWidth(size)) }
    func value(_ x: CGFloat, _ size: CGSize) -> Double {
        domain.lowerBound + Double((x - Self.left) / plotWidth(size)) * (domain.upperBound - domain.lowerBound)
    }

    /// Shows from `a` to `b`, at least $200 wide, inside the steps; all of them is no zoom.
    func show(_ a: Double, _ b: Double) {
        var lo = min(max(0, a), end), hi = max(min(end, b), lo)
        if hi - lo < 200 { let mid = (lo + hi) / 2; lo = max(0, mid - 100); hi = min(end, lo + 200) }
        zoom = lo <= 0 && hi >= end ? nil : lo...hi
    }

    /// The step under the pointer, up to the year's income (with the change).
    var hovered: PayStory.TaxStep? {
        guard let v = hover, v <= max(taxable, now) else { return nil }
        return steps.first { v >= $0.from && v < $0.to }
    }

    var readout: String {
        guard let s = hovered else {
            // Past the year's income the dollars are a raise's, some of which isn't taxed (enhanced CPP), so no total of them.
            return change > 0 ? "With the raise: \(Self.m(yearTax)) income tax for the year"
                : "Your \(Self.m(now)) taxed: \(Self.m(yearTax)) income tax for the year"
        }
        return summary(s)
    }

    static func m(_ d: Double) -> String { Money.format(PayrollEngine.c(d), decimals: false) }

    /// A step's range, rate and tax, up to the year's income with the change.
    func summary(_ s: PayStory.TaxStep) -> String {
        let e = min(s.to, max(taxable, now)), m = Self.m
        return s.rate == 0 ? "Your first \(m(e)): no income tax" : "\(m(s.from)) to \(m(e)): \(Self.cents(s.rate)) on each dollar, \(m((e - s.from) * s.rate)) tax"
    }

    func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let w = plotWidth(size), base = size.height - Self.bottom, height = base - Self.top
        let (d0, d1) = (domain.lowerBound, domain.upperBound)
        let x = { (v: Double) in Self.left + CGFloat((v - d0) / (d1 - d0)) * w }
        let y = { (r: Double) in base - CGFloat(r / topRate) * height }
        let hi = max(taxable, now)
        func label(_ s: String, _ p: CGPoint, _ anchor: UnitPoint, ink: Color = Palette.mute) {
            ctx.draw(Text(s).font(Typo.label).foregroundColor(ink), at: p, anchor: anchor)
        }
        // The rate up the side, every 10¢.
        for r in stride(from: 0.0, through: topRate + 0.0001, by: 0.1) {
            ctx.stroke(Path { $0.move(to: CGPoint(x: Self.left, y: y(r))); $0.addLine(to: CGPoint(x: Self.left + w, y: y(r))) }, with: .color(Palette.line))
            label(r == 0 ? "0" : "\(Int((r * 100).rounded()))¢", CGPoint(x: Self.left - 6, y: y(r)), .trailing)
        }
        label("a dollar", CGPoint(x: 0, y: 6), .leading)
        // The income along the bottom, finer as it zooms in.
        let span = d1 - d0
        let step = [100.0, 200, 250, 500, 1_000, 2_000, 2_500, 5_000, 10_000, 20_000, 25_000, 50_000, 100_000].first { span / $0 <= 7 } ?? 100_000
        var v = (d0 / step).rounded(.up) * step
        while v <= d1 + 0.5 {
            ctx.stroke(Path { $0.move(to: CGPoint(x: x(v), y: base)); $0.addLine(to: CGPoint(x: x(v), y: base + 4)) }, with: .color(Palette.faint))
            // $12,500 is "$12.5k", not "$12k".
            let k = v / 1_000
            let text = v == 0 ? "$0" : step >= 1_000 ? (k == k.rounded() ? "$\(Int(k))k" : String(format: "$%.1fk", k)) : Self.m(v)
            // One at an edge is set inside it, so it isn't cut off.
            label(text, CGPoint(x: x(v), y: base + 6), x(v) > Self.left + w - 24 ? .topTrailing : x(v) < Self.left + 24 && v > 0 ? .topLeading : .top)
            v += step
        }
        // The steps, inside the plot.
        ctx.drawLayer { c in
            c.clip(to: Path(CGRect(x: Self.left, y: 0, width: w, height: base)))
            func fill(_ a: Double, _ b: Double, _ shade: Color) {
                for s in steps {
                    let u = max(a, s.from), e = min(b, s.to)
                    if e > u { c.fill(Path(CGRect(x: x(u), y: y(s.rate), width: x(e) - x(u), height: base - y(s.rate))), with: .color(shade)) }
                }
            }
            fill(0, min(taxable, now), color.opacity(0.16))
            if change < 0 { fill(now, taxable, saved.opacity(0.5)) }
            if change > 0 { fill(taxable, now, raised.opacity(0.4)) }
            if let s = hovered { fill(s.from, min(s.to, hi), color.opacity(0.3)) }
            let outline = Path { p in
                p.move(to: CGPoint(x: x(0), y: base))
                for s in steps where s.from < hi {
                    p.addLine(to: CGPoint(x: x(s.from), y: y(s.rate)))
                    p.addLine(to: CGPoint(x: x(min(s.to, hi)), y: y(s.rate)))
                }
            }
            c.stroke(outline, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            if now > 0 {
                let avg = yearTax / now
                c.stroke(Path { $0.move(to: CGPoint(x: x(0), y: y(avg))); $0.addLine(to: CGPoint(x: x(now), y: y(avg))) },
                         with: .color(Palette.mute), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            }
            if let top = steps.first(where: { now > $0.from && now <= $0.to }) {
                c.stroke(Path { $0.move(to: CGPoint(x: x(now), y: y(top.rate))); $0.addLine(to: CGPoint(x: x(now), y: base)) },
                         with: .color(Palette.ink), lineWidth: 1.5)
            }
            if let d = drag {
                let r = CGRect(x: d.lowerBound, y: Self.top, width: d.upperBound - d.lowerBound, height: height)
                c.fill(Path(r), with: .color(color.opacity(0.12)))
                c.stroke(Path(r), with: .color(color), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        ctx.stroke(Path { $0.move(to: CGPoint(x: Self.left, y: base)); $0.addLine(to: CGPoint(x: Self.left + w, y: base)) }, with: .color(Palette.faint))
        // Labels on the steps, where they fit.
        if let first = steps.first, first.rate == 0 {
            let a = max(x(first.from), Self.left), b = min(x(first.to), Self.left + w)
            if b - a > 84 { label("No income tax", CGPoint(x: (a + b) / 2, y: base - 12), .center, ink: Palette.ink) }
        }
        if now > 0, d0 < now {
            // Past the steps and what the what-if shades, where there's room; else at the start.
            let avg = yearTax / now, text = "average \(Self.cents(avg))"
            if x(hi) + 96 < Self.left + w { label(text, CGPoint(x: x(hi) + 6, y: y(avg)), .leading) }
            else { label(text, CGPoint(x: max(Self.left, x(0)) + 4, y: y(avg) + 3), .topLeading) }
        }
        if let top = steps.first(where: { now > $0.from && now <= $0.to }), now > d0, now <= d1 {
            label("last dollar \(Self.cents(top.rate))", CGPoint(x: x(now) - 4, y: y(top.rate) - 3), .bottomTrailing)
        }
    }

    static func cents(_ rate: Double) -> String {
        let c = (rate * 1000).rounded() / 10
        return (c == c.rounded() ? String(Int(c)) : String(format: "%.1f", c)) + "¢"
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
