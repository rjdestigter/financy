import { expect, type FileChooser, type Page, test } from "./support/test.ts"

const row = (id: number, name: string, amount: string, day: number) =>
  `<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>202612${String(day).padStart(2, "0")}<TRNAMT>-${amount}<FITID>T-${id}<NAME>${name}</STMTTRN>`
const statement = (rows: ReadonlyArray<string>) => `OFXHEADER:100
DATA:OFXSGML

<OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CCACCTFROM><ACCTID>4500000000001177</CCACCTFROM><BANKTRANLIST>${rows.join("")}</BANKTRANLIST>
<LEDGERBAL><BALAMT>-900.00<DTASOF>20261205</LEDGERBAL></CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>`

const pick = async (page: Page, open: () => Promise<void>, file: Parameters<FileChooser["setFiles"]>[0]) => {
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), open()])
  await chooser.setFiles(file)
}
/** The sample household, with a card's statement brought in. */
const bring = async (page: Page, ...rows: ReadonlyArray<string>) => {
  await page.goto("/?today=2026-12-07")
  await pick(page, () => page.getByRole("button", { name: "Open a Financy file…" }).click(), "src/sample/household.json")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
  await pick(page, () => page.keyboard.press("Control+i"), { name: "card.ofx", mimeType: "text/plain", buffer: Buffer.from(statement(rows)) })
  await page.getByRole("group", { name: "Card 4500000000001177" }).getByRole("button", { name: "Import" }).click()
}
const waiting = (page: Page) => page.locator(".to-review")
const named = (page: Page, name: string) => waiting(page).filter({ hasText: name })
const banner = (page: Page) => page.locator(".banner .message")
const three = [row(1, "BOOK NOOK", "31.00", 4), row(2, "KIOSK", "4.50", 3), row(3, "PRAIRIE RIDGE DEPOT", "20.00", 2)]

test("the list is cleared from the keyboard, and undone from it after the last", async ({ page }) => {
  await bring(page, ...three)
  await page.locator(".screens button", { hasText: "Overview" }).click()
  await expect(page.getByRole("heading", { name: "3 to review" })).toBeVisible()
  await page.getByRole("button", { name: "Review", exact: true }).click()
  await expect(named(page, "BOOK NOOK")).toBeFocused()
  const rules = page.getByText(/You have \d+ rules/), before = await rules.textContent()
  await page.keyboard.press("c")
  await expect(page.getByRole("combobox", { name: "File it as" })).toBeFocused()
  await page.keyboard.type("groc")
  await page.keyboard.press("Enter")
  await expect(banner(page)).toHaveText("Filed BOOK NOOK as Groceries. BOOK NOOK will go there on its own from now on.")
  await expect(named(page, "KIOSK")).toBeFocused()
  // Undone, the rule goes too.
  await expect(rules).not.toHaveText(before!)
  await page.keyboard.press("Control+z")
  await expect(waiting(page)).toHaveCount(3)
  await expect(rules).toHaveText(before!)
  await page.keyboard.press("ArrowUp")
  await page.keyboard.press("r")
  await expect(named(page, "KIOSK")).toBeFocused()
  await page.keyboard.press("Enter")
  await page.keyboard.press("Escape")
  await expect(named(page, "KIOSK")).toBeFocused()
  await page.keyboard.press("Shift+ArrowDown")
  await expect(page.locator(".to-review[data-selected]")).toHaveCount(2)
  await page.keyboard.press("r")
  await expect(page.getByText("All caught up. What your next import brings in shows up here.")).toBeVisible()
  await expect(page.getByRole("group", { name: "To review" })).toBeFocused()
  await page.keyboard.press("Control+z")
  await expect(waiting(page)).toHaveCount(2)
  await expect(named(page, "KIOSK")).toBeFocused()
  await page.keyboard.press("ArrowDown")
  await expect(named(page, "PRAIRIE RIDGE")).toBeFocused()
  await expect(page.locator(".keys")).toContainText("looks right")
  await page.keyboard.press("r")
  await expect(banner(page)).toHaveText("Kept PRAIRIE RIDGE DEPOT as your rules filed it.")
  await expect(named(page, "KIOSK")).toBeFocused()
})

