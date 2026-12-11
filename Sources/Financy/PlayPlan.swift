import SwiftUI
import FinanceCore

// Play your plan: every account as one river over your life, in today's dollars. The forecast plays forward and
// stops at the first moment money has to move that no transfer covers, and asks one question. Each answer becomes
// one scheduled transfer (`PlanPlay.swift` in FinanceCore), as a change you're trying.

enum PlayColor {
    static let all: [Color] = [
        dynamicColor(0x888780, 0x8E8D86),   // the everyday account
        dynamicColor(0x378ADD, 0x5A9FE6),
        dynamicColor(0xBA7517, 0xE2A54E),
        dynamicColor(0x7F77DD, 0x958EE6),
        dynamicColor(0xD4537E, 0xE0789B),
        dynamicColor(0x1D9E75, 0x3CC4A8),
        dynamicColor(0x5F6B7A, 0x8C97A4),
        dynamicColor(0xA05A2C, 0xC98B5E),
    ]
    static func at(_ i: Int) -> Color { all[i % all.count] }
}

/// Each account's balance month by month, in today's dollars, for stacking.
struct PlaySeries {
    var ages: [Double] = []
    /// By account, never below zero.
    var values: [[Double]] = []
    var totals: [Double] = []
    /// Months the everyday account is below zero.
    var short: [Bool] = []
    var top: Double { totals.max() ?? 0 }
}

/// What the river and the question are worked out from, kept between redraws.
final class PlayBox {
    var key = ""
    var question: PlayQuestion?
    var series = PlaySeries()
    var averages: [UUID: Cents] = [:]
    var ghosts: [UUID: PlaySeries] = [:]
}

