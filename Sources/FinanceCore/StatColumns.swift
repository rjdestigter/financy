import Foundation

/// How many key numbers share a row of a stats strip: all of them when every column has room for its widest label
/// and figure, else about half as many, else one. Columns are equal, so a strip of five goes three and two.
public enum StatColumns {
    /// Stats per row for `count` stats whose label and figure need `natural` points, in `width` points, with `gap`
    /// points between two columns on a row.
    public static func perRow(count: Int, natural: Double, width: Double, gap: Double) -> Int {
        guard count > 1 else { return 1 }
        for c in [count, (count + 1) / 2] where c > 1 && (width - gap * Double(c - 1)) / Double(c) >= natural { return c }
        return 1
    }
}
