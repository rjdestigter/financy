import { appendFile, rename, stat } from "node:fs/promises"
import { join } from "node:path"
import { clipboard, ipcMain, type IpcMainInvokeEvent, safeStorage, type Session, session } from "electron"
import { Schema } from "effect"
import { type Answer, readEverything, ToRead, type Wealthsimple } from "../src/application/investments/wealthsimple.ts"
import { type Client, hasEnded, type Outside, Problem, wealthsimpleClient } from "../src/infrastructure/wealthsimple/client.ts"
import { isWealthsimple } from "../src/infrastructure/wealthsimple/hosts.ts"
import { readSigned } from "../src/infrastructure/wealthsimple/passkey.ts"
import { sessionFile } from "../src/infrastructure/wealthsimple/session-file.ts"
import { Days } from "../src/shared-kernel/index.ts"

/* The part of the app that talks to Wealthsimple. The page asks for a sign-in and for what's in the accounts, and never sees a token. */

/** Wealthsimple turns away what it doesn't take for a browser. */
const browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
const largestLog = 1_000_000

const logTo = (path: string) => {
  let last = Promise.resolve()
  return (line: string): void => {
    last = last.then(async () => {
      if (((await stat(path).catch(() => undefined))?.size ?? 0) > largestLog) await rename(path, `${path}.old`)
      await appendFile(path, `${new Date().toISOString()} ${line}\n`, { mode: 0o600 })
    }).catch(() => undefined)
  }
}

/** A session that keeps nothing on disk. Requests to anywhere it isn't for, redirects too, are stopped before they leave. */
const sessionFor = (name: string, isAllowed: (address: string) => boolean): Session => {
  const own = session.fromPartition(name, { cache: false })
  own.setUserAgent(browser, "en-CA,en;q=0.9")
  own.webRequest.onBeforeRequest(({ url }, answer) => answer({ cancel: !isAllowed(url) }))
  return own
}
const toWealthsimple = (): Pick<Outside, "fetch" | "cookie" | "forget"> => {
  const own = sessionFor("wealthsimple", isWealthsimple)
  return {
    fetch: (address, init) => own.fetch(address, init),
    cookie: async (name) => (await own.cookies.get({ domain: "wealthsimple.com", name }))[0]?.value,
    forget: () => own.clearStorageData().catch(() => undefined)
  }
}
/** A copy for checks talks to what stands in for Wealthsimple, or to nobody. */
const toStandIn = (standIn: string | undefined): Pick<Outside, "fetch" | "cookie" | "forget"> => {
  const own = sessionFor("stand-in", (address) => standIn !== undefined && address.startsWith(`${standIn}/`))
  return { fetch: (address, init) => own.fetch(`${standIn ?? "http://nobody.invalid"}/?to=${encodeURIComponent(address)}`, init), cookie: async () => undefined, forget: async () => undefined }
}

const text = (v: unknown): string => {
  if (typeof v !== "string" || v.length > 1000) throw new Error("That isn't text.")
  return v
}

/** Answers what the page asks. `checks` is where a copy for checks finds its stand-in. */
export const handleWealthsimple = (
  folder: string, checks: { readonly standIn: string | undefined } | undefined,
  fromPage: <A>(work: (...asked: ReadonlyArray<unknown>) => Promise<A>) => (event: IpcMainInvokeEvent, ...asked: ReadonlyArray<unknown>) => Promise<A>
): void => {
  const log = logTo(join(folder, "wealthsimple.log"))
  const start = async (): Promise<Client> => {
    // On Linux without a keyring, "encrypted" would only mean scrambled with a key that everyone knows.
    const isLocked = !checks && (await safeStorage.isAsyncEncryptionAvailable()) && (process.platform !== "linux" || safeStorage.getSelectedStorageBackend() !== "basic_text")
    const file = sessionFile(join(folder, "wealthsimple-sign-in"), isLocked ? { lock: (t) => safeStorage.encryptStringAsync(t), unlock: async (b) => (await safeStorage.decryptStringAsync(b)).result } : undefined, log)
    return wealthsimpleClient(await file.read(), {
      ...(checks ? toStandIn(checks.standIn) : toWealthsimple()), keep: file.keep, log,
      newId: () => crypto.randomUUID(), localDay: (at) => Days.day(at.getFullYear(), at.getMonth() + 1, at.getDate()), wait: (ms) => new Promise((done) => setTimeout(done, ms)), clock: () => performance.now()
    })
  }
  const client = start()
  const answer = async <T>(work: (client: Client) => Promise<T>): Promise<Answer<T>> => {
    try {
      return { isDone: true, value: await work(await client) }
    } catch (e) {
      const message = e instanceof Error ? e.message : "Something went wrong."
      // The message can hold Wealthsimple's own words, and those can repeat what was typed.
      log(e instanceof Problem ? `${e.why}${e.detail === undefined ? "" : `: ${e.detail}`}` : `failed: ${e instanceof Error ? e.name : "?"}`)
      return { isDone: false, why: e instanceof Problem ? e.why : "failed", message }
    }
  }
  const answers: { readonly [K in keyof Wealthsimple]: (...asked: ReadonlyArray<unknown>) => ReturnType<Wealthsimple[K]> } = {
    signedIn: async () => (await client).signedIn(),
    signIn: (typed) => answer(({ signIn }) => {
      const { code, email, password } = (typeof typed === "object" && typed !== null ? typed : {}) as Partial<Record<string, unknown>>
      return signIn({ email: text(email), password: text(password), ...(code === undefined ? {} : { code: text(code) }) })
    }),
    startPasskey: () => answer(async ({ startPasskey }) => {
      await clipboard.writeText(await startPasskey())
      return undefined
    }),
    finishPasskey: () => answer(async ({ finishPasskey }) => {
      const pasted = await clipboard.readText()
      // The snippet itself can still be on it.
      if (!readSigned(pasted)) throw new Problem("notYet", "The clipboard doesn't hold the passkey's answer yet. Run the snippet in the browser's console, then click the page.")
      await clipboard.clear()
      return finishPasskey(pasted)
    }),
    stopSigningIn: async () => (await client).stopSigningIn(),
    signOut: async () => (await client).signOut(),
    read: (what) => answer((at) => {
      if (!Schema.is(ToRead)(what)) throw new Error("That isn't something to read.")
      return readEverything(at, what, hasEnded)
    })
  }
  for (const [name, work] of Object.entries(answers)) ipcMain.handle(`wealthsimple:${name}`, fromPage(work as (...asked: ReadonlyArray<unknown>) => Promise<unknown>))
}
