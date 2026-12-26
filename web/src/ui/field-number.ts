/*
 * Numbers in the app's fields: shown the way this computer writes them ("45.90", or "45,90" in French Canada), and read
 * back the same way.
 */

interface Marks {
  readonly point: string
  readonly grouping: string | undefined
}

const marksOf = (locale: string | undefined): Marks => {
  const parts = new Intl.NumberFormat(locale).formatToParts(12_345_678.9)
  return {
    point: parts.find((p) => p.type === "decimal")?.value ?? ".",
    grouping: parts.find((p) => p.type === "group")?.value
  }
}

/** "٤٥" as "45": some languages write their own digits. Undefined when there's anything but digits. */
const digits = (s: string): string | undefined => {
  let out = ""
  for (const c of s) {
    if (!/\p{Nd}/u.test(c)) return undefined
    // Each script's digits run from its zero, ten in a row.
    let zero = c.codePointAt(0)!
    while (/\p{Nd}/u.test(String.fromCodePoint(zero - 1)) && c.codePointAt(0)! - zero < 9) zero--
    out += String(c.codePointAt(0)! - zero)
  }
  return out
}

/**
 * The number typed, or undefined for anything that isn't one. A "$" or "%" is left out, "(12.00)" is negative, and a
 * period is also a decimal mark where it isn't written between thousands, for a numeric keypad. `thousands` is off for a
 * rate, which never has them: "3,99" is 3.99 everywhere, never 399.
 */
export const readNumber = (
  typed: string,
  { locale, thousands = true }: { readonly locale?: string | undefined; readonly thousands?: boolean } = {}
): number | undefined => {
  const { grouping, point } = marksOf(locale)
  const marks = new Set(!thousands ? [point, ".", ","] : grouping === "." ? [point] : [point, "."])
  // Some languages write invisible marks beside a minus sign.
  let t = typed.replace(/[\p{Cf}$%]/gu, "").trim()
  if (thousands && grouping !== undefined && !marks.has(grouping)) {
    // French writes a non-breaking space between thousands, and a keyboard types an ordinary one: either will do.
    t = /\s/.test(grouping) ? t.replace(/\s/g, "") : t.replaceAll(grouping, "")
  }
  let negative = false
  if (/^\(.*\)$/.test(t)) {
    negative = true
    t = t.slice(1, -1)
  }
  if (/^[-−]/.test(t)) {
    negative = true
    t = t.slice(1)
  } else if (t.startsWith("+")) t = t.slice(1)

  // The last mark is the decimal one. A different one before it was between thousands.
  const chars = [...t]
  const at = chars.findLastIndex((c) => marks.has(c))
  if (at >= 0 && chars.slice(0, at).some((c) => (thousands ? c === chars[at] : marks.has(c)))) return undefined
  const whole = digits((at < 0 ? chars : chars.slice(0, at)).filter((c) => !marks.has(c)).join(""))
  const fraction = digits(at < 0 ? "" : chars.slice(at + 1).join(""))
  if (whole === undefined || fraction === undefined || whole + fraction === "") return undefined
  const value = Number(`${whole || "0"}.${fraction || "0"}`)
  return negative ? -value : value
}

export const showNumber = (value: number, decimals: readonly [least: number, most: number], locale?: string): string =>
  value.toLocaleString(locale, { minimumFractionDigits: decimals[0], maximumFractionDigits: decimals[1], useGrouping: false })

/** "1,234.56", or "1 234,56" in French Canada. */
export const showCents = (cents: number, locale?: string): string =>
  (cents / 100).toLocaleString(locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 })

/**
 * The number in a field that was opened showing `opened`. A field shows only so many decimals, so while its text is
 * unchanged the number is `opened` itself, not the shorter one on screen.
 */
export const readOpened = (
  typed: string, opened: number, decimals: readonly [least: number, most: number], locale?: string
): number | undefined => (typed === showNumber(opened, decimals, locale) ? opened : readNumber(typed, { locale }))

export const readCents = (typed: string, locale?: string): number | undefined => {
  const n = readNumber(typed, { locale })
  // Half cents go away from zero, as on the Mac.
  return n === undefined ? undefined : Math.sign(n) * Math.round(Math.abs(n) * 100) || 0
}
