import SwiftUI
import FinanceCore

// Parts of the Retirement screen for one forecast: the side panel for an age you pick, the notices at the top, and
// the sheet for expenses and income with no end date.

/// Beside the chart and timeline: every account at an age, that year's money, and the rules in brief.
struct PlanRail: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    var forecast: RetirementForecast
    var projection: Projection
    var age: Int
    var pick: (Int) -> Void

    var body: some View {
        let data = store.data
        let today = store.today
        let now = plan.age(on: today)
        let day = max(plan.birthday(age), today)
        let f = pow(1 + plan.inflation, max(0, Double(today.days(until: day)) / 365.25))
        let accounts = data.accounts.filter { [.chequing, .savings, .investment].contains($0.kind) }
        let values: [(Account, Cents)] = accounts.map { a in (a, Cents((Double(projection.balance(a.id, on: day) ?? 0) / f).rounded())) }
        // Your home, other assets and debts: the ones worth or owing something today or at this age.
        let other: [(Account, Cents)] = data.accounts.filter { $0.kind.isAsset || $0.kind.isDebt }
            .map { a in (a, Cents((Double(projection.balance(a.id, on: day) ?? 0) / f).rounded())) }
            .filter { a, v in v != 0 || (projection.balance(a.id, on: today) ?? 0) != 0 }
        let most = max(values.map(\.1).max() ?? 1, 1)
        let year = forecast.years.first { $0.age == age }
        let moves = plan.moves
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(age == now ? "Now, at \(age)" : "At \(age)").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                    Spacer()
                    Stepper("Age", value: Binding(get: { age }, set: pick), in: now...max(plan.lifeExpectancy, now)).labelsHidden()
                }
                Text(day.monthYear + ", in today's dollars").font(Typo.micro).foregroundStyle(Palette.mute)
                ForEach(values, id: \.0.id) { a, v in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(a.name).font(Typo.secondary).foregroundStyle(Palette.ink).lineLimit(1)
                            Spacer()
                            Text(Money.format(v, decimals: false)).font(Typo.secondary).monospacedDigit()
                                .foregroundStyle(v < 0 ? Palette.warn : Palette.ink)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Palette.hover)
                                Capsule().fill(Palette.acc).frame(width: max(0, geo.size.width * CGFloat(max(v, 0)) / CGFloat(most)))
                            }
                        }
                        .frame(height: 5)
                    }
                }
            }
            if !other.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Your home and what you owe").font(Typo.bodySemibold).foregroundStyle(Palette.ink).padding(.bottom, 6)
                    ForEach(other, id: \.0.id) { a, v in
                        text(a.name, a.kind.isDebt ? (v >= 0 ? "Paid off" : Money.format(-v, decimals: false)) : Money.format(v, decimals: false))
                    }
                    line("Net worth", values.map(\.1).reduce(0, +) + other.map(\.1).reduce(0, +), strong: true)
                }
            }
            if let y = year {
                VStack(alignment: .leading, spacing: 0) {
                    Text("The year you're \(age)").font(Typo.bodySemibold).foregroundStyle(Palette.ink).padding(.bottom, 6)
                    line("Coming in", y.work + y.cpp + y.oas + y.pensions + y.supplements)
                    line("Going out", y.spending)
                    line("Tax", y.tax)
                    if y.savings > 0 { line("Taken from other accounts", y.savings) }
                    if y.putAway > 0 { line("Put away", y.putAway) }
                    line("All your money", y.money, strong: true)
                }
            }
            if moves?.scheduled != true {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Money rules").font(Typo.bodySemibold).foregroundStyle(Palette.ink).padding(.bottom, 6)
                    text("Keep in \(data.everydayAccount(plan)?.name ?? "chequing")", Money.format(moves?.cushion ?? 0, decimals: false))
                    text("Extra goes to", data.extraAccount(plan)?.name ?? "nowhere: it stays")
                    text("When short, take from", data.moveSources(plan).map(\.name).joined(separator: ", then "))
                    Text("From today. Change them under Money rules, below.").font(Typo.micro).foregroundStyle(Palette.mute).padding(.top, 6)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
    }

    func line(_ label: String, _ value: Cents, strong: Bool = false) -> some View {
        text(label, Money.format(value, decimals: false), strong: strong)
    }

    func text(_ label: String, _ value: String, strong: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(Typo.secondary).foregroundStyle(Palette.mute)
                Spacer(minLength: 8)
                Text(value).font(strong ? Typo.bodySemibold : Typo.secondary).monospacedDigit().foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 5)
            Hairline()
        }
    }
}

