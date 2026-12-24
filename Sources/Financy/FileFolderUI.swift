import SwiftUI
import AppKit
import FinanceCore

/// Keeping a household's file in a folder the person picks, like Google Drive, so their phone can open it too
/// (`ProfileStore.moveFile`). Each way saves first, moves, and opens the app again on the file where it is now.
@MainActor
enum FileFolderActions {
    static var profiles: ProfileStore { .standard }

    static let explanation = "Keep this household's file in a folder you choose, like Google Drive, so your phone can open it too. " +
        "Your bills and receipts stay on this Mac."

    static func chooseFolder(_ store: Store) {
        guard let p = store.profile else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Keep It Here"
        panel.message = "Choose a folder for “\(p.name)”, like one in Google Drive. Financy copies its file there, and keeps the " +
            "one it has now, renamed, in case you need it."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        // Not saved (changed somewhere else, or couldn't be written): the app stays, to say so, and nothing moves.
        guard store.saveNow(strict: true) else { return }
        do { finish(try profiles.moveFile(p.id, to: folder), store) }
        catch FileFolderRefusal.fileAlreadyThere(let there) { offerFileThere(there, store) }
        catch { store.message = error.localizedDescription }
    }

    /// The folder has a Financy file already: it's never saved over, but it can be this household's file.
    static func offerFileThere(_ there: URL, _ store: Store) {
        guard let p = store.profile else { return }
        let a = NSAlert()
        a.messageText = "There's already a Financy file in “\(there.deletingLastPathComponent().lastPathComponent)”"
        a.informativeText = "It was last changed \(changed(there)). Financy won't save over it. You can use that file for " +
            "“\(p.name)” from now on (the one it has now is kept, renamed), or choose another folder."
        a.addButton(withTitle: "Use That File")
        a.addButton(withTitle: "Choose Another Folder…")
        a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn:
            do { finish(try profiles.useFile(p.id, in: there.deletingLastPathComponent()), store) }
            catch { store.message = error.localizedDescription }
        case .alertSecondButtonReturn: chooseFolder(store)
        default: return
        }
    }

    static func moveBack(_ store: Store) {
        guard let p = store.profile, let folder = store.keptIn else { return }
        let a = NSAlert()
        a.messageText = "Keep “\(p.name)” on this Mac again?"
        a.informativeText = "Financy copies its file back to this Mac and renames the one in “\(folder.lastPathComponent)”, so your " +
            "phone stops changing a file this Mac no longer reads. To use it on your phone again, choose a shared folder again."
        a.addButton(withTitle: "Keep It on This Mac")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn, store.saveNow(strict: true) else { return }
        do { finish(try profiles.moveBack(p.id), store) } catch { store.message = error.localizedDescription }
    }

    /// For a folder that's gone: the same folder found again, or another one with the household's file in it.
    static func findFolder(_ store: Store) {
        guard let p = store.profile else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose the folder with “\(p.name)”'s finances.json in it."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do { finish(try profiles.useFile(p.id, in: folder), store) }
        catch FileFolderRefusal.sameFolder { ProfileActions.relaunch() }
        catch { store.message = error.localizedDescription }
    }

    static func useCopyLeftOnMac(_ copy: URL, _ store: Store) {
        guard let p = store.profile else { return }
        let a = NSAlert()
        a.messageText = "Use the copy left on this Mac?"
        a.informativeText = "It's from \(changed(copy)). Changes made since then, on this Mac or your phone, aren't in it. " +
            "“\(p.name)” is kept on this Mac from now on; the file in the missing folder isn't changed if it comes back."
        a.alertStyle = .warning
        a.addButton(withTitle: "Use the Copy")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do { finish(try profiles.useCopyLeftOnMac(p.id, copy: copy), store) } catch { store.message = error.localizedDescription }
    }

    /// Says a problem left after the move (the old file not renamed), then opens the app again on the file.
    static func finish(_ move: FileMove, _ store: Store) {
        if let problem = move.problem {
            let a = NSAlert()
            a.messageText = "Moved, with one thing to tidy up"
            a.informativeText = "This household's file is now \(move.file.path).\n\n\(problem)"
            a.runModal()
        }
        ProfileActions.relaunch()
    }

    static func changed(_ url: URL) -> String {
        guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return "at a time Financy can't tell"
        }
        return date.formatted(date: .long, time: .shortened)
    }
}

/// Settings › Privacy and data: where this household's file is kept, and the ways to change it. Not for a test copy on its
/// own data file, which has no household to move.
struct FileFolderRow: View {
    @Environment(Store.self) private var store

    var body: some View {
        if store.profile != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("Where this household's file is kept").font(Typo.bodyMedium).foregroundStyle(Palette.ink)
                Text(FileFolderActions.explanation)
                    .font(Typo.secondary).foregroundStyle(Palette.mute).lineSpacing(2)
                    .frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                if let folder = store.keptIn {
                    Text("In “\(folder.lastPathComponent)”. Whatever syncs that folder has a copy of it.")
                        .font(Typo.body).foregroundStyle(Palette.ink)
                } else {
                    Text("On this Mac.").font(Typo.body).foregroundStyle(Palette.ink)
                }
                HStack(spacing: 8) {
                    Button(store.keptIn == nil ? "Keep It in a Folder…" : "Keep It in Another Folder…") {
                        FileFolderActions.chooseFolder(store)
                    }
                    if store.keptIn != nil {
                        Button("Keep It on This Mac Again…") { FileFolderActions.moveBack(store) }
                    }
                }
            }
            .padding(.top, 8)
        }
    }
}

/// Shown in place of the app when the folder picked for the household's file isn't there: named, with the ways on.
/// Nothing is made in its place and nothing is saved, so an older file is never opened without being asked for.
struct MissingFolderView: View {
    @Environment(Store.self) private var store
    let folder: String

    var url: URL { URL(fileURLWithPath: folder, isDirectory: true) }
    var copy: URL? { store.profile.flatMap { FileFolderActions.profiles.copiesLeftOnMac($0.id).first } }

    var body: some View {
        VStack {
            if let m = store.message { Banner(text: m) { store.message = nil }.frame(maxWidth: 620 + 2 * Metrics.pagePadding) }
            Spacer()
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "folder.badge.questionmark")
                    .foregroundStyle(Palette.warn).font(.system(size: 22)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Financy can't find the folder “\(url.lastPathComponent)”").font(Typo.section)
                    Text("This household's file is kept there. The folder may have been moved or renamed, or the app that syncs " +
                         "it, like Google Drive, isn't running. Financy hasn't made a new file in its place, and saves nothing " +
                         "until it finds the file.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text(folder).font(Typo.secondary).foregroundStyle(Palette.mute).textSelection(.enabled)
                    HStack(spacing: 10) {
                        Button("Try Again") { ProfileActions.relaunch() }.buttonStyle(.borderedProminent)
                        Button("Choose the Folder…") { FileFolderActions.findFolder(store) }
                        if !otherProfiles.isEmpty {
                            Menu("Open Another Household") {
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
                    if let copy {
                        Divider().padding(.vertical, 4)
                        Text("A copy was left on this Mac when the file was moved, from \(FileFolderActions.changed(copy)). " +
                             "Changes made since then aren't in it.")
                            .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                        Button("Use the Copy Left on This Mac…") { FileFolderActions.useCopyLeftOnMac(copy, store) }
                    }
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

    var otherProfiles: [Profile] {
        guard let here = store.profile else { return [] }
        return ProfileStore.standard.load().profiles.filter { $0.id != here.id }
    }
}
