import { assistantCalled } from "../../contexts/assistance/index.ts"
import type { JsonSchema } from "./arguments.ts"

/*
 * What goes between the app and a connector: one line of JSON each way. The app owns the list of tools, so a connector that an AI app started before an
 * update still offers the new ones, and each answer holds the list's fingerprint, so the connector can tell that app when it changed.
 */

/** What an assistant is offered. */
export interface Offered {
  readonly tools: ReadonlyArray<{ readonly name: string; readonly description: string; readonly inputSchema: JsonSchema; readonly annotations?: { readonly readOnlyHint: true } }>
  readonly instructions: string
  readonly prompts: ReadonlyArray<{ readonly name: string; readonly title: string; readonly description: string; readonly text: string }>
}
export interface Catalogue extends Offered {
  readonly fingerprint: string
}

/** The shape of these messages. */
export const relayVersion = 2
/** The oldest connector that's still served. One that doesn't say is the first. */
export const oldestServed = 1

export type Request =
  | { readonly kind: "list"; readonly assistant: string | undefined }
  | { readonly kind: "call"; readonly tool: string; readonly sent: unknown; readonly assistant: string | undefined; readonly relay: number }
  | { readonly kind: "tooOld" }

/** Undefined when it can't be read. */
export const requestIn = (line: string): Request | undefined => {
  let sent: unknown
  try {
    sent = JSON.parse(line)
  } catch {
    return undefined
  }
  if (typeof sent !== "object" || sent === null) return undefined
  const { arguments: given, client, list, relay = 1, tool } = sent as Readonly<Partial<Record<"arguments" | "client" | "list" | "relay" | "tool", unknown>>>
  if (typeof relay !== "number") return undefined
  if (relay < oldestServed) return { kind: "tooOld" }
  const assistant = assistantCalled(typeof client === "string" ? client : undefined)
  return list === true ? { kind: "list", assistant } : typeof tool === "string" ? { kind: "call", tool, sent: given, assistant, relay } : undefined
}

const startAgain = "Quit and reopen the AI app you're using (or turn the Financy connector off and on in its settings) to load the current one."

export interface Said {
  readonly ok: boolean
  readonly text: string
}
export const no = (text: string): Said => ({ ok: false, text })
export const tooOld = no(`The Financy app was updated and this connector is too old to work with it. Nothing was changed. ${startAgain}`)
export const unreadable = no("The request couldn't be read.")

/** An older connector is served, and the person is told that newer tools may be missing. */
export const saidLine = ({ ok, text }: Said, { fingerprint }: Catalogue, relay = relayVersion): string => JSON.stringify({
  ok, fingerprint,
  text: relay < relayVersion
    ? `${text}\n\n(Note for the user: the Financy connector this assistant is running is out of date, so newer tools may be missing. ${startAgain})`
    : text
})
export const listLine = (offered: Catalogue): string => JSON.stringify({ ok: true, relay: relayVersion, ...offered })

const withSortedKeys = (x: unknown): unknown =>
  Array.isArray(x) ? x.map(withSortedKeys)
    : typeof x === "object" && x !== null ? Object.fromEntries(Object.entries(x).toSorted(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => [k, withSortedKeys(v)]))
    : x

/** FNV-1a, 64 bits: enough to tell things apart, not a security measure. */
export const hashOf = (text: string): string =>
  new TextEncoder().encode(text).reduce((h, b) => BigInt.asUintN(64, (h ^ BigInt(b)) * 0x100000001b3n), 0xcbf29ce484222325n).toString(16)
export const fingerprintOf = ({ instructions, prompts, tools }: Offered): string => hashOf(JSON.stringify(withSortedKeys({ tools, instructions, prompts })))
