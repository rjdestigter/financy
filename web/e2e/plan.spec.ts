import { readFile } from "node:fs/promises"
import { expect, type Page, test } from "./support/test.ts"

const sample = "src/sample/household.json"
const open = async (page: Page, file: string | { name: string; mimeType: string; buffer: Buffer } = sample) => {
  await page.goto("/?today=2026-12-09")
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles(file)
  await page.locator(".screens").getByRole("button", { name: "Plan", exact: true }).click()
}
const answer = (page: Page) => page.locator(".answer-line .hero")
const worked = (page: Page) => expect(page.locator(".plan")).toHaveAttribute("aria-busy", "false", { timeout: 20_000 })
const trial = (page: Page) => page.getByRole("region", { name: "What you're trying" })

test("the answer, with each of the returns", async ({ page }) => {
  await open(page)
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Plan")
  await expect(page.locator(".page-header .subtitle")).toHaveText("Your last job ends Apr 30, 2049, at 62")
  await expect(answer(page)).toHaveText("Your money lasts past 92", { timeout: 20_000 })
  await expect(page.locator(".answer-line")).toContainText("With conservative returns: runs out at 80.")
  await page.getByRole("radio", { name: "Conservative" }).click()
  await worked(page)
  await expect(answer(page)).toHaveText("Your money runs out at 80")
  // Which returns are looked at is no change to undo.
  await expect(page.getByRole("button", { name: "Undo", exact: true })).toHaveCount(0)
})

test("a change is tried, and kept or put back", async ({ page }) => {
  await open(page)
  await worked(page)
  await page.getByRole("button", { name: "Find the Most I Can Spend" }).click()
  await expect(page.locator(".helpers")).toContainText("You could spend $1,900 a month more from May 1, 2049", { timeout: 30_000 })
  await expect(trial(page)).toContainText("You changed what you spend. Before, your money lasted past 92, with $771,476 left.")
  await trial(page).getByRole("button", { name: "Put It Back" }).click()
  await expect(trial(page)).toHaveCount(0)
  await expect(page.locator(".helpers")).not.toContainText("You could spend")
  await worked(page)
  await expect(page.locator(".answer-line")).toContainText("you'd have $771,476 left at 92")

  await page.getByRole("button", { name: "Review expenses with no end date" }).click()
  const sheet = page.getByRole("dialog", { name: "10 expenses have no end date" })
  await sheet.getByRole("button", { name: "Telus: for life" }).click()
  await expect(page.getByRole("dialog", { name: "9 expenses have no end date" })).toBeVisible()
  await page.getByRole("button", { name: "Done" }).click()
  await trial(page).getByRole("button", { name: "Keep It" }).click()
  await expect(trial(page)).toHaveCount(0)
  await expect(page.locator(".plan-notices")).toContainText("9 expenses have no end date")
})

test("the plan plays until money has to move, and goes on with an answer", async ({ page }) => {
  await open(page)
  await worked(page)
  await page.getByRole("button", { name: "Start Over" }).first().click()
  const question = page.locator(".question")
  await expect(question).toContainText("At 42 you have about $1,900 a month left over.", { timeout: 20_000 })
  await question.getByRole("button", { name: /^High-Interest Savings/ }).focus()
  await page.keyboard.press("Enter")
  // The keyboard stays with the play, at its next question and at its end.
  await expect(question.getByRole("heading")).toBeFocused()
  await expect(question).toContainText("At 62 your income from Prairie Ridge Engineering stops.", { timeout: 20_000 })
  await expect(question.getByRole("heading")).toBeFocused()
  await question.getByRole("button", { name: "Answer the Rest for Me" }).focus()
  await page.keyboard.press("Enter")
  await expect(page.locator(".played")).toContainText("Your plan plays through to 92 with nothing left to decide.", { timeout: 30_000 })
  await expect(page.locator(".played")).toBeFocused()
  // Someone's own transfers opened where they're changed; the app's are asked again here.
  await expect(page.locator(".transfers li").filter({ hasText: "TFSA contribution" }).getByRole("button")).toHaveText("Open")
  await expect(page.locator(".transfers li").filter({ hasText: "Everyday Chequing to High-Interest Savings" }).getByRole("button")).toHaveText("Change")
})

test("the end of a bar is dragged, or moved with the keyboard", async ({ page }) => {
  await open(page)
  await worked(page)
  const row = page.locator(".timeline li").filter({ hasText: "Prairie Ridge Engineering" }), grip = row.locator(".grip")
  await grip.scrollIntoViewIfNeeded()
  const from = (await grip.boundingBox())!, wide = (await row.locator(".track").boundingBox())!.width
  await page.mouse.move(from.x + 8, from.y + 19)
  await page.mouse.down()
  // Three of the 54 years that are drawn.
  await page.mouse.move(from.x + 8 - (wide * 3) / 54, from.y + 19, { steps: 4 })
  await expect(row.locator(".bar-name")).toContainText("to 59")
  await page.mouse.up()
  await expect(row.locator(".bar-name")).toContainText("to Apr 2046 · 59")
  const ends = row.getByRole("spinbutton", { name: "Ends at" })
  await ends.focus()
  await page.keyboard.press("ArrowUp")
  await expect(ends).toHaveAttribute("aria-valuenow", "60")
  await expect(row.locator(".bar-name")).toContainText("to Apr 2047 · 60")
  await expect(ends).toBeFocused()
  await expect(trial(page)).toContainText("You're trying")
})

test("without a plan, one is started from what's there", async ({ page }) => {
  const { retirement: _, ...rest } = JSON.parse(await readFile(sample, "utf8")) as Record<string, unknown>
  await open(page, { name: "household.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(rest)) })
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Plan your retirement")
  await page.getByRole("button", { name: "Stop working at: one less" }).click()
  await page.getByRole("button", { name: "Start My Plan" }).click()
  await expect(answer(page)).toHaveText(/^Your money (lasts past|runs out at) \d+$/, { timeout: 30_000 })
})

test("the answer says what it assumes, and that's changed from there in one step", async ({ page }) => {
  await open(page)
  const assumed = page.getByRole("region", { name: "Assumptions" }), planTo = page.getByRole("spinbutton", { name: "Plan to" })
  await expect(page.locator(".assumed")).toContainText("Assumes: Plan to 92 · 2.1% inflation · CPP from 65, estimated from your pay · OAS from 67", { timeout: 30_000 })
  await expect(assumed).toContainText("Plan to 92")
  await expect(page.getByText("Date of birth")).not.toBeVisible()
  // What every figure on the screen is, isn't folded away with it.
  await expect(page.locator(".notice-of-estimates")).toBeVisible()
  await page.locator(".assumed").getByRole("button", { name: "Change" }).click()
  await expect(assumed.getByRole("button", { name: "Assumptions", exact: true })).toBeFocused()
  await expect(planTo).toBeInViewport()
  await page.getByRole("button", { name: "Plan to: one more" }).click()
  await expect(page.locator(".assumed")).toContainText("Plan to 93")
  await expect(trial(page)).toBeVisible()
  // Any part is a press away, from anywhere on the screen.
  await page.getByRole("navigation", { name: "On this screen" }).getByRole("button", { name: "Year by year" }).click()
  const there = page.getByRole("heading", { name: "What this does, year by year" })
  await expect(there).toBeFocused()
  await expect(there).toBeInViewport({ ratio: 1 })
})
