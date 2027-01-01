import { expect, type Page, test } from "./support/test.ts"

const open = async (page: Page, day: string) => {
  await page.goto(`/?today=${day}`)
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  await page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Cash flow")
}
const record = async (page: Page, amount: string, name: string) => {
  await page.getByRole("button", { name: "Record a transaction…" }).click()
  const sheet = page.getByRole("dialog", { name: "Record a transaction" })
  await sheet.getByRole("textbox", { name: "Amount" }).fill(amount)
  await sheet.getByRole("textbox", { name: "Description" }).fill(name)
  await sheet.getByRole("button", { name: "Record" }).click()
  await expect(sheet).toHaveCount(0)
}
const row = (page: Page, name: string) => page.locator("tr.past", { hasText: name })
const todays = (page: Page) => page.locator("tr.past:has(.move-by)").filter({ hasText: /Grocer|Gas|Rent/ }).locator(".name")

test("a day's transactions are put in the bank's order, by dragging or from the menu, and the balances follow", async ({ page }) => {
  await open(page, "2026-12-07")
  await record(page, "500", "Rent")
  await record(page, "20", "Grocer")
  await record(page, "30", "Gas")
  await expect(todays(page)).toHaveText(["Rent", "Grocer", "Gas"])
  const ends = await page.locator("tr.today td.amount").innerText()

  // Clear of the toolbar, which stays at the top.
  await row(page, "Grocer").evaluate((e) => e.scrollIntoView({ block: "center" }))
  await row(page, "Rent").locator(".move-by").dragTo(row(page, "Gas"))
  await expect(todays(page)).toHaveText(["Grocer", "Gas", "Rent"])
  await expect(page.getByRole("status")).toContainText("Moved Rent after Gas on Mon Dec 7.")
  await expect(row(page, "Rent").locator("td.amount").last()).toHaveText("$2,634.52")
  await expect(row(page, "Gas").locator("td.amount").last()).toHaveText("$3,134.52")
  await expect(page.locator("tr.today td.amount")).toHaveText(ends)

  const menu = row(page, "Gas").getByRole("button", { name: /^Gas, / })
  await menu.focus()
  await page.keyboard.press("Enter")
  await page.getByRole("menuitem", { name: "Move up within Mon Dec 7" }).click()
  await expect(todays(page)).toHaveText(["Gas", "Grocer", "Rent"])
  // The keyboard stays with the one that moved.
  await expect(menu).toBeFocused()
  await menu.click()
  await expect(page.getByRole("menuitem", { name: "Move up within Mon Dec 7" })).toBeDisabled()
  await page.keyboard.press("Escape")
  await page.getByRole("button", { name: "Undo" }).first().click()
  await expect(todays(page)).toHaveText(["Grocer", "Gas", "Rent"])

  // Only what's all there can be put in order.
  await page.getByRole("textbox", { name: "Payee" }).fill("g")
  await expect(page.locator(".move-by")).toHaveCount(0)
})

test("what's due today and not recorded is left out of the balance to hold against the bank's", async ({ page }) => {
  await open(page, "2026-12-15")
  await expect(page.locator("tr.today")).toContainText("before what's due and not recorded yet")
})
