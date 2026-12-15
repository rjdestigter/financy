import Foundation
import FinanceCore

/// Each account's download page (#373): only https links are kept, a file from before the field reads as it did, and
/// the link survives a save and reload. Made-up addresses only.
struct DownloadPageChecks {
    func link(_ text: String) -> String? { Account.downloadURL(from: text)?.absoluteString }

    /// Links that are kept, as they're kept; and the site the menu names.
    func example() {
        expect(link("https://example.com/statements") == "https://example.com/statements")
        // Typed without a scheme, as an address bar shows it: taken as https. Spaces around it are dropped.
        expect(link("  example.com/statements ") == "https://example.com/statements", "\(String(describing: link("  example.com/statements ")))")
        expect(link("bank.example.com:8443/download") == "https://bank.example.com:8443/download")
        expect(link("HTTPS://bank.example.com/x") != nil)

        var a = Account(name: "Made-up Visa", kind: .creditCard, balance: -1_000, balanceDate: Day(2026, 12, 7))
        expect(a.downloadURL == nil && a.downloadSite == nil)
        a.downloadPage = "https://www.Example.com/cards/statements"
        expect(a.downloadSite == "example.com", "\(String(describing: a.downloadSite))")
        a.downloadPage = "https://bank.example.com/download"
        expect(a.downloadSite == "bank.example.com" && a.downloadURL?.absoluteString == "https://bank.example.com/download")
    }

    /// Anything but an https link to a site is refused, and a refused link saved in a file is treated as none.
    func refusesNonHTTPS() {
        let refused: [(String, Account.DownloadPageProblem)] = [
            ("http://example.com/statements", .notHTTPS),
            ("ftp://example.com/statements", .notHTTPS),
            ("file:///Users/made-up/statement.csv", .notHTTPS),
            ("javascript:alert(1)", .notHTTPS),
            ("localhost:8000", .notHTTPS),
            ("https://made-up:secret@example.com/statements", .signInDetails),
            ("https://example.com@evil.example/statements", .signInDetails),
            ("https://", .unreadable),
            ("https:example.com", .unreadable),
            ("", .unreadable),
            ("   ", .unreadable),
            ("example .com", .unreadable),
        ]
        for (text, problem) in refused {
            let got = Account.checkDownloadPage(text)
            expect(got == .failure(problem), "\(text): \(got)")
            expect(Account.downloadURL(from: text) == nil, text)
        }
        // Edited into the file by hand: no link is offered, and the file is left as it is.
        var a = Account(name: "Made-up Chequing", kind: .chequing, balance: 1_000, balanceDate: Day(2026, 12, 7))
        a.downloadPage = "http://example.com/statements"
        expect(a.downloadURL == nil && a.downloadSite == nil && a.downloadPage == "http://example.com/statements")
    }

    /// A file written before the field reads with no link on any account, and an account without one is saved as
    /// before, without the key.
    func oldFileReadsAsNow() {
        let d = Demo.make(today: AppStates.today)
        do {
            let text = String(decoding: try JSONEncoder().encode(d), as: UTF8.self)
            expect(!text.contains("downloadPage"), "an account without a page is saved as before")
            let back = try JSONDecoder().decode(AppData.self, from: Data(text.utf8))
            expect(back.accounts == d.accounts && back.accounts.allSatisfy { $0.downloadPage == nil })
        } catch { expect(false, "\(error)") }
    }

    /// The link survives a save and reload of the data file, under its own name.
    func survivesSaveAndReload() {
        var d = Demo.make(today: AppStates.today)
        guard let i = d.accounts.firstIndex(where: { $0.kind == .creditCard }) else { return expect(false, "no card") }
        d.accounts[i].downloadPage = Account.downloadURL(from: "example.com/cards/statements")?.absoluteString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("download-page-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        do {
            try file.save(d)
            let text = try String(contentsOf: dir.appendingPathComponent("finances.json"), encoding: .utf8)
            expect(text.contains("\"downloadPage\" : \"https:\\/\\/example.com\\/cards\\/statements\"")
                   || text.contains("\"downloadPage\" : \"https://example.com/cards/statements\""), "kept under its own name")
            let back = try file.load()
            expect(back.accounts == d.accounts, "accounts changed")
            expect(back.accounts[i].downloadURL?.absoluteString == "https://example.com/cards/statements"
                   && back.accounts[i].downloadSite == "example.com")
        } catch { expect(false, "\(error)") }
    }
}

extension DownloadPageChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { DownloadPageChecks().example() }),
            ("refusesNonHTTPS", { DownloadPageChecks().refusesNonHTTPS() }),
            ("oldFileReadsAsNow", { DownloadPageChecks().oldFileReadsAsNow() }),
            ("survivesSaveAndReload", { DownloadPageChecks().survivesSaveAndReload() }),
        ]
    }
}
