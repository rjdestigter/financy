import { expect, type Page, test } from "./support/test.ts"

const open = async (page: Page, screen = "Scheduled", isPhone = false) => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  if (isPhone) await page.getByRole("button", { name: "Screens and accounts" }).click()
  await page.getByRole("button", { name: screen, exact: true }).click()
}
const items = (page: Page) => page.getByRole("listbox", { name: "Scheduled items" })
const item = (page: Page, name: string) => items(page).getByRole("option", { name: new RegExp(`^${name}`) })
const field = (page: Page, name: string) => page.locator(".editor").getByRole("textbox", { name, exact: true })
const pick = async (page: Page, label: string, option: string) => {
  await page.locator(".editor").getByRole("button", { name: new RegExp(`${label}$`) }).click()
  await page.getByRole("option", { name: option, exact: true }).click()
}
const says = (page: Page) => page.getByRole("status")

test("UA-48, UA-50: a one-time item is added, filled in, and keeps its date through another way to repeat", async ({ page }) => {
  await open(page)
  await page.getByRole("button", { name: "New item" }).click()
  await page.getByRole("menuitem", { name: "One-Time Item" }).click()
  // Its name is typed first.
  await expect(field(page, "Name")).toBeFocused()
  await page.keyboard.type("New fridge")
  await page.keyboard.press("Enter")
  await expect(item(page, "New fridge")).toBeVisible()
  await field(page, "Amount").fill("1,250")
  await field(page, "Amount").press("Enter")
  await expect(item(page, "New fridge")).toContainText("−$1,250.00")
  await expect(item(page, "New fridge")).toContainText("Thu Jan 7")
  const editor = page.locator(".editor"), only = ["On a weekend or holiday", "Starts", "Ends", "Rises each year", "Next dates"]
  for (const words of only) await expect(editor.getByText(words, { exact: true })).toHaveCount(0)
  await expect(editor.getByRole("group", { name: "Date", exact: true })).toHaveCount(1)
  await pick(page, "Repeats", "Monthly")
  for (const words of only) await expect(editor.getByText(words, { exact: true })).toHaveCount(1)
  await pick(page, "Repeats", "Once")
  await expect(editor.getByRole("group", { name: "Date", exact: true })).toContainText("2027-01-07")
})

test("what's changed applies at once, and Undo puts it back", async ({ page }) => {
  await open(page)
  await item(page, "Intact Insurance").click()
  await field(page, "Amount").fill("300")
  await field(page, "Amount").blur()
  await expect(item(page, "Intact Insurance")).toContainText("−$300.00")
  await page.getByRole("button", { name: "Undo" }).click()
  await expect(field(page, "Amount")).toHaveValue("286.40")
  await field(page, "Amount").fill("lots")
  await field(page, "Amount").press("Enter")
  await expect(field(page, "Amount")).toHaveAttribute("aria-invalid", "true")
  await field(page, "Amount").press("Escape")
  await expect(field(page, "Amount")).toHaveValue("286.40")
  await page.locator(".switch").click()
  await expect(page.getByText("Paused. It isn't part of the projection.")).toBeVisible()
  await expect(item(page, "Intact Insurance")).toContainText("Paused")
  await page.locator(".editor").getByRole("radio", { name: "Changes by season" }).click()
  await page.getByRole("button", { name: "Remove season 2" }).click()
  await expect(page.getByText("Jul, Aug, Sep, Oct, Nov, Dec aren't covered, so they use the first amount.")).toBeVisible()
})

test("UA-55: the estimate tick says what it does", async ({ page }) => {
  await open(page)
  await item(page, "Day-to-day spending").click()
  await expect(page.getByText("A rough amount for everyday spending, not a bill. Once your Budget plans your everyday spending, Cash flow counts that instead, so the money isn't counted twice.")).toBeVisible()
})

test("UA-54: several are picked and deleted together, and Undo brings them back with their payments", async ({ page }) => {
  await open(page)
  await item(page, "Netflix").click()
  await expect(page.getByRole("heading", { name: /^Matched so far \d+$/ })).toBeVisible()
  const matched = await page.getByRole("heading", { name: /^Matched so far/ }).innerText()
  await item(page, "Cloud storage").click({ modifiers: ["Shift"] })
  await expect(page.getByRole("heading", { name: "3 items picked" })).toBeVisible()
  await page.keyboard.press("Delete")
  const ask = page.getByRole("alertdialog", { name: "Delete 3 scheduled items?" })
  await expect(ask).toContainText("They disappear from the forecast. Transactions already matched to them stay, but lose the link.")
  await ask.getByRole("button", { name: "Delete 3 Items" }).click()
  await expect(says(page)).toContainText("Deleted 3 scheduled items.")
  await expect(item(page, "Netflix")).toHaveCount(0)
  await page.getByRole("button", { name: "Undo" }).click()
  await item(page, "Netflix").click()
  await expect(page.getByRole("heading", { name: /^Matched so far/ })).toHaveText(matched)
})

