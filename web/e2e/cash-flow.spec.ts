import { expect, type Locator, type Page, test } from "@playwright/test"

const open = async (page: Page, day = "2026-12-07") => {
  await page.goto(`/?today=${day}`)
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  await page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Cash flow")
}
const status = (page: Page) => page.getByRole("status")
const today = (page: Page) => page.locator("tr.today")
const pick = async (page: Page, label: string, option: string, within: Page | Locator = page) => {
  await within.getByRole("button", { name: new RegExp(`${label}$`) }).click()
  await page.getByRole("option", { name: option, exact: true }).click()
}

test("a purchase is typed in, changed and deleted, and the balance follows", async ({ page }) => {
  await open(page)
  await expect(today(page)).toContainText("$3,184.52")
  await page.getByRole("button", { name: "Record a transaction…" }).click()
  const sheet = page.getByRole("dialog", { name: "Record a transaction" })
  await sheet.getByRole("button", { name: "Record" }).click()
  await expect(sheet).toContainText("Type an amount")
  await sheet.getByRole("textbox", { name: "Amount" }).fill("84.12")
  await pick(page, "Category", "Food › Groceries", sheet)
  await sheet.getByRole("textbox", { name: "Description" }).fill("Corner Grocer")
  await sheet.getByRole("button", { name: "Record" }).click()
  await expect(status(page)).toContainText("Recorded Corner Grocer: −$84.12 from Everyday Chequing today.")
  const row = page.getByRole("row", { name: /Corner Grocer/ })
  await expect(row).toContainText("Food › Groceries · Added in Financy")
  await expect(today(page)).toContainText("$3,100.40")

  await row.getByRole("button", { name: "Corner Grocer", exact: true }).click()
  const edit = page.getByRole("dialog", { name: "Edit transaction" })
  await expect(edit).toContainText(/Typed in \w{3} \d+, \d{4} at \d+:\d\d [AP]M\./)
  await edit.getByRole("textbox", { name: "Amount" }).fill("80")
  await edit.getByRole("button", { name: "Save", exact: true }).click()
  await expect(today(page)).toContainText("$3,104.52")

  await row.getByRole("button", { name: /^Corner Grocer, / }).click()
  await page.getByRole("menuitem", { name: "Delete…" }).click()
  await expect(page.getByRole("alertdialog")).toContainText("Balances go back to what they were without it.")
  await page.getByRole("alertdialog").getByRole("button", { name: "Delete" }).click()
  await expect(today(page)).toContainText("$3,184.52")
  await expect(row).toHaveCount(0)
  await page.getByRole("button", { name: "Undo" }).click()
  await expect(row).toHaveCount(1)
})

test("UA-39: a transfer changes both accounts, and is one row in all of them", async ({ page }) => {
  await open(page)
  await page.getByRole("button", { name: "Record a transaction…" }).click()
  const sheet = page.getByRole("dialog")
  await sheet.getByRole("radio", { name: "Transfer or payment" }).click()
  await sheet.getByRole("textbox", { name: "Amount" }).fill("200")
  await sheet.getByRole("button", { name: "Record" }).click()
  await expect(sheet).toContainText("Pick the account it went to.")
  await pick(page, "To", "Wealthsimple Cash", sheet)
  await sheet.getByRole("button", { name: "Record" }).click()
  await expect(today(page)).toContainText("$2,984.52")
  await expect(page.getByRole("option", { name: "Wealthsimple Cash $" })).toContainText("$2,742.49")
  await pick(page, "Account", "All accounts")
  await expect(page.getByText("What's already happened in every account, together.")).toBeVisible()
  await expect(page.getByRole("row", { name: /Transfer to Wealthsimple Cash/ })).toHaveCount(1)
  await expect(page.locator("tr.expected")).toHaveCount(0)
})

test("UA-78: one from a statement only changes what it was for", async ({ page }) => {
  await open(page)
  await page.getByRole("button", { name: "Intact Insurance", exact: true }).first().click()
  const sheet = page.getByRole("dialog", { name: "File transaction" })
  await expect(sheet).toContainText("stay as the bank reported them")
  await expect(sheet.getByRole("textbox", { name: "Amount" })).toHaveCount(0)
  await sheet.getByRole("textbox", { name: "Description" }).fill("Home insurance")
  await sheet.getByRole("button", { name: "Save", exact: true }).click()
  await expect(page.getByRole("row", { name: /Home insurance/ })).toContainText("−$286.40")
  await expect(today(page)).toContainText("$3,184.52")
})

test("UA-41: a filter narrows what happened, and leaves what's coming whole", async ({ page }) => {
  await open(page)
  const coming = await page.locator("tr.expected").allInnerTexts()
  expect(coming.length).toBeGreaterThan(20)
  await page.getByRole("textbox", { name: "Payee" }).fill("enmax")
  await expect(page.locator("tr.past")).toHaveCount(1)
  await expect(page.getByRole("button", { name: /^Dec 2026/ })).toContainText("Filtered: $0 in · $0 out")
  await expect(page.getByText(/^Still to come this month, not filtered: \$/)).toBeVisible()
  expect(await page.locator("tr.expected").allInnerTexts()).toEqual(coming)
  await page.getByRole("button", { name: "Clear filters" }).click()
  await expect(page.locator("tr.past")).not.toHaveCount(1)
})

test("the list opens at today, further months are closed, and twenty years fit", async ({ page }) => {
  await open(page)
  await expect(today(page)).toBeInViewport()
  await page.getByRole("radio", { name: "20 years" }).click()
  await expect(page.getByRole("button", { name: /^Dec 2046/ })).toHaveAttribute("aria-expanded", "false")
  await expect(page.getByRole("button", { name: /^Jan 2027/ })).toHaveAttribute("aria-expanded", "true")
  await page.getByRole("radio", { name: "30 days" }).click()
  await page.getByRole("button", { name: "Collapse all" }).click()
  await expect(page.locator("tr.expected")).toHaveCount(0)
  await expect(today(page)).toBeVisible()
})

test("UA-37: nothing is cut off at the smallest window or on a phone", async ({ page }) => {
  await open(page)
  for (const [width, height] of [[1080, 700], [390, 844]] as const) {
    await page.setViewportSize({ width, height })
    await page.waitForTimeout(200)
    await expect(page.getByText("Expand all")).toBeVisible()
    expect(await page.evaluate(() => {
      const main = document.querySelector("main")!
      return Math.max(main.scrollWidth - main.clientWidth, document.documentElement.scrollWidth - innerWidth)
    })).toBeLessThanOrEqual(0)
  }
})
