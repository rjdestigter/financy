import { expect, type Page, test } from "./support/test.ts"

const open = async (page: Page) => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  await expect(title(page)).toHaveText("Overview")
}
const title = (page: Page) => page.getByRole("heading", { level: 1 })
const screens = (page: Page) => page.locator(".screens .place")
const groups = (page: Page) => page.locator(".group h2")
const cash = (page: Page) => page.getByRole("list", { name: "Cash", exact: true }).locator(".name")
const menu = async (page: Page, of: ReturnType<typeof screens>, choice: string) => {
  await of.click({ button: "right" })
  await page.getByRole("menuitem", { name: choice, exact: true }).click()
}

test("UA-11, UA-13, UA-15: a screen is moved and hidden by its menu, stays so, and all of it goes back", async ({ page }) => {
  await open(page)
  await menu(page, screens(page).nth(3), "Move Down")
  await expect(screens(page)).toHaveText(["Overview", "Cash flow", "Where it went", "Scheduled", "Calendar", "Budget", "Bills", "Pay", "Investments", "Items", "Mortgage", "Plan", "Import", "Activity"])
  await menu(page, screens(page).nth(1), "Hide from Sidebar")
  await expect(screens(page).nth(1).getByRole("button").first()).toBeFocused()
  await menu(page, groups(page).filter({ hasText: "Cash" }), "Fold")
  await expect(page.getByRole("list", { name: "Cash", exact: true })).toBeHidden()
  await expect(groups(page).first()).toContainText("$18.4k")
  await page.reload()
  await expect(screens(page)).toHaveText(["Overview", "Where it went", "Scheduled", "Calendar", "Budget", "Bills", "Pay", "Investments", "Items", "Mortgage", "Plan", "Import", "Activity"])
  await expect(page.getByRole("list", { name: "Cash", exact: true })).toBeHidden()
  // The numbers follow the order, and close the gap a hidden one leaves.
  await screens(page).nth(0).getByRole("button").first().focus()
  await page.keyboard.press("ControlOrMeta+3")
  await expect(title(page)).toHaveText("Scheduled")
  await expect(page.getByRole("main")).toBeFocused()
  await page.locator(".screens").getByRole("button", { name: "Settings", exact: true }).click()
  await page.getByRole("button", { name: "Look and feel" }).click()
  await expect(page.getByText("Cash flow is hidden")).toBeVisible()
  await page.getByRole("button", { name: "Show Cash flow in the sidebar" }).click()
  await expect(page.getByRole("heading", { name: "Sidebar" })).toBeFocused()
  await expect(screens(page)).toHaveText(["Overview", "Cash flow", "Where it went", "Scheduled", "Calendar", "Budget", "Bills", "Pay", "Investments", "Items", "Mortgage", "Plan", "Import", "Activity"])
  await page.getByRole("button", { name: "Reset to the usual order" }).click()
  await expect(page.getByRole("button", { name: "Reset to the usual order" })).toBeDisabled()
  await expect(screens(page)).toHaveText(["Overview", "Cash flow", "Where it went", "Calendar", "Scheduled", "Budget", "Bills", "Pay", "Investments", "Items", "Mortgage", "Plan", "Import", "Activity"])
  await expect(cash(page).first()).toBeVisible()
})

test("UA-17, UA-20: a screen, an account and a heading are dragged to a new place, and only where they belong", async ({ page }) => {
  await open(page)
  await screens(page).nth(0).dragTo(screens(page).nth(2))
  await expect(screens(page)).toHaveText(["Cash flow", "Where it went", "Overview", "Calendar", "Scheduled", "Budget", "Bills", "Pay", "Investments", "Items", "Mortgage", "Plan", "Import", "Activity"])
  await groups(page).filter({ hasText: "Loans owed" }).dragTo(groups(page).first())
  await expect(groups(page).first()).toContainText("Loans owed")
  const account = (name: string) => page.locator(".account", { hasText: name })
  await account("Wealthsimple Cash").dragTo(account("Everyday Chequing"))
  await expect(cash(page)).toHaveText(["Wealthsimple Cash", "Everyday Chequing", "High-Interest Savings"])
  await expect(page.getByRole("status")).toContainText("Moved Wealthsimple Cash in Cash.")
  await page.getByRole("button", { name: "Undo" }).click()
  await expect(cash(page)).toHaveText(["Everyday Chequing", "High-Interest Savings", "Wealthsimple Cash"])
  await account("Rewards Visa").dragTo(account("Everyday Chequing"))
  await expect(cash(page)).toHaveText(["Everyday Chequing", "High-Interest Savings", "Wealthsimple Cash"])
})

