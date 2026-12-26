import { expect, type Page, test } from "./support/test.ts"

const open = async (page: Page, day = "2026-12-09") => {
  await page.goto(`/?today=${day}`)
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles("src/sample/household.json")
  await page.locator(".screens").getByRole("button", { name: "Mortgage", exact: true }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Mortgage")
}
const terms = (page: Page) => page.getByRole("complementary", { name: "Loan terms" })
const extras = (page: Page) => page.getByRole("region", { name: "Extra payments" })
const schedule = (page: Page) => page.getByRole("table")
const fill = async (page: Page, label: string, text: string) => {
  const field = terms(page).getByLabel(label, { exact: true })
  await field.fill(text)
  await field.press("Enter")
}

test("when it's gone, what the extra payments save, and the payments to come", async ({ page }) => {
  await open(page)
  await expect(page.locator(".payoff")).toContainText("October 20453 years 8 months earlyRegular payments alone would finish in June 2049. The extra payments save $32,219 in interest.")
  await expect(page.locator(".payoff")).toContainText("Your term renews on Jun 1, 2030, before it's paid off.")
  await expect(page.locator(".mortgage-main .stats")).toContainText("Balance today$318,643Statement Dec 1, 2026")
  await expect(page.getByRole("img", { name: "Mortgage balance over time. Paid off Oct 2045" })).toBeVisible()
  const slider = page.getByRole("slider", { name: "What's owed in a month" })
  await slider.focus()
  await page.keyboard.press("ArrowRight")
  await expect(slider).toHaveAttribute("aria-valuetext", /^Jan 2027: With extra payments \$315,449, Regular payments only \$/)
  const rows = schedule(page).locator("tbody tr")
  await expect(rows).toHaveCount(3 + 1 + 10)
  await expect(rows.nth(3)).toHaveText("Today, Wed Dec 9$318,642.77")
  await page.getByRole("button", { name: /^Show all \d+ payments$/ }).click()
  await expect(rows.last()).toContainText("$0.00")
  await page.getByRole("button", { name: "Show fewer" }).click()
  await expect(rows).toHaveCount(14)
})

test("UB-16: the balance is the mortgage's and its account's", async ({ page }) => {
  await open(page)
  await fill(page, "Balance", "309000")
  await expect(page.locator(".mortgage-main .stats")).toContainText("Balance today$309,000")
  await expect(page.locator("nav, aside").filter({ hasText: "Loans owed" }).first()).toContainText("−$309,000.00")
  await page.getByRole("button", { name: "Undo", exact: true }).click()
  await expect(terms(page).getByLabel("Balance", { exact: true })).toHaveValue("318,642.77")
})

test("a balance's day that's held as an earlier one says so, and keeps the keyboard", async ({ page }) => {
  await open(page)
  const day = terms(page).getByRole("group", { name: "As of" }).getByRole("spinbutton", { name: /^day/ })
  await day.focus()
  await page.keyboard.type("05")
  await page.keyboard.press("Enter")
  await expect(terms(page)).toContainText("Dated Dec 1, 2026, your last payment day.")
  await expect(terms(page).getByRole("group", { name: "As of" }).getByRole("spinbutton").first()).toBeFocused()
})

test("UB-18: a schedule that's switched off changes everything at once and is kept", async ({ page }) => {
  await open(page)
  await extras(page).getByRole("switch", { name: "Leave Year-end lump sum out of the projection" }).focus()
  await page.keyboard.press("Space")
  await expect(page.locator(".gone")).toHaveText("June 2049")
  await expect(page.locator(".legend")).toHaveText("As planned")
  await expect(schedule(page)).not.toContainText("Extra")
  await expect(extras(page)).toContainText("$0 planned for 2027")
  await expect(extras(page).getByRole("switch", { name: "Include Year-end lump sum in the projection" })).not.toBeChecked()
})

test("a schedule is added, changed past the limit, and deleted", async ({ page }) => {
  await open(page)
  await extras(page).getByRole("button", { name: "Add a schedule" }).click()
  await expect(extras(page)).toContainText("$14,500 planned for 2027")
  const editor = extras(page).locator(".extra-editor")
  await expect(editor.getByLabel("Name")).toHaveValue("New schedule")
  await editor.getByLabel("Name").fill("Bonus")
  await editor.getByRole("textbox", { name: "Amount" }).fill("10000")
  await editor.getByRole("textbox", { name: "Amount" }).press("Enter")
  await expect(extras(page).getByRole("button", { name: /^Bonus/ })).toBeVisible()
  await expect(extras(page)).toContainText("$48,100 over your prepayment limit")
  await expect(extras(page)).toContainText("Paying more than the limit on a closed term can bring a prepayment charge.")
  await editor.getByRole("button", { name: "Delete schedule" }).click()
  await expect(extras(page).getByRole("listitem")).toHaveCount(1)
})

test("without a limit it's held against the usual one, which can be taken", async ({ page }) => {
  await open(page)
  await fill(page, "Prepay limit a year", "0")
  await expect(extras(page)).toContainText("Within the usual 20% limit")
  await extras(page).getByRole("button", { name: "Use $74,400" }).click()
  await expect(terms(page).getByLabel("Prepay limit a year")).toHaveValue("74,400.00")
  await expect(extras(page)).toContainText("Within your prepayment limit")
})

test("the rate, a payment that changes, and one that's too small", async ({ page }) => {
  await open(page)
  await fill(page, "Annual rate (%)", "5")
  await expect(terms(page).locator(".formula")).toContainText("Effective annual5.0625%")
  await terms(page).getByRole("button", { name: "Payment changed" }).click()
  await expect(terms(page).locator(".payments li")).toHaveCount(3)
  await page.getByRole("button", { name: "Undo", exact: true }).click()
  await expect(terms(page).locator(".payments li")).toHaveCount(2)
  await fill(page, "Payment now", "900")
  await expect(page.locator(".gone")).toHaveText("Not in sight")
  await expect(page.locator(".payoff .problem")).toBeVisible()
})

test("a phone has room for all of it", async ({ page }) => {
  await page.setViewportSize({ width: 420, height: 900 })
  await page.goto("/?today=2026-12-09")
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles("src/sample/household.json")
  await page.getByRole("button", { name: "Mortgage", exact: true }).first().click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Mortgage")
  expect(await page.evaluate(() => { const m = document.querySelector("main")!; return m.scrollWidth - m.clientWidth })).toBe(0)
})
