import { spawn } from "node:child_process"
import { createInterface } from "node:readline"

/** The connector as an AI app starts it: the app's own program, as plain Node. */
export const connector = (program: string, script: string, more: Record<string, string> = {}) => {
  const server = spawn(program, [script], {
    // A container has no user for Chromium's own sandbox to drop to. This is for the app it opens.
    env: { ...process.env, ELECTRON_RUN_AS_NODE: "1", ...(process.getuid?.() === 0 ? { ELECTRON_DISABLE_SANDBOX: "1" } : {}), ...more }, stdio: ["pipe", "pipe", "ignore"]
  })
  const lines = createInterface({ input: server.stdout })[Symbol.asyncIterator]()
  let id = 0
  const ask = async (method: string, params: object = {}) => {
    server.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params })}\n`)
    return JSON.parse((await lines.next()).value as string).result
  }
  return { ask, call: async (name: string, given: object = {}) => (await ask("tools/call", { name, arguments: given })) as { content: [{ text: string }]; isError: boolean }, stop: () => server.stdin.end() }
}
