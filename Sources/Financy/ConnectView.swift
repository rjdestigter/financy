import SwiftUI
import AppKit
import FinanceCore

/// Where this copy's connector is, and the settings file a click on Connect changes.
@MainActor
enum ConnectTarget {
    /// financy-mcp travels inside the app, beside the app itself.
    static var connector: String {
        (Bundle.main.executableURL ?? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Financy"))
            .deletingLastPathComponent().appendingPathComponent("financy-mcp").path
    }

    /// Where Claude's desktop app keeps its list of servers. A test copy changes only the file it's pointed at
    /// (FINANCES_CLAUDE_CONFIG) and never the real one.
    static var claudeConfig: URL? {
        if let path = ProcessInfo.processInfo.environment["FINANCES_CLAUDE_CONFIG"] { return URL(fileURLWithPath: path) }
        guard Store.testFile == nil else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Claude/claude_desktop_config.json")
    }
}

/// Opens the sheet that connects an AI assistant.
struct ConnectButton: View {
    /// Drawn the way the first-run setup draws its buttons.
    var inSetup = false
    private let showingState = State<Bool>(initialValue: false)
    private var showing: Bool { get { showingState.wrappedValue } nonmutating set { showingState.wrappedValue = newValue } }

    var body: some View {
        Group {
            if inSetup { SetupButton(title: "Connect an assistant…") { showing = true } }
            else { Button("Connect an Assistant…") { showing = true } }
        }
        .sheet(isPresented: showingState.projectedValue) { ConnectSheet(close: { showing = false }) }
    }
}

/// Text to copy or check: a path, a command, a piece of a settings file.
struct CodeBlock: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.side))
    }
}

/// Connecting an AI assistant: Claude's desktop app with one click, after showing what changes in its settings
/// file, and the line or the path for anything else.
struct ConnectSheet: View {
    var close: () -> Void
    private let standingState = State<AssistantConnect.Standing?>(initialValue: nil)
    private var standing: AssistantConnect.Standing? { get { standingState.wrappedValue } nonmutating set { standingState.wrappedValue = newValue } }
    /// The change a click would make, as it's shown.
    private let planState = State<AssistantConnect.Change?>(initialValue: nil)
    private var plan: AssistantConnect.Change? { get { planState.wrappedValue } nonmutating set { planState.wrappedValue = newValue } }
    /// What the click just did.
    private let doneState = State<String?>(initialValue: nil)
    private var done: String? { get { doneState.wrappedValue } nonmutating set { doneState.wrappedValue = newValue } }
    private let problemState = State<String?>(initialValue: nil)
    private var problem: String? { get { problemState.wrappedValue } nonmutating set { problemState.wrappedValue = newValue } }
    private let copiedState = State<String?>(initialValue: nil)
    private var copied: String? { get { copiedState.wrappedValue } nonmutating set { copiedState.wrappedValue = newValue } }

    private var connector: String { ConnectTarget.connector }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect an AI assistant").font(Typo.heroAside).foregroundStyle(Palette.ink)
                Text("An assistant reaches Financy through a small program inside the app, which it starts on this Mac. Financy sends nothing anywhere itself. What you hand an assistant goes to its provider.")
                    .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Hairline()
            VStack(alignment: .leading, spacing: 18) {
                part("Claude’s desktop app") { desktop }
                part("Claude Code") {
                    Text("Run this once in a terminal:").font(Typo.secondary).foregroundStyle(Palette.mute)
                    copyable(AssistantConnect.claudeCodeCommand(connector: connector))
                }
                part("Another assistant") {
                    Text("Any app that can run a local MCP server: give it this command, with nothing after it. An assistant that only runs in a browser can’t reach Financy.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    copyable(connector)
                }
            }
            .padding(20)
            Hairline()
            HStack {
                AssistantConnection()
                Spacer()
                Button("Done") { close() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 580)
        .background(Palette.bg)
        .onAppear { look() }
    }

    func part<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Typo.section).foregroundStyle(Palette.ink)
            content()
        }
    }

    func note(_ text: String, warn: Bool = false) -> some View {
        Text(text).font(Typo.secondary).foregroundStyle(warn ? Palette.warn : Palette.mute).fixedSize(horizontal: false, vertical: true)
    }

    func copyable(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            CodeBlock(text: text)
            Button(copied == text ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = text
            }
        }
    }

    @ViewBuilder var desktop: some View {
        if let done {
            Label(done, systemImage: "checkmark.circle.fill").font(Typo.body).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            note("Quit Claude and open it again: it reads its settings when it starts. The line at the bottom of this window says when it’s connected.")
        } else if !AssistantConnect.staysPut(connector: connector) {
            note("Financy is running from somewhere temporary (its disk image, or where a download is first opened), and an assistant couldn’t find it there later. Move Financy to your Applications folder, open it from there, and connect then.", warn: true)
        } else if let config = ConnectTarget.claudeConfig, let standing {
            switch standing {
            case .noApp:
                note("Claude’s desktop app doesn’t look to be on this Mac. Once it’s installed and has been opened once, come back here.")
            case .noFile, .absent:
                note("Financy will add this to Claude’s settings file and change nothing else in it:")
                // Under the name it will really have: another server may already be called financy.
                CodeBlock(text: AssistantConnect.snippet(name: plan?.name ?? AssistantConnect.name, command: connector))
                note(config.path + (standing == .absent ? "\nA copy of the file as it is now is kept beside it." : ""))
                Button("Add to Claude’s Settings") { connect(config) }.buttonStyle(.borderedProminent)
            case let .elsewhere(name, command):
                note("Claude’s settings start Financy from somewhere else, an older copy or the app under its old name:")
                CodeBlock(text: command)
                note("Financy will point that entry (“\(name)”) at this copy and change nothing else in the file:")
                CodeBlock(text: connector)
                note(config.path + "\nA copy of the file as it is now is kept beside it.")
                Button("Point It at This Copy") { connect(config) }.buttonStyle(.borderedProminent)
            case .connected:
                Label("Claude’s settings already start this copy of Financy.", systemImage: "checkmark.circle.fill")
                    .font(Typo.body).foregroundStyle(Palette.ink)
                note("If Claude doesn’t show as connected below, quit it and open it again.")
            case let .unreadable(why):
                note("Claude’s settings file can’t be changed from here. \(why)", warn: true)
                note("To add it by hand, in Claude choose Settings, Developer, Edit Config, and put this in the file:")
                copyable(AssistantConnect.snippet(command: connector))
            }
            if let problem { note(problem, warn: true) }
        } else {
            note("A test copy doesn’t change Claude’s settings.")
        }
    }

    func look() {
        standing = ConnectTarget.claudeConfig.map { AssistantConnect.standing(at: $0, connector: connector) }
        plan = ConnectTarget.claudeConfig.flatMap { AssistantConnect.plan(at: $0, connector: connector) }
    }

    func connect(_ config: URL) {
        do {
            // Only the change that was shown is made: if the file has moved on, it's shown again first.
            let change = try AssistantConnect.connect(at: config, connector: connector, today: Store.currentDay(), expecting: plan)
            problem = nil
            done = change.replaces == nil ? "Added to Claude’s settings." : "Claude’s settings now start this copy."
        } catch {
            problem = "Nothing was changed. \(error.localizedDescription)"
        }
        look()
    }
}
