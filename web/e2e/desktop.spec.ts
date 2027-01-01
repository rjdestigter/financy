import { mkdtemp, readdir, readFile, rename, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { _electron, expect, test } from "@playwright/test"

const start = async (folder: string, more: Record<string, string> = {}) => {
  const app = await _electron.launch({
    // A container has no user for Chromium's own sandbox to drop to; the page's sandbox stays on.
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07", ...more }
  })
  return { app, page: await app.firstWindow() }
}

test("the desktop app keeps the household in a file, saves on closing, and refuses a damaged one", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-"))
  const file = join(folder, "household", "household.json")

  const first = await start(folder)
  await first.page.getByRole("button", { name: "Try a sample household" }).click()
  await expect(first.page.locator(".account", { hasText: "Everyday Chequing" })).toContainText("$3,184.52")
  await first.page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await first.page.getByRole("button", { name: "Update balance…" }).click()
  await first.page.getByRole("dialog").getByRole("textbox").fill("2,000.00")
  await first.page.getByRole("button", { name: "Save", exact: true }).click()
  // Closed before the 400 ms are up.
  await first.app.close()
  expect(JSON.parse(await readFile(file, "utf8")).ledger.accounts[0].known.amount).toBe(200_000)
  expect((await readdir(join(folder, "household"))).toSorted()).toEqual(["household.backup.json", "household.json"])
  // The activity has that last change too, in a file of its own.
  const activity = (await readFile(join(folder, "activity", "activity.jsonl"), "utf8")).trim().split("\n").map((line) => JSON.parse(line))
  expect(activity.map((e) => e.actions)).toEqual([["session/open"], ["ledger/setKnownBalance"]])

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
  const unsaved = await start(folder, { FINANCY_MENU_BAR: "1" })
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
  // The menu bar's figure doesn't keep what was let go of: the app goes, instead of its window being hidden.
  await answers(1)
  await Promise.all([unsaved.app.waitForEvent("close"), unsaved.app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0]?.close()).catch(() => {})])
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

test("a copy of a bill is kept beside the household, opened, and missed when it's gone", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), pdf = join(folder, "October.PDF"), kept = join(folder, "household", "Documents", "telus", "2026-10-27.pdf")
  await writeFile(pdf, "hello")
  const { app, page } = await start(folder, { FINANCY_DOCUMENT: pdf })
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await page.getByRole("button", { name: "Bills", exact: true }).click()
  await page.getByRole("radio", { name: "Telus" }).click()
  await page.getByRole("button", { name: /^Oct 27, 2026/ }).click()
  await expect(page.getByRole("button", { name: "Open the Oct 27, 2026 bill" })).toHaveCount(0)
  await page.getByRole("button", { name: "Attach the PDF of the Oct 27, 2026 bill" }).click()
  await expect(page.getByRole("status")).toContainText("Couldn't attach it: October.PDF isn't a PDF.")
  await writeFile(pdf, "%PDF-1.7 made up")
  await page.getByRole("button", { name: "Attach the PDF of the Oct 27, 2026 bill" }).click()
  await expect(page.getByRole("status")).toContainText("Attached October.PDF to the Oct 27, 2026 bill.")
  expect(await readFile(kept, "utf8")).toBe("%PDF-1.7 made up")
  await expect(page.getByLabel("Has a copy of the bill")).toBeVisible()

  // UB-03: it's still there after an edit that changes nothing.
  await page.getByRole("button", { name: "Edit the Oct 27, 2026 bill" }).click()
  await page.getByRole("dialog").getByRole("button", { name: "Save", exact: true }).click()
  await expect(page.getByRole("dialog")).toHaveCount(0)
  await rm(kept)
  await page.getByRole("button", { name: "Open the Oct 27, 2026 bill" }).click()
  await expect(page.getByRole("status")).toContainText("The copy of this bill is missing (telus/2026-10-27.pdf). Attach it again.")
  await expect(page.getByRole("button", { name: "Replace the PDF of the Oct 27, 2026 bill" })).toHaveText("Replace the PDF…")
  await app.close()
})

