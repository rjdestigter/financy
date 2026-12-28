import { expect, type Locator, type Page, test } from "./support/test.ts"

const open = async (page: Page, today = "2026-12-09") => {
  await page.goto(`/?today=${today}`)
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles("src/sample/household.json")
  await page.locator(".screens").getByRole("button", { name: "Investments", exact: true }).click()
}

test("how the investments have done, by account and over time", async ({ page }) => {
  await open(page)
  await expect(page.locator(".investments > .stats")).toContainText("Worth now$123,602")
  await expect(page.getByRole("row", { name: /^All accounts/ })).toContainText("+$3,035")
  // A group plan is invested, though what's in it isn't listed.
  await expect(page.locator("tr").filter({ hasText: "Group plan" })).toContainText("$27,057")
  await expect(page.locator("tr").filter({ hasText: "Not in a holding" })).toContainText("$2,542")
  const day = page.getByRole("slider", { name: "Value and what you put in, on a day" })
  await expect(day).toHaveAttribute("aria-valuetext", /worth \$123,602, put in \$120,567, growth \$3,035$/)
  await day.focus()
  await page.keyboard.press("ArrowLeft")
  await expect(page.locator(".investments .chart-tooltip")).toContainText("Growth")
  await page.getByRole("radio", { name: "1 year" }).click()
  await day.focus()
  await page.keyboard.press("Home")
  await expect(day).toHaveAttribute("aria-valuetext", /^Dec \d+, 2025/)
  await page.getByRole("radio", { name: "2025" }).click()
  await expect(page.getByRole("img", { name: /2025, Dividends/ }).first()).toBeAttached()
  const month = page.getByRole("slider", { name: "Dividends and interest, in a month" })
  await month.focus()
  await page.keyboard.press("End")
  await expect(month).toHaveAttribute("aria-valuetext", /^Dec 2025: dividends \$[\d.,]+, interest \$[\d.,]+$/)
  await expect(page.locator(".paid-and-charged .chart-tooltip")).toContainText("Dec 2025")
})

test("contribution room is what's typed less what's used, and can be undone", async ({ page }) => {
  await open(page)
  const tfsa = page.locator(".room").filter({ hasText: "TFSA" })
  await expect(tfsa).toContainText("$26,000 left")
  await tfsa.getByRole("textbox").fill("5000")
  await page.keyboard.press("Enter")
  await expect(tfsa).toContainText("$500 over")
  // None at all is a limit too, and left empty it isn't known.
  await tfsa.getByRole("textbox").fill("0")
  await page.keyboard.press("Enter")
  await expect(tfsa).toContainText("$5,500 over")
  await tfsa.getByRole("textbox").fill("")
  await page.keyboard.press("Enter")
  await expect(tfsa).toContainText("Enter your TFSA room as it was on January 1, 2026")
  await tfsa.getByRole("textbox").fill("31500")
  await page.keyboard.press("Enter")
  await expect(tfsa).toContainText("$26,000 left")
})

test("a new year starts from what the year before left", async ({ page }) => {
  await open(page, "2027-01-04")
  const [rrsp, tfsa] = ["RRSP", "TFSA"].map((name) => page.locator(".room").filter({ has: page.getByRole("heading", { name, exact: true }) })) as [Locator, Locator]
  await expect(rrsp).toContainText("left from 2026")
  await expect(rrsp).toContainText("Put in by Mar 1, 2027, it can still come off your 2026 taxes.")
  await expect(tfsa).toContainText("$33,500 left")
  // The sample was last read in December, so what came after that has to come in first.
  await expect(tfsa).toContainText("Sync Wealthsimple first")
  await expect(tfsa.getByRole("button", { name: /^Use/ })).toHaveCount(0)
  await tfsa.getByRole("button", { name: "Enter another amount" }).click()
  await tfsa.getByRole("button", { name: "Show what Financy worked out" }).click()
  await tfsa.getByRole("button", { name: "Enter another amount" }).click()
  const typed = tfsa.getByRole("textbox", { name: "TFSA room on January 1, 2027" })
  await expect(typed).toBeFocused()
  await typed.fill("30000")
  await page.keyboard.press("Enter")
  await expect(tfsa).toContainText("$30,000 left")
})

test("which account first opens and folds", async ({ page }) => {
  await open(page)
  const fold = page.getByRole("button", { name: /^Which account first\?/ })
  await expect(page.getByText("How people often choose", { exact: true })).toHaveCount(0)
  await fold.click()
  await expect(fold).toHaveAttribute("aria-expanded", "true")
  await expect(page.getByRole("heading", { name: "How people often choose" })).toBeVisible()
})

