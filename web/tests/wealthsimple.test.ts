import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { Result } from "effect"
import { afterEach, describe, expect, it } from "vitest"
import type { Fresh } from "../src/application/dealing.ts"
import { bringInFrom, connect, disconnect, isOurs, linkAccount, setThroughPayroll, takeSync } from "../src/application/investments/sync.ts"
import { readEverything, whatToRead } from "../src/application/investments/wealthsimple.ts"
import { change, type Household, newHousehold } from "../src/contexts/household/index.ts"
import { describe as inWords, type FeedItem, isDue, readFrom, taxFiguresOf, useOf } from "../src/contexts/investments/index.ts"
import { type Account, register, unsound } from "../src/contexts/ledger/index.ts"
import { type Client, hasEnded, type Outside, type Session, wealthsimpleClient } from "../src/infrastructure/wealthsimple/client.ts"
import { appScript, isWealthsimple } from "../src/infrastructure/wealthsimple/hosts.ts"
import { readSigned, snippetFor } from "../src/infrastructure/wealthsimple/passkey.ts"
import { sessionFile } from "../src/infrastructure/wealthsimple/session-file.ts"
import { money, readFeedItem, readHistoryPoint, readHolding } from "../src/infrastructure/wealthsimple/translate.ts"
import { read as readFile6, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { dateFromMoment, type Day, Days, type EntryId, type Moment, momentFromDate, Money } from "../src/shared-kernel/index.ts"
import { $, account, d, ledger } from "./support/build.ts"
import { jobOf } from "./support/pay.ts"
import { type MadeAccount, type MadeItem, standIn, type World } from "./support/wealthsimple.ts"

/* Signing in to Wealthsimple, reading there, and what a sync does here, against what stands in for it. All of it is made up. */

let made = 0
const now = 900_000_000 as Moment, fresh: Fresh = { now, id: () => `ABCDEFAB-0000-4000-B000-${String(++made).padStart(12, "0")}` }
const utcDay = (at: Date): Day => Days.day(at.getUTCFullYear(), at.getUTCMonth() + 1, at.getUTCDate())

const dayAt = (at: Moment): Day => utcDay(dateFromMoment(at))

const reaching = (world: World, kept?: Session, more: Partial<Outside> = {}) => {
  const server = standIn(world), saved: Array<Session | undefined> = [], lines: Array<string> = []
  let clock = 0
  const client = wealthsimpleClient(kept, {
    fetch: server.fetch, cookie: async () => "device-1", newId: () => fresh.id(), localDay: utcDay, clock: () => clock, wait: async (ms) => { clock += ms },
    forget: async () => undefined, keep: async (s) => { saved.push(s) }, log: (line) => { lines.push(line) }, ...more
  })
  return { ...server, client, saved, lines }
}
const signedIn = async (world: World, more: Partial<Outside> = {}) => {
  const at = reaching(world, undefined, more)
  await at.client.signIn({ email: "sam@example.org", password: "right" })
  return at
}
const why = (work: Promise<unknown>): Promise<string> => work.then(() => "it worked", (e: Error) => e.message)

// ── Signing in ──────────────────────────────────────────────────────────────────────────────────────────────────────

describe("where a sign-in goes", () => {
  it("only Wealthsimple's own addresses are asked anything (RI-83)", () => {
    expect(["https://wealthsimple.com", "https://my.wealthsimple.com/graphql", "https://API.Production.Wealthsimple.com/v1"].map(isWealthsimple)).toEqual([true, true, true])
    expect(["http://my.wealthsimple.com", "https://wealthsimple.com.example.org", "https://notwealthsimple.com", "https://example.org/wealthsimple.com", "https://my.wealthsimple.com@example.org/", "nonsense", ""].map(isWealthsimple))
      .toEqual([false, false, false, false, false, false, false])
  })
  it("a script that's kept elsewhere isn't loaded (RI-83)", async () => {
    const page = "https://my.wealthsimple.com/app/login"
    expect(appScript(`<script defer src="/static/app-0a1b.js"></script>`, page)).toBe("https://my.wealthsimple.com/static/app-0a1b.js")
    expect(appScript(`<script src="https://cdn.example.org/app-0a1b.js"></script>`, page)).toBeUndefined()
    expect(appScript(`<script src="http://my.wealthsimple.com/app-0a1b.js"></script>`, page)).toBeUndefined()
    const world: World = { accounts: [], feed: [] }, real = standIn(world), asked: Array<string> = []
    const { client } = reaching(world, undefined, { fetch: async (address, init) => {
      asked.push(address)
      return address === page ? new Response(`<script src="https://cdn.example.org/app-0a1b.js"></script>`) : real.fetch(address, init)
    } })
    await client.signIn({ email: "sam@example.org", password: "right" })
    expect(asked.filter((a) => !isWealthsimple(a))).toEqual([])
  })
})

describe("signing in", () => {
  it("with a password only reads, and keeps no password", async () => {
    const { asked, client, lines, saved } = await signedIn({ accounts: [], feed: [] }), token = asked.find((a) => a.body?.grant_type === "password")!
    expect([token.body?.scope, token.body?.client_id, token.headers.get("x-ws-device-id")]).toEqual(["invest.read trade.read tax.read", "abc123", "device-1"])
    expect(client.signedIn()).toMatchObject({ email: "sam@example.org" })
    expect(Object.keys(saved[0]!).toSorted()).toEqual(["accessToken", "client", "device", "email", "identity", "refreshToken", "session", "signIn"])
    const written = JSON.stringify([saved, lines])
    expect(written).not.toContain("right")
    expect(lines.join("\n")).not.toMatch(/access-\d|refresh-\d|app-token|sam@|identity-1/)
  })
  it("asks for the code, and sends it as the same device and session", async () => {
    const at = reaching({ accounts: [], feed: [], code: "123456" })
    await expect(at.client.signIn({ email: "sam@example.org", password: "right" })).rejects.toMatchObject({ why: "needsCode", message: "Enter the code from your authenticator app or text message." })
    await at.client.signIn({ email: "sam@example.org", password: "right", code: "123 456" })
    const ids = at.asked.filter((a) => a.body?.grant_type === "password").map((a) => a.headers.get("x-ws-session-id"))
    expect(ids).toHaveLength(2)
    expect(ids[0]).toBe(ids[1])
    // A wrong password looks the same until there's a code.
    const wrong = reaching({ accounts: [], feed: [], code: "123456" })
    expect(await why(wrong.client.signIn({ email: "sam@example.org", password: "wrong" }))).toContain("Enter the code")
    expect(await why(wrong.client.signIn({ email: "sam@example.org", password: "wrong", code: "123456" }))).toContain("the email, password or code wasn't accepted")
    expect(wrong.saved).toEqual([])
  })
  it("waits for the approval in Wealthsimple's app, for two minutes at most", async () => {
    const at = await signedIn({ accounts: [], feed: [], approvals: ["pending", "pending", "approved"] })
    expect(at.asked.filter((a) => a.address.endsWith("/login_challenge"))).toHaveLength(3)
    expect(at.asked.findLast((a) => a.body?.grant_type === "password")?.headers.get("x-wealthsimple-login-challenge-id")).toBe("challenge-1")
    expect(await why(signedIn({ accounts: [], feed: [], approvals: ["pending"] }))).toBe("The sign-in wasn't approved in the Wealthsimple app within two minutes.")
    expect(await why(signedIn({ accounts: [], feed: [], approvals: ["denied"] }))).toBe("Wealthsimple didn't sign you in: the sign-in was denied.")
    // The time that asking takes counts too.
    const world: World = { accounts: [], feed: [], approvals: ["pending"] }, slow = standIn(world)
    let clock = 0
    const late = reaching(world, undefined, { clock: () => clock, wait: async (ms) => { clock += ms }, fetch: (address, init) => { clock += address.endsWith("/login_challenge") ? 25_000 : 0; return slow.fetch(address, init) } })
    expect(await why(late.client.signIn({ email: "sam@example.org", password: "right" }))).toContain("within two minutes")
    expect(slow.asked.filter((a) => a.address.endsWith("/login_challenge"))).toHaveLength(4)
  })
  it.each(["invest.read trade.read tax.read trade.write", ["invest.read", "trade.write"], { "trade.write": true }, 7])("one that gives more than reading isn't kept (RI-84): %j", async (grants) => {
    const at = reaching({ accounts: [], feed: [], grants })
    expect(await why(at.client.signIn({ email: "sam@example.org", password: "right" }))).toContain("more than read-only access")
    await at.client.startPasskey()
    expect(await why(at.client.finishPasskey(signed))).toContain("more than read-only access")
    expect([at.saved, at.client.signedIn()]).toEqual([[], undefined])
  })
  const signed = JSON.stringify({ type: "public-key", id: "a", rawId: "a", response: { authenticatorData: "b", clientDataJSON: "c", signature: "d" } })
  it("with a passkey, by what the browser signed", async () => {
    const at = reaching({ accounts: [], feed: [] }), snippet = await at.client.startPasskey()
    expect(snippet).toContain(`"challenge":"sign-this"`)
    expect(snippet).toContain("https://my.wealthsimple.com")
    expect(await at.client.finishPasskey(` ${signed}\n`)).not.toHaveProperty("email")
    expect(at.asked.find((a) => a.body?.grant_type === "webauthn")?.body).toMatchObject({ challenge_key: "key-1", scope: "invest.read trade.read tax.read", redirect_uri: "https://my.wealthsimple.com/app/login" })
    // It works once.
    expect(await why(at.client.finishPasskey(signed))).toContain("start again")
    expect(readSigned(`{"type":"public-key","id":"a"}`)).toBeUndefined()
    expect(() => new Function(snippetFor({ challenge: "</script>\u2028" }))).not.toThrow()
  })
  it("comes to nothing once it's stopped", async () => {
    const world: World = { accounts: [], feed: [], approvals: ["pending"] }
    let client: Client | undefined
    const at = reaching(world, undefined, { wait: async () => client?.stopSigningIn() })
    client = at.client
    expect(await why(client.signIn({ email: "sam@example.org", password: "right" }))).toBe("The sign-in was stopped.")
    expect(at.saved).toEqual([])
  })
  it("leaves things as they were when it's stopped while it was being kept", async () => {
    const world: World = { accounts: [], feed: [] }, kept = (await signedIn(world)).saved[0]!
    for (const was of [undefined, kept]) {
      let client: Client | undefined, isFirst = true
      const saved: Array<Session | undefined> = [], at = reaching(world, was, { keep: async (s) => { saved.push(s); if (isFirst) client?.stopSigningIn(); isFirst = false } })
      client = at.client
      expect(await why(client.signIn({ email: "sam@example.org", password: "right" }))).toBe("The sign-in was stopped.")
      expect([saved.length, saved.at(-1), client.signedIn()?.signIn]).toEqual([2, was, was?.signIn])
    }
  })
  it("one that's stopped while it was being kept doesn't undo a later one", async () => {
    const world: World = { accounts: [], feed: [] }, saved: Array<Session | undefined> = []
    let client: Client | undefined, later: Promise<unknown> | undefined
    const at = reaching(world, undefined, { keep: async (s) => {
      saved.push(s)
      if (later) return
      client!.stopSigningIn()
      later = client!.signIn({ email: "alex@example.org", password: "right" })
      await new Promise((done) => setTimeout(done, 20))
    } })
    client = at.client
    expect(await why(client.signIn({ email: "sam@example.org", password: "right" }))).toBe("The sign-in was stopped.")
    await later
    expect([client.signedIn()?.email, saved.at(-1)?.email]).toEqual(["alex@example.org", "alex@example.org"])
  })
})

describe("a session", () => {
  const world: World = { accounts: [{ id: "cash", value: 10 }], feed: [] }
  it("is renewed once when it has run out, and kept again", async () => {
    const at = await signedIn(world)
    at.expire()
    expect((await at.client.accounts()).map((a) => a.id)).toEqual(["cash"])
    expect(at.saved.map((s) => s?.accessToken)).toEqual(["access-1", "access-2"])
    expect(at.saved[1]?.signIn).toBe(at.saved[0]?.signIn)
  })
  it("ends when it's renewed with more than reading, and can say what it reads as a list", async () => {
    const mine: World = { ...world, grants: ["invest.read", "trade.read"] }, at = await signedIn(mine)
    mine.grants = "invest.read trade.write"
    at.expire()
    expect(await why(at.client.accounts())).toBe("Wealthsimple gave more than read-only access, so Financy signed out. Sign in again.")
    expect([at.client.signedIn(), at.saved.at(-1)]).toEqual([undefined, undefined])
  })
  it("says in plain words that an answer was odd, and keeps what it was for the log", async () => {
    const kept = (await signedIn(world)).saved[0]!, odd = reaching(world, kept, { fetch: async () => new Response(`{"data":{}}`) }), problem = await odd.client.accounts().catch((e: unknown) => e)
    expect(problem).toMatchObject({ message: "Wealthsimple sent something Financy didn't expect. Try again in a little while.", detail: expect.stringContaining("without its data") })
  })
  it("takes no part of an answer that came with an error", async () => {
    const kept = (await signedIn(world)).saved[0]!, page = { edges: null, pageInfo: { hasNextPage: false } }
    for (const body of [{ data: { identity: { accounts: { ...page, edges: [] } } }, errors: [{ message: "Something broke" }] }, { data: { identity: { accounts: page } } }]) {
      const part = reaching(world, kept, { fetch: async () => new Response(JSON.stringify(body)) })
      expect(await why(part.client.accounts())).toContain("didn't expect")
      expect(part.lines.join("\n")).not.toContain("broke")
    }
    const unsure = reaching(world, kept, { fetch: async () => new Response(JSON.stringify({ data: { identity: { accounts: { edges: [], pageInfo: null } } } })) })
    expect(await why(unsure.client.accounts())).toContain("didn't expect")
    // A page can be empty with more after it.
    const pages = [{ edges: [], pageInfo: { hasNextPage: true, endCursor: "2" } }, { edges: [{ node: { id: "a" } }], pageInfo: { hasNextPage: false } }]
    const gaps = reaching(world, kept, { fetch: async () => new Response(JSON.stringify({ data: { identity: { accounts: pages.shift() } } })) })
    expect((await gaps.client.accounts()).map((a) => a.id)).toEqual(["a"])
  })
  it("takes Wealthsimple's cookies along when it's signed out", async () => {
    let forgot = 0
    const at = await signedIn(world, { forget: async () => { forgot += 1 } })
    await at.client.signOut()
    expect([forgot, at.saved.at(-1)]).toEqual([1, undefined])
  })
  it("doesn't come back by a sign-in that was under way when it was signed out", async () => {
    const real = standIn(world)
    let client: Client | undefined
    const at = reaching(world, undefined, { fetch: async (address, init) => {
      if (address.endsWith("/token/info")) await client!.signOut()
      return real.fetch(address, init)
    } })
    client = at.client
    expect(await why(client.signIn({ email: "sam@example.org", password: "right" }))).toBe("The sign-in was stopped.")
    expect([client.signedIn(), at.saved]).toEqual([undefined, [undefined]])
  })
  it("ends when it can't be renewed, but not for want of a connection", async () => {
    const at = await signedIn({ ...world, isRefreshable: false })
    at.expire()
    expect(await why(at.client.accounts())).toBe("The Wealthsimple session has ended. Sign in again.")
    expect([at.client.signedIn(), at.saved.at(-1)]).toEqual([undefined, undefined])
    const kept = (await signedIn(world)).saved[0]!, away = reaching(world, kept, { fetch: async () => { throw new TypeError("offline") } })
    expect(await why(away.client.accounts())).toBe("Wealthsimple couldn't be reached. Check your connection and try again.")
    expect(away.client.signedIn()).toMatchObject({ signIn: kept.signIn })
    const down = reaching(world, kept, { fetch: async (address) => address.endsWith("/graphql") ? new Response("{}", { status: 401 }) : new Response("{}", { status: 503 }) })
    expect(await why(down.client.accounts())).toContain("isn't answering as it should")
    expect([down.client.signedIn()?.signIn, down.saved]).toEqual([kept.signIn, []])
  })
  it("reads every page", async () => {
    const at = await signedIn({ accounts: Array.from({ length: 7 }, (_, i) => ({ id: `a${i}`, value: 1 })), feed: [], pageSize: 3 })
    expect((await at.client.accounts()).map((a) => a.id)).toEqual(["a0", "a1", "a2", "a3", "a4", "a5", "a6"])
  })

  const folders: Array<string> = []
  afterEach(async () => { await Promise.all(folders.splice(0).map((f) => rm(f, { recursive: true }))) })
  it("is kept only where the computer's keychain locks it", async () => {
    const folder = await mkdtemp(join(tmpdir(), "financy-ws-")), path = join(folder, "in", "session"), kept = (await signedIn(world)).saved[0]!
    folders.push(folder)
    const locked = { lock: async (t: string) => Buffer.from(t).map((b) => b ^ 7) as Buffer, unlock: async (b: Buffer) => Buffer.from(b.map((x) => x ^ 7)).toString() }
    const file = sessionFile(path, locked, () => undefined), open = sessionFile(path, undefined, () => undefined)
    await open.keep(kept)
    await expect(readFile(path)).rejects.toThrow()
    await file.keep(kept)
    expect(await file.read()).toEqual(kept)
    expect(String(await readFile(path))).not.toContain(kept.refreshToken)
    await writeFile(path, "something else")
    expect(await file.read()).toBeUndefined()
    await file.keep(undefined)
    await expect(readFile(path)).rejects.toThrow()
  })
})

// ── Reading ─────────────────────────────────────────────────────────────────────────────────────────────────────────

describe("reading what happened", () => {
  const node = (more: object) => ({ canonicalId: "x", accountId: "cash", type: "DEPOSIT", subType: "EFT", amount: "100.00", amountSign: "positive", currency: "CAD", status: "completed", occurredAt: "2026-12-02T18:00:00.000000+00:00", ...more })
  const one = (more: object, day = utcDay) => readFeedItem([], day)(node(more))
  it("leaves out what never happened", () => {
    expect([{ status: "cancelled" }, { status: "CANCELED" }, { status: "rejected" }, { status: "expired" }, { type: "LEGACY_TRANSFER" }].map((m) => useOf(one(m)!))).toEqual(["leftOut", "leftOut", "leftOut", "leftOut", "leftOut"])
    expect(one({ amount: null })).toBeUndefined()
    expect(one({})).toMatchObject({ id: "x", amount: $(100), day: d("2026-12-02"), words: "Deposit by bank transfer" })
  })
  it("files a late evening under the day it was here", () => {
    const west = (at: Date): Day => utcDay(new Date(at.getTime() - 7 * 3_600_000))
    expect(one({ occurredAt: "2026-12-01T03:15:00.123456+00:00" }, west)?.day).toBe(d("2026-11-30"))
    expect(one({ occurredAt: "2026-12-01" }, west)?.day).toBe(d("2026-12-01"))
    expect(one({ occurredAt: "2026-02-31T03:15:00Z" })).toBeUndefined()
  })
  it("knows which way money went", () => {
    const wayOf = (type: string, subType: string) => one({ type, subType, amountSign: null })!.amount
    expect([wayOf("INTERNAL_TRANSFER", "SOURCE"), wayOf("INTERNAL_TRANSFER", "DESTINATION"), wayOf("P2P_PAYMENT", "SEND"), wayOf("P2P_PAYMENT", "RECEIVE"), wayOf("INSTITUTIONAL_TRANSFER_INTENT", "TRANSFER_OUT"), wayOf("CREDIT_CARD", "PURCHASE"), wayOf("CREDIT_CARD", "REFUND")]).toEqual([$(-100), $(100), $(-100), $(100), $(-100), $(-100), $(100)])
    expect([one({ amountSign: "negative" }), one({ type: "WITHDRAWAL", amountSign: null }), one({ amountSign: null }), one({ amount: { amount: "1.005", cents: 101 } })].map((f) => f?.amount)).toEqual([$(-100), $(-100), $(100), $(1.01)])
    expect([money("12.30"), money(5), money({ cents: "7" }), money("x"), money(null), money({})]).toEqual([1230, 500, 7, undefined, undefined, undefined])
  })
  const item = (type: string, more: Partial<FeedItem> = {}): FeedItem => {
    const [t = "", subType = ""] = type.split("/")
    return { id: "x", accountID: "cash", type: t, subType, status: "settled", amount: $(1), currency: "CAD", day: d("2026-12-01"), words: "", ...more }
  }
  it("tells a transaction from a move, income, and what stays inside", () => {
    const uses = (...types: ReadonlyArray<string>) => [...new Set(types.map((t) => useOf(item(t))))]
    expect(uses("DIY_BUY", "MANAGED_SELL", "CRYPTO_BUY_ORDER", "FUNDS_CONVERSION", "OPTIONS_EXPIRY", "PORTFOLIO_REBALANCE", "MANAGED_FUNDING_INTENT")).toEqual(["leftOut"])
    expect(uses("GROUP_CONTRIBUTION", "INTERNAL_TRANSFER/SOURCE", "ASSET_MOVEMENT", "CREDIT_CARD_PAYMENT", "CREDIT_CARD/PAYMENT", "DEPOSIT/EFT", "WITHDRAWAL/EFT_X", "DEPOSIT/PAYMENT_CARD_TRANSACTION")).toEqual(["move"])
    expect(uses("INTEREST", "DIVIDEND")).toEqual(["income"])
    expect(uses("DEPOSIT/AFT", "SPEND", "CREDIT_CARD/PURCHASE", "FEE", "SOMETHING_NEW")).toEqual(["ordinary"])
    expect([item("SPEND", { currency: "USD" }), item("SPEND", { status: "pending_review" }), item("SPEND", { amount: Money.zero })].map(useOf)).toEqual(["leftOut", "leftOut", "leftOut"])
  })
  it("says what it was", () => {
    const say = (type: string, more: Partial<Parameters<typeof inWords>[0]> = {}) => { const [t = "", subType = ""] = type.split("/"); return inWords({ type: t, subType, ...more }) }
    expect([
      say("DEPOSIT/E_TRANSFER", { name: "Alex" }), say("DEPOSIT/AFT", { name: "Maple Widgets" }), say("WITHDRAWAL/AFT"), say("WITHDRAWAL/BILL_PAY", { name: "City Water" }), say("DIVIDEND", { symbol: "XEQT" }), say("INTEREST/FPL_INTEREST"),
      say("FEE/MANAGEMENT_FEE"), say("REFUND/TRANSFER_FEE_REFUND"), say("REIMBURSEMENT/CASHBACK"), say("SPEND", { name: "Corner Store" }), say("P2P_PAYMENT/SEND", { name: "Alex" }), say("INTERNAL_TRANSFER/SOURCE", { other: { name: "TFSA" } }),
      say("INTERNAL_TRANSFER/DESTINATION", { other: { name: "Cash" } }), say("INSTITUTIONAL_TRANSFER_INTENT"), say("PROMOTION"), say("SOMETHING_NEW/WITH_MORE")
    ]).toEqual([
      "Interac e-Transfer from Alex", "Direct deposit from Maple Widgets", "Pre-authorized debit", "Bill payment City Water", "Dividend: XEQT", "Stock lending earnings",
      "Management fee", "Reimbursement: account transfer fee", "Cash back", "Purchase: Corner Store", "Sent to Alex", "Transfer to Wealthsimple TFSA",
      "Transfer from Wealthsimple Cash", "Transfer in from another institution", "Bonus", "Something new: with more"
    ])
  })
  it("tells a holding in another currency in Canadian dollars, by its share of the account", () => {
    const held = { id: "nr", name: "NR", type: "SELF_DIRECTED_NON_REGISTERED", currency: "CAD", status: "open", value: $(10_000) }
    const at = { quantity: "3.5", percentageOfAccount: "27.0", totalValue: { amount: "2000.00", currency: "USD" }, bookValue: { amount: "1500.00", currency: "USD" }, security: { id: "sec-1", securityType: "EQUITY", stock: { symbol: "MPL", name: "Maple Inc." } } }
    expect(readHolding(held)(at)).toEqual({ accountID: "nr", securityID: "sec-1", symbol: "MPL", name: "Maple Inc.", securityType: "EQUITY", quantity: 3.5, value: $(2700), bookValue: $(2025), currency: "USD" })
    expect(readHolding(held)({ ...at, bookValue: { amount: "2025.00", currency: "CAD" } }).bookValue).toBe($(2025))
    expect(readHolding(held)({ ...at, bookValue: { amount: "2025.00", currency: "EUR" } })).not.toHaveProperty("bookValue")
    // Priced in Canadian dollars, it's still traded in the others.
    const priced = { ...at, totalValue: { amount: "2700.00", currency: "CAD" }, bookValue: { amount: "2025.00", currency: "CAD" }, security: { ...at.security, currency: "USD" } }
    expect(readHolding(held)(priced)).toMatchObject({ value: $(2700), bookValue: $(2025), currency: "USD" })
    expect(readHolding(held)({ ...priced, security: { ...priced.security, securityType: "CRYPTOCURRENCY", currency: "BTC" } })).toMatchObject({ currency: "CAD" })
    expect(() => readHolding(held)({ ...at, security: null })).toThrow("without what it's of")
    // US dollars are never taken for Canadian ones. One that's worth nothing is that in any currency.
    expect(() => readHolding(held)({ ...at, percentageOfAccount: null })).toThrow("without what it's worth")
    expect(readHolding(held)({ ...at, percentageOfAccount: null, totalValue: { amount: "0", currency: "USD" } })).toMatchObject({ value: 0 })
    expect(readHolding(held)({ ...at, totalValue: null })).toMatchObject({ value: $(2700) })
    expect(() => readHolding(held)({ ...at, totalValue: null, percentageOfAccount: null })).toThrow("without what it's worth")
  })
  it("leaves out a week that doesn't say what was put in", () => {
    const week = { date: "2026-12-04", netLiquidationValueV2: { cents: 100 }, netDepositsV2: { cents: 0 } }
    expect([readHistoryPoint(week), readHistoryPoint({ ...week, netDepositsV2: null })]).toEqual([{ date: d("2026-12-04"), value: 100, netDeposits: 0 }, undefined])
  })
  it("starts from January, of last year too until April ends (RI-89)", () => {
    const from = (today: string, bringIn?: string) => Days.toIso(readFrom(bringIn === undefined ? undefined : d(bringIn), d(today)))
    expect([from("2027-01-01"), from("2027-04-30"), from("2027-05-01"), from("2027-05-01", "2026-11-01"), from("2027-05-01", "2027-02-01")]).toEqual(["2026-01-01", "2026-01-01", "2027-01-01", "2026-11-01", "2027-01-01"])
    expect([isDue(undefined, now), isDue({ accounts: [], throughPayroll: [], tax: [], lastSync: (now - 14_399) as Moment }, now), isDue({ accounts: [], throughPayroll: [], tax: [], lastSync: (now - 14_400) as Moment }, now)]).toEqual([true, false, true])
  })
})

// ── A sync ──────────────────────────────────────────────────────────────────────────────────────────────────────────

/** A household working at Maple Widgets, with three accounts that Wealthsimple keeps up to date. */
const names = { cash: "WS Cash", tfsa: "WS TFSA", rrsp: "WS RRSP" } as const
const start = (more: ReadonlyArray<Account> = [], isLinked = true): Household => {
  const h = newHousehold("AB", fresh.id), accounts = [account("Chequing", 2000, "2026-04-01"), ...Object.values(names).map((n) => account(n, 0, "2026-04-01", { kind: n === "WS Cash" ? "savings" : "investment" })), ...more]
  const made: Household = { ...h, ledger: { ...ledger(accounts), categories: h.ledger.categories }, payroll: { main: jobOf() } }
  const connected = Result.getOrThrow(change(made, connect({ signIn: "mine" })))
  return !isLinked ? connected : Object.entries(names).reduce((so, [id, name]) => Result.getOrThrow(change(so, { domain: "investments", command: { kind: "linkAccount", wealthsimple: id, account: accounts.find((a) => a.name === name)!.id } })), connected)
}
const three: ReadonlyArray<MadeAccount> = [
  { id: "cash", type: "CASH", name: "Cash", value: 5000 }, { id: "tfsa", type: "SELF_DIRECTED_TFSA", name: "TFSA", value: 10_000 }, { id: "rrsp", type: "SELF_DIRECTED_RRSP", name: "RRSP", value: 20_000 }
]
const happened = (id: string, account: string, type: string, dollars: number, day: string, more: Partial<MadeItem> = {}): MadeItem => ({ id, account, type, dollars, day, ...more })

/** A sync on a day, by the app's own reading and applying, against what stands in for Wealthsimple (RI-94). */
const sync = async (h: Household, accounts: ReadonlyArray<MadeAccount>, feed: ReadonlyArray<MadeItem>, on: string, more: Partial<World> = {}) => {
  const { client } = await signedIn({ accounts, feed, ...more }), today = d(on)
  const { command, says } = Result.getOrThrow(takeSync(h, await readEverything(client, whatToRead(h.investments.wealthsimple, today), hasEnded), today, { ...fresh, now: momentFromDate(new Date(`${on}T18:00:00Z`)) }, dayAt)), after = Result.getOrThrow(change(h, command))
  expect(unsound(after.ledger)).toBeUndefined()
  return { h: after, says }
}
const inOrder = async (h: Household, ...steps: ReadonlyArray<readonly [accounts: ReadonlyArray<MadeAccount>, feed: ReadonlyArray<MadeItem>, on: string]>): Promise<Household> => {
  let so = h
  for (const step of steps) so = (await sync(so, ...step)).h
  return so
}
const rows = (h: Household, name?: string) => register(h.ledger).filter((r) => name === undefined || r.account === h.ledger.accounts.find((a) => a.name === name)!.id).map((r) => ({ words: r.payee, dollars: r.amount / 100, isMove: r.isMove, day: Days.toIso(r.day), category: h.ledger.categories.find((c) => c.id === r.category)?.name }))
const figures = (h: Household, year = 2026) => {
  const t = taxFiguresOf(h.investments.wealthsimple, year)
  return t && { rrsp: t.rrspContributions / 100, interest: t.interest / 100, dividends: t.dividends / 100, ...(t.tfsaContributions === undefined ? {} : { in: t.tfsaContributions / 100 }), ...(t.tfsaWithdrawals === undefined ? {} : { out: t.tfsaWithdrawals / 100 }) }
}
const known = (h: Household, name: string) => h.ledger.accounts.find((a) => a.name === name)!.known.amount / 100

describe("a sync", () => {
  it("brings in what settled, once, and counts it for tax only then (RI-85)", async () => {
    const deposit = happened("d1", "cash", "DEPOSIT/EFT", 500, "2026-12-02"), interest = happened("i1", "cash", "INTEREST", 40, "2026-11-30"), into = happened("r1", "rrsp", "DEPOSIT/EFT", 2000, "2026-12-04", { status: "pending" })
    const first = await sync(start(), three, [deposit, interest, into], "2026-12-05")
    expect(first.h.investments.wealthsimple?.importFrom).toBe(d("2026-12-01"))
    expect(rows(first.h)).toEqual([{ words: "Deposit by bank transfer", dollars: 500, isMove: true, day: "2026-12-02", category: undefined }])
    expect(figures(first.h)).toEqual({ rrsp: 0, interest: 40, dividends: 0 })
    expect(first.says).toBe("Wealthsimple: Updated 3 balances; added 1 transaction; 2026: $0.00 to RRSPs, $40.00 investment income.")
    const settled = [deposit, interest, { ...into, status: "settled" }], after = await inOrder(first.h, [three, settled, "2026-12-08"], [three, settled, "2026-12-09"])
    expect(rows(after)).toHaveLength(2)
    expect(rows(after, names.rrsp)).toMatchObject([{ dollars: 2000, isMove: true }])
    expect(figures(after)).toEqual({ rrsp: 2000, interest: 40, dividends: 0 })
    expect([known(after, names.cash), known(after, names.tfsa), known(after, "Chequing")]).toEqual([5000, 10_000, 2000])
    // All of it is still there when the file is read again.
    expect(Result.getOrThrow(readFile6(writeHousehold(after))).household).toEqual(after)
  })
  it("files interest and dividends under their own category, made when there's none", async () => {
    const paid = [happened("i", "cash", "INTEREST", 5, "2026-12-02"), happened("v", "tfsa", "DIVIDEND", 12, "2026-12-03", { symbol: "XEQT" }), happened("s", "cash", "SPEND", -20, "2026-12-04")]
    const { h, says } = await sync(start(), three, paid, "2026-12-05")
    expect(rows(h).map((r) => [r.words, r.category])).toEqual([["Interest", "Interest & dividends"], ["Dividend: XEQT", "Interest & dividends"], ["Purchase", undefined]])
    expect(says).toContain("added 3 transactions (1 to review)")
    expect(h.ledger.categories.filter((c) => c.role === "interest")).toHaveLength(1)
    const next = await sync(h, three, [...paid, happened("i2", "cash", "INTEREST", 6, "2026-12-08")], "2026-12-09")
    expect(next.h.ledger.categories).toHaveLength(h.ledger.categories.length)
  })
  it("makes a move between two of them one move, seen in both (RI-86)", async () => {
    const { h } = await sync(start(), three, [
      happened("out", "cash", "INTERNAL_TRANSFER/SOURCE", -1000, "2026-12-03", { other: "tfsa" }), happened("in", "tfsa", "INTERNAL_TRANSFER/DESTINATION", 1000, "2026-12-03", { other: "cash" })
    ], "2026-12-05")
    expect([rows(h, names.cash), rows(h, names.tfsa)]).toMatchObject([[{ dollars: -1000, isMove: true }], [{ dollars: 1000, isMove: true }]])
    expect(h.ledger.entries.filter((e) => e.kind === "recorded")).toHaveLength(1)
    // Neither side comes in again.
    const again = await sync(h, three, [happened("out", "cash", "INTERNAL_TRANSFER/SOURCE", -1000, "2026-12-03", { other: "tfsa" }), happened("in", "tfsa", "INTERNAL_TRANSFER/DESTINATION", 1000, "2026-12-03", { other: "cash" })], "2026-12-06")
    expect(rows(again.h)).toHaveLength(2)
  })
  it("tells moves of one size on one day apart by the accounts they were between", async () => {
    const more: ReadonlyArray<Account> = [account("Joint", 0, "2026-04-01", { kind: "savings" })], h = start(more), joint = Result.getOrThrow(change(h, Result.getOrThrow(linkAccount(h, "joint", h.ledger.accounts.find((a) => a.name === "Joint")!.id)).command))
    const both = (n: string, from: string, to: string) => [happened(`${n}o`, from, "INTERNAL_TRANSFER/SOURCE", -500, "2026-12-03", { other: to }), happened(`${n}i`, to, "INTERNAL_TRANSFER/DESTINATION", 500, "2026-12-03", { other: from })]
    const { h: after } = await sync(joint, [...three, { id: "joint", type: "CASH", name: "Joint", value: 100 }], [...both("a", "cash", "tfsa"), ...both("b", "joint", "rrsp"), ...both("c", "cash", "tfsa")], "2026-12-05")
    const nameOf = (id: string) => after.ledger.accounts.find((a) => a.id === id)!.name, entries = after.ledger.entries.filter((e) => e.kind === "recorded")
    expect(entries.map((e) => e.postings.map((p) => (p.to === "account" ? nameOf(p.account) : "elsewhere")).toSorted().join(" and ")).toSorted()).toEqual(["Joint and WS RRSP", "WS Cash and WS TFSA", "WS Cash and WS TFSA"])
    // Also when one side settled earlier.
    const pair = [...both("x", "cash", "rrsp"), ...both("y", "cash", "tfsa")], sent = pair.filter((f) => f.dollars < 0), later = await inOrder(start(), [three, sent, "2026-12-04"], [three, pair, "2026-12-05"])
    const went = later.ledger.entries.flatMap((e) => (e.kind === "recorded" ? [e.postings.flatMap((p) => (p.to === "account" ? [p.bank?.fingerprint?.slice(-2, -1)] : ["elsewhere"]))] : []))
    expect(went.toSorted()).toEqual([["x", "x"], ["y", "y"]])
  })
  it("empties an account here when the one it's linked to is closed, the once", async () => {
    const closed = three.map((a) => (a.id === "tfsa" ? { ...a, status: "closed", value: 0 } : a)), first = await sync(start(), three, [], "2026-12-05"), after = await sync(first.h, closed, [], "2026-12-06")
    expect([known(first.h, names.tfsa), known(after.h, names.tfsa)]).toEqual([10_000, 0])
    expect((await sync(after.h, closed, [], "2026-12-07")).says).toContain("Updated 2 balances")
    const h = start(), tfsa = h.ledger.accounts.find((a) => a.name === names.tfsa)!.id
    const held = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "setKnownBalance", account: tfsa, known: { amount: $(700), day: d("2026-12-01"), setAt: now }, adjustment: fresh.id() as EntryId, today: d("2026-12-01") } }))
    expect(known((await sync(held, closed, [], "2026-12-05")).h, names.tfsa)).toBe(0)
  })
  it("leaves out conversions and other currencies, and an account in dollars that aren't Canadian (RI-93)", async () => {
    const h = start([account("WS US", 1234, "2026-04-01", { kind: "investment" })]), us = h.ledger.accounts.find((a) => a.name === "WS US")!.id
    const linked = Result.getOrThrow(change(h, Result.getOrThrow(linkAccount(h, "usd", us)).command))
    const { h: after } = await sync(linked, [...three, { id: "usd", type: "SELF_DIRECTED_NON_REGISTERED", currency: "USD", value: 3000 }], [
      happened("fx", "cash", "FUNDS_CONVERSION", -1000, "2026-12-02"), happened("u1", "cash", "DEPOSIT/EFT", 500, "2026-12-02", { currency: "USD" }), happened("u2", "cash", "INTEREST", 10, "2026-12-03", { currency: "USD" }), happened("c1", "cash", "INTEREST", 5, "2026-12-03")
    ], "2026-12-05")
    expect(rows(after).map((r) => [r.words, r.dollars])).toEqual([["Interest", 5]])
    expect([figures(after)?.interest, known(after, "WS US")]).toEqual([5, 1234])
  })
  it("a card that's in credit is above zero, and one that's owing below (RI-91)", async () => {
    const card = account("WS Visa", 0, "2026-04-01", { kind: "creditCard", includeInCash: false }), h = start([card]), linked = Result.getOrThrow(change(h, Result.getOrThrow(linkAccount(h, "card", card.id)).command))
    const at = async (value: number) => known((await sync(linked, [{ id: "card", type: "CREDIT_CARD", value }], [], "2026-12-10")).h, "WS Visa")
    expect([await at(25), await at(-25), await at(0)]).toEqual([25, -25, 0])
  })
  it("ties accounts of one name together, the first time only", async () => {
    const h = start([account("TFSA", 0, "2026-04-01", { kind: "investment" }), account("Cash", 0, "2026-04-01"), account("cash", 0, "2026-04-01")], false), linksOf = (h: Household) => h.investments.links.map((l) => [l.wealthsimple, h.ledger.accounts.find((a) => a.id === l.account)?.name])
    const { h: after } = await sync(h, three, [], "2026-12-05")
    // Two are called Cash, so nothing says which.
    expect(linksOf(after)).toEqual([["tfsa", "TFSA"]])
    const none = Result.getOrThrow(change(after, Result.getOrThrow(linkAccount(after, "tfsa", undefined)).command))
    expect(linksOf((await sync(none, three, [], "2026-12-06")).h)).toEqual([])
    // Nor when two there are called the same.
    expect(linksOf((await sync(h, [...three, { id: "tfsa2", type: "MANAGED_TFSA", name: "TFSA", value: 1 }], [], "2026-12-05")).h)).toEqual([])
  })
  it("puts right what's read differently now, unless someone filed it", async () => {
    const spend = [happened("a", "cash", "SPEND", -30, "2026-12-02"), happened("b", "cash", "SPEND", -40, "2026-12-03"), happened("c", "cash", "SPEND", -50, "2026-12-04")]
    const { h } = await sync(start(), three, spend, "2026-12-05"), food = h.ledger.categories.find((c) => c.name === "Groceries")!, mine = register(h.ledger).find((r) => r.amount === $(-50))!
    const filed = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "fileRow", row: mine.row, payee: mine.payee, memo: "", parts: [{ amount: mine.amount, category: food.id }] } }))
    const { h: after } = await sync(filed, three, [{ ...spend[0]!, type: "FUNDS_CONVERSION" }, { ...spend[1]!, type: "WITHDRAWAL/EFT" }, { ...spend[2]!, type: "FUNDS_CONVERSION" }], "2026-12-06")
    expect(rows(after).map((r) => [r.dollars, r.isMove, r.category])).toEqual([[-40, true, undefined], [-50, false, "Groceries"]])
    expect(register(after.ledger).some((r) => r.posting.needsReview)).toBe(false)
    expect(known(after, names.cash)).toBe(5000)
  })
  it("joins two that turn out to be the sides of a move, and takes both out when neither happened", async () => {
    const sides = [happened("a", "cash", "SPEND", -500, "2026-12-02"), happened("b", "tfsa", "SOMETHING_NEW", 500, "2026-12-02")], entries = (h: Household) => h.ledger.entries.filter((e) => e.kind === "recorded").length
    const { h } = await sync(start(), three, sides, "2026-12-05"), move = [{ ...sides[0]!, type: "INTERNAL_TRANSFER/SOURCE", other: "tfsa" }, { ...sides[1]!, type: "INTERNAL_TRANSFER/DESTINATION", other: "cash" }]
    const joined = (await sync(h, three, move, "2026-12-06")).h
    expect([entries(h), entries(joined)]).toEqual([2, 1])
    expect(rows(joined).map((r) => [r.dollars, r.isMove]).toSorted()).toEqual([[-500, true], [500, true]])
    const cancelled = (await sync(joined, three, move.map((m) => ({ ...m, status: "cancelled" })), "2026-12-07")).h
    expect([entries(cancelled), rows(cancelled)]).toEqual([0, []])
    expect([known(cancelled, names.cash), known(cancelled, names.tfsa)]).toEqual([5000, 10_000])
  })
  it("takes out interest that was cancelled, unless someone filed it elsewhere", async () => {
    const paid = [happened("i", "cash", "INTEREST", 5, "2026-12-02"), happened("j", "cash", "INTEREST", 7, "2026-12-03")], { h } = await sync(start(), three, paid, "2026-12-05")
    const other = h.ledger.categories.find((c) => c.name === "Groceries")!, mine = register(h.ledger).find((r) => r.amount === $(7))!
    const filed = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "fileRow", row: mine.row, payee: mine.payee, memo: "", parts: [{ amount: mine.amount, category: other.id }] } }))
    expect(rows((await sync(filed, three, paid.map((p) => ({ ...p, status: "cancelled" })), "2026-12-06")).h).map((r) => r.dollars)).toEqual([7])
  })
  it("leaves alone what someone filed with the interest themselves", async () => {
    const spent = [happened("i", "cash", "INTEREST", 5, "2026-12-02"), happened("s", "cash", "SPEND", -9, "2026-12-03")], { h } = await sync(start(), three, spent, "2026-12-05")
    const interest = h.ledger.categories.find((c) => c.role === "interest")!, mine = register(h.ledger).find((r) => r.amount === $(-9))!
    const filed = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "fileRow", row: mine.row, payee: mine.payee, memo: "", parts: [{ amount: mine.amount, category: interest.id }] } }))
    expect(rows((await sync(filed, three, spent.map((p) => ({ ...p, status: "cancelled" })), "2026-12-06")).h).map((r) => r.dollars)).toEqual([-9])
  })
  it("clears the other income typed on Pay once, when Wealthsimple has it", async () => {
    const h: Household = { ...start(), payroll: { main: jobOf({ otherIncome: $(300) }) } }, paid = [happened("i", "cash", "INTEREST", 40, "2026-11-30")]
    const first = await sync(h, three, paid, "2026-12-05")
    expect(first.says).toContain("cleared the $300.00 of other income set by hand")
    expect(first.h.payroll.main?.otherIncome).toBe(0)
    const typed: Household = { ...first.h, payroll: { main: jobOf({ otherIncome: $(100) }) } }
    expect((await sync(typed, three, paid, "2026-12-06")).h.payroll.main?.otherIncome).toBe($(100))
  })
  it("goes on without history or holdings when they can't be read, and keeps what was known", async () => {
    const more: Partial<World> = { history: { cash: [["2026-11-27", 4900, 4800], ["2026-12-04", 5000, 4900]] }, holdings: { rrsp: [{ quantity: "1", totalValue: { amount: "20000", currency: "CAD" }, security: { id: "s", stock: { symbol: "XEQT", name: "All of it" } } }] } }
    const { h } = await sync(start(), three, [], "2026-12-05", more), link = h.investments.wealthsimple!
    expect(link.history?.find((x) => x.accountID === "cash")?.points.map((p) => p.value)).toEqual([$(4900), $(5000)])
    expect(link.holdings?.map((x) => [x.accountID, x.symbol])).toEqual([["rrsp", "XEQT"]])
    const without = (await sync(h, three, [], "2026-12-06", { ...more, fails: ["FetchAccountHistoricalFinancials", "FetchIdentityPositions"] })).h.investments.wealthsimple!
    expect([without.history, without.holdings]).toEqual([link.history, link.holdings])
    // A later figure for a day takes the earlier one's place, and only the last weeks are asked for again.
    const at = await signedIn({ accounts: three, feed: [], history: { cash: [["2026-01-02", 1, 1], ["2026-12-04", 5050, 4900], ["2026-12-11", 5100, 4900]] } })
    const read = await readEverything(at.client, whatToRead(link, d("2026-12-12")), hasEnded), after = Result.getOrThrow(takeSync(h, read, d("2026-12-12"), fresh, dayAt))
    expect(Result.getOrThrow(change(h, after.command)).investments.wealthsimple?.history?.find((x) => x.accountID === "cash")?.points.map((p) => p.value)).toEqual([$(4900), $(5050), $(5100)])
  })
  it("keeps the holdings known when one can't be told as its account's worth didn't come", async () => {
    const position = { quantity: "1", totalValue: { amount: "100", currency: "USD" }, percentageOfAccount: "50", security: { id: "s", stock: { symbol: "MPL" } } }, more: Partial<World> = { holdings: { rrsp: [position] } }
    const { h } = await sync(start(), three, [], "2026-12-05", more), after = (await sync(h, three.map(({ value, ...a }) => (a.id === "rrsp" ? a : { ...a, value: value! })), [], "2026-12-06", more)).h
    expect(after.investments.wealthsimple?.holdings).toEqual(h.investments.wealthsimple?.holdings)
    expect(h.investments.wealthsimple?.holdings?.map((x) => x.value)).toEqual([$(10_000)])
  })
  it("changes nothing when no account is listed", async () => {
    expect(await why(sync(start(), [], [], "2026-12-05"))).toContain("listed no accounts")
  })
})

