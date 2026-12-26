/*
 * The small JSON files that a script or an assistant writes for the app: a receipt, a bill. What's wrong with one is said in words that
 * name the field, so whoever wrote it can put it right.
 */

export type Fields = Readonly<Record<string, unknown>>
export type Kind = "text" | "number" | "list" | "group"
export type Shape = Readonly<Record<string, Kind>>

const isFields = (x: unknown): x is Fields => typeof x === "object" && x !== null && !Array.isArray(x)
const withoutNulls = (x: unknown): unknown =>
  Array.isArray(x) ? x.map(withoutNulls) : isFields(x) ? Object.fromEntries(Object.entries(x).flatMap(([k, v]) => (v === null ? [] : [[k, withoutNulls(v)]]))) : x
const parsed = (text: string): unknown => {
  try {
    return JSON.parse(text.replace(/^\uFEFF/, ""))
  } catch {
    return undefined
  }
}

/** The fields of a file of this format, any version of it. Null is the same as leaving one out. Undefined for any other file. */
export const fieldsOf = (text: string, format: string): Fields | undefined => {
  const found = /^\uFEFF?\s*\{/.test(text) ? withoutNulls(parsed(text)) : undefined
  return isFields(found) && found["format"] === format ? found : undefined
}

const isKind = (x: unknown, kind: Kind): boolean =>
  kind === "text" ? typeof x === "string" : kind === "number" ? typeof x === "number" && Number.isFinite(x) : kind === "list" ? Array.isArray(x) : isFields(x)

/** What's wrong with the fields of one thing, or undefined. `at` is where it is in the file. */
export const wrongWith = (x: unknown, at: string, needs: Shape, may: Shape = {}): string | undefined => {
  if (!isFields(x)) return `“${at}” has the wrong kind of value.`
  const path = (field: string) => (at === "" ? field : `${at}.${field}`)
  const missing = Object.keys(needs).find((f) => x[f] === undefined)
  if (missing) return `“${path(missing)}” is missing.`
  const odd = Object.entries({ ...needs, ...may }).find(([f, kind]) => x[f] !== undefined && !isKind(x[f], kind))
  return odd && `“${path(odd[0])}” has the wrong kind of value.`
}
/** The same of each thing in a list, which may be left out. */
export const wrongInList = (list: unknown, at: string, needs: Shape, may?: Shape): string | undefined =>
  ((list ?? []) as ReadonlyArray<unknown>).map((x, i) => wrongWith(x, `${at} ${i + 1}`, needs, may)).find((w) => w !== undefined)
