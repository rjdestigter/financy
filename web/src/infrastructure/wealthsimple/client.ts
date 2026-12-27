import type { Answer, AtWealthsimple, SignedIn } from "../../application/investments/wealthsimple.ts"
import { Days } from "../../shared-kernel/index.ts"
import { appScript, isWealthsimple } from "./hosts.ts"
import { readSigned, snippetFor } from "./passkey.ts"
import { accountsQuery, feedQuery, historyQuery, holdingsQuery, type Query } from "./queries.ts"
import { at, isJson, type Json, listAt, type LocalDay, readAccount, readFeedItem, readHistoryPoint, readHolding, textAt } from "./translate.ts"

/*
 * Talks to Wealthsimple as its own web app does, and only to read: a session is never asked for more, nor kept with more. The
 * password, the code and the passkey's answer go to Wealthsimple and aren't kept.
 */

const api = "https://api.production.wealthsimple.com/v1"
const addresses = {
  token: `${api}/oauth/v2/token`, whoIs: `${api}/oauth/v2/token/info`, passkey: `${api}/webauthn/authentication/options`, approval: `${api}/login_challenge`,
  data: "https://my.wealthsimple.com/graphql", signInPage: "https://my.wealthsimple.com/app/login"
} as const
const readOnly = ["invest.read", "trade.read", "tax.read"]
/** Wealthsimple's web app names itself with this in every browser, so it's no secret. It's for when its page doesn't say. */
const usualClient = "4da53ac2b03225bed1550eba8e4611e086c7b905a3855e6ed12ea08c246758fa"
const web = { "x-wealthsimple-client": "@wealthsimple/wealthsimple" }
/** What a request waits for, in milliseconds. */
const patience = 30_000
const approvalEvery = 5_000, approvalWithin = 120_000

/** What's kept of a sign-in, by the computer's own keychain. */
export interface Session {
  readonly signIn: string
  readonly accessToken: string
  readonly refreshToken: string
  readonly client: string
  readonly device: string
  readonly session: string
  readonly identity: string
  readonly email?: string
}
export const isSession = (v: unknown): v is Session =>
  isJson(v) && ["signIn", "accessToken", "refreshToken", "client", "device", "session", "identity"].every((k) => typeof v[k] === "string") && (v.email === undefined || typeof v.email === "string")

/** Why something didn't come of it, in words for the person. */
export class Problem extends Error {
  readonly why: Extract<Answer<never>, { isDone: false }>["why"]
  /** What went wrong underneath, for the log. Never in Wealthsimple's words. */
  readonly detail: string | undefined
  constructor(why: Problem["why"], message: string, detail?: string) {
    super(message)
    this.why = why
    this.detail = detail
  }
}
const failed = (message: string): Problem => new Problem("failed", message)
const notSignedIn = (message = "Not signed in to Wealthsimple."): Problem => new Problem("signedOut", message)
const didntSignIn = (why: string): Problem => failed(`Wealthsimple didn't sign you in: ${why}`)
const unexpected = (what: string): Problem => new Problem("failed", "Wealthsimple sent something Financy didn't expect. Try again in a little while.", what)
export const hasEnded = (e: unknown): boolean => e instanceof Problem && e.why === "signedOut"

export interface Outside {
  readonly fetch: (address: string, init: RequestInit) => Promise<Response>
  /** A cookie that Wealthsimple's pages left. */
  readonly cookie: (name: string) => Promise<string | undefined>
  /** Lets go of those cookies. */
  readonly forget: () => Promise<void>
  readonly newId: () => string
  readonly localDay: LocalDay
  readonly wait: (milliseconds: number) => Promise<void>
  /** Milliseconds gone by since some moment. */
  readonly clock: () => number
  /** Keeps the session, or with none forgets it. When it can't be kept, it lasts until the app closes. */
  readonly keep: (session: Session | undefined) => Promise<void>
  /** What was called and how it went. Never what was sent or came back. */
  readonly log: (line: string) => void
}

