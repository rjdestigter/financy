import SwiftUI
import UniformTypeIdentifiers
import FinanceCore

enum Screen: String, CaseIterable, Identifiable, Hashable {
    case overview, cashFlow, whereItWent, day, recurring, budget, bills, pay, investments, items, mortgage, retirement, importRules, settings, privacy
    /// The screens the sidebar and the menu list. The privacy page is opened from Settings, so it isn't one.
    static var listed: [Screen] { allCases.filter { $0 != .privacy } }
    /// The screens that can be moved and hidden (`Store.screenOrder`). Settings stays last.
    static var movable: [Screen] { listed.filter { $0 != .settings } }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "Overview"
        case .cashFlow: "Cash flow"
        case .whereItWent: "Where it went"
        case .day: "Calendar"
        case .recurring: "Scheduled"
        case .budget: "Budget"
        case .bills: "Bills"
        case .pay: "Pay"
        case .investments: "Investments"
        case .items: "Items"
        case .mortgage: "Mortgage"
        case .retirement: "Plan"
        case .importRules: "Import"
        case .settings: "Settings"
        case .privacy: "Privacy"
        }
    }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .cashFlow: "list.bullet.rectangle"
        case .whereItWent: "chart.bar.doc.horizontal"
        case .day: "calendar"
        case .recurring: "arrow.triangle.2.circlepath"
        case .budget: "chart.pie"
        case .bills: "bolt"
        case .pay: "dollarsign.circle"
        case .investments: "chart.bar.xaxis"
        case .items: "cart"
        case .mortgage: "house"
        case .retirement: "sun.horizon"
        case .importRules: "tray.and.arrow.down"
        case .settings: "gearshape"
        case .privacy: "lock"
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store

    var body: some View {
        // A data file the app couldn't read is all it shows. A profile that's just been made is set up from its
        // statements first.
        if case .folderMissing(let folder) = store.refusal {
            MissingFolderView(folder: folder)
        } else if let refusal = store.refusal { RefusedFileView(refusal: refusal) } else if store.settingUp { SetupView() } else { app }
    }

    @ViewBuilder var app: some View {
        @Bindable var store = store
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: Snapshot.sidebarWidth ?? Snapshot.sidebarWidths.min,
                                                ideal: Snapshot.sidebarWidth ?? Snapshot.sidebarWidths.ideal,
                                                max: Snapshot.sidebarWidth ?? Snapshot.sidebarWidths.max)
        } detail: {
            VStack(spacing: 0) {
                if store.showingSample { SampleBanner() }
                AssistantAsks()
                if let m = store.message { Banner(text: m, undo: store.undoAction) { store.message = nil } }
                Group {
                    switch store.screen {
                    case .overview: OverviewView()
                    case .cashFlow: CashFlowView()
                    case .whereItWent: WhereItWentView()
                    case .day: DayView()
                    case .recurring: RecurringView()
                    case .budget: BudgetView()
                    case .bills: BillsView()
                    case .pay: PayView()
                    case .investments: InvestmentsView()
                    case .items: ItemsView()
                    case .mortgage: MortgageView()
                    case .retirement: RetirementView()
                    case .importRules: ImportView()
                    case .settings: SettingsView()
                    case .privacy: PrivacyView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Large controls everywhere in the content, so popups, fields and buttons share one height.
                .controlSize(.large)
            }
            .background(Palette.bg.ignoresSafeArea())
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        // While the search is open, what's behind it can't be reached by keyboard or VoiceOver either.
        .disabled(store.findQuery != nil)
        .accessibilityHidden(store.findQuery != nil)
        .overlay { if store.findQuery != nil { FindTransactionPanel() } }
        // A copy run on its own data file says so under each title, unless FINANCES_SUBTITLE says otherwise (empty
        // for none, as in a demo recording).
        .navigationSubtitle(store.profile.map { $0.isDefault ? "" : $0.name }
                            ?? ProcessInfo.processInfo.environment["FINANCES_SUBTITLE"] ?? "Test copy")
        .tint(Palette.acc)
        .fileImporter(isPresented: $store.showImporter, allowedContentTypes: [.commaSeparatedText, .plainText, .json, .data],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { store.importFiles(urls) }
        }
        .onDrop(of: [.fileURL], delegate: FileDrop(store: store))
        .confirmationDialog("Are the positive amounts money in?",
                            isPresented: Binding(get: { !store.signQuestions.isEmpty }, set: { _ in }),
                            presenting: store.signQuestions.first) { q in
            // Each button settles its own file, so closing the dialog can't drop the next one waiting.
            Button("Yes, money in") { store.answerSign(q, moneyIn: true) }
            Button("No, money out") { store.answerSign(q, moneyIn: false) }
            Button("Cancel", role: .cancel) { store.answerSign(q, moneyIn: nil) }
        } message: { q in
            Text("\(q.fileName) doesn't say whether an amount like 200.00 is money coming in or going out.")
        }
        .sheet(item: $store.entry) { EntrySheet(draft: $0) }
        .sheet(item: $store.moving) { it in
            if let range = store.moveRange(it) { MoveSheet(item: it, range: range) }
        }
        .sheet(item: $store.balanceFor) { r in
            let a = store.data.account(r.id)
            BalanceSheet(accountID: r.id, current: a.map { store.currentBalance($0) } ?? 0,
                         isDebt: a?.kind.isDebt ?? false)
        }
        .sheet(item: $store.downloadPageFor) { r in
            DownloadPageSheet(accountID: r.id, current: store.data.account(r.id)?.downloadPage)
        }
    }
}

/// Import results and errors. Stays until dismissed, because it usually says what to do next.
struct Banner: View {
    var text: String
    var undo: (() -> Void)? = nil
    var dismiss: () -> Void
    static let dismissSize: CGFloat = 10

    var body: some View {
        // Everything centres on the message's first line, so Undo and ✕ stay level with each other when it wraps.
        HStack(alignment: .firstLineCenter, spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.acc).font(.system(size: 14))
            Text(text).font(Typo.body).foregroundStyle(Palette.ink).textSelection(.enabled)
                .firstLineCenter(size: Typo.bodySize)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let undo { LinkButton(title: "Undo", action: undo).firstLineCenter(size: Typo.secondarySize) }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: Self.dismissSize, weight: .bold)).foregroundStyle(Palette.mute)
                    .firstLineCenter(size: Self.dismissSize)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Dismiss")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accSoft))
        .padding(.horizontal, Metrics.pagePadding - 8).padding(.top, 8)
    }
}

