import { expect, type Page, test } from "./support/test.ts"

const open = async (page: Page) => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles("src/sample/household.json")
  await page.locator(".account", { hasText: "Cashback Mastercard" }).click()
  await page.getByRole("button", { name: "1 year", exact: true }).last().click()
}
const banner = (page: Page) => page.locator(".banner")
const count = async (page: Page, category: string) => page.locator("tr.past", { hasText: "Starbucks" }).filter({ hasText: category }).count()

test("filing one offers the others of its payee, and the ones to come, and undoes them together", async ({ page }) => {
  await open(page)
  const all = await count(page, "Coffee")
  await page.getByRole("button", { name: "Starbucks", exact: true }).first().click()
  const sheet = page.getByRole("dialog", { name: "File transaction" })
  await sheet.getByRole("button", { name: /Category$/ }).click()
  // The likely ones come first, and none of them is picked.
  await expect(page.getByRole("group", { name: "Likely" }).getByRole("option")).toHaveCount(4)
  await expect(page.getByRole("group", { name: "Likely" }).getByRole("option").first()).toBeInViewport({ ratio: 1 })
  await expect(page.getByRole("option", { selected: true })).toHaveText("Food › Coffee")
  await page.keyboard.type("takeout")
  await page.getByRole("option", { name: "Food › Takeout" }).click()
  await sheet.getByRole("button", { name: "Save", exact: true }).click()
  await expect.poll(() => count(page, "Takeout")).toBe(1)
  await banner(page).getByRole("button", { name: /^Change the other \d+ from Starbucks too…$/ }).click()
  const others = page.getByRole("dialog", { name: "File Starbucks as Food › Takeout" })
  await expect(others).toContainText("in Food › Coffee now. Untick any that should stay there.")
  await others.locator("li label").first().click()
  await others.getByText("File new ones from Starbucks as Food › Takeout from now on").click()
  await others.getByRole("button", { name: /^Change \d+$/ }).click()
  await expect(banner(page)).toContainText(/Filed \d+ more from Starbucks as Takeout\. The ones to come go there too\./)
  await expect.poll(() => count(page, "Coffee")).toBe(1)
  expect(await count(page, "Takeout")).toBe(all - 1)
  // The one that was left out isn't asked about again.
  await expect(banner(page).getByRole("button", { name: /^Change the other/ })).toHaveCount(0)
  await banner(page).getByRole("button", { name: "Undo" }).click()
  await expect.poll(() => count(page, "Coffee")).toBe(all - 1)
  expect(await count(page, "Takeout")).toBe(1)
})
