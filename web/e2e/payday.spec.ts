import { readFile } from "node:fs/promises"
import { expect, type Page, test } from "./support/test.ts"

const open = async (page: Page, day: string) => {
  await page.goto(`/?today=${day}`)
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles("src/sample/household.json")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
}

test("BU-82, BU-85: on payday Overview asks once where the extra goes, and Undo brings the question back", async ({ page }) => {
  await open(page, "2026-12-11")
  const card = page.getByRole("region", { name: "Payday check-in" }), banner = page.locator(".banner .message")
  await expect(card).toContainText("It isn't in your transactions yet.")
  await expect(card).toContainText("$360 is extra. Where should it go?")
  await card.getByRole("button", { name: "Move to High-Interest Savings" }).click()
  await expect(banner).toHaveText("Planned: $360 to High-Interest Savings today. Make the same transfer at your bank.")
  await expect(card).toHaveCount(0)
  await page.locator(".banner").getByRole("button", { name: "Undo" }).click()
  await expect(card).toBeVisible()
  await card.getByRole("button", { name: "Leave it in Everyday Chequing" }).click()
  await expect(banner).toHaveText("The $360 stays in Everyday Chequing.")
  await expect(card).toHaveCount(0)
  await expect(page.locator(".saving")).toHaveCount(0)
  // The day after, that payday is still the last one.
  await page.goto("/?today=2026-12-12")
  await expect(page.getByRole("heading", { level: 2, name: "Coming up" })).toBeVisible()
  await expect(card).toHaveCount(0)
  // Another household is asked for itself.
  const text = await readFile("src/sample/household.json", "utf8"), account = (JSON.parse(text) as { accounts: ReadonlyArray<{ id: string; name: string }> }).accounts.find((a) => a.name === "Everyday Chequing")!.id
  await page.getByRole("button", { name: "Household" }).click()
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("menuitem", { name: "Open another file…" }).click()])
  await chooser.setFiles({ name: "theirs.json", mimeType: "application/json", buffer: Buffer.from(text.replaceAll(account, "00000000-0000-4000-9000-000000000001")) })
  await expect(card).toBeVisible()
})

test("Where it went: a period against another, by category or by payee", async ({ page }) => {
  await open(page, "2026-12-07")
  await page.getByRole("button", { name: "Where it went", exact: true }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Where it went")
  const rows = page.locator(".went tbody tr"), before = await rows.allTextContents()
  expect(before.length).toBeGreaterThan(2)
  await page.getByText("Payee", { exact: true }).click()
  await expect.poll(() => rows.allTextContents()).not.toEqual(before)
})
