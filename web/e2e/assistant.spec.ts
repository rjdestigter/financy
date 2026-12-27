import { spawn } from "node:child_process"
import { mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises"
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
  const page = await app.firstWindow(), claude = connector(folder), balances = page.getByRole("group", { name: "Claude asked to see your balances." })
  expect((await claude.ask("initialize", { protocolVersion: "2025-06-18", clientInfo: { name: "claude-ai" } })).serverInfo.name).toBe("financy")
  expect((await claude.ask("tools/list")).tools.length).toBeGreaterThan(10)

  await page.getByRole("button", { name: "Try a sample household" }).click()
  await expect(page.locator(".account", { hasText: "Everyday Chequing" })).toBeVisible()
  const refused = await claude.call("get_balances")
  expect(refused.isError).toBe(true)
  expect(refused.content[0].text).toContain("Reading is turned off")
  expect((await claude.call("list_items")).isError).toBe(false)

  // A bill it read goes in with a copy of its PDF, or not at all.
  const pdf = join(folder, "november.pdf"), billed = {
    biller: "Telus", date: "2026-11-26", total: 243.5, document: pdf,
    lines: [{ name: "Internet 1 Gbps", amount: 85 }, { name: "Mobile, 2 lines", amount: 115 }, { name: "Phone payment", amount: 33.5 }, { name: "GST", amount: 10 }]
  }
  expect((await claude.call("add_bill", billed)).content[0].text).toBe(`There's no file at ${pdf}. Nothing was added.`)
  await writeFile(pdf, "%PDF-1.7 made up")
  expect((await claude.call("add_bill", billed)).content[0].text).toContain("Kept a copy of the document with it.")
  await expect(page.locator(".banner", { hasText: "Claude filed the Telus bill dated Nov 26, 2026 ($243.50)." })).toBeVisible()
  expect(await readFile(join(folder, "household", "Documents", "telus", "2026-11-26.pdf"), "utf8")).toBe("%PDF-1.7 made up")

  // Turning it on is the person's own click, once the question has been there for a moment.
  // Asked for again, the question is about that, and waits again.
  await claude.call("get_balances")
  await expect(balances).toContainText("lets any assistant you connect see them")
  await expect(balances.getByRole("button", { name: "Turn On" })).toBeDisabled()
  await balances.getByRole("button", { name: "Turn On" }).click()
  await expect(balances).toBeHidden()
  expect((await claude.call("get_balances")).content[0].text).toContain("Everyday Chequing")

  await page.getByRole("button", { name: "Settings", exact: true }).click()
  await page.getByRole("button", { name: "AI assistants", exact: true }).click()
  await expect(page.getByRole("switch", { name: "Let assistants see balances, transactions and the budget" })).toBeChecked()
  await expect(page.getByRole("switch", { name: "Let assistants make changes you ask for" })).not.toBeChecked()
  await expect(page.locator(".did li")).toHaveText([/Claude looked at your balances/, /Claude added a bill/, /Claude looked at/])
  await expect(page.getByText("Claude is connected.")).toBeVisible()

  // What it looked at is in the household's file once that's saved.
  await expect.poll(async () => JSON.parse(await readFile(join(folder, "household", "household.json"), "utf8")).assistance?.activity?.map((a: { tool: string; assistant: string }) => `${a.assistant} ${a.tool}`)).toEqual(["Claude list_items", "Claude add_bill", "Claude get_balances"])
  await page.getByRole("button", { name: "Clear history" }).click()
  await expect(page.getByText("No assistant has used Financy yet.")).toBeVisible()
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

test("Claude's desktop app is connected with one click, and the rest of its settings stay as they were", async () => {
  const folder = await mkdtemp(join(tmpdir(), "fin-")), settings = join(folder, "claude_desktop_config.json"), before = `{\n    "theme": "dark",\n    "mcpServers": {}\n}\n`
  await writeFile(settings, before)
  const app = await _electron.launch({
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07", FINANCES_CLAUDE_CONFIG: settings }
  })
  const page = await app.firstWindow()
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await page.getByRole("button", { name: "Settings", exact: true }).click()
  await page.getByRole("button", { name: "AI assistants", exact: true }).click()
  await page.getByRole("button", { name: "Connect an Assistant…" }).click()
  const sheet = page.getByRole("dialog", { name: "Connect an AI assistant" })
  await expect(sheet).toContainText("change nothing else in it")
  await sheet.getByRole("button", { name: "Copy the line for Claude Code" }).click()
  await expect(sheet.getByText("Copied")).toBeVisible()
  expect(await app.evaluate(({ clipboard }) => clipboard.readText())).toMatch(/^claude mcp add --env ELECTRON_RUN_AS_NODE=1 --scope user financy -- .*financy-mcp\.js$/)

  await sheet.getByRole("button", { name: "Add to Claude's Settings" }).click()
  await expect(sheet).toContainText("Added to Claude's settings.")
  const { mcpServers, theme } = JSON.parse(await readFile(settings, "utf8"))
  expect([theme, Object.keys(mcpServers), mcpServers.financy.env]).toEqual(["dark", ["financy"], { ELECTRON_RUN_AS_NODE: "1" }])
  const copies = (await readdir(folder)).filter((f) => f.includes("before-financy"))
  expect(await readFile(join(folder, copies[0]!), "utf8")).toBe(before)
  await sheet.getByRole("button", { name: "Done" }).click()
  await page.getByRole("button", { name: "Connect an Assistant…" }).click()
  await expect(sheet).toContainText("already start this copy")
  await app.close()
  await rm(folder, { recursive: true, force: true })
})

test("an assistant can't start the setup while dropped files are being read", async () => {
  const folder = await mkdtemp(join(tmpdir(), "fin-")), app = await _electron.launch({
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07" }
  })
  const page = await app.firstWindow(), starts = page.getByRole("button", { name: "Let an AI assistant set it up" })
  await expect(starts).toBeEnabled()
  await page.evaluate(() => {
    Blob.prototype.arrayBuffer = () => new Promise(() => {})
  })
  const picking = page.waitForEvent("filechooser")
  await page.getByRole("button", { name: /Drop your bank downloads here/ }).click()
  await (await picking).setFiles({ name: "chequing.csv", mimeType: "text/csv", buffer: Buffer.from("Date,Amount\n") })
  await expect(starts).toBeDisabled()
  await app.close()
})

test("an assistant does the first-run setup, and the person checks it", async () => {
  const folder = await mkdtemp(join(tmpdir(), "fin-")), launch = () => _electron.launch({
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07" }
  })
  const first = await launch(), begins = await first.firstWindow(), withIt = { name: "Let your assistant do the setup" }
  await begins.getByRole("button", { name: "Let an AI assistant set it up" }).click()
  await expect(begins.getByRole("heading", withIt)).toBeFocused()
  await expect(begins.getByText("Nothing yet. This fills in as your assistant works.")).toBeVisible()
  // The other way is one click away while nothing is in it, and so is this one from there.
  await begins.getByRole("button", { name: "Use the wizard instead" }).click()
  await expect(begins.getByRole("heading", { level: 1 })).toBeFocused()
  await begins.getByRole("button", { name: "Back" }).click()
  await begins.getByRole("button", { name: "Let an AI assistant set it up" }).click()
  await expect(begins.getByRole("heading", withIt)).toBeVisible()
  await first.close()

  // It's kept, so an app that's opened again goes on there.
  const app = await launch(), page = await app.firstWindow(), claude = connector(folder), row = (name: string) => page.locator(".checklist > li", { hasText: name })
  await expect(page.getByRole("heading", withIt)).toBeVisible()
  await claude.ask("initialize", { protocolVersion: "2025-06-18", clientInfo: { name: "claude-ai" } })
  const status = JSON.parse((await claude.call("get_setup_status")).content[0].text)
  expect([status.firstRunSetupOpen, status.enoughForAForecast]).toEqual([true, false])
  await expect(page.getByRole("heading", { name: "1. Connected" })).toBeVisible()

  const months = [7, 8, 9, 10, 11].map((m) => `2026-${String(m).padStart(2, "0")}`)
  const added = await claude.call("add_statement", {
    account: { name: "Everyday Chequing", kind: "chequing", lastDigits: "4567" }, from: "2026-07-01", to: "2026-11-30", openingBalance: 1000, closingBalance: 5150,
    rows: months.flatMap((m) => [{ date: `${m}-15`, description: "Payroll Northwind Logistics", amount: 2480 }, { date: `${m}-01`, description: "Rent Maple Court", amount: -1650 }])
  })
  expect(added.content[0].text, added.content[0].text).toContain("Everyday Chequing")
  expect(added.isError).toBe(false)
  await expect(row("Accounts")).toContainText("1 account: Everyday Chequing. 10 transactions from statements")
  await expect(row("Regular pay and bills")).toContainText("2 found repeating in your statements. Tick the ones to keep.")
  await expect(page.getByRole("button", { name: "Use the wizard instead" })).toBeHidden()

  // A question about a switch is asked here too, where the switches are.
  expect((await claude.call("get_balances")).isError).toBe(true)
  await page.getByRole("group", { name: "Claude asked to see your balances." }).getByRole("button", { name: "Turn On" }).click()
  await expect(page.getByRole("switch", { name: "Let assistants see balances, transactions and the budget" })).toBeChecked()

  await page.getByRole("button", { name: "Check what repeats" }).click()
  await expect(page.getByRole("checkbox")).toHaveCount(2)
  await page.getByRole("button", { name: "Show my forecast" }).click()
  await expect(page.getByRole("heading", { name: "You're set. Here are your next six weeks." })).toBeFocused()
  await page.getByRole("button", { name: "Change the province" }).click()
  await page.getByRole("button", { name: /Province or territory/ }).click()
  await page.getByRole("option", { name: "Ontario" }).click()
  await expect(page.getByText("Holidays and pay dates follow Ontario.").first()).toBeVisible()
  await page.getByRole("button", { name: "Open Financy" }).click()
  await expect(page.getByRole("heading", { name: "Overview" })).toBeVisible()
  await expect.poll(async () => {
    const { daysOff, preferences, scheduling } = JSON.parse(await readFile(join(folder, "household", "household.json"), "utf8"))
    return [daysOff.province, preferences.setupPending, preferences.nextSteps, scheduling.items.map((i: { name: string }) => i.name).sort()]
  }).toEqual(["ON", undefined, true, ["Payroll Northwind Logistics", "Rent Maple Court"]])
  claude.stop()
  await app.close()
  await rm(folder, { recursive: true, force: true })
})