test("rows are filed with the mouse, one or all alike, and the ones rules filed are kept in one go", async ({ page }) => {
  await bring(page, ...three, row(4, "BOOK NOOK 2", "9.00", 1))
  await named(page, "KIOSK").getByRole("button", { name: /^File as/ }).click()
  await page.getByRole("menuitem", { name: "Transfer between my accounts" }).click()
  await expect(banner(page)).toHaveText("Filed KIOSK as a transfer between your accounts.")
  await named(page, "BOOK NOOK").first().getByRole("button", { name: /^File all like this/ }).click()
  await page.getByRole("menuitem", { name: "Food › Groceries" }).click()
  await expect(banner(page)).toContainText("Filed 2 transactions containing “book nook”.")
  await expect(named(page, "PRAIRIE RIDGE")).toBeFocused()
  await page.getByRole("button", { name: "Looks right", exact: true }).click()
  await expect(waiting(page)).toHaveCount(0)
  await page.getByRole("button", { name: "Show rules" }).click()
  await expect(page.getByRole("group", { name: "Rule 1", exact: true }).getByLabel("When the description")).toHaveValue("book nook")
})

test("a new name is offered as a rule, and one left unticked keeps its own", async ({ page }) => {
  await bring(page, row(1, "SQ CORNER", "31.00", 4), row(2, "SQ CORNER", "4.50", 3), row(3, "SQ CORNER", "20.00", 2))
  await page.locator(".account", { hasText: "Credit card" }).click()
  await page.getByRole("button", { name: "SQ CORNER", exact: true }).first().click()
  await page.getByLabel("Description").fill("Corner Café")
  await page.getByRole("button", { name: "Save" }).click()
  await expect(banner(page)).toHaveText("Renamed it Corner Café. To use this name every time, see Suggested rules on Import.")
  await page.locator(".screens button", { hasText: "Import" }).click()
  const card = page.getByRole("group", { name: "Call “SQ CORNER” Corner Café" })
  await expect(card).toContainText("2 more transactions have these words.")
  await card.locator("label.checkbox").last().click()
  await card.getByRole("button", { name: "Make this rule" }).click()
  await expect(card).toHaveCount(0)
  await expect(page.getByRole("button", { name: "Show rules" })).toBeFocused()
  await expect(named(page, "Corner Café")).toHaveCount(2)
  await expect(named(page, "SQ CORNER")).toHaveCount(1)
  await page.getByRole("button", { name: "Undo" }).click()
  await expect(card).toBeVisible()
})

test("rules are typed, changed and removed, and learning can be turned off", async ({ page }) => {
  await bring(page, ...three)
  await page.getByText("Make a rule when I pick a category for a payee").click()
  await page.getByRole("button", { name: "Show rules" }).click()
  const rules = page.locator(".rules > li"), before = await rules.count()
  await page.getByRole("button", { name: "Add a rule" }).click()
  const last = rules.last(), words = last.getByLabel("When the description")
  await words.fill("ki")
  await words.press("Enter")
  await expect(last).toContainText("“ki” would fit payees you didn't mean. Use 3 letters or more.")
  await words.fill("kiosk, stall")
  await words.press("Enter")
  await last.getByRole("button", { name: /File it as/ }).click()
  await page.getByRole("option", { name: "Food › Coffee" }).click()
  await page.getByRole("button", { name: "Re-apply to uncategorized" }).click()
  await expect(banner(page)).toHaveText("Filed 1 transaction by your rules.")
  await last.getByRole("button", { name: /^Remove rule/ }).click()
  await expect(rules).toHaveCount(before)
  await expect(page.getByRole("button", { name: "Add a rule" })).toBeFocused()
  await named(page, "BOOK NOOK").getByRole("button", { name: /^File as/ }).click()
  await page.getByRole("menuitem", { name: "Food › Groceries" }).click()
  await expect(banner(page)).toHaveText("Filed BOOK NOOK as Groceries.")
  await expect(rules).toHaveCount(before)
})

test("filing by mouse finds a category by any part of its name", async ({ page }) => {
  await bring(page, ...three)
  await named(page, "KIOSK").getByRole("button", { name: /^File as/ }).click()
  await page.keyboard.type("groczzz")
  await expect(page.getByText("Nothing has that in its name.")).toBeVisible()
  for (const _ of "zzz") await page.keyboard.press("Backspace")
  await expect(page.getByRole("menuitem")).toHaveText(["Food › Groceries"])
  await page.keyboard.press("ArrowDown")
  await page.keyboard.press("Enter")
  await expect(banner(page)).toContainText("Filed KIOSK as Groceries.")
})