/// On every screen of the made-up household: none of it is the person's, and their own is a click away.
struct SampleBanner: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "eye").foregroundStyle(Palette.acc).font(.system(size: 13, weight: .medium)).accessibilityHidden(true)
            Text("Sample household. Nothing here is yours.").font(Typo.bodyMedium).foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Set up my own") { ProfileActions.openOwn(from: store) }
                .buttonStyle(.borderedProminent).controlSize(.regular)
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accSoft))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.acc.opacity(0.5), lineWidth: 1))
        .padding(.horizontal, Metrics.pagePadding - 8).padding(.top, 8)
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Environment(Store.self) private var store

    var body: some View {
        // A List hosts the custom rows: it lines up under the toolbar the way a native sidebar does,
        // which a plain ScrollView in this column doesn't. Each screen, account and heading is a List row of its own,
        // because a List row owns the right-click menu and the drag: one row holding them all gave every row the first menu.
        List {
            ForEach(Array(store.sidebarScreens.enumerated()), id: \.element) { index, s in
                ScreenRow(screen: s, active: isActive(s)).sidebarRow(top: index == 0 ? 0 : Self.rowGap)
            }
            NavRow(icon: Screen.settings.icon, title: Screen.settings.title, active: isActive(.settings), drags: false) {
                store.open(.settings)
            }
            .sidebarRow(top: Self.rowGap)
            AccountGroups(top: Self.rowGap + Self.accountsGap)
            Color.clear.frame(height: Self.bottomGap).accessibilityHidden(true).sidebarRow()
        }
        .environment(\.defaultMinListRowHeight, 0)
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .background(Palette.side.ignoresSafeArea())
    }

    /// The space between screen rows, above the account groups, and under the last row, in points.
    static let rowGap: CGFloat = 2
    static let accountsGap: CGFloat = 22
    static let bottomGap: CGFloat = 20

    func isActive(_ s: Screen) -> Bool {
        // The privacy page is part of Settings.
        if s == .settings && store.screen == .privacy { return true }
        guard store.screen == s else { return false }
        // When Cash flow shows an account other than the main one, the account row is the active one.
        if s == .cashFlow, let a = store.cashFlowAccount, a != store.mainAccount?.id { return false }
        return true
    }
}

