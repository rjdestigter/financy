import { spawn } from "node:child_process"
import { mkdtemp, readFile, rm } from "node:fs/promises"
import { createRequire } from "node:module"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { createInterface } from "node:readline"
import { _electron, expect, test } from "@playwright/test"

const electron = createRequire(import.meta.url)("electron") as unknown as string

/** The connector as an AI app starts it. */
const connector = (folder: string) => {
  const server = spawn(electron, ["dist/electron/financy-mcp.js"], {
    // A container has no user for Chromium's own sandbox to drop to. This is for the app it opens.
    env: { ...process.env, ELECTRON_RUN_AS_NODE: "1", ...(process.getuid?.() === 0 ? { ELECTRON_DISABLE_SANDBOX: "1" } : {}), FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07" }, stdio: ["pipe", "pipe", "ignore"]
  })
  const lines = createInterface({ input: server.stdout })[Symbol.asyncIterator]()
  let id = 0
  const ask = async (method: string, params: object = {}) => {
    server.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params })}\n`)
    return JSON.parse((await lines.next()).value as string).result
  }
  return { ask, call: async (name: string, given: object = {}) => (await ask("tools/call", { name, arguments: given })) as { content: [{ text: string }]; isError: boolean }, stop: () => server.stdin.end() }
}

test("an assistant reaches the desktop app through the connector, and is asked about before it sees any money", async () => {
  const folder = await mkdtemp(join(tmpdir(), "fin-"))
  const app = await _electron.launch({
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07" }
  })
  const page = await app.firstWindow(), claude = connector(folder)
  expect((await claude.ask("initialize", { protocolVersion: "2025-06-18", clientInfo: { name: "claude-ai" } })).serverInfo.name).toBe("financy")
  expect((await claude.ask("tools/list")).tools.length).toBeGreaterThan(10)

  await page.getByRole("button", { name: "Try a sample household" }).click()
  await expect(page.locator(".account", { hasText: "Everyday Chequing" })).toBeVisible()
  const refused = await claude.call("get_balances")
  expect(refused.isError).toBe(true)
  expect(refused.content[0].text).toContain("Reading is turned off")
  expect((await claude.call("list_items")).isError).toBe(false)

  // What it looked at is in the household's file once that's saved.
  await expect.poll(async () => JSON.parse(await readFile(join(folder, "household", "household.json"), "utf8")).assistance?.activity?.map((a: { tool: string; assistant: string }) => `${a.assistant} ${a.tool}`)).toEqual(["Claude list_items"])
  claude.stop()
  await app.close()
  await rm(folder, { recursive: true, force: true })
})

test("a call opens the app when it isn't running", async () => {
  const folder = await mkdtemp(join(tmpdir(), "fin-")), claude = connector(folder)
  expect((await claude.ask("tools/list")).tools.length).toBeGreaterThan(10)
  const answer = await claude.call("list_items")
  expect(answer).toMatchObject({ isError: true, content: [{ text: "There's no household in Financy yet. The user sets one up in the app's own window first." }] })
  claude.stop()
  // Nobody else has it, so it's closed from here: it holds its own folder's lock, whose link names it.
  const { readlink } = await import("node:fs/promises"), pid = Number((await readlink(join(folder, "browser", "SingletonLock"))).split("-").at(-1))
  process.kill(pid)
  await expect.poll(() => { try { process.kill(pid, 0); return true } catch { return false } }).toBe(false)
  await rm(folder, { recursive: true, force: true })
})
