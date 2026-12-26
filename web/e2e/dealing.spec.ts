import { readFile } from "node:fs/promises"
import { expect, type Locator, type Page, test } from "@playwright/test"

const cashFlow = async (page: Page) => {
  await page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Everyday Chequing")
}
const open = async (page: Page, day: string, name = "household.json", change = (h: string) => h) => {
  await page.goto(`/?today=${day}`)
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles({ name, mimeType: "application/json", buffer: Buffer.from(change(await readFile("src/sample/household.json", "utf8"))) })
  await cashFlow(page)
}
const coming = (page: Page) => page.getByRole("region", { name: "Coming up" })
const row = (page: Page, name: string): Locator => coming(page).getByRole("row", { name }).first()
const choose = async (page: Page, name: string, choice: string) => {
  await row(page, name).getByRole("button").click()
  await page.getByRole("menuitem", { name: choice, exact: true }).click()
}
/** Only the first few are listed until all are asked for. */
const showAll = (page: Page) => coming(page).getByRole("button", { name: /^Show all/ }).click()
/** Every row ahead, as words. */
const rows = (page: Page) => coming(page).getByRole("row").allInnerTexts()
const undo = (page: Page) => page.getByRole("button", { name: "Undo" }).click()

test("a payment is skipped, put back, and skipped again for good", async ({ page }) => {
  await open(page, "2026-12-07")
  await showAll(page)
  const before = await rows(page)
  await choose(page, "Enmax", "Skip this one")
  await expect(page.getByRole("status")).toContainText("Skipped Enmax on Dec 20, 2026.")
  await expect(row(page, "Enmax")).toContainText("Skipped")
  await choose(page, "Enmax", "Don't skip")
  await expect(row(page, "Enmax")).not.toContainText("Skipped")
  expect(await rows(page)).toEqual(before)
  await choose(page, "Enmax", "Skip this one")
  await page.waitForTimeout(1_000)
  await page.reload()
  await cashFlow(page)
  await showAll(page)
  await expect(row(page, "Enmax")).toContainText("Skipped")
})

test("FC-68: a payment marked as paid moves to the transactions, and Undo takes it back", async ({ page }) => {
  await open(page, "2026-12-07")
  await showAll(page)
  const before = await rows(page)
  await choose(page, "Enmax", "Mark as paid with changes…")
  const sheet = page.getByRole("dialog")
  await expect(sheet.getByRole("heading")).toHaveText("Mark Enmax as paid")
  await sheet.getByRole("textbox").fill("0")
  await sheet.getByRole("button", { name: "Mark as paid" }).click()
  await expect(sheet).toContainText("The amount should be more than zero.")
  await sheet.getByRole("textbox").fill("123.45")
  await sheet.getByRole("button", { name: "Mark as paid" }).click()
  await expect(sheet).toHaveCount(0)
  await expect(page.getByRole("status")).toContainText("Marked Enmax as paid: −$123.45 from Everyday Chequing today.")
  await expect(page.getByRole("row", { name: /Today\s+Enmax|Dec 7\s+Enmax/ })).toContainText("−$123.45")
  await undo(page)
  await expect.poll(() => rows(page)).toEqual(before)
})

test("FC-59: one payment is moved, says so, and is put back", async ({ page }) => {
  await open(page, "2026-12-07")
  await showAll(page)
  const before = await rows(page)
  await choose(page, "Enmax", "Move this one…")
  const sheet = page.getByRole("dialog")
  await sheet.getByRole("spinbutton", { name: /day/i }).press("ArrowUp")
  await sheet.getByRole("button", { name: "Move" }).click()
  await expect(page.getByRole("status")).toContainText("Moved Enmax to Dec 21, 2026, from Dec 20, 2026.")
  await choose(page, "Enmax", "Move this one…")
  await sheet.getByRole("spinbutton", { name: /day/i }).press("PageUp")
  await sheet.getByRole("spinbutton", { name: /month/i }).press("ArrowDown")
  await sheet.getByRole("button", { name: "Move" }).click()
  await expect(sheet).toContainText("already gone")
  await sheet.getByRole("button", { name: "Cancel" }).click()
  await choose(page, "Enmax", "Put back on Sun Dec 20")
  await expect.poll(() => rows(page)).toEqual(before)
})

test("FC-69: a bill that records itself does so once, on opening and with the app left open", async ({ page }) => {
  await open(page, "2026-12-20", "household.json", (file) => {
    const h = JSON.parse(file) as { rules: Array<{ name: string; autoRecordFrom?: string }>; autoRecordedThrough?: string }
    h.rules.find((r) => r.name === "Enmax")!.autoRecordFrom = "2026-12-01"
    h.autoRecordedThrough = "2026-12-19"
    return JSON.stringify(h)
  })
  await expect(page.getByRole("status")).toContainText("Recorded automatically: Enmax")
  await expect(page.getByRole("button", { name: "Undo" })).toHaveCount(0)
  const recorded = page.getByRole("row", { name: /(Today|Dec 20)\s+Enmax/ })
  await expect(recorded).toHaveCount(1)
  await page.waitForTimeout(6_000)
  await page.reload()
  await cashFlow(page)
  await expect(recorded).toHaveCount(1)
  await expect(page.getByRole("status")).toHaveCount(0)
})
