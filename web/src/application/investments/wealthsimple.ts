import { Schema } from "effect"
import type { AccountHistory, FeedItem, HeldAccount, HistoryPoint, Holding, SyncRead, WealthsimpleLink } from "../../contexts/investments/index.ts"
import { historyFrom, isFollowed, readFrom } from "../../contexts/investments/index.ts"
import { Day } from "../../shared-kernel/index.ts"

/* What Financy asks of Wealthsimple: a sign-in that only reads, and what's in the accounts. Only the desktop app can. */

/** A sign-in kept by this computer. Its tokens never leave the part of the app that talks to Wealthsimple. */
export interface SignedIn {
  /** Which sign-in it is, for the household it's of. */
  readonly signIn: string
  /** Missing after signing in with a passkey. */
  readonly email?: string
}

/** What came of asking. `signedOut`: the sign-in has ended, or there was none. `notYet`: the browser hasn't answered, and can be waited for. */
export type Answer<T> = { readonly isDone: true; readonly value: T } | { readonly isDone: false; readonly why: "needsCode" | "notYet" | "signedOut" | "failed"; readonly message: string }

/** From which day each part is wanted. */
export const ToRead = Schema.Struct({
  from: Day,
  through: Day,
  /** Where an account's history goes on from. One that isn't named is read from its start. */
  histories: Schema.Array(Schema.Struct({ account: Schema.String, from: Day }))
})
export type ToRead = typeof ToRead.Type

export interface Wealthsimple {
  readonly signedIn: () => Promise<SignedIn | undefined>
  /** Without a code first. `needsCode` asks for the same again with one. */
  readonly signIn: (typed: { readonly email: string; readonly password: string; readonly code?: string }) => Promise<Answer<SignedIn>>
  /** Puts the snippet for the browser on the clipboard. */
  readonly startPasskey: () => Promise<Answer<undefined>>
  /** Takes the browser's result from the clipboard. */
  readonly finishPasskey: () => Promise<Answer<SignedIn>>
  /** Nothing comes of a sign-in that's under way. */
  readonly stopSigningIn: () => Promise<void>
  readonly signOut: () => Promise<void>
  readonly read: (what: ToRead) => Promise<Answer<SyncRead>>
}

export const whatToRead = (link: WealthsimpleLink | undefined, today: Day): ToRead => ({
  from: readFrom(link?.importFrom, today), through: today,
  histories: (link?.history ?? []).flatMap(({ accountID }) => { const from = historyFrom(link, accountID); return from === undefined ? [] : [{ account: accountID, from }] })
})

/** Where a sync's figures come from. Each fails with an error whose message the person can read. */
export interface AtWealthsimple {
  /** Who's signed in, by Wealthsimple's own id. */
  readonly whose: () => string
  readonly accounts: () => Promise<ReadonlyArray<HeldAccount>>
  readonly feed: (accounts: ReadonlyArray<HeldAccount>, from: Day, through: Day) => Promise<ReadonlyArray<FeedItem>>
  readonly history: (account: HeldAccount, from: Day | undefined) => Promise<ReadonlyArray<HistoryPoint>>
  readonly holdings: (account: HeldAccount) => Promise<ReadonlyArray<Holding>>
}

/** One after another, as a person would look: Wealthsimple isn't asked for everything at once. */
const forEach = async <T, R>(all: ReadonlyArray<T>, ask: (one: T) => Promise<R>): Promise<ReadonlyArray<R>> => {
  const out: Array<R> = []
  for (const one of all) out.push(await ask(one))
  return out
}

/**
 * Reads every account, closed ones too, and what happened in them: one that was emptied and closed this year still has the
 * year's deposits. History and holdings are left out when either can't be read, unless the sign-in has ended.
 */
export const readEverything = async (at: AtWealthsimple, { from, histories, through }: ToRead, hasEnded: (e: unknown) => boolean): Promise<SyncRead> => {
  const whose = at.whose(), accounts = await at.accounts(), feed = await at.feed(accounts, from, through), followed = accounts.filter(isFollowed)
  // With none there'd be nothing left of what's known, and someone who signed in has at least one.
  if (accounts.length === 0) throw new Error("Wealthsimple listed no accounts. Try again in a little while.")
  const orWithout = async <T>(work: Promise<T>): Promise<T | undefined> => {
    try {
      return await work
    } catch (e) {
      if (hasEnded(e)) throw e
      return undefined
    }
  }
  const history = await orWithout(forEach(followed, async (a): Promise<AccountHistory> => ({ accountID: a.id, points: await at.history(a, histories.find((h) => h.account === a.id)?.from) })))
  const holdings = await orWithout(forEach(followed, at.holdings))
  return { whose, accounts, feed, from, ...(history ? { history } : {}), ...(holdings ? { holdings: holdings.flat() } : {}) }
}
