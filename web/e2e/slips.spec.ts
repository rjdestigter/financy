import { expect, type Locator, type Page, test } from "./support/test.ts"

/* A slip should be hard to make, easy to see, and not cost one's place. */

const open = async (page: Page, screen?: string) => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
  if (screen) await page.getByRole("button", { name: screen, exact: true }).click()
}
const banner = (page: Page) => page.locator(".banner", { has: page.getByRole("button", { name: "Dismiss" }) })
const pick = async (page: Page, within: Locator, label: string | RegExp, typed: string, name: string) => {
  await within.getByRole("button", { name: label }).click()
  await page.keyboard.type(typed)
  await expect(page.getByRole("option").first()).toHaveText(name)
  await page.keyboard.press("Enter")
}

test("what just happened is in sight wherever the page is scrolled to, and covers nothing at its end", async ({ page }) => {
  await open(page, "Cash flow")
  const due = page.locator("tr.expected").filter({ hasText: "Enmax" }).first()
  await due.getByRole("button", { name: "Enmax, " }).click()
  await page.getByRole("menuitem", { name: "Skip this one" }).click()
  const main = page.locator(".window > main")
  for (const top of [0, 600, 1_000_000]) {
    await main.evaluate((m, to) => m.scrollTo(0, to), top)
    await expect(banner(page)).toBeInViewport({ ratio: 1 })
  }
  const [over, last] = await Promise.all([banner(page).boundingBox(), page.locator(".register tbody tr").last().boundingBox()])
  expect(last!.y + last!.height).toBeLessThanOrEqual(over!.y)
  await banner(page).getByRole("button", { name: "Undo" }).click()
  await expect(banner(page)).toContainText("Undid: ")
})

test("a payment that isn't due yet is never marked by one press, from its button or its menu", async ({ page }) => {
  await open(page, "Cash flow")
  const mark = page.getByRole("button", { name: "Mark Enmax as paid" }).first(), sheet = page.getByRole("dialog", { name: "Mark Enmax as paid" })
  await mark.hover()
  await expect(page.getByRole("tooltip")).toHaveText("Mark as paid…")
  await mark.click()
  await expect(sheet).toContainText("It isn't due until Dec 20, 2026.")
  await sheet.getByRole("button", { name: "Cancel" }).click()
  await expect(banner(page)).toHaveCount(0)
  await page.locator("tr.expected").filter({ hasText: "Enmax" }).first().getByRole("button", { name: "Enmax, " }).click()
  await expect(page.getByRole("menuitem", { name: /^Mark as paid/ })).toHaveText(["Mark as paid…"])
  await page.keyboard.press("Escape")
  await mark.click()
  await sheet.getByRole("button", { name: "Mark as paid" }).click()
  await expect(banner(page)).toContainText("Marked Enmax as paid")
})

test("another category for a payment with lines says what it reaches, and can reach them all", async ({ page }) => {
  await open(page)
  await page.keyboard.press("Control+n")
  const sheet = page.getByRole("dialog")
  await sheet.getByLabel("Amount", { exact: true }).fill("80")
  await sheet.getByLabel("Description", { exact: true }).fill("Corner Shop")
  await sheet.getByRole("button", { name: "Split into lines" }).click()
  await page.keyboard.type("Milk")
  await sheet.getByLabel("Amount of line 1").fill("80")
  await pick(page, sheet, "Category of line 1", "groc", "Food › Groceries")
  await sheet.getByRole("button", { name: "Record" }).click()
  await page.getByRole("button", { name: "Cash flow", exact: true }).click()
  const row = page.locator("tr.past").filter({ hasText: "Corner Shop" }), change = page.getByRole("button", { name: "Set every line to As above" })
  await expect(row).toContainText("Groceries")
  await row.getByRole("button", { name: "Corner Shop", exact: true }).click()
  await expect(change).toHaveCount(0)
  await pick(page, sheet, /Category$/, "takeout", "Food › Takeout")
  await expect(sheet).toContainText("1 line keeps a category of its own.")
  await change.click()
  await expect(sheet.getByRole("button", { name: /Category$/ })).toBeFocused()
  await sheet.getByRole("button", { name: "Save" }).click()
  await expect(row).toContainText("Takeout")
  await expect(row).not.toContainText("Groceries")
})

