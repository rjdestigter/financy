import { expect, type Page, test } from "./support/test.ts"

const open = async (page: Page) => {
  await page.goto("/?today=2026-12-09")
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles("src/sample/household.json")
  await page.getByRole("button", { name: "Bills", exact: true }).first().click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Bills")
}
const banner = (page: Page) => page.getByRole("status").filter({ has: page.getByRole("button", { name: "Dismiss" }) })
const table = (page: Page) => page.locator(".bill-table")
const estimate = (page: Page) => page.getByRole("region", { name: "How the estimate works" })

test("what a utility's bills are made of, and each one's lines", async ({ page }) => {
  await open(page)
  await expect(page.locator(".bills .stats")).toContainText("Next, estimated$296.79Due Dec 20, 2026")
  await expect(page.getByRole("list", { name: "Price changes" }).getByRole("listitem")).toHaveCount(2)
  await expect(page.getByRole("img", { name: "Nov 8, 2026 bill, Use, $118.88" })).toBeVisible()
  await expect(page.getByRole("img", { name: "Nov 8, 2026 bill, 600 kWh" })).toBeVisible()
  await expect(table(page).locator("tbody")).toHaveCount(23)
  await table(page).getByRole("button", { name: "Nov 8, 2026" }).click()
  await expect(table(page)).toContainText("Electricity energy599.8 kWh @ 15.4¢$92.37")
  await page.getByRole("radio", { name: "Telus" }).click()
  await expect(page.locator(".page-header")).toContainText("Telus")
  await expect(page.getByRole("heading", { name: "How much you used" })).toHaveCount(0)
})

test("UB-05: a bill that's typed in is what its payment comes to, and undo takes it back", async ({ page }) => {
  await open(page)
  await page.getByRole("button", { name: "Add a bill…" }).click()
  const sheet = page.getByRole("dialog", { name: "Add an Enmax bill" })
  await sheet.getByLabel("Electricity used (kWh)").fill("800")
  await expect(sheet.getByLabel("Quantity of line 1")).toHaveValue("800")
  await expect(sheet.getByLabel("Quantity of line 5")).toHaveValue("14.5")
  await sheet.getByLabel("Amount of line 1").fill("128")
  await expect(sheet).toContainText("Total $312.88")
  await sheet.getByRole("button", { name: "Add bill" }).click()
  await expect(banner(page)).toContainText("Added the Dec 9, 2026 bill: $312.88.")
  await expect(page.locator(".bills .stats")).toContainText("Next, from the bill$312.88")
  await expect(page.getByRole("list", { name: "Price changes" })).toContainText("Electricity energy: 15.4¢/kWh → 16¢/kWh")
  await banner(page).getByRole("button", { name: "Undo" }).click()
  await expect(table(page).locator("tbody")).toHaveCount(23)
})

test("a bill is changed and deleted, and one with no lines can't be added", async ({ page }) => {
  await open(page)
  await table(page).getByRole("button", { name: "Nov 8, 2026" }).click()
  await page.getByRole("button", { name: "Edit the Nov 8, 2026 bill" }).click()
  const sheet = page.getByRole("dialog")
  await sheet.getByLabel("Note").fill("Read by hand")
  await sheet.getByRole("button", { name: "Save" }).click()
  await expect(table(page)).toContainText("Read by hand")
  await page.getByRole("button", { name: "Delete the Nov 8, 2026 bill" }).click()
  await expect(banner(page)).toContainText("Deleted the Nov 8, 2026 bill.")
  await expect(table(page).locator("tbody")).toHaveCount(22)
  await expect(table(page).locator("tbody button").first()).toBeFocused()
  await page.getByRole("button", { name: "Add a bill…" }).click()
  // Half a date isn't taken for none.
  await sheet.getByRole("group", { name: "Covers from" }).getByRole("spinbutton").first().focus()
  await page.keyboard.press("Backspace")
  await page.keyboard.press("Backspace")
  await sheet.getByRole("button", { name: "Add bill" }).click()
  await expect(sheet).toContainText("Fill in the whole date, or none of it.")
  for (let i = 0; i < 9; i++) await sheet.getByRole("button", { name: "Remove line 1", exact: true }).click()
  await expect(sheet.getByRole("button", { name: "Add bill" })).toBeDisabled()
})

test("UB-08: a price that's typed stops following the bills, and the switch starts it again", async ({ page }) => {
  await open(page)
  await estimate(page).getByRole("button", { name: /^Electricity energy/ }).click()
  const follows = estimate(page).getByRole("switch", { name: "Work out rates and use from the bills" })
  await expect(follows).toBeChecked()
  await estimate(page).getByLabel("¢ per kWh").fill("16.2")
  await page.keyboard.press("Enter")
  await expect(follows).not.toBeChecked()
  await expect(estimate(page).getByRole("button", { name: /^Electricity energy/ })).toContainText("16.2¢/kWh")
  await follows.focus()
  await page.keyboard.press("Space")
  await expect(estimate(page).getByLabel("¢ per kWh")).toHaveValue("15.4001")
})

test("a breakdown is set up, added to and removed", async ({ page }) => {
  await open(page)
  await page.getByRole("button", { name: "Set up another bill" }).click()
  const first = page.getByRole("menuitem").first(), name = (await first.textContent())!
  await first.click()
  await expect(page.locator(".page-header")).toContainText(name)
  await expect(page.locator(".bills")).toContainText("None added yet")
  await estimate(page).getByRole("button", { name: "Add a line" }).click()
  await expect(estimate(page).getByLabel("Name")).toHaveValue("New charge")
  await estimate(page).getByRole("button", { name: "Add a meter" }).click()
  await expect(estimate(page).getByRole("group", { name: "Typical use, Meter" })).toBeVisible()
  await estimate(page).getByRole("button", { name: "Remove breakdown" }).click()
  await expect(banner(page)).toContainText(`Removed the breakdown for ${name}; its bills are kept.`)
  await expect(page.getByRole("radio", { name })).toHaveCount(0)
})

test("UB-04, IM-100: names under the bars never touch, and nothing runs past the edge", async ({ page }) => {
  await open(page)
  for (const width of [1360, 1080, 420]) {
    await page.setViewportSize({ width, height: 900 })
    await expect.poll(() => page.evaluate(() => { const m = document.querySelector("main")!; return m.scrollWidth - m.clientWidth })).toBe(0)
    const touching = await page.evaluate(() => [...document.querySelectorAll(".bills svg[role=group]")].flatMap((svg) => {
      const boxes = [...svg.querySelectorAll("text[aria-hidden]")].map((t) => t.getBoundingClientRect())
      return boxes.slice(1).filter((b, i) => b.left < boxes[i]!.right)
    }).length)
    expect(touching).toBe(0)
  }
})
