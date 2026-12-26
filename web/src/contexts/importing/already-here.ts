import { type AccountId, type Cents, type Day, Days } from "../../shared-kernel/index.ts"
import type { FileRow } from "./file-row.ts"

/*
 * Whether a file's row is here already, so that reading a file twice, or one that has some days in common with the last,
 * adds nothing twice.
 */

/** What earlier imports left in the household. */
export interface Here {
  readonly fingerprints: ReadonlySet<string>
  /** How many rows an assistant read off a statement, by account, day and amount. Their words aren't the bank's. */
  readonly readOff: ReadonlyMap<string, number>
}

/** How the fingerprint begins of a row that an assistant read. */
const readMark = "ext|read|"
const sameDayAndAmount = (account: AccountId, day: Day, amount: Cents): string => `${account}|${day}|${amount}`

/** What's here, from the rows that came from a statement. */
export const whatIsHere = (
  rows: ReadonlyArray<{ readonly account: AccountId; readonly day: Day; readonly amount: Cents; readonly fingerprint: string | undefined }>
): Here => {
  const readOff = Map.groupBy(rows.filter((r) => r.fingerprint?.startsWith(readMark)), (r) => sameDayAndAmount(r.account, r.day, r.amount))
  return {
    fingerprints: new Set(rows.flatMap((r) => (r.fingerprint === undefined ? [] : [r.fingerprint]))),
    readOff: new Map([...readOff].map(([key, some]) => [key, some.length]))
  }
}

/** `isRead`: here in an assistant's words, so what the file says of the balance still counts as new. */
export type Found = { readonly isHere: true; readonly isRead: boolean } | { readonly isHere: false; readonly fingerprint: string }

/** A fingerprint is written as the Mac app writes it, so that what it imported is known here. */
export const lookUp = (rows: ReadonlyArray<{ readonly row: FileRow; readonly account: AccountId }>, here: Here): ReadonlyArray<Found> => {
  const seen = new Map<string, number>()
  /** How many like it came before. */
  const before = (key: string): number => {
    const n = seen.get(key) ?? 0
    seen.set(key, n + 1)
    return n
  }
  return rows.map(({ account, row }): Found => {
    const { amount, balance, day, description, externalId } = row
    // Two coffees on one day are two, told apart by their turn.
    const alike = `${account}|${Days.toIso(day)}|${description}|${amount}|${balance ?? "-"}`, turn = before(alike)
    const fingerprint = externalId === undefined ? `${alike}|${turn}` : row.account === undefined ? `ext|${account}|${externalId}` : `ext|${externalId}`
    if (here.fingerprints.has(fingerprint)) return { isHere: true, isRead: false }
    const key = sameDayAndAmount(account, day, amount), read = here.readOff.get(key)
    return read !== undefined && before(`read|${key}`) < read ? { isHere: true, isRead: true } : { isHere: false, fingerprint }
  })
}