test("an account's menu updates its balance and records in it, by keyboard too", async ({ page }) => {
  await open(page)
  await menu(page, page.locator(".account", { hasText: "TFSA" }), "Update balance…")
  await expect(page.getByRole("dialog")).toContainText("TFSA")
  await page.keyboard.press("Escape")
  await page.locator(".account", { hasText: "Rewards Visa" }).focus()
  await page.keyboard.press("Shift+F10")
  await expect(page.getByRole("menuitem", { name: "Move up" })).toBeDisabled()
  await page.getByRole("menuitem", { name: "Record a transaction…" }).click()
  await expect(page.getByRole("dialog", { name: "Record a transaction" })).toContainText("Rewards Visa")
  await page.keyboard.press("Escape")
  const button = page.getByRole("button", { name: "Move or change Calendar" })
  await button.focus()
  await page.keyboard.press("Enter")
  await page.getByRole("menuitem", { name: "Move Up", exact: true }).click()
  await expect(screens(page)).toHaveText(["Overview", "Cash flow", "Calendar", "Where it went", "Scheduled", "Budget", "Bills", "Pay", "Investments", "Items", "Mortgage", "Plan", "Import", "Activity"])
  await expect(button).toBeFocused()
})

test("⌘F finds a transaction in any account, and opens it", async ({ page }) => {
  await open(page)
  const from = page.locator(".account", { hasText: "Rewards Visa" })
  await from.focus()
  // On a Greek keyboard.
  await page.evaluate(() => {
    const onMac = navigator.platform.startsWith("Mac")
    document.activeElement!.dispatchEvent(new KeyboardEvent("keydown", { key: "φ", code: "KeyF", metaKey: onMac, ctrlKey: !onMac, bubbles: true, cancelable: true }))
  })
  const find = page.getByRole("dialog", { name: "Find a transaction" }), field = find.getByRole("combobox")
  await expect(field).toBeFocused()
  await expect(find.getByRole("status")).toContainText("Type a payee, a note, or an amount like 42.17")
  await field.fill("zebra")
  await expect(find.getByRole("status")).toHaveText("Nothing matches “zebra” in any account.")
  await field.fill("netflix")
  await expect(find.getByRole("status")).toHaveText(/^\d+ transactions, newest first$/)
  const lit = find.locator("[aria-selected=true]")
  const first = await lit.innerText()
  await page.keyboard.press("ArrowDown")
  await expect(lit).toHaveCount(1)
  expect(await lit.innerText()).not.toBe(first)
  await page.keyboard.press("Enter")
  await expect(find).toHaveCount(0)
  await expect(page.getByRole("dialog", { name: "File transaction" })).toContainText("−$20.99")
  // Not over a sheet that's up.
  await page.keyboard.press("ControlOrMeta+f")
  await expect(find).toHaveCount(0)
  await page.keyboard.press("Escape")
  await expect(from).toBeFocused()
  await page.keyboard.press("ControlOrMeta+n")
  await expect(page.getByRole("dialog", { name: "Record a transaction" })).toBeVisible()
})

test("what's found is in reach on a small window, down to the last of it", async ({ page }) => {
  await page.setViewportSize({ width: 400, height: 220 })
  await open(page)
  await page.keyboard.press("ControlOrMeta+f")
  const find = page.getByRole("dialog", { name: "Find a transaction" })
  await find.getByRole("combobox").fill("netflix")
  const last = find.getByRole("option").last()
  await last.scrollIntoViewIfNeeded()
  await expect(last).toBeInViewport({ ratio: 1 })
  await page.screenshot({ path: "test-results/small.png" })
  await expect(last).toBeInViewport({ ratio: 1 })
})

test("a screen opens by the digit a key writes, wherever it is", async ({ page }) => {
  await open(page)
  await page.evaluate(() => {
    const onMac = navigator.platform.startsWith("Mac")
    document.body.dispatchEvent(new KeyboardEvent("keydown", { key: "2", code: "Digit7", shiftKey: true, metaKey: onMac, ctrlKey: !onMac, bubbles: true, cancelable: true }))
  })
  await expect(title(page)).toHaveText("Cash flow")
})

test("without an account there's no balance to update, and it says so", async ({ page }) => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles({ name: "new.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify({
    version: 5, accounts: [], categories: [], imports: [], items: [], payeeRules: [], rules: [], transactions: [],
    settings: { extraDaysOff: [], holidayOverrides: {}, lookAheadDays: 45, projectionMonths: 12, province: "AB" }
  })) })
  await expect(title(page)).toHaveText("Overview")
  await page.keyboard.press("ControlOrMeta+Shift+b")
  await expect(page.locator(".banner")).toContainText("There's no account to update the balance of yet.")
})
