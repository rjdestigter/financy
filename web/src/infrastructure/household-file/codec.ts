import { Result, Schema } from "effect"
import { fileVersion, Household } from "../../contexts/household/index.ts"
import { unsound, withOpeningsExplained } from "../../contexts/ledger/index.ts"
import { FileNewer, FileTooOld, FileUnreadable } from "../../application/refusals.ts"
import { File5, translate } from "../version-5/index.ts"
import { withoutNulls, write } from "./json.ts"

export type ReadRefusal = FileUnreadable | FileNewer | FileTooOld

export interface Read {
  readonly household: Household
  /** The version the file has. Below this app's own, the household was brought over from it. */
  readonly version: number
}

const toFile = Schema.encodeSync(Household)
const fromFile = Schema.decodeUnknownResult(Household)
const from5 = Schema.decodeUnknownResult(File5)

const unreadable = (detail: string) => new FileUnreadable({ detail })

/** Schema's message can go over several lines; the first two say what and where. */
const reason = (e: { readonly message: string }): string =>
  e.message.split("\n").map((l) => l.trim()).filter(Boolean).slice(0, 2).join(" ")

const parse = (text: string): Result.Result<unknown, FileUnreadable> =>
  Result.try({
    try: () => withoutNulls(JSON.parse(text)),
    catch: () => unreadable(text.trim() === "" ? "the file is empty" : "it isn't whole")
  })

const versionOf = (json: unknown): Result.Result<number, FileUnreadable> => {
  const version = typeof json === "object" && json !== null && "version" in json ? json.version : undefined
  return typeof version === "number" && Number.isInteger(version)
    ? Result.succeed(version)
    : Result.fail(unreadable("it doesn't say which version it is"))
}

const decode = (json: unknown, version: number): Result.Result<Household, ReadRefusal> => {
  // The version comes first: a newer file can hold things this app would misread.
  if (version > fileVersion) return Result.fail(new FileNewer({ version, reads: fileVersion }))
  if (version < 5) return Result.fail(new FileTooOld({ version }))
  if (version === fileVersion) {
    return Result.map(Result.mapError(fromFile(json), (e) => unreadable(reason(e))), (h) => ({ ...h, ledger: withOpeningsExplained(h.ledger) }))
  }
  return Result.flatMap(Result.mapError(from5(json), (e): ReadRefusal => unreadable(reason(e))), (file): Result.Result<Household, ReadRefusal> => {
    // The Mac app turns this into an end date on opening, by the retirement plan's rules. With no plan it means nothing.
    if (file.retirement && file.rules.some((r) => r.endsAtRetirement)) return Result.fail(new FileTooOld({ version }))
    // Looked for before the two sides of a move are joined, which would leave one of two with the same id out.
    if (new Set(file.transactions.map((t) => t.id)).size < file.transactions.length) {
      return Result.fail(unreadable("two transactions have the same id"))
    }
    const household = translate(file)
    const wrong = unsound(household.ledger)
    return wrong === undefined ? Result.succeed(household) : Result.fail(unreadable(wrong))
  })
}

export const read = (text: string): Result.Result<Read, ReadRefusal> =>
  Result.gen(function*() {
    const json = yield* parse(text)
    const version = yield* versionOf(json)
    return { household: yield* decode(json, version), version }
  })

export const writeHousehold = (h: Household): string => write(toFile(h))