test("a household whose file is taken away while it's open can be saved again", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-"))
  const file = join(folder, "household", "household.json")
  const { app, page } = await start(folder)
  await page.getByRole("button", { name: "Try a sample household" }).click()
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

test("a date being typed in isn't lost to what changes in the file from elsewhere", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), file = join(folder, "household", "household.json"), { app, page } = await start(folder)
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await page.locator(".screens").getByRole("button", { name: "Mortgage", exact: true }).click()
  const day = page.getByRole("group", { name: "As of" }).getByRole("spinbutton", { name: /^day/ }), renamed = page.locator(".account", { hasText: "Renamed elsewhere" })
  await day.press("ArrowUp")
  const typed = await day.textContent(), household = JSON.parse(await readFile(file, "utf8")) as { ledger: { accounts: ReadonlyArray<{ name: string }> } }
  household.ledger.accounts.find((a) => a.name === "Everyday Chequing")!.name = "Renamed elsewhere"
  await writeFile(file, JSON.stringify(household))
  // The window coming to the front is when it looks.
  await page.evaluate(() => dispatchEvent(new Event("focus")))
  await page.waitForTimeout(1000)
  await expect(renamed).toHaveCount(0)
  await expect(day).toHaveText(typed!)
  await expect(day).toBeFocused()
  await page.keyboard.press("Escape")
  await day.blur()
  await page.evaluate(() => dispatchEvent(new Event("focus")))
  await expect(renamed).toBeVisible()
  await app.close()
  await rm(folder, { recursive: true })
})

test("UA-13: the menus follow the sidebar, and what's chosen in them happens", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-"))
  const { app, page } = await start(folder)
  // Nothing that needs a household can be chosen without one.
  const canFind = () => app.evaluate(({ Menu }) => Menu.getApplicationMenu()!.items.find((m) => m.label === "Edit")!.submenu!.items[0]!.enabled)
  expect(await canFind()).toBe(false)
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await expect.poll(canFind).toBe(true)
  const view = () => app.evaluate(({ Menu }) => Menu.getApplicationMenu()!.items.find((m) => m.label === "View")!.submenu!.items
    .map((i) => (i.type === "separator" ? "" : `${i.label} ${i.accelerator ?? ""}`.trim())).slice(3, 8))
  await page.locator(".screens .place").nth(1).click({ button: "right" })
  await page.getByRole("menuitem", { name: "Hide from Sidebar" }).click()
  await expect.poll(view).toEqual(["Overview CmdOrCtrl+1", "Where it went CmdOrCtrl+2", "Calendar CmdOrCtrl+3", "Scheduled CmdOrCtrl+4", "Budget CmdOrCtrl+5"])
  const choose = (menu: string, label: string) => app.evaluate(({ Menu }, [menu, label]) =>
    Menu.getApplicationMenu()!.items.find((m) => m.label === menu)!.submenu!.items.find((i) => i.label === label)!.click(), [menu, label])
  await choose("View", "Cash flow")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Cash flow")
  await choose("View", "Back")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
  await choose("View", "Forward")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Cash flow")
  await choose("Edit", "Find a Transaction…")
  await expect(page.getByRole("dialog", { name: "Find a transaction" })).toBeVisible()
  await page.keyboard.press("Escape")
  await expect(page.getByRole("dialog")).toHaveCount(0)
  await Promise.all([page.waitForEvent("filechooser"), choose("File", "Import Statements…")])
  await app.close()
  await rm(folder, { recursive: true })
})

