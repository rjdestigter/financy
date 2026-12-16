import Foundation
import FinanceCore

/// Bank files imported from the Downloads folder on their own (#374): only a file that matches an account goes in,
/// once, all or nothing; with the setting off nothing is watched, and a test copy never watches the real Downloads.
/// Each folder here is a temporary one of made-up files. Every payee, number and amount is made up.
struct DownloadsImportChecks {
    let today = AppStates.today

    /// A card statement for the demo's Rewards Visa, whose import key is its last four digits.
    func visaOFX(last4: String = "4510", rows: [(String, String, String)] = [("20261205", "-23.40", "MADE-UP BAKERY"),
                                                                            ("20261206", "-61.15", "MADE-UP HARDWARE")],
                 balance: (amount: String, asOf: String)? = nil) -> String {
        let trns = rows.enumerated().map { i, r in
            "<STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>\(r.0)</DTPOSTED><TRNAMT>\(r.1)</TRNAMT><FITID>DL-\(last4)-\(i)</FITID>"
                + "<NAME>\(r.2)</NAME></STMTTRN>"
        }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <?OFX OFXHEADER="200" VERSION="211" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>
        <OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CURDEF>CAD</CURDEF>
        <CCACCTFROM><ACCTID>45000000000\(last4)</ACCTID></CCACCTFROM>
        <BANKTRANLIST>
        \(trns)
        </BANKTRANLIST>
        \(balance.map { "<LEDGERBAL><BALAMT>\($0.amount)</BALAMT><DTASOF>\($0.asOf)</DTASOF></LEDGERBAL>" } ?? "")
        </CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>
        """
    }

    func folder(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func write(_ text: String, _ name: String, in dir: URL) -> URL {
        let u = dir.appendingPathComponent(name)
        try? Data(text.utf8).write(to: u)
        return u
    }

    let start = Date(timeIntervalSince1970: 1_796_000_000)

    /// One look at the folder `after` seconds from `start`: imports what's ready as the app does
    /// (`Store.importDownloads`), and returns the names imported.
    func look(_ watch: inout DownloadsWatch, _ dir: URL, at after: TimeInterval, into data: inout AppData) -> [String] {
        var names: [String] = []
        for f in watch.ready(DownloadsFolder(url: dir).files() ?? [], now: start.addingTimeInterval(after)) {
            guard let raw = try? Data(contentsOf: f.url), let text = BankFormats.text(from: raw) else { continue }
            guard data.importFromDownloads(text, fileName: f.url.lastPathComponent, today: today) != nil else {
                if data.downloadMatch(text) != nil { watch.alreadyHere(f) }
                continue
            }
            names.append(f.url.lastPathComponent)
        }
        return names
    }

    /// A matching file is imported once: on the second look that finds it unchanged, with its line under Recent
    /// imports, and its amounts added to the card and nothing else. Saved again, it adds nothing.
    func matchingFileImportedOnce() {
        var data = Demo.make(today: today)
        guard let visa = data.accounts.first(where: { $0.importKey == "4510" }) else { return expect(false, "no Visa") }
        let dir = folder("once")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = write(visaOFX(), "statement.ofx", in: dir)
        let bytes = try? Data(contentsOf: file)
        let before = data
        var watch = DownloadsWatch()

        expect(look(&watch, dir, at: 0, into: &data).isEmpty, "the first look waits for the file to stay put")
        expect(look(&watch, dir, at: 1, into: &data).isEmpty, "looks close together don't hurry it")
        expect(look(&watch, dir, at: DownloadsWatch.settle, into: &data) == ["statement.ofx"])
        let added = data.transactions.filter { t in !before.transactions.contains { $0.id == t.id } }
        expect(added.count == 2 && added.allSatisfy { $0.accountID == visa.id }, "\(added.map(\.payee))")
        expect(added.map(\.amount).sorted() == [-6_115, -2_340], "\(added.map(\.amount))")
        // Money is conserved: the transactions grew by exactly the file's amounts.
        let sum: (AppData) -> Cents = { $0.transactions.reduce(0) { $0 + $1.amount } }
        expect(sum(data) - sum(before) == -8_455, "\(sum(data) - sum(before))")
        expect(data.imports.count == before.imports.count + 1 && data.imports[0].fileName == "statement.ofx"
               && data.imports[0].added == 2 && data.imports[0].accountIDs == [visa.id], "\(data.imports.first.map { "\($0)" } ?? "")")
        expect(data.accounts.map(\.id) == before.accounts.map(\.id), "no account made")

        // Looked at again, it isn't taken twice; and the file is where it was, as it was.
        let once = data
        expect(look(&watch, dir, at: 10, into: &data).isEmpty && data.transactions == once.transactions && data.imports == once.imports)
        expect(FileManager.default.fileExists(atPath: file.path) && (try? Data(contentsOf: file)) == bytes, "the file is left as it is")

        // The same statement saved again, under another name too: its rows are here, so nothing is added or listed.
        _ = write(visaOFX(), "statement (1).ofx", in: dir)
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: file.path)
        _ = look(&watch, dir, at: 20, into: &data)
        expect(look(&watch, dir, at: 30, into: &data).isEmpty, "a re-saved file adds nothing")
        expect(data.transactions == once.transactions && data.imports == once.imports, "\(data.imports.count) imports")

        // Undone, the statement and its copies stay out after a restart: none of them brings the rows back.
        watch.undo([])
        data = before
        var restarted = DownloadsWatch(undone: watch.undone)
        expect(look(&restarted, dir, at: 40, into: &data).isEmpty && look(&restarted, dir, at: 50, into: &data).isEmpty)
        expect(data == before, "\(data.transactions.count - before.transactions.count) rows came back")
    }

    /// The card's statement downloaded again with a later balance, its rows all here already: it goes in once, for its
    /// balance alone, with nothing added. The same file again, or one whose balance is no later, is left alone.
    func laterBalanceImportedOnce() {
        var data = Demo.make(today: today)
        guard let i = data.accounts.firstIndex(where: { $0.importKey == "4510" }) else { return expect(false, "no Visa") }
        let visa = data.accounts[i].id
        data.accounts[i].balanceDate = Day(2026, 12, 1)
        expect(data.importFromDownloads(visaOFX(), fileName: "statement.ofx", today: today)?.outcome.record.added == 2)
        let first = data
        // Its balance as of the day it already has: nothing new, so nothing changes.
        let sameDay = visaOFX(balance: ("-1200.00", "20261201"))
        expect(data.importFromDownloads(sameDay, fileName: "statement (1).ofx", today: today) == nil && data == first)

        let later = visaOFX(balance: ("-1234.56", "20261207"))
        let taken = data.importFromDownloads(later, fileName: "statement (2).ofx", today: today)
        expect(taken?.outcome.record.added == 0 && taken?.outcome.laterBalances == [visa], "\(String(describing: taken?.outcome))")
        expect(data.account(visa)?.balance == -123_456 && data.account(visa)?.balanceDate == today)
        // Money is conserved: no entry was added or changed, only the card's balance as the bank gives it.
        let entries = { (d: AppData) in d.transactions.map { "\($0.id)|\($0.date)|\($0.amount)" } }
        expect(entries(data) == entries(first), "an entry changed")
        let after = data
        expect(data.importFromDownloads(later, fileName: "statement (3).ofx", today: today) == nil && data == after, "taken twice")
    }

    /// A file that matches no account, or matches only by a guess, is left alone, and nothing in the household
    /// changes. So is a file with rows for an account that's here and one that isn't: never half-imported.
    func nonMatchingFileLeftAlone() {
        let d = Demo.make(today: today)
        let unknownCard = visaOFX(last4: "9999")
        // Headings no reader knows: a drop on the window works out the columns and makes an account for it.
        let otherBank = "Date,Description,Withdrawals,Deposits,Balance\n2026-12-01,MADE-UP RENT,1650.00,,1830.12\n"
        // No headings and no account column: a drop places it in the account it's most like.
        let unnamed = "2026-12-04,MADE-UP COFFEE,12.00,\n2026-12-05,MADE-UP BOOKS,18.40,\n"
        // One row for the demo's chequing, one for an account that isn't here.
        let mixed = "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\",\"Balance\"\n"
            + "\"chq-4821\",12/05/2026,\"MADE-UP GROCER\",,45.10,,\n\"zzz-0000\",12/05/2026,\"MADE-UP CAFE\",,4.50,,\n"
        // The same, its unknown row stopping short: a reader that skipped it would take the rest.
        let short = "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\",\"Balance\"\n"
            + "\"chq-4821\",12/05/2026,\"MADE-UP GROCER\",,45.10,,\n\"zzz-0000\",12/05/2026,\"MADE-UP CAFE\",,4.50\n"
        for (name, text) in [("short row", short), ("unknown card", unknownCard), ("other bank", otherBank), ("unnamed", unnamed), ("mixed", mixed),
                             ("not a statement", "Just some notes.\n"), ("empty", "")] {
            var data = d
            expect(data.downloadMatch(text) == nil, name)
            expect(data.importFromDownloads(text, fileName: "\(name).csv", today: today) == nil, name)
            expect(data == d, "\(name): nothing changes")
        }
        // The folder's other files are never read: subfolders, hidden files, downloads still in progress, other kinds,
        // and files too big.
        let dir = folder("alone")
        defer { try? FileManager.default.removeItem(at: dir) }
        let sub = dir.appendingPathComponent("Bank", isDirectory: true)
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        _ = write(visaOFX(), "statement.ofx", in: sub)
        _ = write(visaOFX(), ".statement.ofx", in: dir)
        _ = write(visaOFX(), "statement.ofx.crdownload", in: dir)
        _ = write(visaOFX(), "statement.pdf", in: dir)
        _ = write(String(repeating: "x", count: DownloadsFolder.largestFile + 1), "huge.csv", in: dir)
        let kept = write(unknownCard, "Other.QFX", in: dir)
        let listed = DownloadsFolder(url: dir).files()?.map(\.url.lastPathComponent)
        expect(listed == ["Other.QFX"], "\(String(describing: listed))")
        expect(DownloadsFolder(url: dir.appendingPathComponent("gone")).files() == nil, "an unreadable folder is said, not empty")
        var data = d, watch = DownloadsWatch()
        expect(look(&watch, dir, at: 0, into: &data).isEmpty && look(&watch, dir, at: 10, into: &data).isEmpty && data == d)
        expect(FileManager.default.fileExists(atPath: kept.path), "left where it is")
    }

    /// The watch reads a full folder a few files a look, and never takes again a file whose import was undone, as it
    /// is, after a restart too; saved again, it's a new file. Undone files gone from the folder are forgotten.
    func watchPacesAndKeepsUndo() {
        let files = (0..<7).map { i in
            DownloadsFolder.Seen(url: URL(fileURLWithPath: "/made-up/Downloads/s\(i).ofx"), modified: start, size: 100 + i)
        }
        var watch = DownloadsWatch()
        expect(watch.ready(files, now: start).isEmpty)
        let first = watch.ready(files, now: start.addingTimeInterval(DownloadsWatch.settle))
        let second = watch.ready(files, now: start.addingTimeInterval(10))
        let third = watch.ready(files, now: start.addingTimeInterval(15))
        expect(first.count == DownloadsWatch.perLook && second.count == DownloadsWatch.perLook && third.count == 1,
               "\(first.count) \(second.count) \(third.count)")
        expect(Set(first + second + third) == Set(files) && watch.ready(files, now: start.addingTimeInterval(20)).isEmpty)

        watch.undo([files[0]])
        var restarted = DownloadsWatch(undone: watch.undone)
        _ = restarted.ready(files, now: start)
        let again = restarted.ready(files, now: start.addingTimeInterval(DownloadsWatch.settle))
        expect(!again.contains(files[0]) && again.count == DownloadsWatch.perLook, "\(again.map { $0.url.lastPathComponent })")
        var resaved = files
        resaved[0].modified = start.addingTimeInterval(60)
        var later = DownloadsWatch(undone: watch.undone)
        _ = later.ready([resaved[0]], now: start.addingTimeInterval(60))
        expect(later.ready([resaved[0]], now: start.addingTimeInterval(70)) == [resaved[0]], "saved again, it's new")
        expect(later.undone.isEmpty, "the undone copy is gone from the folder, and forgotten")
    }

    /// With the setting off nothing is watched. A test copy watches only the folder its environment names, never the
    /// real Downloads; the app itself watches Downloads only while the setting is on.
    func settingOffWatchesNothing() {
        let real = URL(fileURLWithPath: "/Users/made-up/Downloads", isDirectory: true)
        let test = ["FINANCES_DOWNLOADS": "/tmp/made-up-downloads"]
        var off = Settings()
        expect(off.importFromDownloads == nil, "off by default")
        expect(DownloadsFolder.watched(off, testCopy: false, environment: [:], downloads: real) == nil)
        expect(DownloadsFolder.watched(off, testCopy: true, environment: test, downloads: real) == nil)
        off.importFromDownloads = false
        expect(DownloadsFolder.watched(off, testCopy: false, environment: [:], downloads: real) == nil)

        var on = Settings()
        on.importFromDownloads = true
        expect(DownloadsFolder.watched(on, testCopy: false, environment: [:], downloads: real)?.url == real)
        expect(DownloadsFolder.watched(on, testCopy: true, environment: [:], downloads: real) == nil, "a test copy never watches Downloads")
        expect(DownloadsFolder.watched(on, testCopy: true, environment: ["FINANCES_DOWNLOADS": ""], downloads: real) == nil)
        expect(DownloadsFolder.watched(on, testCopy: true, environment: test, downloads: real)?.url.path == "/tmp/made-up-downloads")
    }

    /// A file written before the setting reads with it off, and a file with it off is saved as before, without the key.
    func oldFileReadsAsNow() {
        let d = Demo.make(today: today)
        do {
            let text = String(decoding: try JSONEncoder().encode(d), as: UTF8.self)
            expect(!text.contains("importFromDownloads"), "saved as before while off")
            let back = try JSONDecoder().decode(AppData.self, from: Data(text.utf8))
            expect(back.settings.importFromDownloads == nil && back.settings == d.settings)
        } catch { expect(false, "\(error)") }
    }

    /// The setting survives a save and reload of the data file, under its own name.
    func survivesSaveAndReload() {
        var d = Demo.make(today: today)
        d.settings.importFromDownloads = true
        let dir = folder("file")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        do {
            try file.save(d)
            let text = try String(contentsOf: dir.appendingPathComponent("finances.json"), encoding: .utf8)
            expect(text.contains("\"importFromDownloads\" : true"), "kept under its own name")
            let back = try file.load()
            expect(back.settings.importFromDownloads == true && back.settings == d.settings)
        } catch { expect(false, "\(error)") }
    }
}

extension DownloadsImportChecks: CheckList {
    static var checks: [Check] {
        [
            ("matchingFileImportedOnce", { DownloadsImportChecks().matchingFileImportedOnce() }),
            ("laterBalanceImportedOnce", { DownloadsImportChecks().laterBalanceImportedOnce() }),
            ("nonMatchingFileLeftAlone", { DownloadsImportChecks().nonMatchingFileLeftAlone() }),
            ("watchPacesAndKeepsUndo", { DownloadsImportChecks().watchPacesAndKeepsUndo() }),
            ("settingOffWatchesNothing", { DownloadsImportChecks().settingOffWatchesNothing() }),
            ("oldFileReadsAsNow", { DownloadsImportChecks().oldFileReadsAsNow() }),
            ("survivesSaveAndReload", { DownloadsImportChecks().survivesSaveAndReload() }),
        ]
    }
}
