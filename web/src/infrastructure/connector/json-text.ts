/*
 * Changing one value in a JSON file that's someone else's: in its text, laid out as the file is, with every other character left where it was.
 */

type Json = string | number | boolean | null | ReadonlyArray<Json> | { readonly [key: string]: Json }

interface Member {
  readonly key: string
  readonly keyAt: number
  readonly value: Place
}
/** Where a value is in the text, from its first character to just past its last. */
interface Place {
  readonly from: number
  readonly to: number
  /** What it holds, when it's an object. */
  readonly members?: ReadonlyArray<Member>
}

const skipBlank = (text: string, at: number): number => {
  let i = at
  while (i < text.length && " \t\r\n".includes(text[i]!)) i++
  return i
}
const endOfText = (text: string, at: number): number => {
  let i = at + 1
  while (text[i] !== "\"") i += text[i] === "\\" ? 2 : 1
  return i + 1
}

/** Where the value that begins at `at` is, in text that's sound. */
const placeAt = (text: string, at: number): Place => {
  const first = text[at]
  if (first === "\"") return { from: at, to: endOfText(text, at) }
  if (first !== "{" && first !== "[") {
    let to = at
    while (to < text.length && !" \t\r\n,]}".includes(text[to]!)) to++
    return { from: at, to }
  }
  const members: Array<Member> = [], ends = first === "{" ? "}" : "]"
  let i = skipBlank(text, at + 1)
  while (text[i] !== ends) {
    const keyAt = i
    if (first === "{") i = skipBlank(text, skipBlank(text, endOfText(text, i)) + 1)
    const value = placeAt(text, i)
    if (first === "{") members.push({ key: JSON.parse(text.slice(keyAt, endOfText(text, keyAt))) as string, keyAt, value })
    i = skipBlank(text, value.to)
    if (text[i] === ",") i = skipBlank(text, i + 1)
  }
  return { from: at, to: i + 1, ...(first === "{" ? { members } : {}) }
}

/** What a line starts with, when nothing else comes before `at` on it. */
const indentBefore = (text: string, at: number): string | undefined => /(?:^|[\r\n])([ \t]*)$/.exec(text.slice(0, at))?.[1]

const isObject = (x: Json): x is { readonly [key: string]: Json } => typeof x === "object" && x !== null && !Array.isArray(x)

/** Written over lines, each object's lines `unit` further in. */
export const laidOut = (value: Json, indent = "", unit = "  ", newline = "\n"): string => {
  if (Array.isArray(value)) return `[${value.map((v) => laidOut(v, indent, unit, newline)).join(", ")}]`
  if (!isObject(value) || Object.keys(value).length === 0) return JSON.stringify(value)
  const inside = indent + unit
  return `{${newline}${Object.entries(value).map(([k, v]) => `${inside}${JSON.stringify(k)}: ${laidOut(v, inside, unit, newline)}`).join(`,${newline}`)}${newline}${indent}}`
}

/** The text of an object with a value put at a path in it. What isn't there yet is added at the head of what it goes in. */
export const withValueAt = (text: string, path: ReadonlyArray<string>, value: Json): string => {
  const start = skipBlank(text, text.startsWith("\uFEFF") ? 1 : 0), top = placeAt(text, start), newline = text.includes("\r") ? "\r\n" : "\n"
  const unit = (top.members?.[0] && indentBefore(text, top.members[0].keyAt)) || "  "
  const put = (from: number, to: number, what: string): string => text.slice(0, from) + what + text.slice(to)
  const into = (place: Place, [key = "", ...rest]: ReadonlyArray<string>, own: string | undefined): string => {
    const { members } = place, there = members?.find((m) => m.key === key)
    if (!members) throw new Error("There's something else there.")
    if (there && rest.length > 0) return into(there.value, rest, indentBefore(text, there.keyAt))
    if (there) return put(there.value.from, there.value.to, isObject(value) ? laidOut(value, own, unit, newline) : laidOut(value))
    const added = rest.reduceRight<Json>((inside, k) => ({ [k]: inside }), value), [first] = members
    if (!first) return put(place.from, place.to, own === undefined ? JSON.stringify({ [key]: added }) : laidOut({ [key]: added }, own, unit, newline))
    const indent = indentBefore(text, first.keyAt)
    return put(place.from + 1, place.from + 1, indent === undefined
      ? `${JSON.stringify(key)}:${JSON.stringify(added)},`
      : `${newline}${indent}${JSON.stringify(key)}: ${laidOut(added, indent, unit, newline)},`)
  }
  return into(top, path, "")
}
