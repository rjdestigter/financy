import Foundation
import FinanceCore

// What the phone app sends and gets back, as JSON (docs/android.md). These are the bridge's own types, never the
// engine's, so renaming something in the engine can't change the contract. Money is whole cents, days "yyyy-mm-dd",
// ids strings; a field that's absent means there's none.

/// The contract's version and the data file version this build reads.
public enum MobileContract {
    /// Raised whenever a call or a field changes in a way the phone app must know about.
    public static let version = 1
    /// The file name a receipt added on the phone is kept under.
    static let receiptFileName = "Added on the phone"
}

/// A refused call: a code the phone app acts on, and a plain sentence it can show.
struct MobileError: Error, Encodable {
    enum Code: String, Encodable {
        case badRequest, unknownCall, noSession, newerFile, unreadableFile, notFound, notAllowed, invalid, undoStale
        case `internal`
    }
    var code: Code
    var message: String
    /// For `newerFile`: the version the file says it is.
    var version: Int? = nil

    init(_ code: Code, _ message: String, version: Int? = nil) {
        self.code = code; self.message = message; self.version = version
    }

    init(_ refusal: DataFileRefusal) {
        switch refusal {
        case .newer(let v): self.init(.newerFile, refusal.errorDescription ?? "", version: v)
        default: self.init(.unreadableFile, refusal.errorDescription ?? "")
        }
    }
}

// MARK: Requests

/// What every call carries: its name, and optionally the day it is now on the phone.
struct Head: Decodable {
    var call: String
    var today: Day?
}

struct UpcomingRequest: Decodable { var days: Int }
struct LedgerRequest: Decodable { var account: UUID; var from: Day; var through: Day }
struct BudgetRequest: Decodable { var month: String? }
struct MarkPaidRequest: Decodable { var itemID: String; var amount: Cents?; var date: Day? }
struct ItemRequest: Decodable { var itemID: String }
struct UndoRequest: Decodable { var token: String }

struct RecordRequest: Decodable {
    var kind: Manual.Kind
    var accountID: UUID
    var toAccountID: UUID?
    var amount: Cents
    var date: Day
    var payee: String
    var categoryID: UUID?
    var memo: String?
}

extension Manual.Kind: Decodable {}

// MARK: Results

struct VersionResult: Encodable {
    var contract = MobileContract.version
    var fileVersion = AppData.currentVersion
}

struct OpenResult: Encodable {
    var session: Int
    var today: Day
    var fileVersion: Int
    /// Whether the data differs from the bytes opened: an older file brought up to date, say.
    var dirty: Bool
}

struct ContextResult: Encodable {
    struct AccountRow: Encodable {
        var id: UUID
        var name: String
        var kind: String
        var isDebt: Bool
        var countsAsCashOnHand: Bool
        /// Whether `record` takes it: not the mortgage, whose payments are marked paid.
        var takesEntries: Bool
        /// Today's balance, as the screens show it. Debts are negative.
        var balance: Cents
    }
    struct CategoryRow: Encodable {
        var id: UUID
        var name: String
        var path: String
        var parentID: UUID?
        var isIncome: Bool
        var archived: Bool
    }
    var today: Day
    var accounts: [AccountRow]
    var categories: [CategoryRow]
}

struct OverviewResult: Encodable {
    struct NextPay: Encodable { var date: Day; var amount: Cents }
    struct Low: Encodable {
        var accountID: UUID
        var date: Day
        var balance: Cents
        var alert: Cents?
        var belowAlert: Bool
        var tightFrom: Day?
    }
    var today: Day
    var cashOnHand: Cents
    var cardsOwed: Cents
    var netWorth: Cents
    /// The menu bar's figure: Budget's "Until payday", or what's left of the month.
    var safeToSpend: Cents
    var nextPay: NextPay?
    var lookAheadDays: Int
    /// The main chequing account's lowest balance within the look-ahead days.
    var lowPoint: Low?
    /// The first day within the look-ahead days the main account goes below zero.
    var belowZero: Day?
    var toReview: Int
}

