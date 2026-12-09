import SwiftUI
import FinanceCore

// MARK: - What repeats

/// Step 3: the pay and bills found repeating in the statements. Ticked ones are scheduled.
struct SetupRegular: View {
    var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SetupHeading(eyebrow: "Step 2 of 3", title: "These look regular. Keep the ones that are.",
                         lead: "Financy found them repeating in your statements. Ticked ones go on your calendar, so the forecast knows they're coming.")
            if model.finding {
                SetupWorking()
            } else if !model.found.isEmpty {
                let several = model.accountCount > 1
                VStack(spacing: 0) {
                    ForEach(model.found) { item in
                        SetupRegularRow(item: item, on: model.isOn(item),
                                        account: several ? model.accountName(item.accountID) : nil) { model.toggle(item) }
                        Hairline()
                    }
                }
                Text("\(model.kept.count) of \(model.found.count) will be scheduled\(model.alreadyScheduled > 0 ? ", besides the \(model.alreadyScheduled) scheduled already" : ""). Anything missing can be added later on Scheduled.")
                    .font(SetupType.small).foregroundStyle(Palette.mute)
            } else if model.alreadyScheduled > 0 {
                box("Nothing more to tick",
                    "\(plural(model.alreadyScheduled, "regular item is", "regular items are")) scheduled already, and nothing else repeats in your statements. Change or remove any of them later on Scheduled.")
            } else if model.hasTransactions {
                box("Nothing repeats yet",
                    "Financy looks for the same payee at a steady rhythm, at least twice. With a few more months of statements it finds more: go back and drop them in, or add your pay and bills yourself later on Scheduled.")
            } else {
                box("Nothing to find yet",
                    "Regular pay and bills are read from your statements. Go back and drop one in, or carry on and add them yourself later on Scheduled.")
            }
        }
    }

    func box(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(SetupType.heading)
            Text(text).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.side))
    }
}

/// Shown for the moment it takes to look through the statements.
struct SetupWorking: View {
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Reading your statements…").foregroundStyle(Palette.mute)
        }
        .padding(.vertical, 12)
    }
}

struct SetupRegularRow: View {
    var item: RegularItem
    var on: Bool
    /// The account it's in, when there's more than one to tell apart.
    var account: String?
    var toggle: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { on }, set: { _ in toggle() })) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(SetupType.bodySemibold).foregroundStyle(on ? Palette.ink : Palette.mute).lineLimit(1)
                    Text(detail).font(SetupType.detail).foregroundStyle(Palette.mute).lineLimit(1)
                }
                Spacer(minLength: 12)
                Text(amount).font(SetupType.bodySemibold).monospacedDigit()
                    .foregroundStyle(!on ? Palette.mute : item.direction == .income ? Palette.acc : Palette.ink)
            }
            .padding(.leading, 6)
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
    }

    var detail: String {
        var seen = "seen \(item.timesSeen) times"
        if item.varies { seen += ", amount varies" }
        return ([Self.when(item.schedule.recurrence), seen] + (account.map { [$0] } ?? [])).joined(separator: " · ")
    }

    var amount: String {
        if item.varies { return "about \(Money.format(item.amount, decimals: false))" }
        return (item.direction == .income ? "+" : "") + Money.format(item.amount)
    }

    /// "Every second Friday", "15th of the month".
    static func when(_ recurrence: Recurrence) -> String {
        switch recurrence {
        case .weekly(let weeks, let anchor):
            let weekday = anchor.date.formatted(.dateTime.weekday(.wide))
            return weeks == 1 ? "Every \(weekday)" : weeks == 2 ? "Every second \(weekday)" : "Every \(weeks) weeks on \(weekday)"
        case .monthly(.day(let d)): return "\(Ordinal.of(d)) of the month"
        case .monthly(.last): return "Last day of the month"
        case .monthly(.lastBusinessDay): return "Last business day of the month"
        case .twiceMonthly(let a, let b): return "The \(a.label) and \(b.label) of the month"
        case .yearly(let month, let day): return "Once a year, \(Day.monthNames[month - 1]) \(day.label)"
        default: return recurrence.label
        }
    }
}

