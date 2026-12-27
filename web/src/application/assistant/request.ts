import { assistantCalled } from "../../contexts/assistance/index.ts"
import { oldestServed } from "./relay.ts"

/** What a connector asked in one line. */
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