interface Reply { readonly status: number; readonly body: Json }
/** Who's asking, for one sign-in from its first request to its last. */
interface Asker { readonly client: string; readonly device: string; readonly session: string }
const idsOf = ({ device, session }: Asker) => ({ "x-ws-session-id": session, "x-ws-device-id": device })
/** Whether a session can do no more than read. One that doesn't say what it can do got what was asked for, which is only that. */
const onlyReads = ({ scope }: Json): boolean => {
  if (scope === undefined || scope === null) return true
  const all: ReadonlyArray<unknown> | undefined = typeof scope === "string" ? scope.split(/\s+/).filter((s) => s !== "") : Array.isArray(scope) ? scope : undefined
  return all?.every((s) => typeof s === "string" && readOnly.includes(s)) ?? false
}
const bearer = (token: string) => ({ authorization: `Bearer ${token}` })

const isRefused = ({ body, status }: Reply): boolean => {
  const errors = listAt(body, "errors"), said = [...errors.map((e) => textAt(e, "message")), textAt(body, "message")]
  return status === 401 || errors.some((e) => at(e, "extensions", "code") === "UNAUTHENTICATED") || said.some((m) => m?.replace(/\.$/, "") === "Not Authorized")
}

/** For the log: the error's code, and which names came back, but nothing they hold. What an error says in words can repeat what was sent. */
const outline = (body: Json): string => {
  const errors = [textAt(body, "error"), textAt(body, "status"), ...listAt(body, "errors").map((e) => textAt(e, "extensions", "code") ?? "no code")].filter((c) => c !== undefined && /^[a-z_ ]{1,40}$/i.test(c))
  return [...(errors.length > 0 ? [errors.join("/")] : []), `keys=${Object.keys(body).toSorted().join(",")}`].join(" ")
}

export interface Client extends AtWealthsimple {
  readonly signedIn: () => SignedIn | undefined
  readonly signIn: (typed: { readonly email: string; readonly password: string; readonly code?: string }) => Promise<SignedIn>
  /** The snippet for the browser. */
  readonly startPasskey: () => Promise<string>
  readonly finishPasskey: (pasted: string) => Promise<SignedIn>
  readonly stopSigningIn: () => void
  readonly signOut: () => Promise<void>
}

