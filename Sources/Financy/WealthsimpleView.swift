import SwiftUI
import AppKit
import FinanceCore

/// The Wealthsimple connection: the client, whether you're signed in, and syncing.
@MainActor @Observable
final class WealthsimpleModel {
    @ObservationIgnored let client: WealthsimpleClient
    private(set) var email: String?
    private(set) var syncing = false
    var error: String?

    /// `keychainAccount` is the profile's own Keychain item.
    init(keychainAccount: String) {
        let saved = WealthsimpleKeychain.load(account: keychainAccount)
        email = saved?.email
        client = WealthsimpleClient(session: saved) { s in
            if let s { WealthsimpleKeychain.save(s, account: keychainAccount) } else { WealthsimpleKeychain.delete(account: keychainAccount) }
        }
    }

    var isSignedIn: Bool { email != nil }

    /// Throws `.needsCode` when a two-step code is wanted.
    func signIn(email: String, password: String, code: String?) async throws {
        let s = try await client.signIn(email: email, password: password, code: code)
        self.email = s.email
        error = nil
    }

    func signIn(passkeyAssertion: String) async throws {
        let s = try await client.signIn(passkeyAssertion: passkeyAssertion, email: "passkey")
        self.email = s.email
        error = nil
    }

    func signOut(_ store: Store) {
        Task { await client.signOut() }
        email = nil
        store.data.wealthsimple?.email = nil
    }

    func sync(_ store: Store) async {
        guard isSignedIn, !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            let link = store.data.wealthsimple ?? WealthsimpleLink(email: email)
            let r = try await WealthsimpleSync.fetch(client, link: link, today: store.today)
            var copy = store.data
            if copy.wealthsimple == nil { copy.wealthsimple = WealthsimpleLink(email: email) }
            copy.wealthsimple?.email = email
            let summary = copy.applyWealthsimple(accounts: r.accounts, activities: r.activities, from: r.from, today: store.today,
                                                  history: r.history, holdings: r.holdings)
            store.data = copy
            store.notify("Wealthsimple: " + summary)
            error = nil
        } catch {
            if case WealthsimpleError.sessionExpired = error { email = nil }
            self.error = error.localizedDescription
            store.notify("Wealthsimple sync didn't finish: \(error.localizedDescription)")
        }
    }

    /// Syncs when the app opens, if it's been a few hours.
    func syncIfDue(_ store: Store) async {
        guard isSignedIn else { return }
        if let last = store.data.wealthsimple?.lastSync, Date().timeIntervalSince(last) < 4 * 3600 { return }
        await sync(store)
    }
}

/// Settings › Accounts › Wealthsimple: sign in, link accounts, sync.
struct WealthsimpleSettings: View {
    @Environment(Store.self) private var store
    private let signInState = State<Bool>(initialValue: false)
    private var showSignIn: Bool { get { signInState.wrappedValue } nonmutating set { signInState.wrappedValue = newValue } }