test("IM-115, IM-117, IM-118: a bank file saved to Downloads comes in when that's on, and stays out once undone", async () => {
  test.setTimeout(60_000)
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), downloads = await mkdtemp(join(tmpdir(), "financy-e2e-downloads-")), more = { FINANCES_DOWNLOADS: downloads }
  const text = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n"chq-4821",12/05/2026,"MADE-UP GROCER",,45.10,,\n`
  await writeFile(join(downloads, "statement.csv"), text)
  await writeFile(join(downloads, "other.csv"), text.replace("chq-4821", "zzz-0000"))
  const first = await start(folder, more), banner = first.page.locator(".banner .message"), imports = first.page.locator(".imports li")
  await first.page.getByRole("button", { name: "Try a sample household" }).click()
  await first.page.locator(".screens button", { hasText: "Import" }).click()
  const tick = first.page.getByRole("checkbox", { name: "Import bank files from Downloads when they match an account" })
  await expect(tick).not.toBeChecked()
  await first.page.waitForTimeout(6_000)
  await expect(imports).toHaveCount(0)
  await tick.check({ force: true })
  await expect(banner).toHaveText("Bank files in Downloads are imported when they match an account.")
  await expect(banner).toContainText("From Downloads: statement.csv (Bank CSV): 1 added to Everyday Chequing", { timeout: 15_000 })
  await expect(imports).toHaveCount(1)
  await first.page.locator(".banner").getByRole("button", { name: "Undo" }).click()
  await expect(imports).toHaveCount(0)
  await first.app.close()

  const second = await start(folder, more)
  await second.page.locator(".screens button", { hasText: "Import" }).click()
  await expect(second.page.getByRole("checkbox", { name: /^Import bank files from Downloads/ })).toBeChecked()
  await second.page.waitForTimeout(11_000)
  await expect(second.page.locator(".imports li")).toHaveCount(0)
  await writeFile(join(downloads, "statement.csv"), text)
  await expect(second.page.locator(".banner .message")).toContainText("From Downloads: statement.csv", { timeout: 15_000 })
  await second.app.close()
  expect(await readFile(join(downloads, "statement.csv"), "utf8")).toBe(text)
})

test("UB-67: the menu bar has what's safe to spend, opens where a line comes from, and goes on while the window's closed", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), { app, page } = await start(folder, { FINANCY_MENU_BAR: "1" })
  type Seen = { menu?: Electron.Menu; tip?: string }
  await app.evaluate(({ Tray }) => {
    const seen = globalThis as Seen, { setContextMenu, setToolTip } = Tray.prototype
    Tray.prototype.setContextMenu = function(menu) {
      if (menu) seen.menu = menu
      setContextMenu.call(this, menu)
    }
    Tray.prototype.setToolTip = function(tip) {
      seen.tip = tip
      setToolTip.call(this, tip)
    }
  })
  await page.getByRole("button", { name: "Try a sample household" }).click()
  const lines = () => app.evaluate(() => (globalThis as Seen).menu?.items.map((i) => i.label).filter((l) => l !== "") ?? [])
  await expect.poll(async () => (await lines())[0]).toBe("Yours to spend until payday, Fri Dec 11")
  expect((await lines()).at(-1)).toBe("Open Financy")
  await page.locator(".screens button", { hasText: "Budget" }).click()
  await page.getByText("Until payday", { exact: true }).click()
  const figure = (await page.locator(".budget-hero .display").textContent())!.trim().split(" ")[0]!
  expect(await app.evaluate(() => (globalThis as Seen).tip)).toBe(`Yours to spend until payday, Fri Dec 11: ${figure}`)

  const choose = (words: string) => app.evaluate((_, words) => (globalThis as Seen).menu!.items.find((i) => i.label.includes(words))!.click(), words)
  const isVisible = () => app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0]?.isVisible())
  await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0]?.close())
  await expect.poll(isVisible).toBe(false)
  // What's changed in the file from elsewhere is in the menu bar too, also with the window out of sight, which not every system tells the page.
  await page.evaluate(() => Object.defineProperty(document, "visibilityState", { value: "hidden", configurable: true }))
  const file = join(folder, "household", "household.json"), lowest = async () => (await lines()).find((l) => l.includes("Lowest in"))
  const was = await lowest(), household = JSON.parse(await readFile(file, "utf8")) as { ledger: { accounts: ReadonlyArray<{ lowBalanceAlert?: number }> } }
  delete household.ledger.accounts[0]!.lowBalanceAlert
  await writeFile(file, JSON.stringify(household))
  await expect.poll(lowest, { timeout: 15_000 }).not.toBe(was)
  await page.evaluate(() => Reflect.deleteProperty(document, "visibilityState"))
  await choose("Lowest in")
  await expect.poll(isVisible).toBe(true)
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
  await app.close()
  await rm(folder, { recursive: true })
})

test("the privacy page says where the file is and what assistants may do, and the window goes dark when asked to", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), { app, page } = await start(folder)
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await page.locator(".screens").getByRole("button", { name: "Settings", exact: true }).click()
  await page.getByRole("button", { name: "Privacy and data" }).click()
  await expect(page.locator(".path")).toHaveText(join(folder, "household", "household.json"))
  await page.getByRole("button", { name: "See what each one can do" }).click()
  await expect(page.locator(".privacy h2")).toHaveText(["Where it's kept", "AI assistants", "Wealthsimple", "Nothing else", "Take it all out", "Delete it all"])
  await expect(page.locator(".path")).toHaveText([join(folder, "household", "household.json"), join(folder, "household")])
  await expect(page.locator(".privacy .tools")).toHaveCount(3)
  await expect(page.getByText("Not signed in.")).toBeVisible()
  await page.getByRole("button", { name: "Settings" }).last().click()
  await page.getByRole("button", { name: "Look and feel" }).click()
  const picked = () => app.evaluate(({ nativeTheme }) => nativeTheme.themeSource)
  expect(await picked()).toBe("system")
  await page.getByRole("radio", { name: "Dark" }).click()
  await expect.poll(picked).toBe("dark")
  await expect(page.getByRole("checkbox", { name: "Show what's safe to spend in the menu bar" })).toBeChecked()
  await app.close()
  await rm(folder, { recursive: true })
})

test("DM-32, DM-34, UB-52, UB-66: the file goes to a folder someone picks, is asked about when one is there, and is missed when the folder is gone", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), there = await mkdtemp(join(tmpdir(), "financy-drive-")), own = join(folder, "household")
  const { app, page } = await start(folder, { FINANCY_KEEP_IN: there }), name = there.split("/").at(-1)!, says = page.locator(".banner .message")
  await page.getByRole("button", { name: "Try a sample household" }).click()
  const toData = async () => {
    await page.locator(".screens").getByRole("button", { name: "Settings", exact: true }).click()
    await page.getByRole("button", { name: "Privacy and data" }).click()
  }
  await toData()
  await page.getByRole("button", { name: "Keep it in a folder…" }).click()
  await expect(says).toHaveText(`This household's file is in “${name}” now.`)
  await expect(page.locator(".path")).toHaveText(join(there, "household.json"))
  await expect(page.getByRole("heading", { name: "Where it's kept" })).toBeFocused()
  expect((await readdir(own)).toSorted()).toEqual(expect.arrayContaining(["household (before move).json", "kept-in.json"]))
  // Changes are saved there from now on.
  await page.getByRole("button", { name: "Alerts and forecast" }).click()
  await page.getByRole("checkbox").first().click({ force: true })
  await expect.poll(async () => (await readdir(there)).toSorted()).toEqual(["household.backup.json", "household.json"])
  await toData()
  await page.getByRole("button", { name: "Keep it on this computer again…" }).click()
  await page.getByRole("alertdialog").getByRole("button", { name: "Keep it on this computer" }).click()
  await expect(says).toHaveText("This household's file is on this computer again.")
  // The copy that's still in the folder is one to delete too.
  await page.getByRole("button", { name: "See what each one can do" }).click()
  await expect(page.locator(".path").last()).toHaveText(there)
  await toData()
  // One that's there already is never saved over.
  const theirs = JSON.parse(await readFile(join(own, "household.json"), "utf8")) as { ledger: { accounts: Array<{ name: string }> } }
  theirs.ledger.accounts[0]!.name = "From elsewhere"
  await writeFile(join(there, "household.json"), JSON.stringify(theirs))
  await page.getByRole("button", { name: "Keep it in a folder…" }).click()
  await expect(page.getByRole("alertdialog")).toContainText(`There's already a Financy file in “${name}”`)
  await page.getByRole("button", { name: "Use that file" }).click()
  await expect(page.locator(".account", { hasText: "From elsewhere" })).toBeVisible()
  await expect(says).toContainText(`Financy uses the file in “${name}” now.`)
  await app.close()

  await rename(there, `${there}-offline`)
  const next = await start(folder, { FINANCY_KEEP_IN: `${there}-offline` })
  await expect(next.page.getByRole("heading", { level: 1 })).toHaveText(`Financy can't find this household's file in “${name}”`)
  await next.page.getByRole("button", { name: "Try again" }).click()
  await expect(next.page.locator(".path")).toHaveText(there)
  await expect(next.page.getByRole("button", { name: "Use the copy left on this computer…" })).toBeVisible()
  await next.page.getByRole("button", { name: "Choose the folder…" }).click()
  await expect(next.page.locator(".account", { hasText: "From elsewhere" })).toBeVisible()
  await next.app.close()
  expect(await readdir(tmpdir())).not.toContain(name)
  await Promise.all([folder, `${there}-offline`].map((f) => rm(f, { recursive: true })))
})
