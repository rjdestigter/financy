/* Which assistant it is, by the name its app gives. It's a label: the app can't check it, so nothing is ever allowed on the strength of it. */

const known: Readonly<Record<string, string>> = { "claude-ai": "Claude", "claude-code": "Claude Code", "cursor-vscode": "Cursor" }
const longest = 40

/** A client's own name as a person would write it: "codex-mcp-client" is Codex. Undefined when it gave none that can be shown. */
export const assistantCalled = (client: string | undefined): string | undefined => {
  const given = (client ?? "").replace(/[^\p{L}\p{N} .\-_+&']/gu, " ").replace(/\s+/g, " ").trim(), id = given.toLowerCase()
  if (Object.hasOwn(known, id)) return known[id]
  // Only an id is written out. A name with a capital is one already.
  const words = given.split(/[-_ ]+/).filter((w) => w !== ""), last = Math.max(0, words.findLastIndex((w) => !["mcp", "client"].includes(w)))
  const written = given !== id ? given : words.slice(0, last + 1).map((w) => w[0]!.toUpperCase() + w.slice(1)).join(" ")
  return written.slice(0, longest).trim() || undefined
}
/** For the start of a sentence. */
export const nameOf = (assistant: string | undefined): string => assistant ?? "An assistant"
/** For the middle of a sentence. */
export const assistantInSentence = (assistant: string | undefined): string => assistant ?? "an assistant"
