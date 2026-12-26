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

/** The sizes of the groups between thousands marks, from the right: the last, then every one before it. */
const groupSizes = (locale: string | undefined): readonly [last: number, others: number] => {
  const groups = new Intl.NumberFormat(locale).formatToParts(1_234_567_890_123).filter((p) => p.type === "integer").map((p) => p.value.length)
  const last = groups.at(-1) ?? 3
  return [last, groups.at(-2) ?? last]
}

/** Takes thousands marks out, or gives undefined when they aren't between thousands: "12,34" may be meant as 12.34. */
const withoutGroups = (whole: string, isMark: (c: string) => boolean, locale: string | undefined): string | undefined => {
  const groups = [...whole].reduce<ReadonlyArray<string>>((so, c) =>
    isMark(c) ? [...so, ""] : [...so.slice(0, -1), (so.at(-1) ?? "") + c], [""])
  if (groups.length === 1) return whole
  const [last, others] = groupSizes(locale)
  const first = [...(groups[0] ?? "")].length
  const areThousands = first >= 1 && first <= others && groups.slice(1, -1).every((g) => [...g].length === others)
    && [...(groups.at(-1) ?? "")].length === last
  return areThousands ? groups.join("") : undefined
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
  // French writes a non-breaking space between thousands, and a keyboard types an ordinary one: either will do.
  const isGrouping = (c: string): boolean =>
    thousands && grouping !== undefined && !marks.has(grouping) && (/\s/.test(grouping) ? /\s/.test(c) : c === grouping)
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
  const grouped = withoutGroups((at < 0 ? chars : chars.slice(0, at)).join(""), (c) => marks.has(c) || isGrouping(c), locale)
  const whole = grouped === undefined ? undefined : digits(grouped)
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
  if (n === undefined) return undefined
  // Half cents go away from zero. The point is moved in the digits: 1.005 times 100 is a little under 100.5.
  const size = String(Math.abs(n))
  return Math.sign(n) * Math.round(size.includes("e") ? Math.abs(n) * 100 : Number(`${size}e2`)) || 0
}