export const wealthsimpleClient = (kept: Session | undefined, { clock, cookie, fetch, forget, keep, localDay, log, newId, wait }: Outside): Client => {
  let session = kept, saving: Promise<void> = Promise.resolve()
  /** Keeps the session there is by then. One after another, so what's kept last is the last there was. */
  const save = (): Promise<void> => {
    saving = saving.catch(() => undefined).then(() => keep(session))
    return saving
  }
  /** The sign-in under way. Another one, or stopping it, takes its place, and nothing comes of it after that. */
  let current: { readonly stop: AbortController; readonly asker?: Asker; readonly challenge?: string } | undefined

  const send = async (address: string, init: Pick<RequestInit, "method" | "body" | "headers">, stop?: AbortSignal): Promise<Response> => {
    if (!isWealthsimple(address)) throw unexpected(`an address that isn't its own, ${URL.canParse(address) ? new URL(address).hostname : "?"}`)
    const late = AbortSignal.timeout(patience)
    try {
      return await fetch(address, { ...init, signal: stop ? AbortSignal.any([late, stop]) : late })
    } catch (e) {
      log(`${init.method ?? "GET"} ${new URL(address).host}${new URL(address).pathname} failed: ${e instanceof Error ? e.message : "?"}`)
      if (stop?.aborted) throw failed("The sign-in was stopped.")
      throw failed(late.aborted ? "Wealthsimple took too long to answer. Try again in a little while." : "Wealthsimple couldn't be reached. Check your connection and try again.")
    }
  }
  const ask = async (address: string, { body, headers = {}, method = "POST", stop }: { readonly method?: "GET" | "POST"; readonly body?: Json; readonly headers?: Readonly<Record<string, string>>; readonly stop?: AbortSignal | undefined }): Promise<Reply> => {
    const response = await send(address, { method, headers: { accept: "application/json", "content-type": "application/json", ...headers }, ...(body ? { body: JSON.stringify(body) } : {}) }, stop)
    const text = await response.text().catch(() => ""), { status } = response
    const read = ((): unknown => { try { return text === "" ? {} : JSON.parse(text) } catch { return undefined } })()
    log(`${method} ${new URL(address).host}${new URL(address).pathname}${typeof body?.grant_type === "string" ? ` grant=${body.grant_type}` : ""} ${status} ${isJson(read) ? outline(read) : "not JSON"}`)
    if (!isJson(read)) throw status === 403 ? failed("Wealthsimple blocked the request. Try again in a little while.") : unexpected(`HTTP ${status}`)
    return { status, body: read }
  }

  // ── Signing in ────────────────────────────────────────────────────────────────────────────────────────────────────

  /** As the sign-in page would name itself. */
  const newAsker = async (stop: AbortSignal): Promise<Asker> => {
    const textOf = async (address: string): Promise<string> => { const r = await send(address, {}, stop); return r.ok ? r.text() : "" }
    const html = await textOf(addresses.signInPage), script = appScript(html, addresses.signInPage)
    const code = script === undefined ? "" : await textOf(script).catch(() => "")
    const client = /"production"[^}]*clientId:"([a-f0-9]+)"/.exec(code)?.[1]
    log(`sign-in page: client ${client === undefined ? "not named, so the usual one" : client === usualClient ? "the usual one" : "a new one"}`)
    return { client: client ?? usualClient, device: (await cookie("wssdi")) ?? newId(), session: newId() }
  }
  const appToken = async (asker: Asker, stop: AbortSignal): Promise<string> => {
    const { body } = await ask(addresses.token, { body: { grant_type: "client_credentials", scope: "read", client_id: asker.client }, headers: idsOf(asker), stop })
    return textAt(body, "access_token") ?? (() => { throw unexpected("no token for the app") })()
  }
  const stopSigningIn = (): void => {
    current?.stop.abort()
    current = undefined
  }
  const begin = () => {
    current?.stop.abort()
    const begun = { stop: new AbortController() }
    current = begun
    return begun
  }

  /** Keeps what a sign-in gave, once it's known who it's for and that it can only read. */
  const keepNew = async ({ body, status }: Reply, asker: Asker, email: string | undefined, stop: AbortSignal): Promise<SignedIn> => {
    const accessToken = textAt(body, "access_token"), refreshToken = textAt(body, "refresh_token")
    if (status >= 300 || accessToken === undefined || refreshToken === undefined) throw unexpected("no session")
    if (!onlyReads(body)) throw didntSignIn("it gave more than read-only access, so the session wasn't kept.")
    const who = await ask(addresses.whoIs, { method: "GET", headers: { ...idsOf(asker), ...web, ...bearer(accessToken) }, stop }), identity = textAt(who.body, "identity_canonical_id")
    if (identity === undefined) throw unexpected("no identity")
    if (stop.aborted) throw failed("The sign-in was stopped.")
    const made: Session = { ...asker, signIn: newId(), accessToken, refreshToken, identity, ...(email === undefined ? {} : { email }) }
    const before = session
    session = made
    await save()
    if (stop.aborted) {
      // Stopped while it was being kept. What was there comes back, unless something came after it.
      if (session === made) {
        session = before
        await save()
      }
      throw failed("The sign-in was stopped.")
    }
    if (current?.stop.signal === stop) current = undefined
    return signedInAs(made)
  }
  const signedInAs = ({ email, signIn }: Session): SignedIn => ({ signIn, ...(email === undefined ? {} : { email }) })

  const waitForApproval = async (challenge: string, headers: Readonly<Record<string, string>>, stop: AbortSignal): Promise<void> => {
    const end = clock() + approvalWithin, left = (): number => Math.max(0, Math.ceil(end - clock()))
    const notApproved = (): Problem => failed("The sign-in wasn't approved in the Wealthsimple app within two minutes.")
    while (left() > 0) {
      const late = AbortSignal.timeout(left())
      const { body } = await ask(addresses.approval, { method: "GET", headers: { ...headers, "x-wealthsimple-login-challenge-id": challenge }, stop: AbortSignal.any([stop, late]) })
        .catch((e: unknown) => { throw late.aborted && !stop.aborted ? notApproved() : e })
      const status = (textAt(body, "status") ?? textAt(body, "data", "status") ?? "").toLowerCase()
      if (status === "approved") return
      if (status !== "" && status !== "pending") throw didntSignIn(`the sign-in was ${status}.`)
      await wait(Math.min(approvalEvery, left()))
      if (stop.aborted) throw failed("The sign-in was stopped.")
    }
    throw notApproved()
  }

  const signIn: Client["signIn"] = async ({ code = "", email, password }) => {
    const digits = code.replace(/\D/g, ""), had = digits === "" ? undefined : current?.asker
    const attempt = begin(), stop = attempt.stop.signal
    // The code goes with the same ids as the try that asked for it.
    const asker = had ?? (await newAsker(stop)), token = await appToken(asker, stop)
    const headers = { ...idsOf(asker), ...web, "x-ws-profile": "undefined", ...bearer(token), ...(digits === "" ? {} : { "x-wealthsimple-otp": `${digits};remember=true` }) }
    const body = { grant_type: "password", username: email, password, skip_provision: "true", scope: readOnly.join(" "), client_id: asker.client, otp_claim: null }
    const first = await ask(addresses.token, { body, headers, stop }), challenge = textAt(first.body, "login_challenge_id")
    const reply = first.body.error === "login_challenge_required" && challenge !== undefined
      ? await waitForApproval(challenge, headers, stop).then(() => ask(addresses.token, { body, headers: { ...headers, "x-wealthsimple-login-challenge-id": challenge }, stop })) : first
    const error = textAt(reply.body, "error")
    // It answers the same for a wrong password as when it wants a code.
    if (error === "invalid_grant" && digits === "") {
      if (current === attempt) current = { ...attempt, asker }
      throw new Problem("needsCode", "Enter the code from your authenticator app or text message.")
    }
    if (error === "invalid_grant") throw didntSignIn("the email, password or code wasn't accepted. If your account signs in with a passkey, use Passkey instead.")
    if (error !== undefined) throw didntSignIn(textAt(reply.body, "error_description") ?? error)
    return keepNew(reply, asker, email, stop)
  }

  const startPasskey: Client["startPasskey"] = async () => {
    const attempt = begin(), stop = attempt.stop.signal, asker = await newAsker(stop), token = await appToken(asker, stop)
    const { body, status } = await ask(addresses.passkey, { headers: { ...idsOf(asker), ...web, ...bearer(token) }, stop })
    const options = at(body, "options"), challenge = textAt(body, "challenge_key")
    if (status >= 300 || !isJson(options) || textAt(options, "challenge") === undefined || challenge === undefined) throw unexpected("no passkey challenge")
    if (current === attempt) current = { ...attempt, asker, challenge }
    return snippetFor(options)
  }
  const finishPasskey: Client["finishPasskey"] = async (pasted) => {
    const signed = readSigned(pasted), { asker, challenge } = current ?? {}
    if (!asker || challenge === undefined) throw didntSignIn("start again, as the passkey challenge is gone.")
    if (!signed) throw didntSignIn("what was pasted isn't a passkey's answer. Copy the snippet and run it again.")
    // A challenge works once.
    const stop = begin().stop.signal
    const reply = await ask(addresses.token, {
      body: { grant_type: "webauthn", challenge_key: challenge, webauthn_credential: signed, skip_provision: true, redirect_uri: addresses.signInPage, scope: readOnly.join(" "), client_id: asker.client },
      headers: { ...idsOf(asker), ...web, "x-ws-profile": "undefined" }, stop
    })
    const error = textAt(reply.body, "error")
    if (error === "login_challenge_required") throw didntSignIn("Wealthsimple wants extra approval for this sign-in; use email and password instead.")
    if (error !== undefined || reply.status >= 300) throw didntSignIn(textAt(reply.body, "error_description") ?? error ?? "the passkey wasn't accepted. Start again for a new challenge.")
    return keepNew(reply, asker, undefined, stop)
  }

  // ── Reading ───────────────────────────────────────────────────────────────────────────────────────────────────────

  const refresh = async (was: Session): Promise<Session> => {
    const { body, status } = await ask(addresses.token, {
      body: { grant_type: "refresh_token", refresh_token: was.refreshToken, client_id: was.client }, headers: { ...idsOf(was), ...web, "x-ws-profile": "invest" }
    })
    if (session !== was) throw notSignedIn()
    const accessToken = textAt(body, "access_token"), refreshToken = textAt(body, "refresh_token")
    const end = async (why: string) => {
      session = undefined
      await save()
      return notSignedIn(why)
    }
    if (status === 400 || status === 401) throw await end("The Wealthsimple session has ended. Sign in again.")
    if (!onlyReads(body)) throw await end("Wealthsimple gave more than read-only access, so Financy signed out. Sign in again.")
    if (accessToken === undefined || refreshToken === undefined) throw failed("Wealthsimple isn't answering as it should. Try again in a little while.")
    const next: Session = { ...was, accessToken, refreshToken }
    session = next
    await save()
    return next
  }

  const query = async ({ name, path, text }: Query, variables: Json): Promise<ReadonlyArray<unknown>> => {
    const askAs = (who: Session, cursor: string | undefined) => ask(addresses.data, {
      body: { operationName: name, query: text, variables: { ...variables, ...(cursor === undefined ? {} : { cursor }) } },
      headers: { ...idsOf(who), ...bearer(who.accessToken), "x-ws-profile": "trade", "x-ws-api-version": "12", "x-ws-locale": "en-CA", "x-platform-os": "web" }
    })
    const out: Array<unknown> = []
    let cursor: string | undefined, isRefreshed = false
    for (;;) {
      if (!session) throw notSignedIn()
      let reply = await askAs(session, cursor)
      if (isRefused(reply) && !isRefreshed) {
        isRefreshed = true
        reply = await askAs(await refresh(session), cursor)
      }
      if (isRefused(reply)) throw failed("Wealthsimple didn't allow reading this. Try again in a little while.")
      const found = at(reply.body, "data", ...path)
      // With an error beside it, what came isn't all there is, and would take the place of what's known.
      if (listAt(reply.body, "errors").length > 0 || !isJson(found) || !Array.isArray(found.edges)) throw unexpected(`${name} without its data`)
      const edges = listAt(found, "edges"), next = textAt(found, "pageInfo", "endCursor"), hasMore = at(found, "pageInfo", "hasNextPage")
      if (typeof hasMore !== "boolean") throw unexpected(`${name} without saying whether there's more`)
      out.push(...edges.map((e) => at(e, "node")))
      if (!hasMore) return out
      if (next === undefined || next === cursor) throw unexpected(`${name} without its next page`)
      cursor = next
    }
  }
  const identity = (): string => session?.identity ?? (() => { throw notSignedIn() })()
  const readable = <T>(read: (node: unknown) => T | undefined) => (nodes: ReadonlyArray<unknown>): ReadonlyArray<T> => nodes.flatMap((n) => read(n) ?? [])

  return {
    signedIn: () => session && signedInAs(session),
    signIn, startPasskey, finishPasskey,
    stopSigningIn,
    signOut: async () => {
      stopSigningIn()
      session = undefined
      await save()
      await forget()
    },
    whose: identity,
    accounts: async () => readable(readAccount)(await query(accountsQuery, { identityId: identity(), pageSize: 25 })),
    feed: async (accounts, from, through) => accounts.length === 0 ? [] : readable(readFeedItem(accounts, localDay))(await query(feedQuery, {
      orderBy: "OCCURRED_AT_DESC", first: 50, condition: { startDate: Days.toIso(from), endDate: Days.toIso(through), accountIds: accounts.map((a) => a.id) }
    })),
    history: async (account, from) => readable(readHistoryPoint)(await query(historyQuery, {
      id: account.id, currency: "CAD", resolution: "WEEKLY", first: 200, ...(from === undefined ? {} : { startDate: Days.toIso(from) })
    })),
    holdings: async (account) => readable(readHolding(account))(await query(holdingsQuery, { identityId: identity(), currency: "CAD", first: 100, accountIds: [account.id], includeSecurity: true }))
  }
}
