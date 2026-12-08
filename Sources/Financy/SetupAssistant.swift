import SwiftUI
import AppKit
import FinanceCore

/// The other way in to the first-run setup: an assistant reads the person's files and fills Financy in, and this
/// lists what it has done as it does it. Three things in order: connect it, hand it the files, check the result.
struct SetupAssistant: View {
    var model: SetupModel
    @Environment(Store.self) private var store
    private let copiedState = State<Bool>(initialValue: false)
    private var copied: Bool { get { copiedState.wrappedValue } nonmutating set { copiedState.wrappedValue = newValue } }

    /// What the person says to their assistant.
    static let prompt = "Set up Financy. Here are my statements, pay statements and bills."

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SetupHeading(eyebrow: "With your assistant", title: "Let your assistant do the setup",
                         lead: "It reads what you hand it and fills Financy in. You check the result here.")
            connect
            hand
            check
        }
    }

    // MARK: 1

    /// Connected is what the app has heard for itself: a connector that has talked to it in the last minute or so.
    var connect: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let line = store.assistantPresence.line(at: context.date)
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(line != nil ? "1. Connected" : "1. Connect your assistant").font(SetupType.heading)
                    Text(line.map { "\($0) Go to your assistant for the next step." }
                         ?? "One click adds Financy to Claude’s desktop app, and there’s a line to copy for any other assistant that supports MCP. Financy shows you what it will change first.")
                        .foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ConnectButton(inSetup: true)
            }
            .padding(.horizontal, 20).padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: 12).fill(line != nil ? Palette.accSoft : Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(line != nil ? Palette.acc : Palette.field, lineWidth: 1))
        }
    }

    // MARK: 2

    var hand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("2. Hand it your files and say this").font(SetupType.heading)
            HStack(alignment: .center, spacing: 12) {
                Text("“\(Self.prompt)”").font(SetupType.bodySemibold).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                SetupButton(title: copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.prompt, forType: .string)
                    copied = true
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.soft))
            Text("Anything works: bank and card statements, pay statements, utility bills and a mortgage statement, as PDFs or downloads. Your files go to your AI provider when you hand them over. Financy itself sends nothing, and the assistant can’t read your balances back out of Financy unless you turn that on in Settings.")
                .font(SetupType.small).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line, lineWidth: 1))
    }

    // MARK: 3

    var check: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("3. Check what it did").font(SetupType.label).foregroundStyle(Palette.faint).padding(.bottom, 8)
            Hairline()
            if let list = model.checklist, !list.isWaiting {
                ForEach(list.rows) { row in
                    SetupCheckRow(row: row) { review in
                        switch review {
                        case .province: model.step = .province
                        case .regular: model.step = .regular
                        }
                    }
                    Hairline()
                }
            } else {
                Text("Nothing yet. This list fills in as your assistant works, and you can leave this window open while it does.")
                    .foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 16)
            }
        }
    }
}

/// One part of the household in the assistant's list: what's there, where it stands, and a way to look when
/// it's waiting for the person.
struct SetupCheckRow: View {
    var row: SetupChecklist.Row
    var review: (SetupChecklist.Review) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(SetupType.bodySemibold)
                Text(row.detail).font(SetupType.detail).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch row.mark {
            case .done: Tag(text: "Done", tone: .accent)
            case .needsYou: Tag(text: "Needs your OK", tone: .warn)
            case .notYet: Tag(text: "Not yet")
            }
            if let to = row.review { SetupButton(title: "Review") { review(to) } }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 52)
    }
}