/// Once, after a plan became one forecast: what was changed on your items.
struct OneForecastNotice: View {
    @Environment(Store.self) private var store
    var notes: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(Palette.acc)
            VStack(alignment: .leading, spacing: 6) {
                Text(store.data.movesAreScheduled ? "What changed in your plan" : "Your plan is one forecast now").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Text(store.data.movesAreScheduled ? "Every scheduled item runs by its own dates, and nothing is moved for you." : "Nothing is replaced when you stop working any more. Every scheduled item runs by its own dates, and the money rules apply from today. To keep the forecast close to what it was, these were changed:")
                    .font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                ForEach(notes, id: \.self) { n in
                    Text("• " + n).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                }
                Button("OK") {
                    var d = store.data
                    d.retirement?.oneForecastNotes = nil
                    store.data = d
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
    }
}

extension RecurringRule {
    /// About what it comes to a month now.
    func monthlyNow(today: Day) -> Cents {
        amount.amount(on: today) * Cents(schedule.recurrence.perYear ?? 12) / 12
    }
}

/// Expenses with no end date run for life, and so does income with none and no job behind it. Says so, and opens
/// the sheet to settle each one.
struct NoEndNotice: View {
    @Environment(Store.self) private var store
    var rules: [RecurringRule]
    var plan: RetirementPlan
    var income = false
    var review: () -> Void

    var body: some View {
        let total = rules.reduce(0) { $0 + $1.monthlyNow(today: store.today) }
        let one = rules.count == 1
        let what = income ? "\(rules.count) income item\(one ? " has" : "s have") no end date, so \(one ? "it's" : "they're") paid"
            : "\(rules.count) expense\(one ? " has" : "s have") no end date, so \(one ? "it runs" : "they run")"
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Palette.warn)
            Text("\(what) for life in this forecast: about \(Money.format(total, decimals: false)) a month until \(plan.lifeExpectancy).")
                .font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Review Them", action: review)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
    }
}

/// One decision for each expense with no end date, or each income item with none. Each answer is saved on the
/// recurring item itself.
struct NoEndSheet: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    var income = false
    var close: () -> Void

    var body: some View {
        let data = store.data
        let today = store.today
        let live = data.resolvedRetirement ?? plan
        let rules = (income ? data.openEndedIncome(live, today: today) : data.openEndedExpenses(live))
            .sorted { $0.monthlyNow(today: today) > $1.monthlyNow(today: today) }
        let years = max(0, live.lifeExpectancy + 1 - live.age(on: today))
        let noun = income ? "income item" : "expense"
        // The last day of work: the day your last job ends, or the day before your birthday at the age you stop.
        let lastDay = data.jobsEnd(today: today)?.adding(days: -1) ?? live.lastDay(before: live.retireAge)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(rules.isEmpty ? "Every \(noun) has an answer" : "\(rules.count) \(noun)\(rules.count == 1 ? " has" : "s have") no end date")
                    .font(Typo.heroAside).foregroundStyle(Palette.ink)
                Text(income
                     ? "Only a job on the Pay screen stops by itself when you stop working, so each of these is paid until \(live.lifeExpectancy) unless you say otherwise. Ends are dates; your age is shown beside them."
                     : "Nothing is replaced when your jobs end, so each of these runs until \(live.lifeExpectancy) unless you say otherwise. Ends are dates; your age is shown beside them.")
                    .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rules) { r in
                        let monthly = r.monthlyNow(today: today)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(r.name).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                                Spacer()
                                Text("\(Money.format(monthly, decimals: false)) a month · \(Money.compact(monthly * 12 * Cents(years))) to \(live.lifeExpectancy)")
                                    .font(Typo.secondary).monospacedDigit().foregroundStyle(Palette.mute)
                            }
                            HStack(spacing: 8) {
                                Button("For Life") { change(r, "how long \(r.name) lasts") { d, i in d.rules[i].runsForLife = true } }
                                if income, lastDay >= today {
                                    Button("Until I Stop Working") {
                                        change(r, "when \(r.name) ends") { d, i in d.rules[i].schedule.end = .on(lastDay) }
                                    }
                                }
                                if !income, live.homeSale != nil {
                                    Button("Until the Home Is Sold") {
                                        change(r, "when \(r.name) ends") { d, _ in d.retirement?.homeSale?.stops.append(r.id) }
                                    }
                                }
                                Text("or ends on").font(Typo.secondary).foregroundStyle(Palette.mute)
                                DayPicker(title: "Ends on", day: Binding(
                                    get: { income && lastDay >= today ? lastDay : data.jobsEnd(today: today)?.adding(days: -1) ?? today.adding(months: 120) },
                                    set: { day in change(r, "when \(r.name) ends") { d, i in d.rules[i].schedule.end = .on(day) } }))
                                Spacer(minLength: 0)
                            }
                        }
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        Hairline()
                    }
                }
            }
            HStack {
                Text("Each choice is a change you're trying: keep it or put it back from the bar at the bottom of the screen.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 640, height: 520)
        .background(Palette.bg)
    }

    func change(_ r: RecurringRule, _ what: String, _ edit: @escaping (inout AppData, Int) -> Void) {
        store.tryRetirement(what) { d in
            guard let i = d.rules.firstIndex(where: { $0.id == r.id }) else { return [] }
            edit(&d, i)
            return []
        }
    }
}

