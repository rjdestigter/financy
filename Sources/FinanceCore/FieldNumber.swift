import Foundation

/// Numbers in the app's fields: shown the way the Mac writes them ("45.90", or "45,90" in French Canada), and read
/// back the same way. Files don't follow the Mac's format, so importers use `Money.parse`, `OFX.amount` and `CSVText`.
public enum FieldNumber {
    public static func text(_ v: Double, decimals: ClosedRange<Int>, locale: Locale = .current) -> String {
        v.formatted(.number.precision(.fractionLength(decimals)).grouping(.never).locale(locale))
    }

    /// "1,234.56", or "1 234,56" in French Canada.
    public static func text(cents c: Cents, locale: Locale = .current) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: Double(c) / 100)) ?? ""
    }

    /// The number typed, or nil for anything that isn't one. A "$" or "%" is left out, "(12.00)" is negative, and a
    /// period is also a decimal mark where the Mac doesn't write one between thousands, for a numeric keypad.
    /// `thousands` is off for a rate, which never has them: "3,99" is 3.99 in every region, never 399.
    public static func read(_ s: String, thousands: Bool = true, locale: Locale = .current) -> Double? {
        let point: Character = locale.decimalSeparator?.first ?? "."
        let grouping = locale.groupingSeparator?.first
        let marks: Set<Character> = !thousands ? [point, ".", ","] : grouping == "." ? [point] : [point, "."]

        // Some languages write invisible marks beside a minus sign.
        var t = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        t.removeAll { $0 == "$" || $0 == "%" }
        t = t.trimmingCharacters(in: .whitespaces)
        // French writes a non-breaking space between thousands, and a keyboard types an ordinary one: either will do.
        if thousands, let grouping, !marks.contains(grouping) {
            t.removeAll { $0 == grouping || (grouping.isWhitespace && $0.isWhitespace) }
        }
        var negative = false
        if t.hasPrefix("("), t.hasSuffix(")") { negative = true; t = String(t.dropFirst().dropLast()) }
        if t.hasPrefix("-") || t.hasPrefix("−") { negative = true; t.removeFirst() } else if t.hasPrefix("+") { t.removeFirst() }

        // The last mark is the decimal one. A different one before it was between thousands ("1,234.56").
        var whole = t[...], fraction = ""[...]
        if let i = t.lastIndex(where: marks.contains) {
            guard !t[..<i].contains(where: { thousands ? $0 == t[i] : marks.contains($0) }) else { return nil }
            whole = t[..<i]; fraction = t[t.index(after: i)...]
        }
        guard let w = digits(whole.filter { !marks.contains($0) }), let f = digits(String(fraction)), !(w + f).isEmpty,
              let v = Double("\(w).\(f)") else { return nil }
        return negative ? -v : v
    }

    /// The number in a field that was opened showing `opened`. The field shows only so many decimals, so while its
    /// text is unchanged the number is `opened` itself, not the shorter one on screen.
    public static func read(_ s: String, opened: Double?, decimals: ClosedRange<Int>, locale: Locale = .current) -> Double? {
        if let opened, s == text(opened, decimals: decimals, locale: locale) { return opened }
        return read(s, locale: locale)
    }

    public static func cents(_ s: String, locale: Locale = .current) -> Cents? {
        read(s, locale: locale).flatMap { Cents(exactly: ($0 * 100).rounded()) }
    }

    /// "٤٥" as "45": some languages write their own digits. Nil when there's anything but digits.
    private static func digits(_ s: String) -> String? {
        var out = ""
        for c in s.unicodeScalars {
            guard c.properties.numericType == .decimal, let n = c.properties.numericValue else { return nil }
            out += String(Int(n))
        }
        return out
    }
}
