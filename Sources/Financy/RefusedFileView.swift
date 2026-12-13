import SwiftUI
import AppKit
import FinanceCore

/// Shown in place of the app when its data file wasn't read (`Store.refusal`): what's wrong, that the file and its
/// backup aren't changed, and the ways on. None of the screens are offered: a change made on them couldn't be saved.
struct RefusedFileView: View {
    @Environment(Store.self) private var store
    let refusal: DataFileRefusal

    var body: some View {
        VStack {
            // Why a way on didn't work: a profile that couldn't be opened, a file that couldn't be opened as one.
            if let m = store.message { Banner(text: m) { store.message = nil }.frame(maxWidth: 620 + 2 * Metrics.pagePadding) }
            Spacer()
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: newer ? "arrow.up.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.warn).font(.system(size: 22)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    Text(title).font(Typo.section)
                    Text(explanation).fixedSize(horizontal: false, vertical: true)
                    Text("Financy hasn't changed this file or its backup, and won't: it saves nothing until it's opened on a file it can read. Files in the Inbox folder wait there, and AI assistants are told why they can't help.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text(store.dataFileURL.path).font(Typo.secondary).foregroundStyle(Palette.mute).textSelection(.enabled)
                    if case .unreadable(let detail) = refusal {
                        Text(detail).font(Typo.secondary).foregroundStyle(Palette.mute).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 10) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.dataFileURL]) }
                            .buttonStyle(.borderedProminent)
                        if !otherProfiles.isEmpty {
                            Menu("Open Another Profile") {
                                ForEach(otherProfiles) { p in
                                    Button(p.name + (p.demo ? " (demo)" : "")) { ProfileActions.open(p.id, from: store) }
                                }
                            }
                            .fixedSize()
                        }
                        Button("Quit Financy") { NSApp.terminate(nil) }
                    }
                    .controlSize(.large)
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(Typo.body).foregroundStyle(Palette.ink)
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.warnSoft))
            .frame(maxWidth: 620)
            Spacer()
        }
        .padding(Metrics.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.bg.ignoresSafeArea())
        .tint(Palette.acc)
        .navigationTitle("Financy")
    }

    var newer: Bool { if case .newer = refusal { true } else { false } }

    var title: String {
        newer ? "This data file is from a newer Financy" : "Financy couldn't read this data file"
    }

    var explanation: String {
        switch refusal {
        case .newer(let v):
            "A newer version of the app saved it (file version \(v); this one reads up to \(AppData.currentVersion)). Update Financy to open it."
        default:
            "It may be damaged, or edited by hand. Nothing from it is shown here."
        }
    }

    /// The profiles to open instead. A test copy has none.
    var otherProfiles: [Profile] {
        guard let here = store.profile else { return [] }
        return ProfileStore.standard.load().profiles.filter { $0.id != here.id }
    }
}