extension View {
    /// Clicking the row runs `action`, as a button would. Not a Button: on macOS a Button keeps the mouse-down to itself,
    /// so a drag on the row never starts. This tap still stops `.draggable` and `.onMove`; `sidebarDrag` works beside it.
    func sidebarClick(_ action: @escaping () -> Void) -> some View {
        onTapGesture(perform: action)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }

    /// Drags the row as `item`, and takes a row dropped on it that `Store.canDrop` accepts. `targeted` hears one come and go.
    /// By `.onDrag`: a click gesture in a List row stops the List's own drag, which `.draggable` and `.onMove` use.
    func sidebarDrag(_ item: SidebarItem, store: Store, targeted: @escaping (Bool) -> Void) -> some View {
        onDrag { SidebarDrag.provider(item) }
            .onDrop(of: [SidebarDrag.type, .fileURL], delegate: SidebarDrop(store: store, target: item, targeted: targeted))
    }

    /// One row of the sidebar's List, `top` points below the row above: no inset, background or separator of the List's own.
    func sidebarRow(top: CGFloat = 0) -> some View {
        padding(.top, top)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// A sidebar row's background: filled for the open row, lighter under the pointer, and outlined while something dragged
/// is over it, so a drop on the open row shows too.
struct SidebarRowFill: View {
    var active: Bool
    var hovering: Bool
    var targeted: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radius)
        shape.fill(active || targeted ? Palette.accSoft : hovering ? Palette.hover : .clear)
            .overlay { if targeted { shape.strokeBorder(Palette.acc, lineWidth: Self.dropOutline) } }
    }

    /// The drop outline's width in points.
    static let dropOutline: CGFloat = 1.5
}

/// A screen's sidebar row: click opens it, drag it onto another screen or use its menu to move it.
struct ScreenRow: View {
    @Environment(Store.self) private var store
    var screen: Screen
    var active: Bool
    private let targetedState = State<Bool>(initialValue: false)
    private var targeted: Bool { get { targetedState.wrappedValue } nonmutating set { targetedState.wrappedValue = newValue } }

    var body: some View {
        NavRow(icon: screen.icon, title: screen.title, active: active, targeted: targeted) { store.open(screen) }
            .sidebarDrag(.screen(screen), store: store) { targeted = $0 }
            .contextMenu { ScreenMenu(screen: screen) }
            .accessibilityAction(named: "Move up") { withAnimation { store.screenOrder.move(screen.rawValue, by: -1) } }
            .accessibilityAction(named: "Move down") { withAnimation { store.screenOrder.move(screen.rawValue, by: 1) } }
    }
}

/// A sidebar screen's right-click menu: Move up, Move down and Hide, so it can be moved without dragging.
struct ScreenMenu: View {
    @Environment(Store.self) private var store
    var screen: Screen

    var body: some View {
        let id = screen.rawValue
        Button("Move Up") { withAnimation { store.screenOrder.move(id, by: -1) } }
            .disabled(!store.screenOrder.canMove(id, by: -1))
        Button("Move Down") { withAnimation { store.screenOrder.move(id, by: 1) } }
            .disabled(!store.screenOrder.canMove(id, by: 1))
        Divider()
        Button("Hide from Sidebar") { withAnimation { store.screenOrder.hide(id) } }
            .disabled(!store.screenOrder.canHide(id))
    }
}

