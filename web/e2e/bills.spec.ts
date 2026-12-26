import { expect, type Page, test } from "./support/test.ts"

const bill = (date: string, lines: ReadonlyArray<readonly [name: string, amount: number]>, more: object = {}) => ({
  name: "telus.json", mimeType: "application/json",
  buffer: Buffer.from(JSON.stringify({ format: "finances-bill", version: 1, biller: "Telus", date, lines: lines.map(([name, amount]) => ({ name, amount })), total: Math.round(lines.reduce((sum, l) => sum + l[1], 0) * 100) / 100, ...more }))
})
const pick = async (page: Page, open: () => Promise<void>, files: string | ReturnType<typeof bill>) => {
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), open()])
  await chooser.setFiles(files)
}
const bring = (page: Page, file: ReturnType<typeof bill>) => pick(page, () => page.keyboard.press("Control+i"), file)
const banner = (page: Page) => page.locator(".banner .message")

test("a bill file becomes what its payment comes to, is replaced by a corrected one, and is undone", async ({ page }) => {
  await page.goto("/?today=2026-12-07")
  await pick(page, () => page.getByRole("button", { name: "Open a Financy file…" }).click(), "src/sample/household.json")
  await page.locator(".screens button", { hasText: "Scheduled" }).click()
  await page.getByRole("option", { name: /^Telus/ }).click()
  const details = page.locator(".scheduled-one")
  await expect(details).toContainText("Worked out from its bills")
  await expect(details).not.toContainText("$211.11")

  await bring(page, bill("2026-11-26", [["Internet 1 Gbps", 100], ["Mobile, 2 lines", 101.06], ["GST", 10.05]], { total: 200 }))
  await expect(banner(page)).toHaveText("telus.json: Its lines add up to $211.11, not the total of $200.00.")
  await bring(page, bill("2026-11-26", [["Internet 1 Gbps", 100], ["Mobile, 2 lines", 101.06], ["GST", 10.05]]))
  await expect(banner(page)).toHaveText("telus.json: Telus bill of $211.11 dated Nov 26, 2026.")
  await expect(details).toContainText("$211.11")
  await bring(page, bill("2026-11-26", [["Internet 1 Gbps", 100], ["Mobile, 2 lines", 111.06], ["GST", 10.55]]))
  await expect(banner(page)).toContainText("replacing the copy with that date.")
  await expect(details).toContainText("$221.61")
  await page.locator(".banner").getByRole("button", { name: "Undo" }).click()
  await expect(details).toContainText("$211.11")
  await expect(details).not.toContainText("$221.61")
})
