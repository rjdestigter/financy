import { expect, type Page, test } from "@playwright/test"

const open = async (page: Page) => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
}
const pick = async (page: Page, label: string, name: string) => {
  await page.getByRole("dialog").getByRole("button", { name: label }).click()
  await page.getByRole("option", { name, exact: true }).click()
}

test("UA-79: a payment is split into lines, never into more than it is", async ({ page }) => {
  await open(page)
  await page.keyboard.press("Control+n")
  const sheet = page.getByRole("dialog", { name: "Record a transaction" }), says = sheet.getByRole("status"), record = sheet.getByRole("button", { name: "Record" })
  const line = (n: number) => sheet.getByRole("group", { name: `Line ${n}`, exact: true })
  await sheet.getByLabel("Amount", { exact: true }).fill("80")
  await sheet.getByLabel("Description", { exact: true }).fill("Superstore")
  await pick(page, "Category", "Home")
  await sheet.getByRole("button", { name: "Split into lines" }).click()
  await expect(line(1).getByLabel("Description")).toBeFocused()
  await page.keyboard.type("Milk")
  await line(1).getByLabel("Amount").fill("55")
  await line(1).getByLabel("Quantity").fill("lots")
  await record.click()
  await expect(line(1)).toContainText("Type a number.")
  await line(1).getByLabel("Quantity").fill("2")
  await line(1).getByLabel("Unit").fill("carton")
  await expect(says).toHaveText("The lines add up to $55.00 of $80.00. The other $25.00 is filed under Home.")
  await line(2).getByLabel("Amount").fill("35")
  await expect(says).toHaveText("The lines add up to $90.00, $10.00 more than the $80.00 total.")
  await expect(record).toBeDisabled()
  await line(2).getByRole("button", { name: "Remove line 2" }).click()
  await expect(sheet.getByRole("button", { name: "Add a line" })).toBeFocused()
  await sheet.getByRole("button", { name: "Add the rest as a line" }).click()
  await expect(line(2).getByLabel("Amount")).toHaveValue("25.00")
  await expect(line(2).getByLabel("Description")).toBeFocused()
  await page.keyboard.type("Lamp")
  await expect(says).toHaveText("The lines add up to the full $80.00. Lines set to As above are filed under Home.")
  await record.click()
  await expect(sheet).toHaveCount(0)
  // Found by its line, and opened with what it's split into.
  await page.keyboard.press("Control+f")
  await page.getByRole("combobox").fill("lamp")
  await page.keyboard.press("Enter")
  const opened = page.getByRole("dialog", { name: "Edit transaction" })
  await expect(opened.getByLabel("Quantity of line 1")).toHaveValue("2")
  await expect(opened.getByLabel("Amount of line 2")).toHaveValue("25.00")
})

test("UA-07: nothing of the lines is cut off on a phone", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 700 })
  await open(page)
  await page.keyboard.press("Control+n")
  const sheet = page.getByRole("dialog", { name: "Record a transaction" })
  await sheet.getByRole("button", { name: "Split into lines" }).click()
  expect(await page.locator(".sheet").evaluate((e) => [e.scrollWidth <= e.clientWidth, e.getBoundingClientRect().height <= innerHeight])).toEqual([true, true])
  await sheet.getByRole("button", { name: "Record" }).click()
  await expect(sheet).toContainText("Type an amount")
})
