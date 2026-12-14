import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore

/// Step 2: statements are dropped in and become accounts. Each can be renamed, have its kind corrected, and be
/// taken out again; an account with no statement is added by hand.
struct SetupAccounts: View {
    var model: SetupModel
    private let targetedState = State<Bool>(initialValue: false)
    private var targeted: Bool { get { targetedState.wrappedValue } nonmutating set { targetedState.wrappedValue = newValue } }
    private let addingState = State<Bool>(initialValue: false)
    private var adding: Bool { get { addingState.wrappedValue } nonmutating set { addingState.wrappedValue = newValue } }

    var body: some View {
        let accounts = model.accounts
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(eyebrow: "Step 1 of 3", title: "Add 6 months from each account",
                         lead: "Each download becomes its account. Three months is the least that shows monthly bills.")
            SetupDropZone(title: accounts.isEmpty ? "Drag your downloads here" : "Drag in another",
                          detail: "or click to choose them: QFX, OFX or CSV",
                          large: false, highlighted: accounts.isEmpty, targeted: targeted) { model.add($0) }
            ForEach(model.files.filter { $0.problem != nil && $0.apart == nil }) { file in
                SetupNote(tone: .warn, systemImage: "exclamationmark.triangle") {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.fileName).font(SetupType.bodySemibold)
                            Text(file.problem ?? "").fixedSize(horizontal: false, vertical: true)
                            if file.asksWhichWayIn { whichWayIn(file).padding(.top, 6) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        SetupRemoveButton(help: "Dismiss") { model.remove(file: file.id) }
                    }
                }
            }
            if !accounts.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(heading(accounts)).font(SetupType.label).foregroundStyle(Palette.faint).padding(.bottom, 8)
                    Hairline()
                    ForEach(accounts) { account in
                        SetupAccountRow(model: model, account: account)
                        Hairline()
                    }
                }
            }
            ForEach(model.files.filter { $0.apart != nil }) { file in
                whichAccount(file)
            }
            if !model.alreadyHere.isEmpty {
                SetupNote(tone: .plain, systemImage: "checkmark.circle") {
                    Text("Also in Financy, added by your assistant or the inbox: \(model.alreadyHere.map(\.name).joined(separator: ", ")).")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            byHand
        }
        .onDrop(of: [.fileURL], isTargeted: targetedState.projectedValue) { providers in
            loadURLs(providers) { model.add($0) }
            return true
        }
    }

    func heading(_ accounts: [SetupDraft.Made]) -> String {
        let read = accounts.filter { !$0.files.isEmpty }.count, typed = accounts.count - read
        if read == 0 { return "\(plural(typed, "account", "accounts")) added by hand" }
        return "\(plural(read, "account", "accounts")) made from your statements" + (typed > 0 ? ", \(typed) added by hand" : "")
    }



    /// A file that names no account and is laid out like one already read: more of that account, or another one
    /// at the same bank. Financy takes its best guess, and this is where it's put right.
    func whichAccount(_ file: SetupDraft.File) -> some View {
        let other = model.accounts.first { $0.id == file.alongside }
        // Named with the file it came from: before they're renamed, these accounts are all called the same.
        let name = other.map { account in account.files.first.map { "\(account.name) (\($0))" } ?? account.name } ?? "another account"
        return SetupNote(tone: file.problem == nil ? .plain : .warn, systemImage: file.problem == nil ? "questionmark.circle" : "exclamationmark.triangle") {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(Text(file.fileName).font(SetupType.bodySemibold)) names no account. It's laid out like \(name): is it more of that one?")
                    .fixedSize(horizontal: false, vertical: true)
                // Taken as its own account, it couldn't be read for certain. It can still be more of the other.
                if let problem = file.problem {
                    Text("As its own account: \(problem)").fixedSize(horizontal: false, vertical: true)
                    if file.asksWhichWayIn { whichWayIn(file) }
                }
                Picker("", selection: Binding(get: { file.apart ?? true }, set: { model.setApart($0, file: file.id) })) {
                    Text("Its own account").tag(true)
                    Text("More of \(other?.name ?? "that one")").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .accessibilityLabel("Which account \(file.fileName) belongs to")
            }
        }
    }

    /// Asks for a CSV whose sign is all that's in doubt, as Import does: its positive amounts, money in or money out.
    func whichWayIn(_ file: SetupDraft.File) -> some View {
        HStack(spacing: 8) {
            Text("Are the positive amounts money in?")
            Button("Yes, money in") { model.setMoneyIn(true, file: file.id) }
            Button("No, money out") { model.setMoneyIn(false, file: file.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Which way the amounts in \(file.fileName) go")
    }

    @ViewBuilder var byHand: some View {
        if adding {
            SetupByHandForm { name, kind, amount in
                if let kind { model.addByHand(name: name, kind: kind, amount: amount) }
                adding = false
            }
        } else {
            Text("No download for an account? [Add it by hand](financy:by-hand).")
                .font(SetupType.small).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { _ in adding = true; return .handled })
        }
    }
}

/// Where downloads are dropped, or clicked to choose them.
struct SetupDropZone: View {
    var title: String
    var detail: String
    /// The welcome screen's: the one thing on it to do.
    var large: Bool
    var highlighted = true
    var targeted: Bool
    var add: ([URL]) -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: large ? 10 : 8) {
                Image(systemName: "arrow.up.doc").font(.system(size: large ? 34 : 26, weight: .regular)).foregroundStyle(Palette.acc)
                    .accessibilityHidden(true)
                Text(title).font(large ? SetupType.card : SetupType.heading)
                Text(detail).foregroundStyle(Palette.mute).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.vertical, large ? 56 : 26)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(targeted || large ? Palette.accSoft : Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(highlighted || targeted ? Palette.acc : Palette.field, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: targeted)
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose the files you downloaded from your bank: CSV, OFX or QFX."
        panel.prompt = "Read"
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }
}

