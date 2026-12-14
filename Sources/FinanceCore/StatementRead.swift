import Foundation

/// A statement as read, with what's needed to act on it when it's a CSV the app worked out for itself.
public struct StatementRead: Sendable {
    public var format: String
    public var rows: [ParsedRow]
    /// The layout a CSV was read by, when it was guessed and not one the app or an account already had. It's
    /// kept with the account so the next file reads without guessing.
    public var layout: CSVMapping?
    /// What the guess couldn't settle from the file alone. A file read with doubts shouldn't be imported until
    /// they're answered.
    public var doubts: Set<CSVMapping.Doubt>
    /// The guess's `balanceOpposite`, for settling which way its amounts go.
    public var balanceOpposite: Bool? = nil
}

public extension BankFormats {
    /// Reads a statement as `read` does, and when it's a CSV nothing knows, by working out its layout.
    static func readOrGuess(_ text: String, accounts: [Account] = []) throws -> StatementRead {
        do {
            let (format, rows) = try read(text, accounts: accounts)
            return StatementRead(format: format, rows: rows, layout: nil, doubts: [])
        } catch ImportError.unrecognized(let why) {
            guard let guess = CSVMapping.guess(text), let rows = try guess.mapping.rows(from: text) else {
                throw ImportError.unrecognized(why)
            }
            return StatementRead(format: "CSV", rows: rows, layout: guess.mapping, doubts: guess.doubts,
                                 balanceOpposite: guess.balanceOpposite)
        }
    }
}
