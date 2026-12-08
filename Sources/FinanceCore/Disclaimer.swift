import Foundation

/// What Financy says about its own figures, in one place so every screen says the same thing: Settings, the
/// About window, and under the tax estimate on Pay and the sources on Plan. The README carries it too.
public enum Disclaimer {
    /// The whole notice.
    public static let estimate = "Financy's forecasts, tax figures and retirement plan are estimates, worked out from what you've entered and imported. They aren't tax, legal or financial advice. Check anything that matters against your own statements and the CRA's figures, or with a professional, before you act on it."

    /// One sentence, for under a figure that already says what it's based on.
    public static let short = "This is an estimate, not tax or financial advice."
}