/// A row that opens something: the sidebar's screens, and Settings' groups.
struct NavRow: View {
    var icon: String
    var title: String
    var active: Bool
    /// A dragged screen is over this row and would land here.
    var targeted = false
    /// The row can also be dragged. One that can't is a Button: in the sidebar's List, a row with a tap and no drag
    /// never gets its click.
    var drags = true
    var action: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        Group {
            if drags { face.sidebarClick(action) } else { Button(action: action) { face }.buttonStyle(.plain) }
        }
        .onHover { hovering = $0 }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    var face: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(active ? Palette.acc : Palette.mute)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
                .font(active ? Typo.bodySemibold : Typo.body)
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(SidebarRowFill(active: active, hovering: hovering, targeted: targeted))
        .contentShape(Rectangle())
    }
}

/// Accounts grouped as cash, investments, assets, cards and loans, each with a total. Cards and loans show what's owed.
/// The person arranges the groups (`Store.groupLayout`): drag a heading or use its menu to move a group, click it to fold.
/// Each heading and account is a row of the sidebar's List, so each owns its menu and drag.
struct AccountGroups: View {
    @Environment(Store.self) private var store
    /// The space above the first heading, in points.
    var top: CGFloat
    /// The space between one group and the next heading, under a heading, and between accounts, in points.
    static let groupGap: CGFloat = 18
    static let headingGap: CGFloat = 6
    static let accountGap: CGFloat = 1

    var body: some View {
        let layout = store.groupLayout
        let shown = Set(AccountGroup.allCases.filter { !store.data.accounts(in: $0).isEmpty })
        ForEach(Array(layout.order.filter(shown.contains).enumerated()), id: \.element) { groupIndex, g in
            let accounts = store.data.accounts(in: g)
            let total = accounts.reduce(0) { $0 + store.currentBalance($1) }
            GroupHeading(group: g, total: g.isOwed ? -total : total, shown: shown)
                .sidebarRow(top: groupIndex == 0 ? top : Self.groupGap)
            if !layout.isFolded(g) {
                ForEach(Array(accounts.enumerated()), id: \.element.id) { index, a in
                    AccountRow(account: a, owed: g.isOwed, active: isActive(a)) {
                        store.open(a.kind == .mortgage ? .mortgage : .cashFlow, account: a.id)
                    }
                    .sidebarRow(top: index == 0 ? Self.headingGap : Self.accountGap)
                }
            }
        }
    }

    func isActive(_ a: Account) -> Bool {
        if a.kind == .mortgage { return false }
        return store.screen == .cashFlow && store.cashFlowAccount == a.id && a.id != store.mainAccount?.id
    }
}

