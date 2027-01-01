import { expect, type Page, test } from "./support/test.ts"

const open = async (page: Page, day: string) => {
  await page.goto(`/?today=${day}`)
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
}
const today = (page: Page) => page.getByRole("region", { name: "Today" })

test("Overview answers for the month and the days after it, and shows what gets it that low", async ({ page }) => {
  await open(page, "2026-12-07")
  const headline = page.locator(".headline")
  await expect(headline).toContainText("December stays above your $500 alert. Jan 12 dips to $420.")
  await expect(headline).toContainText("through Dec 6")
  // Someone had been looking at the next month only.
  await page.locator(".screens").getByRole("button", { name: "Cash flow", exact: true }).click()
  await page.getByRole("radio", { name: "30 days" }).click()
  await page.getByRole("button", { name: "Back", exact: true }).click()
  await headline.getByRole("button", { name: "See what causes it" }).click()
  const row = page.locator("tr.asked")
  await expect(row).toContainText("Rewards Visa payment")
  await expect(row).toContainText("$419.81")
  await expect(row).toBeInViewport({ ratio: 1 })
  await page.getByRole("button", { name: "Back", exact: true }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
})

test("Overview says how low chequing gets, and why", async ({ page }) => {
  await open(page, "2026-12-07")
  await expect(page.getByText("Everyday Chequing, lowest balance in the next 45 days")).toBeVisible()
  await expect(page.getByText("That's $80 under your $500 alert. It reaches that after")).toBeVisible()
  await expect(today(page)).toContainText("Nothing due today. Next:")
  await expect(page.getByRole("img", { name: /^Balance chart\. Lowest \$[\d,]+ on / })).toBeVisible()
  await page.getByRole("radio", { name: "1 year" }).click()
  await page.getByRole("img", { name: /^Balance chart/ }).hover({ position: { x: 400, y: 100 } })
  await expect(page.locator(".chart-tooltip")).toContainText("$")
  // The same by keyboard, a day at a time.
  await page.mouse.move(0, 0)
  const byDay = page.getByRole("slider", { name: "Balance on a day" })
  await byDay.focus()
  const first = await byDay.getAttribute("aria-valuetext")
  await page.keyboard.press("ArrowRight")
  await expect(byDay).not.toHaveAttribute("aria-valuetext", first ?? "")
  await expect(byDay).toHaveAttribute("aria-valuetext", /\$/)
  await expect(page.locator(".chart-tooltip")).toBeVisible()
})

test("UA-34: everything due is marked at once, and Undo puts it back", async ({ page }) => {
  await open(page, "2026-12-12")
  await expect(today(page).getByRole("listitem")).toHaveCount(5)
  await today(page).getByRole("button", { name: "Mark all 5" }).click()
  await expect(page.getByRole("status")).toContainText("Marked 5 items as happened.")
  await expect(today(page)).toContainText("Nothing due today.")
  await page.getByRole("button", { name: "Undo" }).click()
  await expect(today(page).getByRole("listitem")).toHaveCount(5)
  await today(page).getByRole("button", { name: "Mark Netflix as paid" }).click()
  await expect(page.getByRole("status")).toContainText("Marked Netflix as paid: −$20.99 from Rewards Visa on Dec 11, 2026.")
})

test("UA-07: nothing is cut off at the smallest window or on a phone", async ({ page }) => {
  await open(page, "2026-12-12")
  for (const [width, height] of [[1080, 700], [390, 844]] as const) {
    await page.setViewportSize({ width, height })
    await page.waitForTimeout(200)
    expect(await page.evaluate(() => {
      const main = document.querySelector("main")!
      return Math.max(main.scrollWidth - main.clientWidth, document.documentElement.scrollWidth - innerWidth)
    })).toBeLessThanOrEqual(0)
  }
})
