import { mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { _electron, expect, test } from "@playwright/test"

const start = async (folder: string) => {
  const app = await _electron.launch({
    // A container has no user for Chromium's own sandbox to drop to; the page's sandbox stays on.
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07" }
  })
  return { app, page: await app.firstWindow() }
}

test("the desktop app keeps the household in a file, saves on closing, and refuses a damaged one", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-"))
  const file = join(folder, "household", "household.json")

  const first = await start(folder)
  await first.page.getByRole("button", { name: "Look around a sample household" }).click()
  await expect(first.page.locator(".account", { hasText: "Everyday Chequing" })).toContainText("$3,184.52")
  await first.page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await first.page.getByRole("button", { name: "Update balance…" }).click()
  await first.page.getByRole("dialog").getByRole("textbox").fill("2,000.00")
  await first.page.getByRole("button", { name: "Save", exact: true }).click()
  // Closed before the 400 ms are up.
  await first.app.close()
  expect(JSON.parse(await readFile(file, "utf8")).ledger.accounts[0].known.amount).toBe(200_000)
  expect((await readdir(join(folder, "household"))).toSorted()).toEqual(["household.backup.json", "household.json"])

  const second = await start(folder)
  await expect(second.page.locator(".account", { hasText: "Everyday Chequing" })).toContainText("$2,000.00")
  expect(await second.page.evaluate(() => "require" in globalThis || "process" in globalThis)).toBe(false)
  const refused = await second.page.evaluate(() =>
    window.financyDesktop!.folder.read("../../../etc/passwd").then(() => "read", (e: Error) => e.message))
  expect(refused).toContain("isn't one of the household's files")
  await second.app.close()

  // A backup it can't read stops the save, so closing asks. The answer is given for the person here.
  const backup = join(folder, "household", "household.backup.json")
  await writeFile(backup, `{"version": 99}`)
  const unsaved = await start(folder)
  await unsaved.page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await unsaved.page.getByRole("button", { name: "Update balance…" }).click()
  await unsaved.page.getByRole("dialog").getByRole("textbox").fill("1,000.00")
  await unsaved.page.getByRole("button", { name: "Save", exact: true }).click()
  await expect(unsaved.page.getByRole("status")).toContainText("Not saved")
  const answers = async (response: number) =>
    unsaved.app.evaluate(({ dialog }, response) => {
      const asked = globalThis as { times?: number }
      dialog.showMessageBox = async () => {
        asked.times = (asked.times ?? 0) + 1
        return { response, checkboxChecked: false }
      }
    }, response)
  await answers(0)
  await unsaved.app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0]?.close())
  await expect.poll(() => unsaved.app.evaluate(() => (globalThis as { times?: number }).times)).toBe(1)
  await expect(unsaved.page.locator(".account", { hasText: "Everyday Chequing" })).toContainText("$1,000.00")
  await answers(1)
  await unsaved.app.close()
  expect(await readFile(backup, "utf8")).toBe(`{"version": 99}`)

  await writeFile(file, "{ damaged")
  const third = await start(folder)
  await expect(third.page.getByRole("alert")).toContainText("Financy couldn't read this data file.")
  // What was kept can still be got at.
  await third.page.getByRole("button", { name: "Kept copies…" }).click()
  await expect(third.page.getByRole("dialog")).toContainText("household.backup.json")
  await third.app.close()
  expect(await readFile(file, "utf8")).toBe("{ damaged")
})

test("a household whose file is taken away while it's open can be saved again", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-"))
  const file = join(folder, "household", "household.json")
  const { app, page } = await start(folder)
  await page.getByRole("button", { name: "Look around a sample household" }).click()
  await expect(page.locator(".account", { hasText: "Everyday Chequing" })).toBeVisible()
  const text = await readFile(file, "utf8")
  await rm(file)
  await expect(page.getByRole("status")).toContainText("file isn't there any more", { timeout: 10_000 })
  await expect(page.locator(".account", { hasText: "Everyday Chequing" })).toContainText("$3,184.52")
  await page.getByRole("button", { name: "Try again" }).click()
  await expect(page.getByRole("status")).toBeHidden()
  expect(await readFile(file, "utf8")).toBe(text)
  await app.close()
})

test("UA-13: the menus follow the sidebar, and what's chosen in them happens", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-"))
  const { app, page } = await start(folder)
  // Nothing that needs a household can be chosen without one.
  const canFind = () => app.evaluate(({ Menu }) => Menu.getApplicationMenu()!.items.find((m) => m.label === "Edit")!.submenu!.items[0]!.enabled)
  expect(await canFind()).toBe(false)
  await page.getByRole("button", { name: "Look around a sample household" }).click()
  await expect.poll(canFind).toBe(true)
  const view = () => app.evaluate(({ Menu }) => Menu.getApplicationMenu()!.items.find((m) => m.label === "View")!.submenu!.items
    .map((i) => (i.type === "separator" ? "" : `${i.label} ${i.accelerator ?? ""}`.trim())).slice(0, 6))
  await page.locator(".screens .place").nth(1).click({ button: "right" })
  await page.getByRole("menuitem", { name: "Hide from Sidebar" }).click()
  await expect.poll(view).toEqual(["Overview CmdOrCtrl+1", "Calendar CmdOrCtrl+2", "Scheduled CmdOrCtrl+3", "Items CmdOrCtrl+4", "Import CmdOrCtrl+5", ""])
  const choose = (menu: string, label: string) => app.evaluate(({ Menu }, [menu, label]) =>
    Menu.getApplicationMenu()!.items.find((m) => m.label === menu)!.submenu!.items.find((i) => i.label === label)!.click(), [menu, label])
  await choose("View", "Cash flow")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Cash flow")
  await choose("Edit", "Find a Transaction…")
  await expect(page.getByRole("dialog", { name: "Find a transaction" })).toBeVisible()
  await page.keyboard.press("Escape")
  await expect(page.getByRole("dialog")).toHaveCount(0)
  await Promise.all([page.waitForEvent("filechooser"), choose("File", "Import Statements…")])
  await app.close()
  await rm(folder, { recursive: true })
})