// MARK: - Your forecast

/// Step 4: the next six weeks of the everyday account, and the day it's lowest.
struct SetupForecast: View {
    var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if model.demo {
                SetupHeading(title: "The demo household is ready.",
                             lead: "Every figure in it is made up. It opens as a profile of its own, so nothing you do there touches your own money. When you want to start for real, choose your own profile from the Profile menu, and this setup will be waiting.")
            } else if model.accountCount == 0 {
                SetupHeading(eyebrow: "Step 3 of 3", title: "You're in. The forecast starts with your first statement.",
                             lead: "Drop a statement on the Financy window any time, or use Import in the sidebar. Your accounts and balances fill in from it.")
            } else if model.finding, model.forecast == nil {
                SetupHeading(eyebrow: "Step 3 of 3", title: "You're set. Here are your next six weeks.")
                SetupWorking()
            } else if let forecast = model.forecast {
                SetupHeading(eyebrow: "Step 3 of 3", title: "You're set. Here are your next six weeks.")
                if model.needsReview {
                    SetupNote(tone: .warn, systemImage: "exclamationmark.triangle") {
                        Text("\(plural(model.unseen.count, "regular item was", "regular items were")) found that you haven't looked at yet. This forecast counts the ones that look sure. Check what repeats before opening Financy, so nothing is scheduled that you haven't seen.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                card(forecast)
                ForEach(model.cards) { SetupCardQuestion(model: model, card: $0) }
                // Cards made outside this setup (by an assistant) aren't asked about here.
                let unasked = forecast.unpaidCards.filter { name in !model.cards.contains { $0.name == name } }
                if !unasked.isEmpty { unpaid(unasked) }
                holidays
            } else {
                SetupHeading(eyebrow: "Step 3 of 3", title: "You're set.",
                             lead: "There's no bank account here yet, so there's no day-by-day forecast to show. Add a chequing statement any time: drop it on the Financy window, or use Import in the sidebar.")
            }
            if !model.demo { sharper }
        }
    }

    func card(_ forecast: FirstForecast) -> some View {
        let today = forecast.days.first?.day
        let lowToday = forecast.tightest.day == today
        let low = forecast.tightest.balance
        let name = forecast.account.name
        let (icon, tint, title, text): (String, Color, String, String) = {
            if forecast.isFlat {
                return ("info.circle", Palette.mute, "Nothing is scheduled on \(name) yet",
                        "It holds at \(Money.format(low)). Go back a step to tick what repeats, or add your pay and bills later on Scheduled.")
            }
            if lowToday {
                return ("checkmark.circle", Palette.acc, "Lowest balance: today",
                        "\(name) is at its lowest today, \(Money.format(low)), and stays above that for the next six weeks.")
            }
            var text = low < 0 ? "\(name) is \(Money.format(-low)) below zero" : "\(name) is at \(Money.format(low))"
            if let relief = forecast.relief {
                text += forecast.tightest.day.days(until: relief) == 1 ? ", the day before money comes in." : ", before money comes in on \(relief.spelledOut)."
            } else {
                text += "."
            }
            // Said as a fact; only a balance below zero is marked as a warning.
            return low < 0 ? ("exclamationmark.triangle", Palette.warn, "Lowest balance: \(forecast.tightest.day.spelledOut)", text)
                           : ("calendar", Palette.acc, "Lowest balance: \(forecast.tightest.day.spelledOut)", text)
        }()
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(SetupType.card).fixedSize(horizontal: false, vertical: true)
                    Text(text).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                }
            }
            SetupForecastChart(days: forecast.days, low: forecast.tightest, markLow: !forecast.isFlat && !lowToday)
                .frame(height: 132)
                .accessibilityElement()
                .accessibilityLabel("\(name) over the next six weeks, lowest on \(forecast.tightest.day.spelledOut)")
            HStack(alignment: .top, spacing: 16) {
                if let pay = forecast.nextPay {
                    stat("Next pay", Money.format(pay.amount), pay.date.spelledOut)
                } else {
                    stat("Next pay", "None scheduled", "Add your pay later on Scheduled")
                }
                stat(forecast.nextPay == nil ? "Going out in six weeks" : "Bills before then", Money.format(forecast.goingOut),
                     forecast.goingOutNames.isEmpty ? "Nothing scheduled" : forecast.goingOutNames.joined(separator: ", "))
                stat("In \(name) today", Money.format(forecast.current), startNote(forecast), warn: startMissing(forecast.account))
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.side))
    }

    func stat(_ label: String, _ value: String, _ note: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(SetupType.detail).foregroundStyle(Palette.mute).lineLimit(1)
            Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            Text(note).font(SetupType.detail).foregroundStyle(warn ? Palette.warn : Palette.mute).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The file gave no balance and none was typed, so the forecast starts from nothing.
    func startMissing(_ account: Account) -> Bool {
        guard let made = model.accounts.first(where: { $0.id == account.id }) else { return false }
        return !made.hasBalance && !made.files.isEmpty && !model.balanceWasTyped(made)
    }

    /// Where today's figure comes from: the balance it starts at, and whether anything has been added since.
    func startNote(_ forecast: FirstForecast) -> String {
        let account = forecast.account
        let made = model.accounts.first { $0.id == account.id }
        if startMissing(account) { return "The file has no balance: go back to Your accounts and type it in" }
        if let made, made.files.isEmpty || model.balanceWasTyped(made) { return "As you typed it in" }
        let dated = "\(Day.monthNames[account.balanceDate.month - 1]) \(account.balanceDate.day)"
        // One that wasn't made here was there already. A statement an assistant read may have given its balance,
        // or it may be the account a new profile starts with, put to use: where the figure came from isn't known.
        guard made != nil else { return forecast.movedSince ? "Its balance of \(dated), and what's come since" : "Its balance as of \(dated)" }
        return forecast.movedSince ? "Your statement's balance of \(dated), and what's come since" : "As of your last statement, \(dated)"
    }

    /// Where they live decides which days are holidays, and so when pay and payments move. It isn't asked: it
    /// starts from the Mac's time zone, and is said here, where a change shows in the forecast above.
    var holidays: some View {
        HStack(spacing: 6) {
            Text("Holidays and pay dates follow \(model.province.nameInASentence).").foregroundStyle(Palette.mute)
            Menu {
                ForEach(Province.allCases) { province in
                    Button(province.name) { model.province = province }
                }
            } label: {
                Text("Change").font(SetupType.bodySemibold).foregroundStyle(Palette.acc)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Change the province, now \(model.province.name)")
        }
        .font(SetupType.small)
    }

    func unpaid(_ cards: [String]) -> some View {
        let names = cards.count > 2 ? "\(cards.count) cards" : cards.joined(separator: " and ")
        let one = cards.count == 1
        return SetupNote(tone: .plain) {
            Text("\(names) \(one ? "owes" : "owe") money, and Financy doesn't know yet how you pay \(one ? "it" : "them"), so card payments aren't in this forecast. Once you're in, say how under the card in Settings.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var sharper: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Want it sharper?").font(.system(size: 14, weight: .bold))
                Text("Pay statements, utility bills, a mortgage and more can be added any time. An AI assistant can read the PDFs for you.")
                    .foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SetupButton(title: "See what you can add") { model.step = .sharper }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// How a card is paid, with the likely answer picked, so its payments are in the forecast from the start.
struct SetupCardQuestion: View {
    var model: SetupModel
    var card: SetupDraft.Made

    var body: some View {
        let payment = card.payment ?? .leftOut
        let payers = model.payers
        let from = payers.first { $0.id == card.paidFrom }
        VStack(alignment: .leading, spacing: 8) {
            Text("How do you pay \(card.name)?").font(SetupType.heading).padding(.bottom, 4)
            if case .inFull(let day) = payment {
                SetupRadio(title: "In full each month", selected: true) {}
                    .overlay(alignment: .trailing) { dayMenu(day).padding(.trailing, 12) }
            } else {
                SetupRadio(title: "In full each month", selected: false) { model.pay(card, .inFull(day: model.likelyDay(card)), from: card.paidFrom) }
            }
            SetupRadio(title: "Each purchase, a few days after", selected: payment == .asYouGo) { model.pay(card, .asYouGo, from: card.paidFrom) }
            SetupRadio(title: "Another way, or not sure yet", selected: payment == .leftOut) { model.pay(card, .leftOut, from: card.paidFrom) }
            if payment == .leftOut {
                Text("Its payments are left out of this forecast. Set them on the card in Settings when you know.")
                    .font(SetupType.small).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true)
            } else if payers.count > 1 {
                HStack(spacing: 8) {
                    Text("Paid from").foregroundStyle(Palette.mute)
                    Menu {
                        ForEach(payers) { account in Button(account.name) { model.pay(card, payment, from: account.id) } }
                    } label: { menuLabel(from?.name ?? "Choose an account") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Paid from \(from?.name ?? "no account")")
                }
                .padding(.top, 2)
            } else if let from {
                Text("Paid from \(from.name).").font(SetupType.small).foregroundStyle(Palette.mute)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.side))
        .accessibilityElement(children: .contain)
    }

    func dayMenu(_ day: Int) -> some View {
        Menu {
            ForEach(1...31, id: \.self) { d in Button("On the \(Ordinal.of(d))") { model.pay(card, .inFull(day: d), from: card.paidFrom) } }
        } label: { menuLabel("On the \(Ordinal.of(day))") }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("The day of the month you pay it")
        .accessibilityLabel("Paid on the \(Ordinal.of(day)) of the month")
    }

    func menuLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        }
        .font(SetupType.small).foregroundStyle(Palette.ink)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(Palette.soft))
        .contentShape(Capsule())
    }
}

/// One answer of a few, as a row with a round mark.
struct SetupRadio: View {
    var title: String
    var selected: Bool
    var action: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().strokeBorder(selected ? Palette.acc : Palette.field, lineWidth: 1.5)
                    if selected { Circle().fill(Palette.acc).padding(4) }
                }
                .frame(width: 16, height: 16)
                Text(title).font(SetupType.bodySemibold).foregroundStyle(selected ? Palette.ink : Palette.mute)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Palette.accSoft : hovering ? Palette.hover : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Palette.acc : Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The account's balance day by day as a line, with the lowest day marked.
struct SetupForecastChart: View {
    var days: [BalancePoint]
    var low: BalancePoint
    var markLow: Bool

    var body: some View {
        GeometryReader { g in
            let labels: CGFloat = 20, top: CGFloat = 8
            let width = g.size.width, height = max(g.size.height - labels - top, 1)
            let least = days.map(\.balance).min() ?? 0, most = days.map(\.balance).max() ?? 0
            let span = CGFloat(max(most - least, 1))
            let step = days.count > 1 ? width / CGFloat(days.count - 1) : 0
            // A flat line sits in the middle; otherwise the lowest day touches the bottom.
            let y: (Cents) -> CGFloat = { most == least ? top + height / 2 : top + height * (1 - CGFloat($0 - least) / span) }
            let lowIndex = days.firstIndex { $0.day == low.day } ?? 0
            let lowX = CGFloat(lowIndex) * step

            // Below zero is worth seeing.
            if least < 0, most > 0 {
                Path { p in p.move(to: CGPoint(x: 0, y: y(0))); p.addLine(to: CGPoint(x: width, y: y(0))) }
                    .stroke(Palette.warn.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            Path { p in p.move(to: CGPoint(x: 0, y: top + height + 4)); p.addLine(to: CGPoint(x: width, y: top + height + 4)) }
                .stroke(Palette.line, lineWidth: 1)
            Path { p in
                for (i, point) in days.enumerated() {
                    let at = CGPoint(x: CGFloat(i) * step, y: y(point.balance))
                    if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
                }
            }
            .stroke(Palette.acc, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            if markLow {
                Circle().fill(Palette.warn).frame(width: 10, height: 10).position(x: lowX, y: y(low.balance))
            }
            if let first = days.first, !markLow || lowX > 90 {
                Text(short(first.day)).font(.system(size: 11)).foregroundStyle(Palette.mute)
                    .position(x: 0, y: top + height + 14).offset(x: 18)
            }
            if markLow {
                Text(short(low.day)).font(.system(size: 11)).foregroundStyle(Palette.warn)
                    .position(x: min(max(lowX, 20), width - 20), y: top + height + 14)
            }
        }
    }

    func short(_ day: Day) -> String { "\(Day.monthNames[day.month - 1]) \(day.day)" }
}

// MARK: - Make it sharper

/// Optional: what else can be added, and where. Each link finishes the setup and opens that screen.
struct SetupSharper: View {
    var model: SetupModel

    struct Extra: Identifiable {
        var title: String
        var adds: String
        var tag: String
        /// What to say to an assistant, for the ones that come in as PDFs.
        var say: String? = nil
        /// Where it's set up by hand.
        var link: String? = nil
        var screen: Screen? = nil
        var id: String { title }
    }

    var extras: [Extra] {
        let alberta = model.province.rulesBuilt ? "" : " Worked out with Alberta's rules for now."
        return [
            Extra(title: "Pay statements", adds: "Exact take-home, tax, CPP and EI for every pay ahead, with raises and payroll RRSP." + alberta,
                  tag: "Through an assistant", say: "“Add these pay statements to Financy.”"),
            Extra(title: "Utility bills", adds: "Each bill broken into its lines, and the next one estimated from your usage.",
                  tag: "Through an assistant", say: "“Add this bill to Financy.”"),
            Extra(title: "Receipts", adds: "What you bought, item by item, filed under the right categories.",
                  tag: "Through an assistant", say: "“Add this receipt to Financy.”"),
            Extra(title: "Mortgage or loan", adds: "Each payment split into interest and principal, with your payoff date and what extra payments save.",
                  tag: "By hand, two minutes", link: "Add a mortgage or loan", screen: .mortgage),
            Extra(title: "Budget", adds: "File your transactions into categories, then set a monthly amount for the ones you care about.",
                  tag: "By hand", link: "Open the budget", screen: .budget),
            Extra(title: "Investments", adds: "Balances and activity for your TFSA, RRSP and other accounts, typed in or read from Wealthsimple.",
                  tag: "By hand or linked", link: "Add investments", screen: .investments),
            Extra(title: "Retirement plan", adds: "Whether your money lasts, counting every account, your pensions, CPP and OAS.",
                  tag: "By hand, five minutes", link: "Plan your retirement", screen: .retirement)
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SetupHeading(eyebrow: "Optional", title: "Make it sharper, when you like",
                         lead: "Your forecast already works. Each of these adds detail to it, and none of them is needed today. Following a link here finishes the setup and opens that screen.")
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 24)).foregroundStyle(Palette.acc).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Got PDFs? Let an AI assistant read them.").font(SetupType.heading)
                    Text("Connect Claude, or any assistant that supports MCP, and hand it your pay statements, utility bills and receipts. It can only add what you give it. Seeing your money, or changing anything else, stays off until you turn it on below.")
                        .foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    AssistantConnection().padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ConnectButton(inSetup: true)
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.field, lineWidth: 1))
            AssistantAllowances(title: AssistantTools.allowHeading, wizardDraft: true)
                .padding(20)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.field, lineWidth: 1))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(extras) { extra in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(extra.title).font(.system(size: 15, weight: .bold))
                            Spacer(minLength: 8)
                            Tag(text: extra.tag)
                        }
                        Text(extra.adds).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let say = extra.say {
                            Text("Hand it the PDFs and say: \(Text(say).fontWeight(.semibold).foregroundColor(Palette.ink))")
                                .font(SetupType.small).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10).padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.soft))
                        }
                        if let link = extra.link, let screen = extra.screen {
                            LinkButton(title: link, systemImage: "arrow.right") { model.finish(opening: screen) }
                                .disabled(model.finding || model.needsReview)
                                .padding(.top, 2)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1))
                }
            }
        }
    }
}