/// A group's heading: its name and total, which stays when the group is folded. Click folds or unfolds it; drag it onto
/// another heading, or use Move up and Move down in its menu, to move the whole group.
struct GroupHeading: View {
    @Environment(Store.self) private var store
    var group: AccountGroup
    var total: Cents
    var shown: Set<AccountGroup>
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }
    private let targetedState = State<Bool>(initialValue: false)
    private var targeted: Bool { get { targetedState.wrappedValue } nonmutating set { targetedState.wrappedValue = newValue } }

    var body: some View {
        let folded = store.groupLayout.isFolded(group)
        let title = group.isOwed ? "\(group.title) owed" : group.title
        let up = store.groupLayout.neighbour(of: group, by: -1, shown: shown)
        let down = store.groupLayout.neighbour(of: group, by: 1, shown: shown)
        HStack(spacing: 5) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold)).foregroundStyle(Palette.faint)
                .rotationEffect(.degrees(folded ? 0 : 90))
                .frame(width: 9)
            GroupLabel(text: title, trailing: Money.compact(total))
        }
        .padding(.horizontal, 8).frame(height: 22)
        .background(SidebarRowFill(active: false, hovering: hovering, targeted: targeted))
        .contentShape(Rectangle())
        .sidebarClick { fold() }
        .onHover { hovering = $0 }
        .sidebarDrag(.group(group), store: store) { targeted = $0 }
        .contextMenu {
            Button(folded ? "Unfold" : "Fold") { fold() }
            Divider()
            Button("Move up") { move(-1) }.disabled(up == nil)
            Button("Move down") { move(1) }.disabled(down == nil)
        }
        .help(folded ? "Show \(title)'s accounts. Drag to move the group." : "Fold \(title). Drag to move the group.")
        .accessibilityLabel("\(title), \(Money.format(total))")
        .accessibilityValue(folded ? "Folded" : "Open")
        .accessibilityAction(named: "Move up") { move(-1) }
        .accessibilityAction(named: "Move down") { move(1) }
    }

    private func fold() {
        withAnimation(.easeInOut(duration: 0.15)) { store.groupLayout = store.groupLayout.togglingFold(group) }
    }

    private func move(_ step: Int) {
        withAnimation(.easeInOut(duration: 0.15)) { store.groupLayout = store.groupLayout.moving(group, by: step, shown: shown) }
    }
}

struct AccountRow: View {
    @Environment(Store.self) private var store
    var account: Account
    var owed: Bool
    var active: Bool
    var action: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }
    private let targetedState = State<Bool>(initialValue: false)
    private var targeted: Bool { get { targetedState.wrappedValue } nonmutating set { targetedState.wrappedValue = newValue } }

    var body: some View {
        let bal = store.currentBalance(account)
        let fresh = store.freshness(of: account.id)
        HStack(spacing: 8) {
            Text(account.name).font(active ? Typo.bodySemibold : Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 8)
            if fresh?.isLate == true { LateDot() }
            MoneyText(cents: owed ? -bal : bal, weight: .regular, muted: true, size: 12)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(SidebarRowFill(active: active, hovering: hovering, targeted: targeted))
        .contentShape(Rectangle())
        .sidebarClick(action)
        .onHover { hovering = $0 }
        .sidebarDrag(.account(account.id), store: store) { targeted = $0 }
        .contextMenu {
            Button("Update balance…") { store.balanceFor = BalanceRequest(id: account.id) }
            if account.kind != .mortgage {
                Button("Record a transaction…") { store.newEntry(account: account.id) }
            }
            if fresh?.state == .statements || fresh?.state == .noStatements {
                Divider()
                DownloadPageMenuItems(account: account)
            }
            Divider()
            Button("Move up") { store.moveAccount(account.id, .up) }
                .disabled(!store.data.canMoveAccount(account.id, .up))
            Button("Move down") { store.moveAccount(account.id, .down) }
                .disabled(!store.data.canMoveAccount(account.id, .down))
        }
        .help((owed ? "\(account.name): \(Money.format(-bal)) owed" : "\(account.name): \(Money.format(bal))")
              + (fresh.map { "\n" + LateDot.help($0, today: store.today) } ?? ""))
        .accessibilityAction(named: "Move up") { store.moveAccount(account.id, .up) }
        .accessibilityAction(named: "Move down") { store.moveAccount(account.id, .down) }
    }
}

/// A sidebar row that can be dragged: a screen, a whole account group by its heading, or an account within its group.
enum SidebarItem: Equatable {
    case screen(Screen), group(AccountGroup), account(UUID)
}

/// The sidebar row being dragged. Its own type, to tell it from a bank file dropped on the sidebar.
@MainActor enum SidebarDrag {
    static let type = UTType(exportedAs: "local.finances.app.sidebar-row")
    /// Kept here, so a drop has nothing to unpack: macOS carries a type of the app's own as a promised file. There's one
    /// pointer, so one drag at a time.
    static var item: SidebarItem?

    static func isRow(_ info: DropInfo) -> Bool { info.hasItemsConforming(to: [type]) }

