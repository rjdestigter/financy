import { expect, type FileChooser, type Page, test } from "./support/test.ts"

const file = (name: string, text: string) => ({ name, mimeType: "text/plain", buffer: Buffer.from(text) })
const pick = async (page: Page, open: () => Promise<void>, files: Parameters<FileChooser["setFiles"]>[0]) => {
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), open()])
  await chooser.setFiles(files)
}
const receipt = (store: string, date: string, total: number, lines: ReadonlyArray<object>, more: object = {}) =>
  file(`${store.toLowerCase().replaceAll(" ", "-")}.json`, JSON.stringify({ format: "finances-receipt", version: 1, store, date, total, lines, ...more }))
const statement = (...rows: ReadonlyArray<readonly [id: number, name: string, amount: string, day: string]>) => file("card.ofx", `OFXHEADER:100
DATA:OFXSGML

<OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CCACCTFROM><ACCTID>4500000000001177</CCACCTFROM><BANKTRANLIST>${
  rows.map(([id, name, amount, day]) => `<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>202612${day}<TRNAMT>-${amount}<FITID>T-${id}<NAME>${name}</STMTTRN>`).join("")}</BANKTRANLIST>
<LEDGERBAL><BALAMT>-900.00<DTASOF>20261205</LEDGERBAL></CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>`)
const bring = (page: Page, ...files: ReadonlyArray<ReturnType<typeof file>>) => pick(page, () => page.keyboard.press("Control+i"), [...files])
const start = async (page: Page) => {
  await page.goto("/?today=2026-12-07")
  await pick(page, () => page.getByRole("button", { name: "Open a Financy file…" }).click(), "src/sample/household.json")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
}
const banner = (page: Page) => page.locator(".banner .message")
const receipts = (page: Page) => page.getByRole("region", { name: "Receipts" })
const queued = (page: Page, name: string) => page.locator(".to-review").filter({ hasText: name })

const bakery = receipt("Hill Bakery", "2026-12-03", 14, [
  { text: "RYE LOAF", name: "Rye bread", amount: 8, category: "Groceries" }, { text: "SOAP BAR", name: "Soap", amount: 5.75 }
], { taxes: [{ name: "GST", amount: 0.25 }] })

test("a receipt waits, finds its payment in the statement, and is undone with it", async ({ page }) => {
  await start(page)
  await bring(page, bakery)
  await expect(banner(page)).toHaveText("hill-bakery.json: receipt from Hill Bakery, $14.00 on Dec 3, 2026. It's waiting for the statement with that purchase.")
  await page.locator(".screens button", { hasText: "Import" }).click()
  await expect(receipts(page)).toContainText("1 waiting for the statement with that purchase.")
  await bring(page, statement([1, "HILL BAKERY 04", "14.00", "04"], [2, "KIOSK", "4.50", "03"]))
  await page.getByRole("group", { name: "Card 4500000000001177" }).getByRole("button", { name: "Import" }).click()
  await expect(banner(page)).toContainText("1 needs a category, 1 receipt matched.")
  await expect(receipts(page)).toContainText("All matched to their transactions.")
  await expect(queued(page, "HILL BAKERY")).toHaveCount(0)
  await receipts(page).getByRole("button", { name: /^Open the transaction/ }).click()
  const sheet = page.getByRole("dialog")
  await expect(sheet.getByRole("textbox", { name: "Note" })).toHaveValue("Receipt from Hill Bakery")
  await expect(sheet).toContainText("The lines add up to the full $14.00.")
  await page.keyboard.press("Escape")
  await page.locator(".banner").getByRole("button", { name: "Undo" }).click()
  await expect(receipts(page)).toContainText("1 waiting")
})

test("a row is split with its receipt by S, and only while one fits", async ({ page }) => {
  await start(page)
  // Neither says whose it is, so it isn't settled by itself.
  await bring(page, bakery, statement([1, "SQ *STALL 9", "14.00", "04"], [2, "MARKET HALL", "14.00", "04"], [3, "KIOSK", "4.50", "03"]))
  await page.getByRole("group", { name: "Card 4500000000001177" }).getByRole("button", { name: "Import" }).click()
  await expect(page.locator(".to-review")).toHaveCount(3)
  await expect(page.getByRole("button", { name: /^Split with the receipt/ })).toHaveCount(2)
  await queued(page, "KIOSK").locator(".name").click()
  await expect(page.locator(".keys")).not.toContainText("split with receipt")
  await page.keyboard.press("s")
  await expect(page.locator(".to-review")).toHaveCount(3)
  await queued(page, "MARKET HALL").locator(".name").click()
  await expect(page.locator(".keys")).toContainText("split with receipt")
  await page.keyboard.press("s")
  await expect(banner(page)).toHaveText("Split MARKET HALL using its receipt: 2 items, all in Groceries.")
  await expect(page.locator(".to-review")).toHaveCount(2)
  await expect(page.locator(".to-review:focus")).toHaveCount(1)
  await expect(page.getByRole("button", { name: /^Split with the receipt/ })).toHaveCount(0)
  await page.keyboard.press("Control+z")
  await expect(page.locator(".to-review")).toHaveCount(3)
})

test("one paid in cash is recorded, and one that isn't wanted is removed", async ({ page }) => {
  await start(page)
  const cash = receipt("Garden Stall", "2026-12-05", 6, [{ text: "HONEY", name: "Honey", amount: 6, category: "Groceries" }], { payment: { method: "Cash" } })
  await bring(page, bakery, cash, receipt("Off By One", "2026-12-05", 6, [{ text: "A", amount: 5 }]))
  await expect(banner(page)).toContainText("off-by-one.json: Its lines and taxes add up to $5.00, not the total of $6.00.")
  await page.locator(".screens button", { hasText: "Import" }).click()
  await expect(receipts(page).getByRole("listitem").first()).toContainText("It was paid in cash, so no statement will have it.")
  await page.getByRole("button", { name: /^Record the Garden Stall receipt/ }).click()
  await page.getByRole("menuitem").first().click()
  await expect(banner(page)).toContainText("Recorded the Garden Stall receipt from")
  await expect(page.getByRole("heading", { name: "Receipts", exact: true })).toBeFocused()
  await page.getByRole("button", { name: /^Remove the Hill Bakery receipt/ }).click()
  await expect(banner(page)).toHaveText("Removed the Hill Bakery receipt.")
  await expect(receipts(page)).toContainText("All matched to their transactions.")
})

test("removing the only one hands the keyboard on, as all of Receipts goes", async ({ page }) => {
  await start(page)
  await bring(page, bakery)
  await page.locator(".screens button", { hasText: "Import" }).click()
  await page.getByRole("button", { name: /^Remove the Hill Bakery receipt/ }).click()
  await expect(page.getByRole("heading", { name: "Receipts", exact: true })).toHaveCount(0)
  await expect(page.getByRole("button", { name: "Choose files…" })).toBeFocused()
})
