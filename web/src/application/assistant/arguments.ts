import { Result } from "effect"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"

/*
 * What a tool takes. Each argument is said once: how it's listed for an assistant, and how what an assistant sends is read. One that can't be read is
 * refused by name, never taken as left out.
 */

/** JSON Schema, as MCP lists a tool's input. */
export type JsonSchema = Readonly<Record<string, unknown>>

export interface Argument<A> {
  readonly schema: JsonSchema
  readonly isNeeded: boolean
  /** It isn't listed: an assistant that sends it anyway is told what to do instead. */
  readonly isUnlisted?: boolean
  /** `at` is where it is in what was sent: "lines[0].amount". */
  readonly read: (sent: unknown, at: string) => Result.Result<A, string>
}
export type Takes = Readonly<Record<string, Argument<unknown>>>
export type Given<T extends Takes> = { readonly [K in keyof T]: T[K] extends Argument<infer A> ? A : never }

const isLeftOut = (sent: unknown): sent is null | undefined => sent === undefined || sent === null
const isObject = (sent: unknown): sent is Readonly<Record<string, unknown>> => typeof sent === "object" && sent !== null && !Array.isArray(sent)

/** An argument that can be left out. `read` gives undefined for what isn't one. */
const argument = <A>(schema: JsonSchema, description: string | undefined, shouldBe: string, read: (sent: unknown) => A | undefined): Argument<A | undefined> => ({
  schema: description === undefined ? schema : { ...schema, description }, isNeeded: false,
  read: (sent, at) => {
    if (isLeftOut(sent)) return Result.succeed(undefined)
    const value = read(sent)
    return value === undefined ? Result.fail(`\`${at}\` should be ${shouldBe}.`) : Result.succeed(value)
  }
})

/** One that has to be there. `without` says so in words of its own. */
export const needed = <A>(of: Argument<A | undefined>, without?: string): Argument<A> => ({
  schema: of.schema, isNeeded: true,
  read: (sent, at) => Result.flatMap(of.read(sent, at), (a) => (a === undefined ? Result.fail(without ?? `It needs \`${at}\`.`) : Result.succeed(a)))
})

/** One that says in words of its own what's wrong with whatever was sent. */
export const saying = <A>(of: Argument<A>, wrong: string): Argument<A> => ({ ...of, read: (sent, at) => Result.mapError(of.read(sent, at), () => wrong) })

/** Something this tool doesn't take that an assistant may well send, with where it goes. */
export const elsewhere = (told: string): Argument<undefined> =>
  ({ schema: {}, isNeeded: false, isUnlisted: true, read: (sent) => (isLeftOut(sent) ? Result.succeed(undefined) : Result.fail(told)) })

/** Text as it was sent, so an empty one clears what's there. */
export const clearable = (description?: string): Argument<string | undefined> =>
  argument({ type: "string" }, description, "text", (sent) => (typeof sent === "string" ? sent.trim() : undefined))
/** Text. An empty one is as good as none. */
export const text = (description?: string): Argument<string | undefined> => {
  const any = clearable(description)
  return { ...any, read: (sent, at) => Result.map(any.read(sent, at), (t) => t || undefined) }
}

/** To the letter, and in a year a household can have something in: any other is a slip. */
const dayIn = (sent: string): Day | undefined => (/^(19|2[01])\d\d-\d\d-\d\d$/.test(sent.trim()) ? Days.fromIso(sent.trim()) : undefined)
export const day = (description = "yyyy-mm-dd"): Argument<Day | undefined> =>
  argument({ type: "string" }, description, "a date like 2026-12-15", (sent) => (typeof sent === "string" ? dayIn(sent) : undefined))
/** A day, or "none" for no such day. */
export const dayOrNone = (description: string): Argument<Day | "none" | undefined> =>
  argument({ type: "string" }, description, "a date like 2026-12-15, or \"none\"", (sent) => (typeof sent !== "string" ? undefined : sent.trim().toLowerCase() === "none" ? "none" : dayIn(sent)))
/** The first day of a month sent as "2026-12". Years far from any household's are a slip. */
export const month = (description = "yyyy-mm"): Argument<Day | undefined> =>
  argument({ type: "string" }, description, "like 2026-12", (sent) =>
    typeof sent === "string" && /^(19|2[01])\d\d-\d\d$/.test(sent) ? Days.fromIso(`${sent}-01`) : undefined)

/** "$1,250.50", with the sign before or after the dollar. */
const inDollars = /^[-−]?\$?[-−]?(\d+|\d{1,3}(,\d{3})+)(\.\d+)?$/
const dollarsIn = (sent: unknown): number | undefined => {
  if (typeof sent === "number") return sent
  const written = typeof sent === "string" ? sent.replace(/\s/g, "") : ""
  if (!inDollars.test(written)) return undefined
  return Number(written.replace(/[^\d.]/g, "")) * (/[-−]/.test(written) ? -1 : 1)
}
export const money = (description = "Dollars, e.g. 12.98"): Argument<Cents | undefined> =>
  argument({ type: "number" }, description, "in dollars, e.g. 1250.00", (sent) => {
    const dollars = dollarsIn(sent)
    return dollars === undefined ? undefined : Money.centsFromDollars(dollars)
  })

export const number = (description?: string): Argument<number | undefined> =>
  argument({ type: "number" }, description, "a number", (sent) => (typeof sent === "number" && Number.isFinite(sent) ? sent : undefined))
/** A yearly rate, "4.29%" too. */
export const percent = (description: string): Argument<number | undefined> =>
  argument({ type: "number" }, description, "the yearly rate in percent: 4.29 for 4.29%", (sent) => {
    const rate = typeof sent === "string" && /^\d+(\.\d+)?\s*%?$/.test(sent.trim()) ? Number.parseFloat(sent) : sent
    return typeof rate === "number" && Number.isFinite(rate) ? rate : undefined
  })
