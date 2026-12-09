import SwiftUI
import FinanceCore

/// The first-run setup: a rail of steps and one step at a time beside it. Shown in place of the app while a
/// profile is waiting for it (`Store.settingUp`).
struct SetupView: View {
    @Environment(Store.self) private var store
    private let modelState = State<SetupModel>(initialValue: SetupModel())
    private var model: SetupModel { modelState.wrappedValue }

    var body: some View {
        HStack(spacing: 0) {
            SetupRail(model: model)
                .frame(width: 252)
            Hairline(vertical: true)
            VStack(spacing: 0) {
                // What the app has to say is said here too: a profile that couldn't be opened, a file the inbox took in.
                AssistantAsks()
                if let message = store.message { Banner(text: message, undo: store.undoAction) { store.message = nil } }
                ScrollView {
                    Group {
                        switch model.step {
                        case .welcome: SetupWelcome(model: model)
                        case .province: SetupProvince(model: model)
                        case .accounts: SetupAccounts(model: model)
                        case .regular: SetupRegular(model: model)
                        case .forecast: SetupForecast(model: model)
                        case .sharper: SetupSharper(model: model)
                        case .assistant: SetupAssistant(model: model)
                        }
                    }
                    .frame(maxWidth: 780, alignment: .leading)
                    .padding(.horizontal, 48).padding(.top, 40).padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if model.step != .welcome { footer }
            }
            .background(Palette.bg)
        }
        .font(SetupType.body)
        .foregroundStyle(Palette.ink)
        .background(Palette.side.ignoresSafeArea())
        .tint(Palette.acc)
        .navigationTitle("Welcome to Financy")
        .onAppear { model.start(store) }
    }

    /// Back on the left, the way on at the right, in the same place on every step.
    var footer: some View {
        HStack(spacing: 12) {
            SetupButton(title: "Back") { model.back() }
            Spacer()
            switch model.step {
            case .welcome:
                EmptyView()
            case .province:
                // Sent here by the assistant's list for a look, that's where the way on leads back to.
                SetupButton(title: model.viaAssistant ? "Done" : "Continue", primary: true) { model.step = model.viaAssistant ? .assistant : .accounts }
            case .accounts:
                SetupButton(title: model.accountCount == 0 ? "Skip for now" : "Continue", primary: model.accountCount > 0) { model.step = .regular }
            case .regular:
                SetupButton(title: "Show my forecast", primary: true) { model.step = .forecast }
            case .forecast, .sharper:
                if model.needsReview, !model.finding {
                    // Something was found since the person looked at what repeats (an assistant added a statement),
                    // or they went past that step: it's seen before it's scheduled.
                    SetupButton(title: "Check what repeats", primary: true) { model.step = .regular }
                } else {
                    SetupButton(title: model.demo ? "Open the demo" : "Open Financy", primary: true) { model.finish() }
                        .disabled(model.finding)
                }
            case .assistant:
                let list = model.checklist
                if list?.hasAccounts != true {
                    SetupButton(title: "Use the wizard instead") { model.viaAssistant = false; model.step = .province }
                } else if list?.regularLooking == true {
                    // Which way on isn't known until the statements have been looked through: straight to the
                    // forecast would schedule what's found without the person having seen it.
                    SetupButton(title: "Reading your statements…", primary: true) {}.disabled(true)
                } else if list?.regularWaiting == true {
                    // What repeats is ticked by the person, not taken as found: that step comes before the forecast.
                    SetupButton(title: "Check what repeats", primary: true) { model.step = .regular }
                } else {
                    SetupButton(title: "Show my forecast", primary: true) { model.step = .forecast }
                }
            }
        }
        .padding(.horizontal, 48).padding(.vertical, 20)
        .frame(maxWidth: 780 + 96, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Shared pieces

/// The setup reads a size up from the rest of the app: it's a few sentences at a time, not a table.
enum SetupType {
    static let welcome = Font.system(size: 34, weight: .bold)
    static let title = Font.system(size: 28, weight: .bold)
    static let lead = Font.system(size: 16)
    static let card = Font.system(size: 18, weight: .bold)
    static let heading = Font.system(size: 16, weight: .bold)
    static let body = Font.system(size: 14)
    static let bodySemibold = Font.system(size: 14, weight: .semibold)
    static let small = Font.system(size: 13)
    static let label = Font.system(size: 12, weight: .semibold)
    static let detail = Font.system(size: 12)
}

/// "Step 2 of 4", the question, and a sentence under it.
struct SetupHeading: View {
    var eyebrow: String? = nil
    var title: String
    var lead: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let eyebrow { Text(eyebrow).font(SetupType.label).foregroundStyle(Palette.faint) }
            Text(title).font(SetupType.title).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let lead {
                Text(lead).foregroundStyle(Palette.mute).frame(maxWidth: 560, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SetupButton: View {
    var title: String
    var primary = false
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: primary ? .bold : .semibold))
                .foregroundStyle(primary ? Palette.onAcc : Palette.ink)
                .padding(.horizontal, primary ? 22 : 18)
                .frame(minHeight: 38)
                .background(RoundedRectangle(cornerRadius: 8).fill(primary ? Palette.acc : hovering ? Palette.hover : .clear))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(primary ? .clear : Palette.field, lineWidth: 1))
                .opacity(enabled ? (primary && hovering ? 0.9 : 1) : 0.45)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A tinted box with an icon and a few words: a note, or something that needs a look.
struct SetupNote<Content: View>: View {
    enum Tone { case accent, warn, plain }
    var tone: Tone
    var systemImage: String = "info.circle"
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage).font(.system(size: 14, weight: .medium))
                .foregroundStyle(tone == .warn ? Palette.warn : tone == .accent ? Palette.acc : Palette.mute)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 8).fill(tone == .warn ? Palette.warnSoft : tone == .accent ? Palette.accSoft : Palette.side))
    }
}

/// Day and month as they read in a sentence.
extension Day {
    /// "Thursday, January 14"
    var spelledOut: String { date.formatted(.dateTime.weekday(.wide).month(.wide).day()) }
}

func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

// MARK: - The rail

struct SetupRail: View {
    var model: SetupModel
    private let steps: [(SetupModel.Step, String, String?)] = [
        (.province, "Where you live", nil), (.accounts, "Your accounts", nil), (.regular, "What repeats", nil),
        (.forecast, "Your forecast", nil), (.sharper, "Make it sharper", "Optional")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(Palette.acc)
                    Path { p in
                        p.move(to: CGPoint(x: 7, y: 18)); p.addLine(to: CGPoint(x: 11.5, y: 13))
                        p.addLine(to: CGPoint(x: 15, y: 16)); p.addLine(to: CGPoint(x: 21, y: 9))
                    }
                    .stroke(Palette.onAcc, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
                Text("Financy").font(.system(size: 16, weight: .bold))
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(steps, id: \.0) { step, label, sub in
                    SetupRailRow(number: step.rawValue, label: label, sub: sub,
                                 current: model.step == step, done: model.step > step && model.step != .assistant && !model.demo) {
                        model.demo = false
                        model.step = step
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "lock").font(.system(size: 13)).accessibilityHidden(true)
                Text(model.step == .assistant
                     ? "Financy sends nothing anywhere. What you hand your assistant goes to its provider."
                     : "Everything stays on this Mac. No sign-up, and nothing is uploaded.").fixedSize(horizontal: false, vertical: true)
            }
            .font(SetupType.detail).foregroundStyle(Palette.mute)
        }
        .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 24)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.side)
    }
}

