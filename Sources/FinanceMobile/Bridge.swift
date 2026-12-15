import Foundation
import FinanceCore

/// The phone app's way into the engine: JSON in, JSON out, each answer `{"ok": true, "result": …}` or
/// `{"ok": false, "error": {"code": …, "message": …}}`. The C functions (`CFunctions.swift`) call these. The bridge
/// reads and writes no files: the phone hands in the data file's bytes and takes back the bytes to save.
public enum MobileBridge {
    /// The contract's version and the data file version this build reads. Needs no session.
    public static func version() -> String { answer { VersionResult() } }

    /// Opens a data file's bytes as a session, refusing a file a newer Financy wrote the way the Mac does.
    public static func open(_ bytes: Data, today: String) -> String {
        answer {
            let day = try day(today)
            let opened: AppData
            do { opened = try DataFile.decode(bytes) } catch let refusal as DataFileRefusal { throw MobileError(refusal) }
            return start(MobileSession(opened: opened, today: day))
        }
    }

    /// Opens the made-up demo household for that day, for "Try with a made-up household".
    public static func demo(today: String) -> String {
        answer { start(MobileSession(opened: Demo.make(today: try day(today)), today: try day(today))) }
    }

    /// One call on a session: `{"call": "overview"}`, with the call's own fields and optionally `"today"`.
    public static func call(_ session: Int, _ request: String) -> String {
        answer {
            guard let s = sessions.get(session) else { throw noSession }
            let raw = Data(request.utf8)
            let head: Head = try decode(raw)
            s.lock.lock()
            defer { s.lock.unlock() }
            if let day = head.today { s.moveOn(to: day) }
            return try dispatch(head.call, raw, s)
        }
    }

    /// The bytes to write to the data file; nil for a session that isn't open.
    public static func bytesToSave(_ session: Int) -> Data? {
        guard let s = sessions.get(session) else { return nil }
        s.lock.lock()
        defer { s.lock.unlock() }
        return try? s.bytesToSave()
    }

    /// Ends a session. Its id is never given out again.
    public static func close(_ session: Int) { sessions.remove(session) }

    // MARK: Inside

    private static let sessions = SessionTable()
    private static let noSession = MobileError(.noSession, "That household isn't open. Open it again.")

    private static func start(_ s: MobileSession) -> OpenResult {
        OpenResult(session: sessions.add(s), today: s.today, fileVersion: AppData.currentVersion, dirty: s.dirty)
    }

    private static func dispatch(_ name: String, _ raw: Data, _ s: MobileSession) throws -> any Encodable {
        switch name {
        case "context": return s.context()
        case "overview": return s.overview()
        case "upcoming": return try s.upcoming(days: (decode(raw) as UpcomingRequest).days)
        case "ledger": return try s.ledger(decode(raw))
        case "budget": return try s.budget(month: (decode(raw) as BudgetRequest).month)
        case "markPaid": return try s.markPaid(decode(raw))
        case "skip": return try s.skip(decode(raw))
        case "unskip": return try s.unskip(decode(raw))
        case "record": return try s.record(decode(raw))
        case "addReceipt": return try s.addReceipt(receiptBytes(raw))
        case "recordDue": return s.recordDue()
        case "undo": return try s.undo((decode(raw) as UndoRequest).token)
        default: throw MobileError(.unknownCall, "There's no call named “\(name)”.")
        }
    }

    private static func day(_ text: String) throws -> Day {
        guard let d = Day(iso: text) else { throw MobileError(.badRequest, "“today” should be a date like 2026-12-15.") }
        return d
    }

    private static func decode<T: Decodable>(_ raw: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: raw) } catch {
            throw MobileError(.badRequest, Receipts.describe(error))
        }
    }

    /// The request's `receipt` object, as the bytes of a receipt file (docs/receipt-format.md).
    private static func receiptBytes(_ raw: Data) throws -> Data {
        guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any], let r = obj["receipt"] as? [String: Any],
              let bytes = try? JSONSerialization.data(withJSONObject: r) else {
            throw MobileError(.badRequest, "“receipt” should be a receipt, as in the receipt file format.")
        }
        return bytes
    }

    private struct Answer<R: Encodable>: Encodable {
        var ok: Bool
        var result: R?
        var error: MobileError?
    }

    private static func answer(_ body: () throws -> any Encodable) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        func text(_ e: some Encodable) -> String? { (try? enc.encode(e)).map { String(decoding: $0, as: UTF8.self) } }
        func failed(_ e: MobileError) -> String {
            text(Answer<Int>(ok: false, result: nil, error: e)) ?? #"{"ok":false,"error":{"code":"internal","message":""}}"#
        }
        func done<R: Encodable>(_ r: R) -> String? { text(Answer(ok: true, result: r)) }
        do {
            return try done(body()) ?? failed(MobileError(.internal, "The answer couldn't be written."))
        } catch let e as MobileError {
            return failed(e)
        } catch {
            return failed(MobileError(.internal, error.localizedDescription))
        }
    }
}

/// Open sessions by id. A wrong or closed id finds nothing, rather than crashing the phone app.
final class SessionTable: @unchecked Sendable {
    private let lock = NSLock()
    private var next = 1
    private var open: [Int: MobileSession] = [:]

    func add(_ s: MobileSession) -> Int {
        lock.lock(); defer { lock.unlock() }
        let id = next
        next += 1
        open[id] = s
        return id
    }

    func get(_ id: Int) -> MobileSession? {
        lock.lock(); defer { lock.unlock() }
        return open[id]
    }

    func remove(_ id: Int) {
        lock.lock(); defer { lock.unlock() }
        open[id] = nil
    }
}
