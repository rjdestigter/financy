import { expect, type Page, test } from "./support/test.ts"

test.beforeEach(async ({ page }) => {
  await page.goto("/?today=2026-12-07")
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
})
const account = (page: Page, name: string) => page.locator(".account", { hasText: name })
const heading = (page: Page, name: string) => page.locator(".group h2", { hasText: name })
const listed = (page: Page, name: string) => page.getByRole("list", { name, exact: true }).locator(".name")
const choose = async (page: Page, of: ReturnType<typeof account>, choice: string) => {
  await of.click({ button: "right" })
  await page.getByRole("menuitem", { name: choice, exact: true }).click()
}
const add = async (page: Page, name: string) => {
  await page.getByRole("button", { name: "New section" }).click()
  await page.getByRole("textbox", { name: "Name" }).fill(name)
  await page.getByRole("button", { name: "Add", exact: true }).click()
}

test("a section is made, accounts are dragged to it and back, and it stays so", async ({ page }) => {
  // With all of the sidebar in view: scrolling to where it drops would pick up what's under the mouse by then.
  await page.setViewportSize({ width: 1360, height: 1400 })
  await add(page, "cash")
  await expect(page.getByRole("dialog")).toContainText("There's already a “cash” in the sidebar.")
  await page.getByRole("textbox", { name: "Name" }).fill("Savings")
  await page.keyboard.press("Enter")
  await expect(page.locator(".group h2").last()).toContainText("Savings")
  await account(page, "Wealthsimple Cash").dragTo(page.locator(".empty-section"))
  await expect(listed(page, "Savings")).toHaveText(["Wealthsimple Cash"])
  await expect(listed(page, "Cash")).toHaveText(["Everyday Chequing", "High-Interest Savings"])
  // Onto one that's there, it takes its place. One of another kind can go in too.
  await account(page, "High-Interest Savings").dragTo(account(page, "Wealthsimple Cash"))
  await account(page, "TFSA").first().dragTo(heading(page, "Savings"))
  await expect(listed(page, "Savings")).toHaveText(["High-Interest Savings", "Wealthsimple Cash", /TFSA/])
  await account(page, "Wealthsimple Cash").dragTo(account(page, "High-Interest Savings"))
  await expect(listed(page, "Savings")).toHaveText(["Wealthsimple Cash", "High-Interest Savings", /TFSA/])
  await heading(page, "Savings").dragTo(heading(page, "Cash"))
  await expect(page.locator(".group h2").first()).toContainText("Savings")
  await page.reload()
  await expect(page.locator(".group h2").first()).toContainText("Savings")
  await expect(listed(page, "Savings")).toHaveText(["Wealthsimple Cash", "High-Interest Savings", /TFSA/])
  // Only the group of its own kind takes it back.
  await account(page, "Wealthsimple Cash").dragTo(heading(page, "Loans owed"))
  await expect(listed(page, "Savings")).toHaveCount(3)
  await account(page, "Wealthsimple Cash").dragTo(heading(page, "Cash"))
  await expect(listed(page, "Cash")).toHaveText(["Everyday Chequing", "Wealthsimple Cash"])
})

test("all of it works from the keyboard and the menus", async ({ page }) => {
  await account(page, "Wealthsimple Cash").focus()
  await page.keyboard.press("Shift+F10")
  await page.getByRole("menuitem", { name: "Move to a new section…" }).click()
  await page.keyboard.type("Savings")
  await page.keyboard.press("Enter")
  await expect(listed(page, "Savings")).toHaveText(["Wealthsimple Cash"])
  await expect(account(page, "Wealthsimple Cash")).toBeFocused()
  // Into a folded one, it unfolds.
  await choose(page, heading(page, "Savings"), "Fold")
  await choose(page, account(page, "High-Interest Savings"), "Move to Savings")
  await expect(listed(page, "Savings")).toHaveText(["Wealthsimple Cash", "High-Interest Savings"])
  await expect(account(page, "High-Interest Savings")).toBeFocused()
  await choose(page, account(page, "High-Interest Savings"), "Move up")
  await expect(listed(page, "Savings")).toHaveText(["High-Interest Savings", "Wealthsimple Cash"])
  await choose(page, account(page, "High-Interest Savings"), "Move to Cash")
  await expect(listed(page, "Cash")).toHaveText(["Everyday Chequing", "High-Interest Savings"])
  await choose(page, heading(page, "Savings"), "Rename…")
  await expect(page.getByRole("textbox", { name: "Name" })).toHaveValue("Savings")
  await page.getByRole("textbox", { name: "Name" }).fill("Rainy day")
  await page.getByRole("button", { name: "Rename", exact: true }).click()
  await expect(listed(page, "Rainy day")).toHaveText(["Wealthsimple Cash"])
  await choose(page, heading(page, "Rainy day"), "Remove section")
  await expect(heading(page, "Rainy day")).toHaveCount(0)
  await expect(page.getByRole("button", { name: "New section" })).toBeFocused()
  await expect(listed(page, "Cash")).toHaveText(["Everyday Chequing", "High-Interest Savings", "Wealthsimple Cash"])
})
