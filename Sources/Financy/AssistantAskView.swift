import SwiftUI
import FinanceCore

/// The app's questions after an assistant was refused for want of a switch (`AssistantAsking`): who asked, for
/// what, what turning the switch on allows, and Turn On or Not Now. Shown above the screen like the banner, in the
/// app and in the first-run setup, until it's answered, the switch is turned on some other way, or it lapses.
struct AssistantAsks: View {
    @Environment(Store.self) private var store

    var body: some View {
        // Kept current as time passes, so a question nobody answered goes.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(spacing: 0) {
                let asks = store.assistantAsking.pending(at: context.date, store.data.settings)
                ForEach(asks) { ask in
                    AssistantAskBanner(ask: ask, detail: ask.detail(store.data.settings), shown: asks.count) {
                        store.answer(ask, allow: $0)
                    }
                }
            }
        }
    }
}

/// One question, in the banner's place and style.
struct AssistantAskBanner: View {
    var ask: AssistantAsk
    var detail: String
    /// How many questions are showing. When one is answered the others move, so they wait again too.
    var shown: Int
    var answer: (_ allow: Bool) -> Void
    /// Turn On waits a moment after the question appears or moves, so a click meant for what was there before (a
    /// double click on the question above it) can't turn the switch on.
    private let armedState = State<Bool>(initialValue: false)
    private var armed: Bool { get { armedState.wrappedValue } nonmutating set { armedState.wrappedValue = newValue } }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(Palette.acc).font(.system(size: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(ask.line).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Text(detail).font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button("Not Now") { answer(false) }
                Button("Turn On") { answer(true) }.buttonStyle(.borderedProminent).disabled(!armed)
            }
            .controlSize(.regular)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accSoft))
        .padding(.horizontal, Metrics.pagePadding - 8).padding(.top, 8)
        .task(id: [ask.date.timeIntervalSinceReferenceDate, Double(shown)]) {
            armed = false
            try? await Task.sleep(for: .seconds(1))
            armed = true
        }
    }
}
