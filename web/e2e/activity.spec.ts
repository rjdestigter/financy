import { expect, type Page, test } from "./support/test.ts"

const screen = (page: Page, name: string) => page.locator(".screens").getByRole("button", { name, exact: true }).click()
const lines = (page: Page) => page.locator(".happened > li")
const start = async (page: Page) => {
  await page.goto("/?today=2026-12-07")
  await page.getByRole("button", { name: "Try a sample household" }).click()
}
const setBalance = async (page: Page, amount: string) => {
  await screen(page, "Cash flow")
  await page.getByRole("button", { name: "Update balance…" }).click()
  await page.getByRole("dialog").getByRole("textbox").fill(amount)
  await page.getByRole("button", { name: "Save", exact: true }).click()
}

test("a change, its Undo and an import are listed with what was there before, and are still there after a reload", async ({ page }) => {
  await start(page)
  await setBalance(page, "2,000.00")
  await page.locator(".banner").getByRole("button", { name: "Undo" }).click()
  await screen(page, "Import")
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Choose files…" }).click()])
  await chooser.setFiles({ name: "dec.csv", mimeType: "text/csv", buffer: Buffer.from("Date,Description,Amount,Balance\n2026-12-05,CORNER GROCER,-45.10,139.42\n2026-12-06,HARDWARE BARN,-64.10,75.32\n") })
  await expect(page.locator(".banner")).toContainText("dec.csv")
  await screen(page, "Activity")
  await expect(lines(page).locator(".who")).toHaveText(["Import", "You", "You", "You"])
  await expect(lines(page).nth(1)).toContainText("Undid: Everyday Chequing's balance is $2,000.00")
  await expect(lines(page).nth(2)).toContainText("Balance: from $3,184.52 on Dec 7, 2026 → to $2,000.00 on Dec 7, 2026")
  await page.reload()
  await screen(page, "Activity")
  await expect(lines(page)).toHaveCount(4)
  await lines(page).first().getByRole("button").click()
  await expect(lines(page).first().locator(".opened li").filter({ hasText: "HARDWARE BARN" })).toContainText("Dec 6, 2026, −$64.10, New account, Not filed")

  await page.getByRole("radio", { name: "Sync and imports" }).click()
  await expect(lines(page)).toHaveCount(1)
  await page.getByRole("radio", { name: "Everything" }).click()
  await page.getByRole("searchbox", { name: "Search activity" }).fill("chequing 3,184")
  await expect(lines(page)).toHaveCount(2)
  await page.getByRole("searchbox", { name: "Search activity" }).fill("nobody")
  await expect(page.getByText("Nothing here matches that.")).toBeVisible()
})

test("clearing asks first, empties the list for good, and leaves the household", async ({ page }) => {
  await start(page)
  await setBalance(page, "2,000.00")
  await screen(page, "Activity")
  await page.getByRole("button", { name: "Clear activity…" }).click()
  await page.getByRole("alertdialog").getByRole("button", { name: "Cancel" }).click()
  await expect(lines(page)).toHaveCount(2)
  await page.getByRole("button", { name: "Clear activity…" }).click()
  await page.getByRole("alertdialog").getByRole("button", { name: "Clear activity" }).click()
  await expect(page.getByText("Nothing yet.")).toBeVisible()
  await page.reload()
  await screen(page, "Activity")
  await expect(page.getByText("Nothing yet.")).toBeVisible()
  await expect(page.locator(".account", { hasText: "Everyday Chequing" })).toContainText("$2,000.00")
})
