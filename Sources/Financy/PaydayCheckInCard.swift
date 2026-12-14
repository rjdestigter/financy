import SwiftUI
import FinanceCore

/// Overview's check-in on payday: what came in, what goes out before the next pay, and where the extra should go.
/// Gone once a choice is made or it's hidden, until the next payday.
struct PaydayCheckInCard: View {
    @Environment(Store.self) private var store
    /// Accounts with a button of their own; the rest are under "Another account…".
    static let buttons = 2

    var body: some View {
        if let c = store.checkIn, !store.showingSample {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "calendar.badge.checkmark").foregroundStyle(Palette.acc).accessibilityHidden(true)
                    Text("Payday check-in").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                    Spacer(minLength: 16)
                    Button { store.finishCheckIn(c, saying: false) } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.mute)
                    }
                    .buttonStyle(.plain).help("Hide until next payday").accessibilityLabel("Hide until next payday")
                }
                VStack(alignment: .leading, spacing: 4) {
                    line(c.inLine)
                    line(c.outLine)
                    if let s = c.savingsLine { line(s) }
                    if let s = c.spendingLine { line(s) }
                }
                .padding(.top, 10)
                Text(c.question).font(Typo.bodySemibold).foregroundStyle(Palette.ink).padding(.top, 14)
                Text(c.because).font(Typo.secondary).foregroundStyle(Palette.mute).padding(.top, 2)
                HStack(spacing: 10) {
                    ForEach(Array(c.choices.prefix(Self.buttons)), id: \.id) { a in
                        Button(c.moveTitle(a)) { store.moveExtra(c, to: a) }
                            .buttonStyle(.borderedProminent)
                    }
                    if c.choices.count > Self.buttons {
                        Menu("Another account…") {
                            ForEach(Array(c.choices.dropFirst(Self.buttons)), id: \.id) { a in
                                Button(c.moveTitle(a)) { store.moveExtra(c, to: a) }
                            }
                        }
                        .fixedSize()
                    }
                    Button(c.leaveTitle) { store.finishCheckIn(c, saying: true) }
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1))
        }
    }

    func line(_ s: String) -> some View {
        Text(s).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
    }
}
