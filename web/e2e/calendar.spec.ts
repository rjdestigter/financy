import { expect, type Page, test } from "@playwright/test"

const open = async (page: Page, screen = "Calendar") => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  await page.getByRole("button", { name: screen, exact: true }).click()
}
const title = (page: Page) => page.getByRole("heading", { level: 1 })
const at = (page: Page) => page.locator(".page-header .subtitle")
const show = (page: Page, span: string) => page.getByRole("radio", { name: span, exact: true }).click()

test("a day, a week and a month, and the way between them", async ({ page }) => {
  await open(page)
  await expect(title(page)).toHaveText("Monday, December 7")
  await expect(page.getByRole("button", { name: "Today", exact: true })).toBeDisabled()
  await page.getByRole("button", { name: "Next day" }).click()
  await expect(at(page)).toHaveText("Tomorrow · forecast")
  await expect(page.getByRole("heading", { name: "What's expected" })).toBeVisible()
  await show(page, "Week")
  await expect(title(page)).toHaveText("Dec 6 – 12")
  await page.getByRole("button", { name: "Fri Dec 11", exact: false }).first().click()
  await expect(title(page)).toHaveText("Friday, December 11")
  await show(page, "Month")
  await expect(title(page)).toHaveText("December 2026")
  await expect(page.locator(".tile")).toHaveCount(31)
  await page.keyboard.press("Control+[")
  await expect(at(page)).toHaveText("Last month · from your statements")
  await page.keyboard.press("Control+t")
  await expect(title(page)).toHaveText("December 2026")
  await page.getByRole("button", { name: /^Dec 15, 2026/ }).click()
  await expect(title(page)).toHaveText("Tuesday, December 15")
  await expect(page.getByRole("listitem").filter({ hasText: "Prairie Ridge Engineering" })).toContainText("Pay")
})

test("UA-47: a date is picked, typed or jumped to, as far as the forecast goes", async ({ page }) => {
  await open(page)
  const pick = () => page.getByRole("button", { name: "Pick a date" }).click()
  await pick()
  await page.getByRole("button", { name: "5 years", exact: true }).click()
  await expect(title(page)).toHaveText("Sunday, December 7, 2031")
  await expect(page.getByRole("dialog")).toHaveCount(0)
  await pick()
  await page.getByRole("button", { name: "20 years, Dec 2046" }).click()
  await expect(title(page)).toHaveText("Friday, December 7, 2046")
  await expect(page.getByRole("button", { name: "Next day" })).toBeDisabled()
  await show(page, "Month")
  await expect(page.getByText("The forecast goes as far as Dec 7, 2046, so there are no balances past that.")).toBeVisible()
  await expect(page.getByRole("button", { name: /^Mortgage Not known$/ })).toBeVisible()
  await pick()
  await page.getByRole("button", { name: /Year$/ }).click()
  await page.getByRole("option", { name: "2027" }).click()
  await expect(title(page)).toHaveText("December 2027")
  await page.getByRole("spinbutton", { name: /month/ }).click()
  await page.keyboard.type("03")
  await expect(title(page)).toHaveText("March 2027")
})

test("UA-46: a transfer is one row that can be hidden, and is changed from here", async ({ page }) => {
  await open(page, "Cash flow")
  await page.getByRole("button", { name: "Record a transaction…" }).click()
  const sheet = page.getByRole("dialog")
  await sheet.getByRole("radio", { name: "Transfer or payment" }).click()
  await sheet.getByRole("textbox", { name: "Amount" }).fill("500")
  await sheet.getByRole("button", { name: /To$/ }).click()
  await page.getByRole("option", { name: "Wealthsimple Cash", exact: true }).click()
  await sheet.getByRole("button", { name: "Record" }).click()
  await page.getByRole("button", { name: "Today · Mon Dec 7" }).click()
  await expect(title(page)).toHaveText("Monday, December 7")
  await expect(page.locator("dl.stats")).toContainText("Money in$0Money out$0")
  const row = page.getByRole("listitem").filter({ hasText: "Transfer to Wealthsimple Cash" })
  await expect(row).toContainText("Everyday Chequing → Wealthsimple Cash")
  await page.getByText("Show transfers").click()
  await expect(page.getByText("0 items · 1 transfer hidden")).toBeVisible()
  await page.getByText("Show transfers").click()
  await row.getByRole("button", { name: "Transfer to Wealthsimple Cash", exact: true }).click()
  await sheet.getByRole("textbox", { name: "Amount" }).fill("400")
  await sheet.getByRole("button", { name: "Save" }).click()
  await expect(row).toContainText("−$400.00")
  await page.getByRole("button", { name: /^Everyday Chequing −/ }).click()
  await expect(title(page)).toHaveText("Cash flow")
  await expect(page.locator("tr.today")).toContainText("$2,784.52")
})

test("FC-94: a day clicked on Overview's chart opens here", async ({ page }) => {
  await open(page, "Overview")
  const chart = page.locator(".chart svg")
  await chart.click({ position: { x: 400, y: 120 } })
  await expect(title(page)).toHaveText(/^\w+day, \w+ \d+(, 2027)?$/)
  await expect(page.locator(".tile.chosen")).toHaveCount(1)
})

test("UA-07: nothing is cut off at the smallest window or on a phone", async ({ page }) => {
  await open(page)
  for (const span of ["Day", "Week", "Month"]) {
    await show(page, span)
    for (const [width, height] of [[1080, 700], [390, 844]] as const) {
      await page.setViewportSize({ width, height })
      await page.waitForTimeout(200)
      expect(await page.evaluate(() => {
        const main = document.querySelector("main")!
        return Math.max(main.scrollWidth - main.clientWidth, document.documentElement.scrollWidth - innerWidth)
      })).toBeLessThanOrEqual(0)
    }
  }
})
