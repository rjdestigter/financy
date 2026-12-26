import { describe, expect, it } from "vitest"
import { readCents, readNumber, readOpened, showCents, showNumber } from "../src/ui/field-number.ts"

const regions = ["en-CA", "fr-CA", "fr-FR", "de-DE", "de-CH", "es-ES", "pt-BR", "nl-NL", "sv-SE", "hi-IN", "ar-EG", "fa-IR", "ja-JP", "en-CA-u-nu-mathdbl"]

describe("numbers typed in a field", () => {
  it("DM-02: a decimal comma, on a French (Canada) computer", () => {
    expect(["45,90", "2 100,50", "45.90"].map((t) => readCents(t, "fr-CA"))).toEqual([4_590, 210_050, 4_590])
  })
  it.each(regions)("DM-03: in %s, a field reads back what it shows", (locale) => {
    for (const cents of [31_000, 0, 1, -4_217, 123_456_789]) expect(readCents(showCents(cents, locale), locale)).toBe(cents)
    expect(readOpened(showNumber(9.3417, [0, 3], locale), 9.3417, [0, 3], locale)).toBe(9.3417)
    expect(readNumber(showNumber(9.3417, [0, 3], locale), { locale })).toBe(9.342)
  })
  it("DM-04: a rate has no thousands", () => {
    for (const locale of ["en-CA", "fr-CA", "de-DE"]) {
      expect(["3,99", "3.99", "1,234.5"].map((t) => readNumber(t, { locale, thousands: false }))).toEqual([3.99, 3.99, undefined])
    }
  })
  it("reads what people type, and refuses what isn't a number", () => {
    expect(["$1,234.56", "(12.00)", "−5", "+5", ".5", "1."].map((t) => readCents(t, "en-CA"))).toEqual([123_456, -1_200, -500, 500, 50, 100])
    // "12,34" could be meant as 12.34, so it's asked about rather than read as 1,234.
    expect(["1.005", "-1.005", "1.004", "0.0000001"].map((t) => readCents(t, "en-CA"))).toEqual([101, -101, 100, 0])
    expect(["12,34", "1,2345", ",123", "1,,234", "1.50,00", "1,234,56"].map((t) => readCents(t, "en-CA"))).toEqual(Array(6).fill(undefined))
    expect([readCents("12,34,567.5", "hi-IN"), readCents("1.234,5", "de-DE"), readCents("1 23,4", "fr-CA")]).toEqual([123_456_750, 123_450, undefined])
    expect(["", "$", "abc", "1.2.3", "1e5", "12 apples"].map((t) => readCents(t, "en-CA"))).toEqual(Array(6).fill(undefined))
  })
})
