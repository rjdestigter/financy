import { expect, type Page, test } from "@playwright/test"

/** On a phone: by finger, one thing at a time. */
test.use({ hasTouch: true, isMobile: true, viewport: { width: 390, height: 844 } })

const openSidebar = async (page: Page) => {
  await page.getByRole("button", { name: "Screens and accounts" }).tap()
  return page.getByRole("dialog", { name: "Screens and accounts" })
}
const goTo = async (page: Page, name: string) => (await openSidebar(page)).getByRole("button", { name, exact: true }).tap()

test.beforeEach(async ({ page }) => {
  await page.goto("/?today=2026-12-07")
  await page.getByRole("button", { name: "Try a sample household" }).tap()
  await expect(page.getByRole("heading", { level: 1, name: "Overview" })).toBeInViewport()
})

test("every screen opens from the sidebar, at its top, and is no wider than the phone", async ({ page }) => {
  const screens = await (await openSidebar(page)).locator(".screens button[aria-haspopup]").evaluateAll((all) => all.map((b) => b.parentElement!.querySelector("button")!.textContent!))
  expect(screens.length).toBeGreaterThan(10)
  await page.keyboard.press("Escape")
  for (const name of [...screens, "Settings"]) {
    await goTo(page, name)
    await expect(page.getByRole("dialog")).toHaveCount(0)
    // Calendar's title is the day it's open at.
    const title = page.getByRole("heading", { level: 1 })
    await expect(title).toHaveText(name === "Calendar" ? "Monday, December 7" : name)
    // Cash flow opens at today.
    if (name === "Cash flow") await expect(page.locator("tr.today")).toBeInViewport()
    else await expect(title).toBeInViewport()
    // The balances and the tables beside a chart come a moment later on some of them.
    await expect(page.getByText("Working out your plan…")).toHaveCount(0, { timeout: 15_000 })
    expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector("main")!.scrollWidth)), name).toBeLessThanOrEqual(390)
    await page.evaluate(() => scrollTo(0, document.documentElement.scrollHeight))
  }
})

test("the sidebar stays in reach, and gets out of the way of what was chosen in it", async ({ page }) => {
  await page.evaluate(() => scrollTo(0, 1200))
  expect(await page.evaluate(() => scrollY)).toBeGreaterThan(500)
  // A tap would scroll to it by itself.
  await expect(page.getByRole("button", { name: "Screens and accounts" })).toBeInViewport({ ratio: 1 })
  let sidebar = await openSidebar(page)
  await sidebar.getByRole("button", { name: /^High-Interest Savings/ }).first().tap()
  await expect(sidebar).toHaveCount(0)
  await expect(page.getByText("High-Interest Savings", { exact: true }).first()).toBeAttached()
  sidebar = await openSidebar(page)
  // Arranging leaves it open.
  await sidebar.locator(".place", { hasText: "Cash flow" }).locator(".place-menu").tap()
  await page.getByRole("menuitem", { name: "Move Up" }).tap()
  await expect(sidebar.locator(".screens li").first()).toContainText("Cash flow")
  // Beside it is a way out.
  await page.touchscreen.tap(380, 500)
  await expect(sidebar).toHaveCount(0)
  await (await openSidebar(page)).getByRole("button", { name: "Close", exact: true }).tap()
  await expect(sidebar).toHaveCount(0)
  // Turned on its side with it open, and back.
  await openSidebar(page)
  await page.setViewportSize({ width: 844, height: 390 })
  await expect(sidebar).toHaveCount(0)
  await expect(page.getByRole("navigation", { name: "Screens and accounts" })).toBeVisible()
  await page.setViewportSize({ width: 390, height: 844 })
  await expect(page.getByRole("button", { name: "Screens and accounts" })).toBeVisible()
  await expect(sidebar).toHaveCount(0)
})

test("today's row stays clear of what's fixed at the top, also on a very low screen", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 320 })
  await goTo(page, "Cash flow")
  const today = page.locator("tr.today")
  await expect(today).toBeInViewport()
  const { row, over } = await today.evaluate((r) => ({
    row: r.getBoundingClientRect().top,
    over: Math.max(...[...document.querySelectorAll(".toolbar, .flow .month")].map((e) => e.getBoundingClientRect()).filter((b) => b.top < r.getBoundingClientRect().top).map((b) => b.bottom))
  }))
  expect(row).toBeGreaterThanOrEqual(over - 1)
})

test("a section is made at the end of the sidebar, and an account put in it", async ({ page }) => {
  const sidebar = await openSidebar(page)
  await sidebar.getByRole("button", { name: "New section" }).tap()
  await page.getByRole("textbox", { name: "Name" }).fill("Savings")
  await page.getByRole("button", { name: "Add", exact: true }).tap()
  await sidebar.locator(".place", { hasText: "Wealthsimple Cash" }).locator(".place-menu").tap()
  await page.getByRole("menuitem", { name: "Move to Savings" }).tap()
  await expect(sidebar.getByRole("list", { name: "Savings" }).locator(".name")).toHaveText(["Wealthsimple Cash"])
  await sidebar.getByRole("button", { name: "New section" }).scrollIntoViewIfNeeded()
  await expect(sidebar.getByRole("button", { name: "New section" })).toBeInViewport({ ratio: 1 })
})