    static func provider(_ item: SidebarItem) -> NSItemProvider {
        self.item = item
        let p = NSItemProvider()
        p.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(Data(), nil)
            return nil
        }
        return p
    }
}

/// Drops the dragged row in `target`'s place. A bank file dropped on a row goes to Import, as anywhere in the window.
struct SidebarDrop: DropDelegate {
    let store: Store
    let target: SidebarItem
    /// Told when a row that can land here comes over this one and leaves it, to show where it would land.
    let targeted: (Bool) -> Void

    /// The row over this one, when it can land here.
    private func landing(_ info: DropInfo) -> SidebarItem? {
        guard SidebarDrag.isRow(info), let item = SidebarDrag.item, store.canDrop(item, on: target) else { return nil }
        return item
    }

    func validateDrop(info: DropInfo) -> Bool { landing(info) != nil || FileDrop(store: store).validateDrop(info: info) }

    func dropEntered(info: DropInfo) { targeted(landing(info) != nil) }

    func dropExited(info: DropInfo) { targeted(false) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        landing(info) != nil ? DropProposal(operation: .move) : FileDrop(store: store).dropUpdated(info: info)
    }

    func performDrop(info: DropInfo) -> Bool {
        targeted(false)
        guard let item = landing(info) else { return FileDrop(store: store).performDrop(info: info) }
        SidebarDrag.item = nil
        withAnimation { store.drop(item, on: target) }
        return true
    }
}

/// Imports bank files dropped on the window. Not a sidebar row dropped there, which macOS also offers as a file.
struct FileDrop: DropDelegate {
    let store: Store
    /// Told when a file comes over and leaves, for a drop zone that shows it.
    var targeted: (Bool) -> Void = { _ in }

    func validateDrop(info: DropInfo) -> Bool { !SidebarDrag.isRow(info) && info.hasItemsConforming(to: [.fileURL]) }

    func dropEntered(info: DropInfo) { targeted(validateDrop(info: info)) }

    func dropExited(info: DropInfo) { targeted(false) }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: validateDrop(info: info) ? .copy : .forbidden) }

    func performDrop(info: DropInfo) -> Bool {
        targeted(false)
        guard validateDrop(info: info) else { return false }
        loadURLs(info.itemProviders(for: [.fileURL])) { store.importFiles($0) }
        return true
    }
}

extension Store {
    /// A row lands only among its own kind: a screen on a screen, a heading on a heading, an account on one of its group.
    func canDrop(_ item: SidebarItem, on target: SidebarItem) -> Bool {
        guard item != target else { return false }
        switch (item, target) {
        case (.screen, .screen), (.group, .group): return true
        case let (.account(a), .account(b)):
            guard let a = data.account(a), let b = data.account(b) else { return false }
            return AccountGroup(a.kind) == AccountGroup(b.kind)
        default: return false
        }
    }

    /// Moves a sidebar row to `target`'s place, when `canDrop` allows it.
    func drop(_ item: SidebarItem, on target: SidebarItem) {
        guard canDrop(item, on: target) else { return }
        switch (item, target) {
        case let (.screen(s), .screen(t)): screenOrder.move(s.rawValue, onto: t.rawValue)
        case let (.group(g), .group(t)): groupLayout = groupLayout.moving(g, to: t)
        case let (.account(a), .account(b)):
            guard let place = data.account(b).map({ data.accounts(in: AccountGroup($0.kind)) })?.firstIndex(where: { $0.id == b })
            else { return }
            moveAccount(a, toIndexInGroup: place)
        default: break
        }
    }
}

/// Reads file URLs from drag-and-drop providers.
func loadURLs(_ providers: [NSItemProvider], then: @escaping @MainActor ([URL]) -> Void) {
    let group = DispatchGroup()
    let box = URLBox()
    for p in providers {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            if let url { box.append(url) }
            group.leave()
        }
    }
    group.notify(queue: .main) { MainActor.assumeIsolated { then(box.urls) } }
}

final class URLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    func append(_ u: URL) { lock.lock(); _urls.append(u); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return _urls }
}