struct UpcomingRow: Encodable {
    var id: String
    var date: Day
    /// The day it's expected on as scheduled (a payment moved by hand, the day it was moved to), before a weekend or
    /// holiday moves it: the day it was due when it's late.
    var due: Day
    var name: String
    var detail: String
    var amount: Cents
    var accountID: UUID
    var toAccountID: UUID?
    var categoryID: UUID?
    var source: String
    var isLate: Bool
    var isEstimate: Bool
    var isTransfer: Bool
    var skipped: Bool
    var canMark: Bool
    var canSkip: Bool
    /// "paid", "received" or "done", for "Mark as …".
    var verb: String?
}

struct UpcomingResult: Encodable {
    var today: Day
    var through: Day
    var items: [UpcomingRow]
}

struct LedgerResult: Encodable {
    struct Row: Encodable {
        var id: String
        var date: Day
        var name: String
        var detail: String
        var amount: Cents
        /// The bank's balance after a recorded row, or the forecast's at the end of an expected row's day.
        var balance: Cents?
        var status: String
        var categoryID: UUID?
        var isTransfer: Bool
        var transactionID: UUID?
        /// An expected row's item, for markPaid, skip and unskip.
        var itemID: String?
        var skipped: Bool
        var isManual: Bool
    }
    var account: UUID
    var from: Day
    var through: Day
    /// The last day the forecast covers: expected rows stop there.
    var forecastThrough: Day
    var rows: [Row]
}

struct BudgetResult: Encodable {
    struct Pace: Encodable {
        var status: PaceStatus
        var expectedByToday: Cents
        var daysLeft: Int
        var perWeek: Cents
        var dayOfMonth: Int
    }
    struct Payment: Encodable { var id: String; var date: Day; var name: String; var amount: Cents; var isPaid: Bool }
    struct UntilPay: Encodable {
        var payday: Day
        var pay: Cents
        var days: Int
        var toSpend: Cents
        var perDay: Cents
        var toSavings: Cents
        var goingOut: [Payment]
    }
    struct Pot: Encodable {
        var categoryID: UUID
        var name: String
        var path: String
        var monthly: Cents
        var balance: Cents
        var spentThisMonth: Cents
        var target: Cents?
        var due: Day?
        var short: Cents
        var neededMonthly: Cents?
        var onTrack: Bool
    }
    var month: String
    var income: Cents
    var budgeted: Cents
    var spent: Cents
    var scheduled: Cents
    var yoursToSpend: Cents
    var left: Cents
    var pace: Pace
    var untilPayday: UntilPay?
    var pots: [Pot]
}

/// `BudgetPace.Status` as a tagged object: `{"kind": "fast", "by": 1234, "mostly": "Groceries"}`.
struct PaceStatus: Encodable {
    var status: BudgetPace.Status

    private enum Keys: String, CodingKey { case kind, by, left, mostly }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch status {
        case .ahead: try c.encode("ahead", forKey: .kind)
        case .finished(let left): try c.encode("finished", forKey: .kind); try c.encode(left, forKey: .left)
        case .over(let by): try c.encode("over", forKey: .kind); try c.encode(by, forKey: .by)
        case .fast(let by, let mostly):
            try c.encode("fast", forKey: .kind); try c.encode(by, forKey: .by); try c.encodeIfPresent(mostly, forKey: .mostly)
        case .slow(let by): try c.encode("slow", forKey: .kind); try c.encode(by, forKey: .by)
        case .onPace: try c.encode("onPace", forKey: .kind)
        case .nothingToSpend: try c.encode("nothingToSpend", forKey: .kind)
        }
    }
}

/// What a change did: the token that undoes it, and whether the data now differs from the bytes last handed out.
struct ChangeResult: Encodable {
    var undo: String?
    var dirty: Bool
    var transactionIDs: [UUID]? = nil
    var date: Day? = nil
    var amount: Cents? = nil
    var receipt: ReceiptOutcomeRow? = nil
    var recorded: [Recorded]? = nil

    struct Recorded: Encodable { var itemID: String; var name: String; var date: Day; var amount: Cents }
}

struct ReceiptOutcomeRow: Encodable {
    /// "matched", "waiting" (for the statement with that purchase) or "updated" (read before; replaced).
    var kind: String
    var transactionID: UUID?

    init(_ o: ReceiptOutcome) {
        switch o {
        case .matched(let id): kind = "matched"; transactionID = id
        case .waiting: kind = "waiting"; transactionID = nil
        case .updated(let id): kind = "updated"; transactionID = id
        }
    }
}