    var body: some View {
        let ws = store.wealthsimple
        let link = store.data.wealthsimple
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if ws.isSignedIn {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.acc)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ws.email == "passkey" ? "Signed in with your passkey" : "Signed in as \(ws.email ?? "")").font(Typo.bodyMedium).foregroundStyle(Palette.ink)
                        Text(lastSyncText(link)).font(Typo.secondary).foregroundStyle(Palette.mute)
                    }
                    Spacer()
                    if ws.syncing { ProgressView().controlSize(.small) }
                    Button("Sync now") { Task { await ws.sync(store) } }.disabled(ws.syncing)
                    Button("Sign out") { ws.signOut(store) }
                } else {
                    Text("Not connected.").font(Typo.body).foregroundStyle(Palette.mute)
                    Spacer()
                    Button("Sign in to Wealthsimple…") { showSignIn = true }.buttonStyle(.borderedProminent).tint(Palette.acc)
                }
            }
            if let e = ws.error {
                Text(e).font(Typo.secondary).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true)
            }
            if let link, !link.accounts.isEmpty {
                accounts(link)
                importFrom(link)
            }
        }
        .sheet(isPresented: signInState.projectedValue) {
            WealthsimpleSignIn { showSignIn = false; Task { await ws.sync(store) } }
                .environment(store)
        }
    }

    func lastSyncText(_ link: WealthsimpleLink?) -> String {
        guard let d = link?.lastSync else { return "Not synced yet." }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return "Synced \(f.localizedString(for: d, relativeTo: Date())). \(link?.lastResult ?? "")"
    }

    @ViewBuilder func accounts(_ link: WealthsimpleLink) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Wealthsimple account").frame(maxWidth: .infinity, alignment: .leading)
                Text("Worth").frame(width: 110, alignment: .trailing)
                Text("Keeps up to date").frame(width: 200, alignment: .leading)
            }
            .font(Typo.label).foregroundStyle(Palette.faint).padding(.bottom, 6)
            Hairline()
            ForEach(link.accounts) { w in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.name).font(Typo.body).foregroundStyle(Palette.ink)
                        HStack(spacing: 6) {
                            Text([w.number, WSAccount.typeLabel(w.type)].compactMap { $0 }.joined(separator: " · "))
                            if w.isRRSP {
                                Toggle("Through payroll", isOn: payrollBinding(w)).toggleStyle(.checkbox)
                                    .help("Deposits here come off your pay (a group RRSP), so they're already in the tax estimate.")
                            }
                        }
                        .font(Typo.secondary).foregroundStyle(Palette.faint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        if let v = w.value { MoneyText(cents: v, weight: .regular) } else { Text("—").foregroundStyle(Palette.faint) }
                    }
                    .frame(width: 110, alignment: .trailing)
                    Picker("App account", selection: linkBinding(w)) {
                        Text("Not linked").tag(UUID?.none)
                        ForEach(store.data.accounts.filter { !$0.kind.isAsset }) { a in Text(a.name).tag(Optional(a.id)) }
                    }
                    .labelsHidden().frame(width: 200)
                }
                .padding(.vertical, 8)
                Hairline()
            }
            Text("A linked account takes Wealthsimple's value as its balance, and its deposits, withdrawals, interest and dividends come in as transactions. Buying and selling inside it isn't brought in. RRSP deposits and taxable interest and dividends in all these accounts go to the tax estimate on Pay.")
                .font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }

    @ViewBuilder func importFrom(_ link: WealthsimpleLink) -> some View {
        HStack(spacing: 8) {
            Text("Bring in activity from").font(Typo.secondary).foregroundStyle(Palette.mute)
            DatePicker("", selection: Binding(get: { (link.importFrom ?? store.today.firstOfMonth).date },
                                              set: { store.data.wealthsimple?.importFrom = Day.today($0) }),
                       displayedComponents: .date)
                .labelsHidden().fixedSize()
            Text("Takes effect on the next sync; nothing is brought in twice.").font(Typo.secondary).foregroundStyle(Palette.faint)
        }
    }

    func linkBinding(_ w: WSAccount) -> Binding<UUID?> {
        Binding(get: { store.data.accounts.first { $0.wealthsimpleID == w.id }?.id },
                set: { id in
                    var copy = store.data
                    for i in copy.accounts.indices where copy.accounts[i].wealthsimpleID == w.id { copy.accounts[i].wealthsimpleID = nil }
                    if let id, let i = copy.accounts.firstIndex(where: { $0.id == id }) { copy.accounts[i].wealthsimpleID = w.id }
                    store.data = copy
                })
    }

    func payrollBinding(_ w: WSAccount) -> Binding<Bool> {
        Binding(get: { store.data.wealthsimple?.throughPayroll.contains(w.id) ?? false },
                set: { on in
                    store.data.wealthsimple?.throughPayroll.removeAll { $0 == w.id }
                    if on { store.data.wealthsimple?.throughPayroll.append(w.id) }
                })
    }
}