test("Wealthsimple is only signed in to in the desktop app, and what it keeps can be changed in Settings", async ({ page }) => {
  await open(page)
  await page.locator(".screens").getByRole("button", { name: "Settings", exact: true }).click()
  const section = page.getByRole("region", { name: "Wealthsimple", exact: true }).first()
  await expect(section).toContainText("Signing in to Wealthsimple takes Financy's desktop app.")
  await expect(section.getByRole("button", { name: /Sign in|Sync now/ })).toHaveCount(0)
  await section.getByRole("button", { name: /The account that TFSA keeps up to date/ }).click()
  await page.getByRole("option", { name: "Not linked" }).click()
  await expect(page.locator(".banner .message")).toHaveText("TFSA isn't linked any more.")
  await page.locator(".banner").getByRole("button", { name: "Undo" }).click()
  await expect(section.getByRole("button", { name: /The account that TFSA keeps up to date/ })).toContainText("TFSA")
})

test("what it costs is at least what's known, until every fund's cost is typed", async ({ page }) => {
  await open(page)
  const costs = page.getByRole("region", { name: "What it costs" }), row = (name: string) => costs.getByRole("row", { name }), field = (name: string) => page.getByRole("textbox", { name: `${name}: cost a year (%)` })
  await expect(row("RRSP Without XEQT, VFV, ZAG, CASH")).toContainText("Not typed yet")
  await expect(row("TFSA")).toContainText("At least 0.48%")
  await field("XEQT").fill("25")
  await page.keyboard.press("Enter")
  await expect(page.getByText("Type a percentage of 10 or less.")).toBeVisible()
  for (const [name, cost] of [["XEQT", "0.19"], ["VFV", "0.09"], ["ZAG", "0.09"], ["CASH", "0.11"], ["TFSA", "0.18"], ["Group RRSP", "0.7"]] as const) {
    await field(name).fill(cost)
    await page.keyboard.press("Enter")
  }
  await expect(row("All of these")).not.toContainText("At least")
  await expect(row("Group RRSP")).toContainText("$189")
  await expect(page.getByText("typed Dec 9, 2026").first()).toBeVisible()
  await field("XEQT").fill("")
  await page.keyboard.press("Enter")
  await expect(row("RRSP Without XEQT")).toContainText("At least")
})

test("each account is next to what the plan counts on, and the plan is a press away", async ({ page }) => {
  await open(page)
  const plan = page.getByRole("region", { name: "Next to your plan" }).first()
  await expect(plan).toContainText("Your money lasts past 92 with expected returns. With conservative ones, it runs out at 80.", { timeout: 30_000 })
  await expect(plan.getByRole("row", { name: /^TFSA/ })).toContainText("$6,000")
  await plan.getByRole("button", { name: "Open Plan" }).click()
  await expect(page.getByRole("heading", { name: "Plan", exact: true })).toBeVisible()
})

test("how much is in stocks and in bonds, and what the guideline makes of it", async ({ page }) => {
  await open(page)
  const made = page.getByRole("region", { name: "Stocks and bonds" }), row = (name: string) => made.getByRole("row", { name }), field = (name: string) => page.getByRole("textbox", { name: `${name}: stocks/bonds (%)` })
  await expect(row("RRSP Without VFV, ZAG, CASH")).toContainText("At least 58%")
  await expect(field("XEQT")).toHaveAttribute("placeholder", "100/0")
  await field("VFV").fill("100")
  await page.keyboard.press("Enter")
  await expect(page.getByText("Type stocks and bonds as two percentages, such as 60/40.")).toBeVisible()
  await field("VFV").fill("80/40")
  await page.keyboard.press("Enter")
  await expect(page.getByText("Stocks and bonds together can be 100% at most, such as 60/40.")).toBeVisible()
  for (const [name, split] of [["VFV", "100/0"], ["ZAG", "0/100"], ["CASH", "0/0"], ["TFSA", "60/37.1"], ["Group RRSP", "75/25"]] as const) {
    await field(name).fill(split)
    await page.keyboard.press("Enter")
  }
  await expect(row("All of these")).toContainText("72%26%2%")
  await expect(field("TFSA")).toHaveValue("60/37.1")
  const plan = page.getByRole("region", { name: "Next to your plan" }).first()
  await expect(plan.getByRole("row", { name: /^TFSA/ })).toContainText("5.5%At most 4.6%", { timeout: 30_000 })
})