struct SetupRailRow: View {
    var number: Int
    var label: String
    var sub: String?
    var current: Bool
    var done: Bool
    var action: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(current ? Palette.acc : done ? Palette.accSoft : Palette.soft)
                    if done {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.acc)
                    } else {
                        Text(sub == nil ? "\(number)" : "+").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(current ? Palette.onAcc : Palette.mute)
                    }
                }
                .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(SetupType.bodySemibold).foregroundStyle(current || done ? Palette.ink : Palette.mute)
                    if let sub { Text(sub).font(SetupType.detail).foregroundStyle(Palette.mute) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 8).fill(current ? Palette.soft : hovering ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(sub.map { "\(label), \($0.lowercased())" } ?? "Step \(number): \(label)")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

// MARK: - Welcome

struct SetupWelcome: View {
    var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Your money, day by day.").font(SetupType.welcome).accessibilityAddTraits(.isHeader)
                Text("Financy turns your bank statements into a day-by-day forecast: what's coming in, what's going out, and what each account will hold. You won't type a single balance.")
                    .font(SetupType.lead).foregroundStyle(Palette.mute).frame(maxWidth: 540, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 16) {
                SetupDoor(systemImage: "tray.and.arrow.down", title: "Set up my own money",
                          text: "Drop in your statements and Financy does the rest. Four short steps, and nothing leaves this Mac.",
                          go: "Start", accent: true) {
                    model.demo = false
                    model.viaAssistant = false
                    model.step = .province
                }
                SetupDoor(systemImage: "sparkles", title: "Set up with my AI assistant",
                          text: "Hand it your statements and PDFs. It fills Financy in, and you check the result here.",
                          go: "Connect") {
                    model.demo = false
                    model.step = .assistant
                }
                SetupDoor(systemImage: "eye", title: "Look around first",
                          text: "Open a made-up household with everything filled in. Nothing to enter.",
                          go: "Open the demo") {
                    model.demo = true
                    model.viaAssistant = false
                    model.step = .forecast
                }
            }
            Text("Coming from a spreadsheet? Start with your own: the statements already hold everything the spreadsheet did.")
                .foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One of the ways in on the welcome screen. Without an action it's shown but can't be taken yet.
struct SetupDoor: View {
    var systemImage: String
    var title: String
    var text: String
    var go: String
    var accent = false
    var action: (() -> Void)?
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        let open = action != nil
        Button { action?() } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: systemImage).font(.system(size: 22, weight: .medium))
                    .foregroundStyle(accent || !open ? Palette.acc : Palette.mute).frame(height: 28)
                    .accessibilityHidden(true)
                Text(title).font(SetupType.card).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                Text(text).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(go).font(open ? SetupType.bodySemibold : SetupType.small)
                    .foregroundStyle(!open ? Palette.faint : accent ? Palette.acc : Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .padding(22)
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(accent ? Palette.accSoft : hovering && open ? Palette.hover : Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(accent ? Palette.acc : Palette.field, lineWidth: accent && hovering ? 2 : 1))
            .opacity(open ? 1 : 0.7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!open)
        .onHover { hovering = $0 }
    }
}

// MARK: - Where you live

struct SetupProvince: View {
    var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SetupHeading(eyebrow: "Step 1 of 4", title: "Where do you live?",
                         lead: "It decides which days are holidays, and so when your pay and payments move. "
                            + (model.guessed ? "We guessed from your Mac's time zone; change it if we're wrong." : "Pick yours."))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(Province.allCases) { province in
                    SetupChoice(title: province.name, selected: model.province == province) { model.province = province }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Province or territory")
            SetupNote(tone: model.province.rulesBuilt ? .accent : .warn) {
                Text(note).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var note: String {
        switch model.province {
        case .alberta:
            "Holidays, pay and tax all follow Alberta."
        case .quebec:
            "Holidays and pay dates follow Quebec. Pay and tax are worked out with Alberta's rules for now: Quebec's own return, QPP and QPIP aren't built yet, and Financy says so wherever it matters."
        default:
            "Holidays and pay dates follow \(model.province.nameInASentence). Pay and tax are worked out with Alberta's rules for now, and Financy says so wherever it matters."
        }
    }
}

/// One of a set of choices, as a button that stays pressed.
struct SetupChoice: View {
    var title: String
    var selected: Bool
    var action: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        Button(action: action) {
            Text(title).font(SetupType.bodySemibold).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.85)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Palette.accSoft : hovering ? Palette.hover : .clear))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Palette.acc : Palette.field, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