describe("the year's figures for tax", () => {
  const moved = (id: string, from: string, to: string, dollars: number, day = "2026-06-01"): ReadonlyArray<MadeItem> => [
    happened(`${id}-out`, from, "INTERNAL_TRANSFER/SOURCE", -dollars, day, { other: to }), happened(`${id}-in`, to, "INTERNAL_TRANSFER/DESTINATION", dollars, day, { other: from })
  ]
  const typed = (id: string, type: string, more: Partial<MadeAccount> = {}): MadeAccount => ({ id, type, name: id, value: 1, ...more })
  it("don't count a move between two RRSPs, two TFSAs, or from an FHSA to an RRSP (RI-87, RI-88)", async () => {
    const all = [typed("rA", "SELF_DIRECTED_RRSP"), typed("rB", "MANAGED_RRSP"), typed("tA", "SELF_DIRECTED_TFSA"), typed("tB", "MANAGED_TFSA"), typed("f", "SELF_DIRECTED_FHSA")]
    const among = [...moved("r", "rA", "rB", 5000), ...moved("t", "tA", "tB", 7000), ...moved("f", "f", "rA", 8000)]
    expect(figures((await sync(start(), all, among, "2026-12-05")).h)).toEqual({ rrsp: 0, interest: 0, dividends: 0 })
    expect(figures((await sync(start(), all, [...among, ...moved("x", "tA", "rA", 1000)], "2026-12-05")).h)).toEqual({ rrsp: 1000, interest: 0, dividends: 0, out: 1000 })
  })
  it("don't count what came off pay (RI-92)", async () => {
    const all = [...three, typed("grp", "GROUP_RRSP", { name: "Group retirement plan" }), typed("mw", "MANAGED_RRSP", { name: "Maple Widgets RRSP" })], feed = [
      happened("g1", "grp", "DEPOSIT/AFT", 300, "2026-03-13"), happened("g2", "grp", "GROUP_CONTRIBUTION/EMPLOYEE", 100, "2026-03-13"), happened("w1", "mw", "DEPOSIT/AFT", 400, "2026-04-15"),
      happened("p1", "rrsp", "DEPOSIT/AFT", 250, "2026-05-15", { sender: "MAPLE WIDGETS LTD" }), happened("b1", "rrsp", "DEPOSIT/EFT", 1000, "2026-06-01")
    ]
    const { h } = await sync(start(), all, feed, "2026-12-05")
    expect(h.investments.wealthsimple?.throughPayroll).toEqual(["grp", "mw"])
    expect(figures(h)?.rrsp).toBe(1000)
    // Said not to be, it stays that way, and counts.
    const own = Result.getOrThrow(change(h, Result.getOrThrow(setThroughPayroll(h, "mw", false)).command)), after = (await sync(own, all, feed, "2026-12-06")).h
    expect([after.investments.wealthsimple?.throughPayroll, figures(after)?.rrsp]).toEqual([["grp"], 1400])
    // One that's closed and empty by the first sync is still known for what it was.
    const closed = await sync(start(), [...three, typed("mw", "MANAGED_RRSP", { name: "Maple Widgets RRSP", status: "closed", value: 0 })], feed.slice(2), "2026-12-05")
    expect([closed.h.investments.wealthsimple?.throughPayroll, figures(closed.h)?.rrsp]).toEqual([["mw"], 1000])
  })
  it("have what went into a TFSA and out of it", async () => {
    const { h } = await sync(start(), three, [
      happened("t1", "tfsa", "DEPOSIT/EFT", 2000, "2026-02-02"), happened("t2", "tfsa", "P2P_PAYMENT/RECEIVE", 50, "2026-03-01"), ...moved("t3", "cash", "tfsa", 500, "2026-04-01"),
      happened("t4", "tfsa", "INSTITUTIONAL_TRANSFER_INTENT/TRANSFER_IN", 3000, "2026-05-01"), happened("t5", "tfsa", "DIVIDEND", 10, "2026-05-29"), happened("t6", "tfsa", "WITHDRAWAL/EFT", -300, "2026-06-01"),
      ...moved("t7", "tfsa", "cash", 200, "2026-07-01"), happened("t8", "tfsa", "FEE", -5, "2026-07-31")
    ], "2026-12-05")
    expect(figures(h)).toEqual({ rrsp: 0, interest: 0, dividends: 0, in: 2550, out: 500 })
  })
  it("keep last year's until April ends (RI-89)", async () => {
    const feed = [
      ...Array.from({ length: 12 }, (_, i) => happened(`i${i}`, "cash", "INTEREST", 40, Days.toIso(Days.lastOfMonth(2026, i + 1)))), happened("r1", "rrsp", "DEPOSIT/EFT", 3000, "2026-06-10"), happened("r2", "rrsp", "DEPOSIT/EFT", 2000, "2026-12-28")
    ]
    const december = await inOrder(start(), [three, feed, "2026-11-15"], [three, feed, "2026-12-20"])
    expect(figures(december)).toEqual({ rrsp: 3000, interest: 440, dividends: 0 })
    const april = await inOrder(december, [three, feed, "2027-01-05"], [three, feed, "2027-04-30"])
    expect(figures(april)).toEqual({ rrsp: 5000, interest: 480, dividends: 0 })
    expect(rows(april).every((r) => r.day >= "2026-11-01")).toBe(true)
    const may = await sync(april, three, [...feed, happened("late", "rrsp", "DEPOSIT/EFT", 1000, "2026-12-30")], "2027-05-10")
    expect(figures(may.h)).toEqual(figures(april))
    expect(figures(may.h, 2027)).toEqual({ rrsp: 0, interest: 0, dividends: 0 })
  })
  it("still have an account's that was closed, or isn't listed or named any more (RI-90)", async () => {
    const gone = [typed("tA", "SELF_DIRECTED_TFSA", { value: 0 }), typed("rA", "SELF_DIRECTED_RRSP", { value: 0 }), typed("nA", "SELF_DIRECTED_NON_REGISTERED", { value: 0 }), typed("cash", "CASH", { value: 500 })], feed = [
      happened("t1", "tA", "DEPOSIT/EFT", 7000, "2026-02-03"), happened("r1", "rA", "DEPOSIT/EFT", 5000, "2026-02-20"), happened("d1", "nA", "DIVIDEND", 120, "2026-03-15"), happened("t2", "tA", "WITHDRAWAL/EFT", -7000, "2026-06-01"),
      happened("r2", "rA", "INSTITUTIONAL_TRANSFER_INTENT/TRANSFER_OUT", -5000, "2026-06-01"), happened("d2", "nA", "WITHDRAWAL/EFT", -1120, "2026-06-01")
    ]
    const closed = gone.map((a) => (a.id === "cash" ? a : { ...a, status: "closed" })), after = await inOrder(start(), [gone, feed, "2026-06-10"], [closed, feed, "2026-07-10"])
    expect(figures(after)).toEqual({ rrsp: 5000, interest: 0, dividends: 120, in: 7000, out: 7000 })
    expect(after.investments.wealthsimple?.accounts.map((a) => a.id)).toEqual(["cash"])
    // Nothing is read any more in one that isn't listed.
    for (const before of [gone, closed]) {
      const unlisted = await inOrder(start(), [before, feed, "2026-06-10"], [[typed("cash", "CASH", { value: 500 })], feed, "2026-07-10"], [[typed("cash", "CASH", { value: 500 })], feed, "2026-08-10"])
      expect(figures(unlisted)).toEqual(figures(after))
      expect(Result.getOrThrow(readFile6(writeHousehold(unlisted))).household).toEqual(unlisted)
    }

    const a = [typed("tA", "SELF_DIRECTED_TFSA"), typed("rA", "SELF_DIRECTED_RRSP")], b = [typed("tB", "MANAGED_TFSA"), typed("rB", "MANAGED_RRSP")], arrived = [...moved("t", "tA", "tB", 7000), ...moved("r", "rA", "rB", 5000)].filter((f) => f.account.endsWith("B"))
    const unnamed = a.map((x) => ({ ...x, type: "" })), empty = a.map((x) => ({ ...x, status: "closed", value: 0 }))
    for (const before of [[a], [empty], [unnamed, a], [a, unnamed]]) {
      const known = await inOrder(start(), ...before.map((some, i) => [[...some, ...b], [], `2026-05-${10 + i}`] as const), [b, arrived, "2026-08-10"], [b, arrived, "2026-09-10"])
      expect(figures(known)).toEqual({ rrsp: 0, interest: 0, dividends: 0 })
      expect(known.investments.wealthsimple?.seen?.map((s) => s.id).toSorted()).toEqual(["rA", "rB", "tA", "tB"])
    }
  })
  it("keep what a file from before has in all, for an account that's gone", async () => {
    const both = [typed("rA", "SELF_DIRECTED_RRSP"), typed("rB", "MANAGED_RRSP")], feed = [happened("a", "rA", "DEPOSIT/EFT", 3000, "2026-02-03"), happened("b", "rB", "DEPOSIT/EFT", 2000, "2026-02-03")]
    const { h } = await sync(start(), both, feed, "2026-06-10"), link = h.investments.wealthsimple!, { whose: _, ...withoutWhose } = link, old: Household = { ...h, investments: { ...h.investments, wealthsimple: { ...withoutWhose, seen: link.seen!.map(({ id, type }) => ({ id, type })) } } }
    const later = [...feed, happened("c", "rB", "DEPOSIT/EFT", 100, "2026-07-20")], after = await inOrder(old, [[both[1]!], feed, "2026-07-10"], [[both[1]!], later, "2026-08-10"])
    expect(figures(after)?.rrsp).toBe(5100)
    // With both gone, each takes its own part along when it's listed again, and what's left is the other's.
    const neither = [typed("cash", "CASH")], listed = { ...old, investments: { ...old.investments, wealthsimple: { ...old.investments.wealthsimple!, seen: [...old.investments.wealthsimple!.seen!, { id: "cash", type: "CASH" }] } } }
    const months = [[neither, [], "2026-07-10"], [[...neither, both[0]!], feed, "2026-08-10"], [[...neither, both[0]!], feed, "2026-09-10"], [[...neither, ...both], feed, "2026-10-10"]] as const
    for (const [i] of months.entries()) expect(figures(await inOrder(listed, ...months.slice(0, i + 1)))?.rrsp).toBe(5000)
    // What came in since isn't taken off what the one that's gone had.
    expect(figures((await sync(old, [both[1]!], later, "2026-08-10")).h)?.rrsp).toBe(5100)
    // A listed one that isn't named any more is what it was.
    const { accounts } = old.investments.wealthsimple!, older: Household = { ...old, investments: { ...old.investments, wealthsimple: { ...withoutWhose, accounts } } }
    const { seen: _seen, ...unseen } = older.investments.wealthsimple!
    expect(figures((await sync({ ...older, investments: { ...older.investments, wealthsimple: unseen } }, [{ ...both[1]!, type: "" }], feed, "2026-07-10")).h)?.rrsp).toBe(5000)
    // Somebody else's accounts say nothing of what was in these.
    expect(figures(await inOrder(old, [[typed("rC", "SELF_DIRECTED_RRSP")], [], "2026-07-10"]))?.rrsp).toBe(0)
  })
  it("don't count what somebody else paid in, also with an account of the two", async () => {
    const joint = typed("joint", "CASH"), mine = await inOrder(start(), [[typed("rA", "SELF_DIRECTED_RRSP"), joint], [happened("a", "rA", "DEPOSIT/EFT", 3000, "2026-02-03")], "2026-06-10"])
    const again = await sync(mine, [joint], [], "2026-07-10"), theirs = await sync(mine, [joint], [], "2026-07-10", { whose: "identity-2" })
    expect([figures(again.h)?.rrsp, figures(theirs.h)?.rrsp]).toEqual([3000, 0])
    // Nor what the other's accounts were worth and held, or an earlier year's figures.
    const at = (value: number) => ({ history: { rA: [["2026-06-05", value, value]], joint: [["2026-06-05", 1, 1]] } }) as const, holds = (id: string) => [{ quantity: "1", totalValue: { amount: "1", currency: "CAD" }, security: { id } }]
    const theirsToo = await sync(start(), [typed("rA", "SELF_DIRECTED_RRSP"), joint], [happened("a", "rA", "DEPOSIT/EFT", 3000, "2025-12-03")], "2026-04-10", { ...at(5), holdings: { rA: holds("x"), joint: holds("y") } })
    const after = (await sync(theirsToo.h, [joint], [], "2026-05-10", { whose: "identity-2", fails: ["FetchIdentityPositions", "FetchAccountHistoricalFinancials"] })).h.investments.wealthsimple!
    expect([after.history?.map((x) => x.accountID), after.holdings?.map((x) => x.accountID), after.tax.map((t) => t.year)]).toEqual([["joint"], ["joint"], [2026]])
  })
  it("fill in the accounts seen, for a file from before they were kept (RI-95)", async () => {
    const { h } = await sync(start(), three, [], "2026-06-10"), { seen: _, ...link } = h.investments.wealthsimple!, old: Household = { ...h, investments: { ...h.investments, wealthsimple: link } }
    const { h: after } = await sync(Result.getOrThrow(readFile6(writeHousehold(old))).household, three, [], "2026-07-10")
    expect(after.investments.wealthsimple?.seen).toEqual(h.investments.wealthsimple?.seen)
  })
})

