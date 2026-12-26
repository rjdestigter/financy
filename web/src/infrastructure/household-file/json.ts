/*
 * JSON the way the Mac app writes it: keys sorted, two spaces, `"key" : value`. One household always gives the same
 * bytes, so a file is compared whole, and a version control or sync tool sees only real changes.
 */

const short: Readonly<Record<string, string>> = {
  "\"": "\\\"", "\\": "\\\\", "/": "\\/", "\b": "\\b", "\f": "\\f", "\n": "\\n", "\r": "\\r", "\t": "\\t"
}

/** Half of a two-part character can't be written in UTF-8, so it's written as its number. */
const text = (s: string): string =>
  // eslint-disable-next-line no-control-regex
  `"${s.replace(/["\\/\u0000-\u001f]|\p{Surrogate}/gu, (c) => short[c] ?? `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`)}"`

/** The shortest digits that read back the same, with an exponent only for the very small and the very large. */
const number = (n: number): string => {
  if (!Number.isFinite(n)) throw new RangeError(`${n} can't be written in a file`)
  if (Object.is(n, -0)) return "-0"
  const size = Math.abs(n)
  if (n === 0 || (size >= 1e-4 && size < 1e16)) return String(n)
  const [digits = "", exponent = "0"] = n.toExponential().split("e")
  return `${digits}e${exponent[0]}${exponent.slice(1).padStart(2, "0")}`
}

const block = (open: string, items: ReadonlyArray<string>, close: string, indent: string): string =>
  `${open}\n${items.length === 0 ? "" : items.map((i) => `${indent}  ${i}`).join(",\n")}\n${indent}${close}`

export const write = (value: unknown, indent = ""): string => {
  const inside = `${indent}  `
  if (typeof value === "string") return text(value)
  if (typeof value === "number") return number(value)
  if (typeof value === "boolean" || value === null) return String(value)
  if (Array.isArray(value)) return block("[", value.map((v) => write(v, inside)), "]", indent)
  if (typeof value === "object") {
    const fields = Object.entries(value).filter(([, v]) => v !== undefined).sort(([a], [b]) => (a < b ? -1 : 1))
    return block("{", fields.map(([k, v]) => `${text(k)} : ${write(v, inside)}`), "}", indent)
  }
  throw new TypeError(`a ${typeof value} can't be written in a file`)
}

/** A key with `null` reads as one that isn't there. */
export const withoutNulls = (value: unknown): unknown => {
  if (Array.isArray(value)) return value.map(withoutNulls)
  if (typeof value !== "object" || value === null) return value
  return Object.fromEntries(Object.entries(value).filter(([, v]) => v !== null).map(([k, v]) => [k, withoutNulls(v)]))
}