extension WSAccount {
    static func typeLabel(_ type: String) -> String {
        typeNames[type] ?? type.replacingOccurrences(of: "_", with: " ").lowercased().capitalizedFirstLetter
    }
}

extension String {
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}

/// The sign-in sheet: with your passkey (through a browser on Wealthsimple's site), or email and password. Nothing you
/// type or paste here is kept; only the session Wealthsimple returns, in the Keychain.
struct WealthsimpleSignIn: View {
    @Environment(Store.self) private var store
    var done: () -> Void
    private let usePasskeyState = State<Bool>(initialValue: true)
    private var usePasskey: Bool { get { usePasskeyState.wrappedValue } nonmutating set { usePasskeyState.wrappedValue = newValue } }
    private let emailState = State<String>(initialValue: "")
    private var email: String { get { emailState.wrappedValue } nonmutating set { emailState.wrappedValue = newValue } }
    private let passwordState = State<String>(initialValue: "")
    private var password: String { get { passwordState.wrappedValue } nonmutating set { passwordState.wrappedValue = newValue } }
    private let codeState = State<String>(initialValue: "")
    private var code: String { get { codeState.wrappedValue } nonmutating set { codeState.wrappedValue = newValue } }
    private let needsCodeState = State<Bool>(initialValue: false)
    private var needsCode: Bool { get { needsCodeState.wrappedValue } nonmutating set { needsCodeState.wrappedValue = newValue } }
    private let challengeState = State<Bool>(initialValue: false)
    /// A passkey challenge is waiting and its snippet is on the clipboard.
    private var hasChallenge: Bool { get { challengeState.wrappedValue } nonmutating set { challengeState.wrappedValue = newValue } }
    private let busyState = State<Bool>(initialValue: false)
    private var busy: Bool { get { busyState.wrappedValue } nonmutating set { busyState.wrappedValue = newValue } }
    private let problemState = State<String?>(initialValue: nil)
    private var problem: String? { get { problemState.wrappedValue } nonmutating set { problemState.wrappedValue = newValue } }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in to Wealthsimple").font(Typo.section).foregroundStyle(Palette.ink)
            Text("Read-only: Financy can see balances and activity, and can't trade or move money. The session is kept in your Mac's Keychain; nothing you type or paste here is kept.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            Picker("", selection: usePasskeyState.projectedValue) {
                Text("Passkey").tag(true)
                Text("Email and password").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().disabled(busy)
            .onChange(of: usePasskey) { _, _ in problem = nil }
            if usePasskey { passkey } else { passwordForm }
            if let problem { Text(problem).font(Typo.secondary).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { password = ""; dismiss() }.keyboardShortcut(.cancelAction)
                if usePasskey {
                    if hasChallenge {
                        Button("Paste and sign in") { Task { await finishPasskey() } }
                            .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(Palette.acc).disabled(busy)
                    } else {
                        Button("Copy the snippet") { Task { await startPasskey() } }
                            .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(Palette.acc).disabled(busy)
                    }
                } else {
                    Button(needsCode ? "Verify" : "Sign in") { Task { await go() } }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(Palette.acc)
                        .disabled(busy || email.isEmpty || password.isEmpty || (needsCode && code.count < 4))
                }
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    @ViewBuilder var passkey: some View {
        VStack(alignment: .leading, spacing: 8) {
            step(1, "Copy the snippet. It holds a one-time challenge from Wealthsimple and only asks your browser to sign it with your passkey.", done: hasChallenge)
            HStack(spacing: 4) {
                step(2, "Open Wealthsimple's sign-in page in Chrome, then its console (⌥⌘J).", done: false)
                LinkButton(title: "Open the page") { NSWorkspace.shared.open(URL(string: "https://my.wealthsimple.com/app/login")!) }
            }
            step(3, "Paste the snippet, press Return, then click anywhere on the Wealthsimple page. 1Password offers your passkey; once you confirm, the result is copied.", done: false)
            step(4, "Come back and click Paste and sign in. The challenge works once, for a few minutes.", done: false)
            Text("Chrome may ask you to type “allow pasting” the first time you paste into its console.")
                .font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
        }
    }

    func step(_ n: Int, _ text: String, done: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(n).circle").foregroundStyle(done ? Palette.acc : Palette.mute)
            Text(text).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder var passwordForm: some View {
        Field(label: "Email") {
            TextField("", text: emailState.projectedValue).textFieldStyle(.roundedBorder).textContentType(.username).disabled(needsCode)
        }
        Field(label: "Password") {
            SecureField("", text: passwordState.projectedValue).textFieldStyle(.roundedBorder).textContentType(.password).disabled(needsCode)
        }
        if needsCode {
            Field(label: "Two-step code", hint: "From your authenticator app or the text Wealthsimple sent.") {
                TextField("", text: codeState.projectedValue).textFieldStyle(.roundedBorder).textContentType(.oneTimeCode)
            }
        }
        if busy && !needsCode {
            Text("If Wealthsimple asks, approve the sign-in in its app. This waits up to two minutes.")
                .font(Typo.secondary).foregroundStyle(Palette.mute)
        }
    }

    func startPasskey() async {
        busy = true
        defer { busy = false }
        problem = nil
        do {
            let options = try await store.wealthsimple.client.passkeyOptions()
            // Chrome only shows the passkey prompt to a focused page, so it waits for a click on the page.
            let snippet = """
            (() => {
              if (location.origin !== 'https://my.wealthsimple.com') throw new Error('Open the Wealthsimple sign-in page first.');
              const copyResult = copy;
              const publicKey = PublicKeyCredential.parseRequestOptionsFromJSON(\(options));
              document.addEventListener('click', async () => {
                try {
                  const credential = await navigator.credentials.get({ publicKey });
                  if (!credential) throw new Error('No passkey.');
                  const text = JSON.stringify(credential.toJSON());
                  try { await navigator.clipboard.writeText(text); } catch { copyResult(text); }
                  console.info('Copied. Go back to Financy and click Paste and sign in.');
                  alert('Copied. Go back to Financy and click Paste and sign in.');
                } catch (e) { console.error('Passkey: ' + e.name + ': ' + e.message); alert('Passkey: ' + e.message); }
              }, { once: true, capture: true });
              console.info('Now click anywhere on the Wealthsimple page.');
            })();
            """
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(snippet, forType: .string)
            hasChallenge = true
        } catch {
            WealthsimpleLog.write("passkey start: \(error.localizedDescription)")
            problem = error.localizedDescription
        }
    }

    func finishPasskey() async {
        guard let text = NSPasteboard.general.string(forType: .string), text.contains("\"public-key\"") else {
            WealthsimpleLog.write("passkey sign-in: clipboard has no passkey result (\(NSPasteboard.general.string(forType: .string)?.count ?? 0) characters)")
            problem = "The clipboard doesn't hold the passkey result yet. Run the snippet in Chrome's console, then click the page."
            return
        }
        busy = true
        defer { busy = false }
        problem = nil
        do {
            _ = try await store.wealthsimple.signIn(passkeyAssertion: text)
            NSPasteboard.general.clearContents()
            done()
        } catch {
            WealthsimpleLog.write("passkey sign-in: \(error.localizedDescription)")
            NSPasteboard.general.clearContents()
            hasChallenge = false
            problem = error.localizedDescription
        }
    }

    func go() async {
        busy = true
        defer { busy = false }
        problem = nil
        do {
            try await store.wealthsimple.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password,
                                                code: needsCode ? code : nil)
            password = ""; code = ""
            done()
        } catch WealthsimpleError.needsCode {
            needsCode = true
        } catch {
            WealthsimpleLog.write("password sign-in: \(error.localizedDescription)")
            problem = error.localizedDescription
            code = ""; needsCode = false; password = ""
        }
    }
}