struct PlayPlan: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    var projection: Projection
    var scenario: RateScenario
    var pickedAge: Int?
    var pick: (Int) -> Void

    private let boxState = State<PlayBox>(initialValue: PlayBox())
    private let loadedState = State<(key: String, options: [PlayOption])>(initialValue: ("", []))
    private let revealState = State<CGFloat>(initialValue: 0)
    private var reveal: CGFloat { get { revealState.wrappedValue } nonmutating set { revealState.wrappedValue = newValue } }
    private let hoverOptionState = State<UUID?>(initialValue: nil)
    private var hoverOption: UUID? { get { hoverOptionState.wrappedValue } nonmutating set { hoverOptionState.wrappedValue = newValue } }
    private let hoverState = State<Double?>(initialValue: nil)
    private var hover: Double? { get { hoverState.wrappedValue } nonmutating set { hoverState.wrappedValue = newValue } }
    private let busyState = State<Bool>(initialValue: false)
    private var busy: Bool { get { busyState.wrappedValue } nonmutating set { busyState.wrappedValue = newValue } }
    private let showAllState = State<Bool>(initialValue: false)
    // Moving a lump.
    private let lumpOpenState = State<Bool>(initialValue: false)
    private let lumpFromState = State<UUID?>(initialValue: nil)
    private let lumpToState = State<UUID?>(initialValue: nil)
    private let lumpWholeState = State<Bool>(initialValue: false)
    private let lumpAmountState = State<Cents>(initialValue: 1_000_000)
    private let lumpDayState = State<Day?>(initialValue: nil)

    var today: Day { store.today }
    var ageMin: Double { plan.exactAge(on: today) }
    var lastAge: Int { max(plan.lifeExpectancy, plan.age(on: today) + 1) }
    var ageMax: Double { Double(lastAge + 1) }
    var planEnd: Day { plan.birthday(lastAge + 1) }

    /// The everyday account first, then the other bank and investment accounts.
    var accounts: [Account] {
        let data = store.data
        let everyday = data.everydayAccount(plan)
        let rest = data.accounts.filter { [.chequing, .savings, .investment].contains($0.kind) && $0.id != everyday?.id }
        return [everyday].compactMap { $0 } + rest
    }

    func factor(_ d: Day) -> Double { pow(1 + plan.inflation, max(0, Double(today.days(until: d)) / 365.25)) }
    func frac(_ age: Double) -> CGFloat { CGFloat((min(max(age, ageMin), ageMax) - ageMin) / max(ageMax - ageMin, 1)) }
    func frac(_ d: Day) -> CGFloat { frac(plan.exactAge(on: d)) }
    func age(at f: CGFloat) -> Double { ageMin + Double(min(max(f, 0), 1)) * (ageMax - ageMin) }

    func series(_ p: Projection, _ list: [Account]) -> PlaySeries {
        let months = max(1, (planEnd.year - today.year) * 12 + planEnd.month - today.month)
        let days = (0...months).map { min(today.adding(months: $0), p.through) }
        var s = PlaySeries()
        s.ages = days.map { plan.exactAge(on: $0) }
        let raw = list.map { a in days.map { Double(p.balance(a.id, on: $0) ?? 0) / factor($0) } }
        s.values = raw.map { $0.map { max($0, 0) } }
        s.totals = days.indices.map { i in s.values.reduce(0) { $0 + $1[i] } }
        s.short = raw.first.map { $0.map { $0 < -100 } } ?? []
        return s
    }

    /// The transfers between your accounts that are still to come or under way.
    var transfers: [RecurringRule] {
        let ids = Set(accounts.map(\.id))
        return store.data.rules.filter { r in
            guard r.isActive, r.direction == .transfer, ids.contains(r.accountID), r.toAccountID.map(ids.contains) == true else { return false }
            if r.schedule.isOneTime { return r.schedule.placedOn >= today }
            if case .on(let e) = r.schedule.end, e < today { return false }
            return true
        }
        .sorted { (max($0.schedule.placedOn, today), $0.name) < (max($1.schedule.placedOn, today), $1.name) }
    }

    func prepared(_ key: String, _ list: [Account]) -> PlayBox {
        let b = boxState.wrappedValue
        guard b.key != key else { return b }
        b.key = key
        b.question = store.data.nextPlayQuestion(today: today, projection: projection)
        b.series = series(projection, list)
        b.ghosts = [:]
        var total: [UUID: Double] = [:], months: [UUID: Set<Int>] = [:]
        for it in projection.items where it.isTransfer && it.date >= today {
            guard case .rule(let id) = it.source else { continue }
            total[id, default: 0] += Double(abs(it.amount)) / factor(it.date)
            months[id, default: []].insert(it.date.year * 12 + it.date.month)
        }
        b.averages = Dictionary(uniqueKeysWithValues: total.map { ($0.key, Cents($0.value / Double(max(months[$0.key]?.count ?? 1, 1)))) })
        return b
    }

    var body: some View {
        let data = store.data
        let list = accounts
        let key = "\(store.revision)|\(scenario.rawValue)"
        let b = prepared(key, list)
        let q = b.question
        let optionKey = key + "|" + (q.map { "\($0.kind)|\($0.date)" } ?? "none")
        let options: [PlayOption]? = loadedState.wrappedValue.key == optionKey ? loadedState.wrappedValue.options : nil
        let target: CGFloat = q.map { frac($0.date) } ?? 1
        let _ = (options ?? []).filter { b.ghosts[$0.id] == nil }.map { o in b.ghosts[o.id] = series(o.projection, list) }
        let ghost: PlaySeries? = hoverOption.flatMap { b.ghosts[$0] }
        // The scale fits what's been played, and the years ahead under each answer once they're worked out.
        let played = zip(b.series.ages, b.series.totals).filter { frac($0.0) <= target + 0.001 }.map(\.1).max() ?? 0
        let top = max(played, options == nil ? 0 : (b.ghosts.values.map(\.top).max() ?? 0), 1) * 1.12
        let moves = transfers
        VStack(alignment: .leading, spacing: 12) {
            legend(list)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 8).fill(Palette.side)
                    if let g = ghost {
                        Canvas { ctx, size in river(&ctx, size, g, top) }
                            .opacity(0.38)
                            .mask(alignment: .trailing) { Rectangle().frame(width: max(0, w * (1 - target))) }
                    }
                    Canvas { ctx, size in river(&ctx, size, b.series, top) }
                        .mask(alignment: .leading) { Rectangle().frame(width: max(0, w * reveal)) }
                    if q != nil, ghost == nil, w * (1 - target) > 190 {
                        Text("The years ahead depend on your answer").font(Typo.secondary).foregroundStyle(Palette.faint)
                            .position(x: w * (1 + target) / 2, y: h / 2)
                    }
                    Canvas { ctx, size in marks(&ctx, size, moves, list, b.series, target) }
                    if q != nil {
                        Rectangle().fill(Palette.ink).frame(width: 2, height: h).offset(x: w * reveal - 1)
                        Circle().fill(Palette.ink).frame(width: 12, height: 12).offset(x: w * reveal - 6, y: h / 2 - 6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc): hover = age(at: loc.x / max(w, 1))
                    case .ended: hover = nil
                    }
                }
                .onTapGesture { loc in
                    let a = age(at: loc.x / max(w, 1))
                    if frac(a) <= target { pick(Int(a)) }
                }
            }
            .frame(height: 250)
            axis
            if let q {
                questionCard(q, options, data)
            } else {
                doneCard(b.series, moves, data)
            }
            transferList(moves, list, b.averages, data)
            lumpRow(list, data)
        }
        .onAppear { play(to: target) }
        .onChange(of: target) { _, new in play(to: new) }
        .task(id: optionKey) {
            guard let q else { return }
            let data = store.data, day = today, p = projection, s = scenario
            let result = await Task.detached(priority: .userInitiated) { data.playOptions(q, today: day, projection: p, scenario: s) }.value
            guard !Task.isCancelled else { return }
            loadedState.wrappedValue = (optionKey, result)
        }
    }

    /// Runs the river forward to a point; back to an earlier one at once.
    func play(to target: CGFloat) {
        let ahead = target - reveal
        guard ahead > 0.002 else { reveal = target; return }
        withAnimation(.linear(duration: min(1.8, max(0.35, Double(ahead) * 3.2)))) { reveal = target }
    }

    func legend(_ list: [Account]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(PlayColor.at(i)).frame(width: 10, height: 10)
                    Text(a.name).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
                }
            }
        }
    }

    var axis: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                ForEach(Array(stride(from: (Int(ageMin.rounded(.up)) + 4) / 5 * 5, through: lastAge, by: 5)).filter { frac(Double($0)) * w > 30 }, id: \.self) { a in
                    Text("\(a)").font(Typo.micro).foregroundStyle(Palette.faint).monospacedDigit().fixedSize()
                        .position(x: frac(Double(a)) * w, y: 6)
                }
                Text("now").font(Typo.micro).foregroundStyle(Palette.faint).fixedSize().position(x: 10, y: 6)
            }
        }
        .frame(height: 14)
    }

    // MARK: Drawing

    func river(_ ctx: inout GraphicsContext, _ size: CGSize, _ s: PlaySeries, _ top: Double) {
        guard !s.ages.isEmpty else { return }
        let w = size.width, h = size.height, room = h - 30
        let xs = s.ages.map { frac($0) * w }
        var base = [Double](repeating: 0, count: s.ages.count)
        for (k, values) in s.values.enumerated() {
            var path = Path()
            let hi = zip(base, values).map(+)
            path.move(to: CGPoint(x: xs[0], y: h - CGFloat(hi[0] / top) * room))
            for i in hi.indices { path.addLine(to: CGPoint(x: xs[i], y: h - CGFloat(hi[i] / top) * room)) }
            for i in base.indices.reversed() { path.addLine(to: CGPoint(x: xs[i], y: h - CGFloat(base[i] / top) * room)) }
            path.closeSubpath()
            ctx.fill(path, with: .color(PlayColor.at(k).opacity(0.85)))
            base = hi
        }
        // Where the everyday account is below zero with nothing left to top it up.
        var i = 0
        while i < s.short.count {
            guard s.short[i] else { i += 1; continue }
            var j = i
            while j < s.short.count && s.short[j] { j += 1 }
            let x0 = xs[i], x1 = j < xs.count ? xs[j] : w
            ctx.fill(Path(CGRect(x: x0, y: 0, width: max(x1 - x0, 2), height: h)), with: .color(Palette.warn.opacity(0.22)))
            i = j
        }
    }

    /// What's drawn over the river: where each transfer starts, and the age under the pointer.
    func marks(_ ctx: inout GraphicsContext, _ size: CGSize, _ moves: [RecurringRule], _ list: [Account], _ s: PlaySeries, _ target: CGFloat) {
        let w = size.width, h = size.height
        let index = Dictionary(list.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let everyday = list.first?.id
        let pinned = moves.filter { $0.asNeeded == true || $0.schedule.isOneTime }
        for (n, r) in pinned.prefix(12).enumerated() {
            let x = frac(max(r.schedule.placedOn, today)) * w
            guard x <= target * w + 1 else { continue }
            let other = r.accountID == everyday ? r.toAccountID : r.accountID
            let name = other.flatMap { id in list.first { $0.id == id }?.name } ?? r.name
            let label = r.accountID == everyday ? "to \(name)" : r.toAccountID == everyday ? "from \(name)" : r.name
            let text = ctx.resolve(Text(label).font(Typo.micro).foregroundColor(Palette.ink))
            let ts = text.measure(in: CGSize(width: 300, height: 30))
            let left = min(max(x - 4, 2), w - ts.width - 22)
            let rect = CGRect(x: left, y: 6 + CGFloat(n % 4) * 20, width: ts.width + 20, height: 16)
            var line = Path(); line.move(to: CGPoint(x: x, y: rect.maxY)); line.addLine(to: CGPoint(x: x, y: h))
            ctx.stroke(line, with: .color(Palette.ink.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            ctx.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(Palette.bg.opacity(0.92)))
            ctx.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(Palette.line), lineWidth: 1)
            ctx.fill(Path(ellipseIn: CGRect(x: rect.minX + 5, y: rect.midY - 3.5, width: 7, height: 7)), with: .color(PlayColor.at(other.flatMap { index[$0] } ?? 0)))
            ctx.draw(text, at: CGPoint(x: rect.minX + 15, y: rect.midY), anchor: .leading)
        }
        if let a = hover, frac(a) <= target, !s.ages.isEmpty {
            let x = frac(a) * w
            var line = Path(); line.move(to: CGPoint(x: x, y: 0)); line.addLine(to: CGPoint(x: x, y: h))
            ctx.stroke(line, with: .color(Palette.ink.opacity(0.6)), lineWidth: 1)
            let i = s.ages.indices.min { abs(s.ages[$0] - a) < abs(s.ages[$1] - a) } ?? 0
            let text = ctx.resolve(Text("Age \(Int(a)) · \(Money.compact(Cents(s.totals[i])))").font(Typo.label).foregroundColor(Palette.bg))
            let ts = text.measure(in: CGSize(width: 300, height: 30))
            let rect = CGRect(x: min(max(x + 6, 2), w - ts.width - 14), y: h - 26, width: ts.width + 12, height: 20)
            ctx.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(Palette.ink))
            ctx.draw(text, at: CGPoint(x: rect.minX + 6, y: rect.midY), anchor: .leading)
        }
    }

    // MARK: The question

    func title(_ q: PlayQuestion, _ data: AppData) -> String {
        let everyday = data.everydayAccount(plan)?.name ?? "your everyday account"
        let now = q.date <= today.adding(months: 1)
        let age = plan.age(on: q.date)
        let monthly = Money.format(q.monthly, decimals: false)
        switch q.kind {
        case .short:
            var lead = now ? "You're coming up short now." : "At \(age) you start coming up short."
            if let id = q.emptied, let a = data.account(id) { lead = "At \(age) your \(a.name) runs dry." }
            else if let name = q.endedIncome { lead = "At \(age) your income from \(name) stops." }
            return lead + (q.monthly > 0 ? " You need about \(monthly) a month." : "")
        case .extra:
            return now ? "You have about \(monthly) a month left over." : "At \(age) you have about \(monthly) a month left over."
        case .lump:
            return "At \(age), \(monthly) lands in \(everyday) at once."
        }
    }

    func questionCard(_ q: PlayQuestion, _ options: [PlayOption]?, _ data: AppData) -> some View {
        let everyday = data.everydayAccount(plan)?.name ?? "your everyday account"
        let names = q.accounts.compactMap { data.account($0) }
        // Cards in a row stay the same height: taller when an answer tells its start apart, taller again with tax.
        let short = q.kind == .short ? options ?? [] : []
        let cardHeight: CGFloat = short.contains { $0.firstHeld > 0 || $0.held > 0 } ? 112 : short.contains { $0.first > $0.monthly * 2 } ? 92 : 70
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("It stopped here because money has to move").font(Typo.label).foregroundStyle(Palette.mute)
                Text(title(q, data)).font(Typo.stat).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                Text(q.kind == .short ? "Which account should top up \(everyday) from here? The first top-up is larger: it also brings \(everyday) back up to its comfortable amount."
                     : q.kind == .extra ? "Left alone it piles up in \(everyday). Where should it go each month?" : "Where should it go? Any extra after it goes there too.")
                    .font(Typo.body).foregroundStyle(Palette.mute)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10, alignment: .top)], spacing: 10) {
                ForEach(names) { a in
                    let o = options?.first { $0.id == a.id }
                    Button { answer(q, a) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                RoundedRectangle(cornerRadius: 3).fill(PlayColor.at(accounts.firstIndex { $0.id == a.id } ?? 0)).frame(width: 12, height: 12)
                                Text(a.name).font(Typo.heroAside).foregroundStyle(Palette.ink).lineLimit(1)
                            }
                            Text(o.map { line1(q, $0) } ?? "Working out what this does…").font(Typo.body).foregroundStyle(Palette.ink)
                            Text(o.map { line2(q, $0) } ?? " ").font(Typo.secondary).foregroundStyle(Palette.mute)
                        }
                        .frame(maxWidth: .infinity, minHeight: cardHeight, alignment: .topLeading)
                        .padding(.horizontal, 13).padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 10).fill(hoverOption == a.id ? Palette.hover : Palette.bg))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hoverOption == a.id ? Palette.ink : Palette.field, lineWidth: hoverOption == a.id ? 1.5 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .onHover { inside in if inside { hoverOption = a.id } else if hoverOption == a.id { hoverOption = nil } }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Point at an answer and the chart shows the years that follow. Pick one and it plays on.")
                    .font(Typo.label).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(busy ? "Working It Out…" : "Answer the Rest for Me") { answerRest() }
                    .disabled(busy)
                    .help("Answers every question that's left by a plain rule: when you're short, the account with the most in it; extra goes to the first account offered. You can change any of them afterwards.")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.side))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.ink, lineWidth: 1.5))
    }

    func line1(_ q: PlayQuestion, _ o: PlayOption) -> String {
        switch q.kind {
        case .short:
            guard let until = o.lastsUntil else { return "Lasts the rest of your plan" }
            if q.date.days(until: until) <= 45 { return "Runs dry within weeks" }
            let a = plan.age(on: until)
            return a == plan.age(on: q.date) ? "Lasts until \(until.monthYear)" : "Lasts until you're \(a)"
        case .extra, .lump:
            guard let at = o.laterDate else { return "" }
            return "About \(Money.compact(o.later)) in it by \(plan.age(on: at))"
        }
    }

    func line2(_ q: PlayQuestion, _ o: PlayOption) -> String {
        switch q.kind {
        case .short:
            guard o.monthly > 0 || o.first > 0 else { return "Has \(Money.compact(o.holds)) then" }
            let first = Money.format(o.first, decimals: false), monthly = Money.format(o.monthly, decimals: false)
            let firstHeld = Money.format(o.firstHeld, decimals: false), held = Money.format(o.held, decimals: false)
            // The first top-up is told apart when it's the large one: it refills the everyday account as well.
            if o.monthly == 0 { return "\(first) at the start" + (o.firstHeld > 0 ? ", \(firstHeld) of it held back for tax" : "") }
            if o.first > o.monthly * 2 {
                return "\(first) to start, then about \(monthly) a month"
                    + (o.firstHeld > 0 || o.held > 0 ? ". Tax held back: \(firstHeld), then \(held) a month" : "")
            }
            return "About \(monthly) a month" + (o.held > 0 ? ", \(held) of it held back for tax" : "")
        case .extra, .lump:
            return "Has \(Money.compact(o.holds)) then"
        }
    }

    func answer(_ q: PlayQuestion, _ a: Account) {
        let day = today, age = plan.age(on: q.date)
        let what = q.kind == .short ? "what tops up your everyday account from \(age)" : q.kind == .extra ? "where extra goes from \(age)"
            : "where \(Money.format(q.monthly, decimals: false)) goes at \(age)"
        hoverOption = nil
        store.tryRetirement(what) { $0.answerPlay(q, with: a, today: day); return [] }
    }

    func answerRest() {
        let data = store.data, day = today
        busy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> AppData in
                var copy = data
                copy.answerRestOfPlay(today: day)
                return copy
            }.value
            busy = false
            store.tryRetirement("the rest of your transfers") { $0.rules = result.rules; return [] }
        }
    }

    func doneCard(_ s: PlaySeries, _ moves: [RecurringRule], _ data: AppData) -> some View {
        let dry = s.short.firstIndex(of: true).map { Int(s.ages[$0]) }
        let fixed = moves.filter { data.isAppMadeTransfer($0) && $0.asNeeded != true && !$0.schedule.isOneTime }.count
        let text: String
        if let dry { text = "From \(dry) there's nothing left to take from: every account is empty. Change an earlier answer, or what you spend, to make it last." }
        else if fixed > 0 { text = "Your plan plays through to \(lastAge) on the \(moves.count) transfers below, \(fixed) of them fixed amounts the app worked out earlier. Start Over to play it through and choose them yourself, a question at a time." }
        else { text = "Your plan plays through to \(lastAge) with nothing left to decide. Press Change on a transfer to answer it differently; it replays from there." }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: dry == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(dry == nil ? Palette.acc : Palette.warn)
            Text(text).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
    }

    // MARK: The transfers

    func when(_ r: RecurringRule) -> String {
        let start = max(r.schedule.placedOn, today), a = plan.age(on: start)
        if r.schedule.isOneTime { return "Once, \(start.monthYear) (age \(a))" }
        var b = lastAge
        if case .on(let e) = r.schedule.end { b = plan.age(on: e) }
        return (r.asNeeded == true ? "As needed, " : "Monthly, ") + (a == b ? "age \(a)" : "age \(a) to \(b)")
    }

    func amount(_ r: RecurringRule, _ averages: [UUID: Cents]) -> String {
        if r.wholeBalance == true { return averages[r.id].map { "everything in it, about \(Money.compact($0))" } ?? "everything in it" }
        if r.schedule.isOneTime, case .fixed(let c) = r.amount { return Money.format(c, decimals: false) }
        guard let a = averages[r.id], a > 0 else { return "moves nothing" }
        return "about \(Money.format(a, decimals: false)) a month"
    }

    func transferList(_ moves: [RecurringRule], _ list: [Account], _ averages: [UUID: Cents], _ data: AppData) -> some View {
        let showAll = showAllState.wrappedValue
        let shown = showAll ? moves : Array(moves.prefix(8))
        let everyday = list.first?.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(moves.isEmpty ? "No transfers yet" : moves.count == 1 ? "1 transfer" : "\(moves.count) transfers")
                    .font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Spacer()
                Text("Each answer is one scheduled transfer. You never type an amount.").font(Typo.label).foregroundStyle(Palette.faint)
            }
            .padding(.bottom, 8)
            ForEach(shown) { r in
                let other = r.accountID == everyday ? r.toAccountID : r.accountID
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(PlayColor.at(list.firstIndex { $0.id == other } ?? 0)).frame(width: 10, height: 10)
                    Text(r.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(when(r)).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(amount(r, averages)).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit().lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    if data.isAppMadeTransfer(r) {
                        Button("Change") { store.tryRetirement("an earlier answer") { $0.replay(from: r); return [] } }
                            .help("Takes this transfer away, and the ones the app made after it, and asks its question again.")
                            .frame(width: 76, alignment: .trailing)
                    } else {
                        Button("Open") { store.open(.recurring, rule: r.id) }.frame(width: 76, alignment: .trailing)
                    }
                }
                .padding(.vertical, 6)
                .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
            }
            if moves.count > 8 {
                LinkButton(title: showAll ? "Show fewer" : "Show all \(moves.count)") { showAllState.wrappedValue.toggle() }.padding(.top, 8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
    }

    // MARK: Moving a lump

    func lumpRow(_ list: [Account], _ data: AppData) -> some View {
        let from = lumpFromState.wrappedValue ?? list.dropFirst().first?.id ?? list.first?.id
        let to = lumpToState.wrappedValue ?? list.first { $0.id != from }?.id
        let whole = lumpWholeState.wrappedValue
        let day = lumpDayState.wrappedValue ?? max(today.adding(days: 1), pickedAge.map { plan.birthday($0) } ?? today.adding(months: 1))
        return VStack(alignment: .leading, spacing: 10) {
            if !lumpOpenState.wrappedValue {
                LinkButton(title: "Move a lump sum, or everything in an account, yourself…") { lumpOpenState.wrappedValue = true }
            } else {
                Text("Move money yourself, once").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                HStack(spacing: 10) {
                    Picker("Amount", selection: lumpWholeState.projectedValue) {
                        Text("An amount").tag(false)
                        Text("Everything in it").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    if !whole {
                        AmountBox(title: "Amount", cents: lumpAmountState.wrappedValue) { lumpAmountState.wrappedValue = $0 }.frame(width: 110)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Text("from").font(Typo.secondary).foregroundStyle(Palette.mute)
                    Picker("From", selection: Binding(get: { from }, set: { lumpFromState.wrappedValue = $0 })) {
                        ForEach(list) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .menuField(width: 160)
                    Text("to").font(Typo.secondary).foregroundStyle(Palette.mute)
                    Picker("To", selection: Binding(get: { to }, set: { lumpToState.wrappedValue = $0 })) {
                        ForEach(list.filter { $0.id != from }) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .menuField(width: 160)
                    Text("on").font(Typo.secondary).foregroundStyle(Palette.mute)
                    DayPicker(title: "On", day: Binding(get: { day }, set: { lumpDayState.wrappedValue = max($0, today) }))
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Button("Cancel") { lumpOpenState.wrappedValue = false }
                    Button("Move It") {
                        guard let a = from.flatMap({ data.account($0) }), let b = to.flatMap({ data.account($0) }), a.id != b.id else { return }
                        let rule = data.lumpTransfer(from: a, to: b, on: day, amount: whole ? nil : lumpAmountState.wrappedValue, today: today)
                        store.tryRetirement("a move of \(whole ? "everything" : Money.format(lumpAmountState.wrappedValue, decimals: false)) from \(a.name) to \(b.name)") { $0.rules.append(rule); return [] }
                        lumpOpenState.wrappedValue = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(from == nil || to == nil || from == to || (!whole && lumpAmountState.wrappedValue <= 0))
                    Text(whole ? "Whatever is in the account on that day moves across, so two accounts become one. No tax is held back between RRSPs, RRIFs, LIFs and FHSAs. Out of one of them to anywhere else, it is."
                     : "The amount is in today's dollars. Any question after that date is worked out again with it in place.")
                        .font(Typo.label).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