export const whole = (description: string, from: number, to: number): Argument<number | undefined> =>
  argument({ type: "integer" }, description, `a whole number from ${from} to ${to}`, (sent) =>
    typeof sent === "number" && Number.isInteger(sent) && sent >= from && sent <= to ? sent : undefined)
export const flag = (description?: string): Argument<boolean | undefined> =>
  argument({ type: "boolean" }, description, "true or false", (sent) => (typeof sent === "boolean" ? sent : undefined))

/** "a, b or c" */
export const either = (all: ReadonlyArray<string>): string => (all.length < 2 ? all.join("") : `${all.slice(0, -1).join(", ")} or ${all.at(-1)}`)

export const oneOf = <const A extends ReadonlyArray<string>>(all: A, description?: string): Argument<A[number] | undefined> =>
  argument({ type: "string", enum: all }, description, either(all), (sent) => all.find((a) => a === sent))

/** The day of a month, or its last one. */
export const dayOfMonth = (description: string): Argument<number | "last" | undefined> =>
  argument({ type: ["integer", "string"] }, description, "a day of the month, 1 to 31, or \"last\"", (sent) => {
    if (typeof sent === "string" && sent.toLowerCase() === "last") return "last"
    const n = typeof sent === "string" && /^\d{1,2}$/.test(sent) ? Number(sent) : sent
    return typeof n === "number" && Number.isInteger(n) && n >= 1 && n <= 31 ? n : undefined
  })

const mostTold = 8
/** What's wrong with several of a list is told at once, so it can be put right in one go. */
const allOf = <A>(read: ReadonlyArray<Result.Result<A, string>>): Result.Result<ReadonlyArray<A>, string> => {
  const wrong = read.flatMap((r) => (Result.isFailure(r) ? [r.failure] : []))
  return wrong.length > 0 ? Result.fail(wrong.slice(0, mostTold).join(" ")) : Result.all(read)
}
export const listOf = <A>(of: Argument<A>, description?: string): Argument<ReadonlyArray<A> | undefined> => ({
  schema: { type: "array", items: of.schema, ...(description === undefined ? {} : { description }) }, isNeeded: false,
  read: (sent, at) => isLeftOut(sent) ? Result.succeed(undefined)
    : !Array.isArray(sent) ? Result.fail(`\`${at}\` should be a list.`)
    : allOf(sent.map((one, i) => of.read(one, `${at}[${i}]`)))
})
/** A few words or phrases, without the empty ones. One on its own will do. */
export const phrases = (description: string): Argument<ReadonlyArray<string> | undefined> => {
  const any = listOf(needed(clearable()), description)
  return { ...any, read: (sent, at) => Result.map(any.read(typeof sent === "string" ? [sent] : sent, at), (all) => all?.filter((t) => t !== "")) }
}

const schemaOfAll = (takes: Takes): JsonSchema => {
  const needs = Object.keys(takes).filter((k) => takes[k]!.isNeeded)
  return { type: "object", ...(needs.length === 0 ? {} : { required: needs }), properties: Object.fromEntries(Object.entries(takes).flatMap(([k, a]) => (a.isUnlisted ? [] : [[k, a.schema]]))) }
}
/** One that isn't taken is said, not passed over: it's most often another's name for one that is, and it was meant. */
const notTaken = (takes: Takes, sent: Readonly<Record<string, unknown>>, within: string): string | undefined => {
  const extra = Object.keys(sent).filter((k) => !Object.hasOwn(takes, k) && !isLeftOut(sent[k])), known = Object.keys(takes).filter((k) => !takes[k]!.isUnlisted)
  if (extra.length === 0) return undefined
  const what = extra.slice(0, mostTold).map((k) => `\`${within}${k.slice(0, 40)}\``).join(", ")
  return `${what} ${extra.length === 1 ? "isn't something" : "aren't things"} this takes${known.length === 0 ? "." : `${within === "" ? "" : " there"}: it takes ${known.map((k) => `\`${k}\``).join(", ")}.`}`
}
const readAll = <T extends Takes>(takes: T, sent: Readonly<Record<string, unknown>>, within = ""): Result.Result<Given<T>, string> => {
  const extra = notTaken(takes, sent, within)
  return extra !== undefined ? Result.fail(extra) : Result.map(Result.all(Object.entries(takes).map(([k, a]) => Result.map(a.read(Object.hasOwn(sent, k) ? sent[k] : undefined, within + k), (value) => [k, value] as const))),
    (all) => Object.fromEntries(all) as Given<T>)
}

/** Several arguments that belong together. */
export const group = <T extends Takes>(takes: T, description?: string): Argument<Given<T> | undefined> => ({
  schema: { ...schemaOfAll(takes), ...(description === undefined ? {} : { description }) }, isNeeded: false,
  read: (sent, at) => isLeftOut(sent) ? Result.succeed(undefined) : isObject(sent) ? readAll(takes, sent, `${at}.`) : Result.fail(`\`${at}\` should be an object.`)
})

export const inputSchema = schemaOfAll
/** Without what was left out. */
export const asSent = <T extends object>(all: T): { readonly [K in keyof T]?: Exclude<T[K], undefined> } =>
  Object.fromEntries(Object.entries(all).filter(([, v]) => v !== undefined)) as { [K in keyof T]?: Exclude<T[K], undefined> }
/** What a tool was called with, or what's wrong with it in one sentence. */
export const readArguments = <T extends Takes>(takes: T, sent: unknown): Result.Result<Given<T>, string> =>
  isLeftOut(sent) ? readAll(takes, {}) : isObject(sent) ? readAll(takes, sent) : Result.fail("The arguments should be an object.")
