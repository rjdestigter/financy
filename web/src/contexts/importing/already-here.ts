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
  /** How many rows came from a statement in any way, by the same. */
  readonly all: ReadonlyMap<string, number>
}

/** How the fingerprint begins of a row that an assistant read. */
const readMark = "ext|read|"
const sameDayAndAmount = (account: AccountId, day: Day, amount: Cents): string => `${account}|${Days.toIso(day)}|${amount}`

/** What's here, from the rows that came from a statement. */
export const whatIsHere = (
  rows: ReadonlyArray<{ readonly account: AccountId; readonly day: Day; readonly amount: Cents; readonly fingerprint: string | undefined }>
): Here => {
  const known = rows.filter((r) => r.fingerprint !== undefined)
  const counted = (some: typeof rows) => new Map([...Map.groupBy(some, (r) => sameDayAndAmount(r.account, r.day, r.amount))].map(([key, its]) => [key, its.length]))
  return { fingerprints: new Set(known.map((r) => r.fingerprint!)), readOff: counted(known.filter((r) => r.fingerprint!.startsWith(readMark))), all: counted(known) }
}

/** `isRead`: here in an assistant's words, so what the file says of the balance still counts as new. */
export type Found = { readonly isHere: true; readonly isRead: boolean } | { readonly isHere: false; readonly fingerprint: string }

/**
 * A row that was read off a page, by its day and amount alone. It has a number of its own: when one of two alike was deleted, the other may hold
 * either.
 */
const lookUpRead = (key: string, turn: number, here: Here, given: ReadonlySet<string>): Found => {
  if (turn < (here.all.get(key) ?? 0)) return { isHere: true, isRead: false }
  const numbered = (n: number): string => {
    const fingerprint = `${readMark}${key}|${n}`
    return here.fingerprints.has(fingerprint) || given.has(fingerprint) ? numbered(n + 1) : fingerprint
  }
  return { isHere: false, fingerprint: numbered(turn) }
}

/** A fingerprint is written as the Mac app writes it, so that what it imported is known here. */
export const lookUp = (rows: ReadonlyArray<{ readonly row: FileRow; readonly account: AccountId }>, here: Here): ReadonlyArray<Found> => {
  const seen = new Map<string, number>()
  /** How many like it came before. */
  const before = (key: string): number => {
    const n = seen.get(key) ?? 0
    seen.set(key, n + 1)
    return n
  }
  const given = new Set<string>()
  return rows.map(({ account, row }): Found => {
    const { amount, balance, day, description, externalId } = row, same = sameDayAndAmount(account, day, amount)
    if (row.isReadOff) {
      const found = lookUpRead(same, before(`off|${same}`), here, given)
      if (!found.isHere) given.add(found.fingerprint)
      return found
    }
    // Two coffees on one day are two, told apart by their turn.
    const alike = `${account}|${Days.toIso(day)}|${description}|${amount}|${balance ?? "-"}`, turn = before(alike)
    const fingerprint = externalId === undefined ? `${alike}|${turn}` : row.account === undefined ? `ext|${account}|${externalId}` : `ext|${externalId}`
    if (here.fingerprints.has(fingerprint)) return { isHere: true, isRead: false }
    const read = here.readOff.get(same)
    return read !== undefined && before(`read|${same}`) < read ? { isHere: true, isRead: true } : { isHere: false, fingerprint }
  })
}