test("the item that opened by itself stays open when its new name moves it down", async ({ page }) => {
  await open(page)
  const name = field(page, "Name")
  await name.fill("Zulu")
  await name.press("Enter")
  await expect(item(page, "Zulu")).toBeVisible()
  await expect(name).toHaveValue("Zulu")
})

test("Delete in a field takes out what's typed, not the item", async ({ page }) => {
  await open(page)
  await field(page, "Name").press("Delete")
  await expect(page.getByRole("alertdialog")).toHaveCount(0)
})

test("a payment ahead opens its item, from Cash flow and from Calendar", async ({ page }) => {
  await open(page, "Cash flow")
  await page.locator("tr.expected").filter({ hasText: "Canada Child Benefit" }).first().getByRole("button").last().click()
  await page.getByRole("menuitem", { name: "Open in Scheduled" }).click()
  await expect(field(page, "Name")).toHaveValue("Canada Child Benefit")
  await page.getByRole("button", { name: "Calendar", exact: true }).click()
  await page.getByRole("button", { name: /^Fri Dec 11, 2026/ }).click()
  await page.getByRole("listitem").getByRole("button", { name: "Netflix", exact: true }).click()
  await expect(field(page, "Name")).toHaveValue("Netflix")
})

test("nothing is cut off at the smallest window, and a phone shows the list first", async ({ page }) => {
  await open(page)
  for (const [width, height] of [[1080, 700], [390, 844]] as const) {
    await page.setViewportSize({ width, height })
    await page.waitForTimeout(200)
    expect(await page.evaluate(() => {
      const wide = [...document.querySelectorAll("main, .scheduled-list, .scheduled-one")].map((e) => e.scrollWidth - e.clientWidth)
      return Math.max(...wide, document.documentElement.scrollWidth - innerWidth)
    })).toBeLessThanOrEqual(0)
  }
  await expect(page.locator(".editor")).toBeHidden()
  await item(page, "Netflix").click()
  await expect(items(page)).toBeHidden()
  await page.getByRole("button", { name: "All items" }).click()
  await expect(items(page)).toBeVisible()
})

test("the toolbar stays in sight in a low window, whichever item is opened", async ({ page }) => {
  await page.setViewportSize({ width: 900, height: 560 })
  await open(page)
  for (const name of ["Netflix", "Prairie Ridge Engineering", "Monthly fee"]) {
    await item(page, name).click()
    await expect(field(page, "Name")).toHaveValue(name)
    await expect(page.getByRole("button", { name: "Find a transaction" })).toBeInViewport({ ratio: 1 })
  }
})

test("what's half typed is saved when another item is clicked, and Enter saves a date", async ({ page }) => {
  await open(page)
  await item(page, "Netflix").click()
  await field(page, "Name").fill("Netflix HD")
  await item(page, "Cloud storage").click()
  await expect(field(page, "Name")).toHaveValue("Cloud storage")
  await expect(item(page, "Netflix HD")).toBeVisible()
  const starts = page.locator(".editor").getByRole("group", { name: "Starts" })
  await starts.getByRole("spinbutton").first().press("ArrowUp")
  await page.keyboard.press("Enter")
  await expect(says(page)).toContainText("Cloud storage")
})

test("what's half typed is saved when a key opens another screen", async ({ page }) => {
  await open(page)
  await page.locator(".editor").getByLabel("Note").fill("Ask about the discount")
  await page.keyboard.press("ControlOrMeta+1")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
  await page.getByRole("button", { name: "Scheduled", exact: true }).click()
  await expect(page.locator(".editor").getByLabel("Note")).toHaveValue("Ask about the discount")
})

test("a run is picked with ⇧ from an item opened elsewhere, and what's refused is said", async ({ page }) => {
  await open(page)
  // The first one is shown without having been picked.
  await item(page, "Enmax").click({ modifiers: ["Shift"] })
  await expect(page.getByRole("heading", { name: "4 items picked" })).toBeVisible()
  await page.getByRole("button", { name: "Clear Selection" }).click()
  await item(page, "Car loan payment").click()
  await pick(page, "To", "Everyday Chequing")
  await expect(says(page)).toContainText("A transfer needs two different accounts.")
})

test.describe("by finger on a phone", () => {
  test.use({ hasTouch: true, isMobile: true, viewport: { width: 390, height: 844 } })
  test("the first item opens, at its top, and what was typed is saved on the way back", async ({ page }) => {
    await open(page, "Scheduled", true)
    for (const name of ["Prairie Ridge Engineering", "Monthly fee"]) {
      await item(page, name).tap()
      await expect(field(page, "Name")).toBeInViewport()
      await expect(field(page, "Name")).toHaveValue(name)
      await field(page, "Description").fill(`About ${name}`)
      await page.getByRole("button", { name: "All items" }).tap()
      await expect(item(page, name)).toBeInViewport()
      await expect(says(page)).toContainText(name)
    }
  })
})
