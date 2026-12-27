import { readFile } from "node:fs/promises"
import { expect, type Page, test } from "./support/test.ts"

/* Privacy and data, look and feel, and About, all in Settings. */

const start = async (page: Page, group: string) => {
  await page.goto("/?today=2026-12-07")
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await page.locator(".screens").getByRole("button", { name: "Settings", exact: true }).click()
  await toGroup(page, group)
}
const toGroup = (page: Page, name: string) => page.getByRole("navigation", { name: "Settings groups" }).getByRole("button", { name, exact: true }).click()
const banner = (page: Page) => page.locator(".banner .message")

test("DM-83, DM-84: every transaction comes out as a spreadsheet, and everything as Financy's own file", async ({ page }) => {
  await start(page, "Privacy and data")
  const [csv] = await Promise.all([page.waitForEvent("download"), page.getByRole("button", { name: "Export transactions…" }).click()])
  expect(csv.suggestedFilename()).toBe("Financy transactions 2026-12-07.csv")
  expect((await readFile(await csv.path(), "utf8")).startsWith("\uFEFFDate,Account,Payee,Amount,")).toBe(true)
  await expect(banner(page)).toHaveText(/^Made a spreadsheet of [\d,]+ transactions: Financy transactions 2026-12-07\.csv\.$/)
  const [copy] = await Promise.all([page.waitForEvent("download"), page.getByRole("button", { name: "Save a copy of everything…" }).click()])
  expect(copy.suggestedFilename()).toBe("Financy backup 2026-12-07.json")
})

test("starting over empties the household, and Undo brings it back", async ({ page }) => {
  await start(page, "Privacy and data")
  await page.getByRole("button", { name: "Reset to starting data…" }).click()
  await page.getByRole("alertdialog").getByRole("button", { name: "Cancel" }).click()
  await expect(page.locator(".account").first()).toBeVisible()
  await page.getByRole("button", { name: "Reset to starting data…" }).click()
  await page.getByRole("alertdialog").getByRole("button", { name: "Reset", exact: true }).click()
  await expect(banner(page)).toHaveText("Started over. The one before is under Kept copies, in the menu.")
  await expect(page.locator(".account")).toHaveCount(0)
  await page.locator(".banner").getByRole("button", { name: "Undo" }).click()
  await expect(page.locator(".account").first()).toBeVisible()
})

test("the privacy page says who can see what, highlights Settings, and goes back to the line that opened it", async ({ page }) => {
  await start(page, "Privacy and data")
  await page.getByRole("button", { name: "See what each one can do, and how to delete your data" }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Your data and who can see it")
  await expect(page.getByRole("heading", { level: 1 })).toBeFocused()
  await expect(page.locator(".screens [aria-current=page]")).toHaveText("Settings")
  // What only the desktop app can do isn't offered here.
  await expect(page.locator(".privacy h2")).toHaveText(["Where it's kept", "Nothing else", "Take it all out", "Delete it all"])
  await page.getByRole("button", { name: "Settings" }).last().click()
  await expect(page.getByRole("heading", { name: "Who can see your data" })).toBeFocused()
})

test("it can be read before anything is set up", async ({ page }) => {
  await page.goto("/?today=2026-12-07")
  await page.getByRole("button", { name: "What stays private" }).click()
  const sheet = page.getByRole("dialog", { name: "Your data and who can see it" })
  await expect(sheet.getByRole("heading", { name: "Delete it all" })).toBeVisible()
  await expect(sheet.getByRole("button", { name: /Export/ })).toHaveCount(0)
  await sheet.getByRole("button", { name: "Done" }).click()
  await expect(sheet).toHaveCount(0)
})

test("light or dark is picked, and stays from the first paint on", async ({ page }) => {
  await start(page, "Look and feel")
  const background = () => page.evaluate(() => getComputedStyle(document.documentElement).backgroundColor)
  expect(await background()).toBe("rgb(255, 255, 255)")
  await page.getByRole("radio", { name: "Dark" }).click()
  expect(await background()).toBe("rgb(28, 29, 31)")
  await page.reload()
  await expect.poll(background).toBe("rgb(28, 29, 31)")
  await page.locator(".screens").getByRole("button", { name: "Settings", exact: true }).click()
  await page.getByRole("radio", { name: "Match system" }).click()
  expect(await background()).toBe("rgb(255, 255, 255)")
  await toGroup(page, "About Financy")
  await expect(page.getByText(/^Version \d+\.\d+\.\d+$/)).toBeVisible()
  await expect(page.getByText(/aren't tax, legal or financial advice/)).toBeVisible()
})