describe("by hand", () => {
  it("a sign-in belongs to the household it was made for, and what was read stays without it", async () => {
    const { h } = await sync(start(), three, [], "2026-12-05")
    expect([isOurs(h, { signIn: "mine" }), isOurs(h, { signIn: "another" }), isOurs(h, undefined), isOurs(newHousehold("AB", fresh.id), { signIn: "mine" })]).toEqual([true, false, false, false])
    const out = Result.getOrThrow(change(h, disconnect))
    expect([isOurs(out, { signIn: "mine" }), out.investments.wealthsimple?.accounts.length, out.investments.links.length]).toEqual([false, 3, 3])
  })
  it("an account here is kept by one there at most", async () => {
    const { h } = await sync(start(), three, [], "2026-12-05"), cash = h.ledger.accounts.find((a) => a.name === names.cash)!.id
    const dealt = Result.getOrThrow(linkAccount(h, "tfsa", cash))
    expect(dealt.says).toBe("TFSA keeps WS Cash up to date from the next sync.")
    expect(Result.getOrThrow(change(h, dealt.command)).investments.links.filter((l) => l.account === cash || l.wealthsimple === "tfsa")).toEqual([{ account: cash, wealthsimple: "tfsa" }])
  })
  it("activity from an earlier day comes in at the next sync, and nothing twice", async () => {
    const feed = [happened("a", "cash", "SPEND", -30, "2026-10-02"), happened("b", "cash", "SPEND", -40, "2026-12-03")], { h } = await sync(start(), three, feed, "2026-12-05")
    const earlier = Result.getOrThrow(change(h, Result.getOrThrow(bringInFrom(h, d("2026-10-01"))).command))
    expect(rows((await sync(earlier, three, feed, "2026-12-06")).h).map((r) => r.dollars).toSorted()).toEqual([-30, -40])
  })
})