/// Where the forecast needs a transfer you haven't scheduled, each with one drafted for you; and what counts as cash
/// piling up.
struct GapsNotice: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    var gaps: [PlanGap]

    var body: some View {
        let data = store.data
        let everyday = data.everydayAccount(plan)?.name ?? "your everyday account"
        VStack(alignment: .leading, spacing: 10) {
            if !gaps.isEmpty {
                Text("\(gaps.count) stretch\(gaps.count == 1 ? " needs" : "es need") a transfer you haven't scheduled")
                    .font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                ForEach(gaps) { g in
                    let choices = data.gapAccounts(g, plan: plan)
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: g.kind == .short ? "exclamationmark.circle.fill" : "arrow.up.circle.fill")
                            .foregroundStyle(g.kind == .short ? Palette.warn : Palette.acc)
                        Text(text(g)).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Menu(g.kind == .short ? "Draft a Transfer From" : "Draft a Transfer To") {
                            ForEach(choices) { a in
                                Button(a.name) {
                                    let rule = data.draftTransfer(for: g, other: a, today: store.today)
                                    store.tryRetirement("a transfer, \(rule.name),") { $0.rules.append(rule); return [] }
                                }
                            }
                        }
                        .fixedSize().disabled(choices.isEmpty)
                    }
                }
                Text("These are accounts other than \(everyday), usually emptied by a fixed transfer of your own. A drafted transfer covers those months; change it on Scheduled.")
                    .font(Typo.label).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Text("Keep about").font(Typo.secondary).foregroundStyle(Palette.mute)
                AmountBox(title: "Comfortable amount", cents: plan.moves?.cushion ?? 0) { v in
                    store.tryRetirement("the comfortable amount") { $0.retirement?.moves?.cushion = v; return [] }
                }
                .frame(width: 110)
                Text("in \(everyday). Transfers top it up to this comfortable amount, and anything above it is extra.").font(Typo.secondary).foregroundStyle(Palette.mute)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
    }

    func text(_ g: PlanGap) -> String {
        let when = "from \(g.from.monthYear) to \(g.to.monthYear)"
        let monthly = Money.format(g.monthly, decimals: false)
        switch g.kind {
        case .short:
            return "\(g.name) goes short \(when), by \(Money.compact(g.most)) at its lowest. About \(monthly) a month covers it."
        case .piling:
            return "Cash piles up in \(g.name) \(when), to \(Money.compact(g.most)) more than you keep there. About \(monthly) a month could go elsewhere."
        }
    }
}