struct SetupRemoveButton: View {
    var help: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.mute)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

/// One account the setup made: its name and kind can be changed, and where the file gave no balance, that's asked.
struct SetupAccountRow: View {
    var model: SetupModel
    var account: SetupDraft.Made
    private let nameState = State<String>(initialValue: "")
    private var name: String { get { nameState.wrappedValue } nonmutating set { nameState.wrappedValue = newValue } }
    @FocusState private var naming: Bool

    /// What a statement can be of.
    static let kinds: [AccountKind] = [.chequing, .savings, .creditCard, .loan]

    var body: some View {
        let byHand = account.files.isEmpty
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.acc)
                .frame(width: 22, height: 22).background(Circle().fill(Palette.accSoft))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    if byHand {
                        Text(account.name).font(SetupType.bodySemibold).lineLimit(1)
                        Tag(text: account.kind.label)
                    } else {
                        TextField("", text: nameState.projectedValue, prompt: Text("Name this account").foregroundColor(Palette.faint))
                            .textFieldStyle(.plain).font(SetupType.bodySemibold)
                            .focused($naming)
                            .fixedSize()
                            .frame(minWidth: 60, alignment: .leading)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).strokeBorder(naming ? Palette.acc : Palette.line, lineWidth: 1))
                            .padding(.leading, -6)
                            .onAppear { name = account.name }
                            .onChange(of: account.name) { _, new in if !naming { name = new } }
                            // Each keystroke is passed on: clicking Continue right after typing doesn't end editing.
                            .onChange(of: name) { _, _ in if naming { commit(typing: true) } }
                            .onSubmit { commit() }
                            .onChange(of: naming) { _, on in if !on { commit() } }
                            .accessibilityLabel("Account name")
                            .help("Rename this account")
                        kindMenu
                    }
                }
                Text(detail(byHand: byHand)).font(SetupType.detail).foregroundStyle(Palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                if let short = short(byHand: byHand) {
                    Text(short).font(SetupType.detail).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            amount(byHand: byHand)
            SetupRemoveButton(help: byHand ? "Take this account out" : "Take out \(account.files.joined(separator: ", "))") { model.remove(account) }
        }
        .padding(.vertical, 12)
    }

    /// Takes the name as typed. An empty one is left alone while typing, and put back once editing ends.
    func commit(typing: Bool = false) {
        let typed = name.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, typed != account.name else {
            if !typing { name = account.name }
            return
        }
        model.rename(account, to: typed)
    }

    var kindMenu: some View {
        Menu {
            ForEach(Self.kinds, id: \.self) { kind in
                Button(kind.label) { model.change(account) { $0.kind = kind } }
            }
        } label: {
            HStack(spacing: 4) {
                Text(account.kindKnown ? account.kind.label : "\(account.kind.label)?")
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(Typo.label)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(account.kindKnown ? Palette.soft : Palette.warnSoft))
            .foregroundStyle(account.kindKnown ? Palette.mute : Palette.warn)
            .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("What kind of account this is")
        .accessibilityLabel("Kind of account: \(account.kind.label)")
    }

    /// How long its files cover, the days, and the files: "6 months, Jun 1 to Dec 4, from chequing.qfx".
    func detail(byHand: Bool) -> String {
        if byHand { return "Added by hand" }
        var text = ""
        if let from = account.from, let to = account.to {
            let years = from.year != to.year
            func say(_ d: Day) -> String { years ? d.medium : "\(Day.monthNames[d.month - 1]) \(d.day)" }
            text = from == to ? say(from) : "\(Self.span(from, to)), \(say(from)) to \(say(to))"
        } else {
            text = "No transactions"
        }
        text += ", from \(account.files.joined(separator: " and "))"
        if !account.kindKnown { text += ". Check the kind: the file doesn't say." }
        return text
    }

    /// Under three months, a monthly bill hasn't been seen often enough to be found.
    func short(byHand: Bool) -> String? {
        guard !byHand, let from = account.from, let to = account.to, from.days(until: to) < 88 else { return nil }
        return "Add an older download too, so monthly bills can be found."
    }

    /// "6 months", "2½ months", "3 weeks".
    static func span(_ from: Day, _ to: Day) -> String {
        let days = from.days(until: to) + 1
        if days < 45 { return plural(max(1, Int((Double(days) / 7).rounded())), "week", "weeks") }
        let halves = Int((Double(days) / 30.44 * 2).rounded())
        return halves % 2 == 0 ? plural(halves / 2, "month", "months") : "\(halves / 2)½ months"
    }

    @ViewBuilder func amount(byHand: Bool) -> some View {
        if account.hasBalance || byHand {
            Text(account.kind.isDebt ? "\(Money.format(-account.balance)) owed" : Money.format(account.balance))
                .font(SetupType.bodySemibold).monospacedDigit().lineLimit(1).fixedSize()
        } else {
            // The file has no balance in it, and the forecast needs somewhere to start.
            VStack(alignment: .trailing, spacing: 3) {
                SetupBalanceField(title: account.kind.isDebt ? "Owed today" : "Balance today", value: model.edit(account).balance) {
                    model.setBalance(account, to: $0)
                }
                .frame(width: 120)
                Text(account.kind.isDebt ? "Owed today: not in the file" : "Balance today: not in the file")
                    .font(SetupType.detail).foregroundStyle(model.balanceWasTyped(account) ? Palette.mute : Palette.warn)
            }
        }
    }
}

