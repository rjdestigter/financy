import FinanceCore
import Foundation

/// A data file changed somewhere else (a phone on the same shared folder) since the app read it is never saved over:
/// what the app had goes to a new copy beside it (`DataFile.save`, `ChangedElsewhere`).
struct SharedFileChecks {
    let today = Day(2026, 12, 7)
    /// 7 Dec 2026, 19:42 local time, which the copy's name is in.
    let when = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 19, minute: 42))!

    func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    func backup(_ url: URL) -> URL { url.deletingPathExtension().appendingPathExtension("backup.json") }
    func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }
    func names(_ dir: URL) -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []) }

    /// The made-up household with one account added, named for who made the change.
    func with(_ name: String, balance: Int) -> AppData {
        var d = Seed.blank(today: today)
        d.accounts.append(Account(name: name, kind: .chequing, balance: balance, balanceDate: today))
        return d
    }

    /// Saves `data` and returns the copy it was kept in instead, or nil when it went to the file.
    func copyFrom(_ file: DataFile, _ data: AppData) throws -> URL? {
        do { try file.save(data, at: when); return nil } catch let changed as ChangedElsewhere { return changed.copy }
    }

    /// The file as it was read or last written saves over itself, again and again, with no copy made.
    func unchangedSaves() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        try DataFile(url: url).save(with("Start", balance: 100_00))
        let mac = DataFile(url: url)
        _ = try mac.load()
        expect(!mac.changedElsewhere, "a file just read counts as changed")
        for n in 1...3 { expect(try copyFrom(mac, with("Mac \(n)", balance: n * 10_00)) == nil, "save \(n) went to a copy") }
        expect(try mac.load().accounts.last?.name == "Mac 3", "the last save isn't in the file")
        expect(names(dir) == ["finances.json", "finances.backup.json"], "files: \(names(dir).sorted())")
    }

    /// A file saved somewhere else since it was read isn't saved over: it and its backup stay byte for byte, what this
    /// side had is in a new copy beside them, and once the file is opened again saving works as before. Nothing is
    /// lost: each side's account is in one of the two files.
    func changedIsKeptInACopy() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        try DataFile(url: url).save(with("Start", balance: 100_00))
        try DataFile(url: url).save(with("Before", balance: 50_00))
        let mac = DataFile(url: url)
        _ = try mac.load()
        // The phone, on the same shared file.
        let phone = DataFile(url: url)
        _ = try phone.load()
        try phone.save(with("Phone", balance: -25_50))
        let phoneBytes = bytes(url), backupBytes = bytes(backup(url))
        expect(mac.changedElsewhere, "the phone's save isn't seen")

        let copy = try copyFrom(mac, with("Mac", balance: 12_34))
        expect(copy == dir.appendingPathComponent("finances (copy 2026-12-07 19.42).json"), "copy at \(String(describing: copy))")
        expect(bytes(url) == phoneBytes, "the phone's save was written over")
        expect(bytes(backup(url)) == backupBytes, "the backup was replaced")
        let kept = try copy.map { try DataFile(url: $0).load() }
        expect(kept?.accounts.last.map { ($0.name, $0.balance) } ?? ("", 0) == ("Mac", 12_34), "the copy isn't the Mac's")
        let opened = try mac.load()
        expect(opened.accounts.last.map { ($0.name, $0.balance) } ?? ("", 0) == ("Phone", -25_50), "the phone's change isn't read")
        expect(!mac.changedElsewhere, "still changed after opening it again")
        expect(try copyFrom(mac, with("Mac again", balance: 0)) == nil, "the save after opening it again went to a copy")
        expect(try mac.load().accounts.last?.name == "Mac again", "the save after opening it again isn't in the file")
    }

    /// A transaction sheet open when the file is opened again was started on the older data: saved into the newer
    /// data it would bring back a transaction deleted elsewhere, so the app closes it unsaved. The copy keeps what the
    /// Mac had changed, and the file stays the phone's.
    func sheetOpenAcrossReopen() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        var start = with("Start", balance: 100_00)
        let account = start.accounts[0].id
        let typed = Manual.Entry(kind: .spending, accountID: account, amount: 18_40, date: today, payee: "Farmers' market")
        guard let id = Manual.record(typed, in: &start).first else { return expect(false, "nothing recorded") }
        try DataFile(url: url).save(start)
        let mac = DataFile(url: url)
        let older = try mac.load()
        guard let sheet = Manual.opened(id, in: older) else { return expect(false, "the sheet doesn't open") }
        // The phone deletes it and saves; the Mac then saves a change of its own, made before the sheet was opened.
        let phone = DataFile(url: url)
        var phoneData = try phone.load()
        Manual.delete(id, in: &phoneData)
        try phone.save(phoneData)
        let phoneBytes = bytes(url)
        var macData = older
        macData.accounts.append(Account(name: "Mac", kind: .chequing, balance: 7_25, balanceDate: today))
        let copy = try copyFrom(mac, macData)

        expect(bytes(url) == phoneBytes, "the phone's save was written over")
        let kept = try copy.map { try DataFile(url: $0).load() }
        expect(kept?.accounts.last.map { ($0.name, $0.balance) } ?? ("", 0) == ("Mac", 7_25), "the copy lost the Mac's change")
        expect(kept?.transactions.contains { $0.id == id } == true, "the copy lost the typed-in transaction")
        let newer = try mac.load()
        expect(!newer.transactions.contains { $0.id == id }, "the phone's delete isn't read")
        // Why the sheet is closed: its save would put the deleted transaction back into the newer data.
        var saved = newer
        Manual.save(sheet.entry, from: sheet, in: &saved)
        expect(saved.transactions.filter { $0.payee == "Farmers' market" && $0.amount == -18_40 }.count == 1,
               "the older sheet's save no longer brings the transaction back; the app may not need to close it")
    }

    /// The notice after opening the changes says a transaction sheet was closed only when one was.
    func reopenNoticeWording() {
        let changed = ChangedElsewhere(copy: URL(fileURLWithPath: "/x/finances (copy 2026-12-07 19.42).json"))
        let plain = "This file was changed somewhere else, so Financy opened those changes. What you just did here is kept in a "
            + "copy in the same folder: finances (copy 2026-12-07 19.42).json."
        expect(changed.notice(closedTransaction: false) == plain, changed.notice(closedTransaction: false))
        expect(changed.notice(closedTransaction: true) == plain + " The transaction you had open was closed without saving "
               + "what you typed in it, and that isn't in the copy either. Please look it over and make that change again if "
               + "it's still needed.", changed.notice(closedTransaction: true))
        let refused = "This file was changed somewhere else, so Financy didn't save over it. What you just did is kept in a copy: "
            + "finances (copy 2026-12-07 19.42).json."
        expect(changed.notice(opened: false, closedTransaction: false) == refused, changed.notice(opened: false, closedTransaction: false))
        expect(changed.notice(opened: false, closedTransaction: true).hasPrefix(refused + " The transaction you had open was closed"),
               changed.notice(opened: false, closedTransaction: true))
    }

    /// Copies kept in the same minute get names of their own, and a file already there by that name is left alone.
    func copyNamesNeverCollide() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        let taken = Data("someone's own file".utf8)
        try taken.write(to: dir.appendingPathComponent("finances (copy 2026-12-07 19.42).json"))
        try DataFile(url: url).save(with("Start", balance: 0))
        let mac = DataFile(url: url)
        _ = try mac.load()
        try DataFile(url: url).save(with("Phone", balance: 1_00))
        var copies: [URL] = []
        for n in 1...3 { if let c = try copyFrom(mac, with("Mac \(n)", balance: n)) { copies.append(c) } }
        expect(copies.map(\.lastPathComponent) == ["finances (copy 2026-12-07 19.42) 2.json", "finances (copy 2026-12-07 19.42) 3.json",
                                                   "finances (copy 2026-12-07 19.42) 4.json"], "copies: \(copies.map(\.lastPathComponent))")
        expect(bytes(dir.appendingPathComponent("finances (copy 2026-12-07 19.42).json")) == taken,
               "the file by that name was written over")
        for (n, c) in copies.enumerated() {
            expect((try? DataFile(url: c).load())?.accounts.last?.name == "Mac \(n + 1)", "\(c.lastPathComponent) holds the wrong save")
        }
    }

    /// A file that isn't there saves as before; one made somewhere else after it was looked for isn't saved over; one
    /// deleted somewhere else after it was read is made again, as nothing is written over.
    func missingSaves() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        let mac = DataFile(url: url)
        expect((try? mac.load()) == nil, "read a file that isn't there")
        expect(!mac.changedElsewhere, "a missing file counts as changed")
        expect(try copyFrom(mac, with("Mac", balance: 1_00)) == nil, "the first save went to a copy")
        expect(names(dir) == ["finances.json"], "files: \(names(dir).sorted())")

        let other = dir.appendingPathComponent("other.json")
        let late = DataFile(url: other)
        expect((try? late.load()) == nil, "read a file that isn't there")
        try DataFile(url: other).save(with("Phone", balance: 2_00))
        let phoneBytes = bytes(other)
        expect(try copyFrom(late, with("Mac", balance: 3_00)) != nil, "the file made elsewhere was saved over")
        expect(bytes(other) == phoneBytes, "the file made elsewhere was written over")

        try FileManager.default.removeItem(at: url)
        expect(!mac.changedElsewhere, "a deleted file counts as changed")
        expect(try copyFrom(mac, with("Mac again", balance: 4_00)) == nil, "the deleted file wasn't made again")
        expect(try DataFile(url: url).load().accounts.last?.name == "Mac again", "the file made again isn't the save")
    }

    /// A file that can't be read at the moment of saving (here a folder took its name) isn't saved over: the save
    /// throws, no copy is made and the backup is left as it was.
    func unreadableAtSaveIsLeft() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        try DataFile(url: url).save(with("Start", balance: 0))
        let mac = DataFile(url: url)
        _ = try mac.load()
        try mac.save(with("Mac", balance: 1_00))
        let backupBytes = bytes(backup(url))
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        do { try mac.save(with("Mac again", balance: 2_00), at: when); expect(false, "saved over a file it couldn't read") }
        catch { expect(!(error is ChangedElsewhere), "kept a copy of a save that couldn't read the file: \(error)") }
        expect(bytes(backup(url)) == backupBytes, "the backup was replaced")
        expect(names(dir) == ["finances.json", "finances.backup.json"], "files: \(names(dir).sorted())")
    }

    /// A file the app couldn't read is still refused before anything is written: no copy, its backup as it was. And a
    /// `DataFile` that hasn't read the file (Export a Copy over it) saves as before.
    func refusedAndUnreadStayAsTheyWere() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        let damaged = Data("{\"version\": 3, \"accounts\": [".utf8)
        let kept = Data("{\"an\": \"older copy\"}".utf8)
        try damaged.write(to: url)
        try kept.write(to: backup(url))
        let mac = DataFile(url: url)
        expect((try? mac.load()) == nil, "read a damaged file")
        try Data("{\"version\": 3, \"accounts\": [ {".utf8).write(to: url)
        do { try mac.save(with("Mac", balance: 1), at: when); expect(false, "saved a refused file") }
        catch { expect(error as? DataFileRefusal == .notSaved, "threw \(error)") }
        expect(bytes(backup(url)) == kept && names(dir) == ["finances.json", "finances.backup.json"], "files: \(names(dir).sorted())")

        let readable = dir.appendingPathComponent("export.json")
        try DataFile(url: readable).save(with("Before", balance: 1))
        expect(try copyFrom(DataFile(url: readable), with("Export", balance: 2)) == nil, "an export over a file went to a copy")
        expect(try DataFile(url: readable).load().accounts.last?.name == "Export", "the export isn't in the file")
    }
}

extension SharedFileChecks: CheckList {
    static var checks: [Check] {
        [
            ("unchangedSaves", { try SharedFileChecks().unchangedSaves() }),
            ("changedIsKeptInACopy", { try SharedFileChecks().changedIsKeptInACopy() }),
            ("copyNamesNeverCollide", { try SharedFileChecks().copyNamesNeverCollide() }),
            ("missingSaves", { try SharedFileChecks().missingSaves() }),
            ("unreadableAtSaveIsLeft", { try SharedFileChecks().unreadableAtSaveIsLeft() }),
            ("refusedAndUnreadStayAsTheyWere", { try SharedFileChecks().refusedAndUnreadStayAsTheyWere() }),
            ("sheetOpenAcrossReopen", { try SharedFileChecks().sheetOpenAcrossReopen() }),
            ("reopenNoticeWording", { SharedFileChecks().reopenNoticeWording() }),
        ]
    }
}