test("a payment opened from a category's list leads back to that list, where it was", async ({ page }) => {
  await open(page, "Where it went")
  await page.getByRole("button", { name: "Previous month" }).click()
  await page.getByRole("button", { name: "Food", exact: true }).click()
  const list = page.getByRole("dialog", { name: "Food" }), one = list.getByRole("listitem").nth(12).getByRole("button")
  await one.click()
  const sheet = page.getByRole("dialog", { name: /transaction$/ })
  await sheet.getByLabel("Note").fill("Looked at")
  const scrolled = await page.locator(".went-list").evaluate((l) => l.scrollTop)
  expect(scrolled).toBeGreaterThan(0)
  await sheet.getByRole("button", { name: "Save" }).click()
  await expect(sheet).toHaveCount(0)
  await expect(one).toBeFocused()
  expect(await page.locator(".went-list").evaluate((l) => l.scrollTop)).toBe(scrolled)
  await page.keyboard.press("Escape")
  await expect(list).toHaveCount(0)
  // One that's filed elsewhere leaves its list, which stays open.
  await page.getByRole("button", { name: "Subscriptions", exact: true }).click()
  const few = page.getByRole("dialog", { name: "Subscriptions" }), count = await few.getByRole("listitem").count()
  await few.getByRole("listitem").first().getByRole("button").click()
  await page.keyboard.press("Escape")
  // The keyboard stays in it, each time.
  for (const gone of [1, 2]) {
    await few.getByRole("listitem").first().getByRole("button").click()
    await pick(page, sheet, /Category$/, "gifts", "Gifts & donations")
    await sheet.getByRole("button", { name: "Save" }).click()
    await expect(few.getByRole("listitem")).toHaveCount(count - gone)
    await expect(few).toBeFocused()
    await expect(few.getByRole("button", { name: "Undo" })).toBeInViewport({ ratio: 1 })
  }
  // Dismissed there, it's dismissed under the list too.
  await few.getByRole("button", { name: "Dismiss" }).click()
  await page.keyboard.press("Escape")
  await expect(few).toHaveCount(0)
  await expect(banner(page)).toHaveCount(0)
})

test("a payment that's due is marked by one press", async ({ page }) => {
  await open(page, "Cash flow")
  await page.goto("/?today=2026-12-20")
  await page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await page.getByRole("button", { name: "Mark Enmax as paid" }).first().click()
  await expect(banner(page)).toContainText("Marked Enmax as paid")
})

test("what just happened is clear of what Plan asks while something is tried out", async ({ page }) => {
  await open(page, "Plan")
  await page.getByRole("button", { name: "Find the Most I Can Spend" }).click()
  const trial = page.locator(".trial")
  // It works out the plan many times over: some 4 seconds on a quiet computer.
  await expect(trial).toBeVisible({ timeout: 20_000 })
  await expect(banner(page)).toHaveCount(0)
  await page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await page.locator("tr.expected").filter({ hasText: "Enmax" }).first().getByRole("button", { name: "Enmax, " }).click()
  await page.getByRole("menuitem", { name: "Skip this one" }).click()
  await page.getByRole("button", { name: "Plan", exact: true }).click()
  await expect(trial).toBeVisible()
  // As long as it gets when many changes are tried together.
  await trial.locator("> div").evaluate((says) => says.append(" And one more change.".repeat(60)))
  for (const width of [1360, 900, 800]) {
    await page.setViewportSize({ width, height: 800 })
    for (const top of [300, 1_000_000]) {
      await page.locator(".window > main").evaluate((m, to) => m.scrollTo(0, to), top)
      const [above, says] = [await trial.boundingBox(), await banner(page).boundingBox()]
      expect(above!.y + above!.height, `at ${width}, scrolled to ${top}`).toBeLessThanOrEqual(says!.y)
    }
  }
})