/// A balance that may not have been typed yet. An empty field is no balance, and stays none when it's only been
/// clicked into: nothing is a different answer from zero.
struct SetupBalanceField: View {
    var title: String
    var value: Cents?
    var set: (Cents?) -> Void
    private let textState = State<String>(initialValue: "")
    private var text: String { get { textState.wrappedValue } nonmutating set { textState.wrappedValue = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: textState.projectedValue, prompt: Text("Type it in").foregroundColor(Palette.faint))
            .textFieldStyle(.plain).font(Typo.body).multilineTextAlignment(.trailing).monospacedDigit()
            .focused($focused)
            .onAppear { text = shown }
            .onChange(of: value) { _, _ in if !focused { text = shown } }
            // Each keystroke is passed on, as in `CentsField`: a button pressed right after typing sees the amount.
            .onChange(of: text) { _, typed in
                guard focused else { return }
                let trimmed = typed.trimmingCharacters(in: .whitespaces)
                let amount = trimmed.isEmpty ? nil : FieldNumber.cents(trimmed)
                if trimmed.isEmpty || amount != nil, amount != value { set(amount) }
            }
            .onChange(of: focused) { _, on in if !on { text = shown } }
            .inputChrome(focused: focused)
            .accessibilityLabel(title)
    }

    var shown: String { value.map(CentsField.render) ?? "" }
}

/// A name, a kind and what's in it, for an account with no statement. Calls back with no kind when cancelled.
struct SetupByHandForm: View {
    var done: (String, AccountKind?, Cents) -> Void
    private let nameState = State<String>(initialValue: "")
    private let kindState = State<AccountKind>(initialValue: .savings)
    private let amountState = State<Cents>(initialValue: 0)
    private var kind: AccountKind { kindState.wrappedValue }

    static let kinds: [AccountKind] = [.chequing, .savings, .cash, .creditCard, .loan]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add an account by hand").font(SetupType.heading)
            HStack(alignment: .top, spacing: 12) {
                Field(label: "Name") { Input(placeholder: kind.label, text: nameState.projectedValue) }
                Field(label: "Kind") {
                    Picker("Kind", selection: kindState.projectedValue) {
                        ForEach(Self.kinds, id: \.self) { Text($0.label).tag($0) }
                    }
                    .menuField(width: 150)
                }
                .frame(width: 150)
                Field(label: kind.isDebt ? "Owed today" : "Balance today") {
                    CentsField(title: kind.isDebt ? "Owed today" : "Balance today", cents: amountState.projectedValue)
                }
                .frame(width: 130)
            }
            HStack(spacing: 10) {
                SetupButton(title: "Add account", primary: true) { done(nameState.wrappedValue, kind, amountState.wrappedValue) }
                SetupButton(title: "Cancel") { done("", nil, 0) }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.side))
        .controlSize(.large)
    }
}
