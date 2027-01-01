import { expect, type Page, test } from "./support/test.ts"
import { cardOfx, qfx } from "../tests/support/statements.ts"

const open = async (page: Page) => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles("src/sample/household.json")
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
}
const file = (name: string, text: string) => ({ name, mimeType: "text/plain", buffer: Buffer.from(text) })
const banner = (page: Page) => page.locator(".banner")
const imports = (page: Page) => page.locator(".imports").getByRole("listitem")
/** With the keys, from any screen. */
const choose = async (page: Page, ...files: ReadonlyArray<ReturnType<typeof file>>) => {
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.keyboard.press("Control+i")])
  await chooser.setFiles([...files])
}
const drop = (page: Page, name: string, text: string, type: "dragover" | "drop") => page.evaluate(([name, text, type]) => {
  const dataTransfer = new DataTransfer()
  dataTransfer.items.add(new File([text], name))
  document.querySelector(".sidebar")!.dispatchEvent(new DragEvent(type, { bubbles: true, cancelable: true, dataTransfer }))
}, [name, text, type] as const)

test("a statement for an account that isn't here waits until someone says whose it is, and is undone in one go", async ({ page }) => {
  await open(page)
  await choose(page, file("newbank.ofx", cardOfx.replaceAll("4500000000005560", "4500000000001177")))
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Import")
  await expect(banner(page)).toContainText("newbank.ofx (OFX): 0 added. No account for: Card 4500000000001177.")
  await expect(imports(page).first()).toContainText("No account matched")
  const card = page.getByRole("group", { name: "Card 4500000000001177" })
  await expect(card).toContainText("3 transactions, Nov 20, 2026 – Dec 5, 2026, with a balance of −$1,286.44 on Dec 5, 2026. From newbank.ofx.")
  await card.getByLabel("Name").fill("")
  await expect(card.getByRole("button", { name: "Import" })).toBeDisabled()
  await card.getByLabel("Name").fill("Travel card")
  await card.getByRole("button", { name: "Import" }).click()
  await expect(card).toHaveCount(0)
  await expect(page.getByRole("button", { name: "Choose files…" })).toBeFocused()
  await expect(banner(page)).toContainText("newbank.ofx (OFX): 3 added to Travel card")
  await expect(page.locator(".account", { hasText: "Travel card" })).toContainText("−$1,286.44")
  await expect(imports(page).first()).toContainText("3 new · 0 already here · 0 matched")
  await choose(page, file("newbank.ofx", cardOfx.replaceAll("4500000000005560", "4500000000001177")))
  await expect(banner(page)).toContainText("0 added, 3 already here")
  await banner(page).getByRole("button", { name: "Undo" }).click()
  await expect(banner(page)).toContainText("Undid: ")
  await expect(banner(page).getByRole("button", { name: "Undo another" })).toBeVisible()
})

test("a file dropped anywhere comes in, and one that doesn't say which way its amounts go asks", async ({ page }) => {
  await open(page)
  await drop(page, "a.csv", "", "dragover")
  await expect(page.getByText("Drop to import")).toBeVisible()
  await drop(page, "notes.txt", "Hello", "drop")
  await expect(page.getByText("Drop to import")).toHaveCount(0)
  await expect(banner(page)).toContainText("notes.txt: This file isn't a format the app knows yet.")
  await expect(banner(page).getByRole("button", { name: "Undo" })).toHaveCount(0)
  await choose(page, file("one.csv", "Date,Description,Amount\n2026-12-03,COFFEE,4.50\n2026-12-04,SHOES,80.00\n"), file("two.csv", "Date,Description,Amount\n2026-12-03,TEA,4.50\n2026-12-04,SOCKS,8.00\n"))
  const asks = page.getByRole("alertdialog", { name: "Are the positive amounts money in?" })
  await expect(asks).toContainText("one.csv doesn't say")
  await asks.getByRole("button", { name: "Cancel" }).click()
  await expect(asks).toContainText("two.csv doesn't say")
  await asks.getByRole("button", { name: "No, money out" }).click()
  await expect(asks).toHaveCount(0)
  await expect(banner(page)).toContainText("two.csv (CSV): 2 added")
  await page.getByRole("button", { name: "Import", exact: true }).click()
  await expect(imports(page).nth(0)).toContainText("two.csv")
  await expect(imports(page).nth(1)).toContainText("notes.txt")
})

test("UB-69: a file with a day that doesn't exist changes nothing, and says which row", async ({ page }) => {
  await open(page)
  await page.getByRole("button", { name: "Import", exact: true }).click()
  await choose(page, file("chequing.qfx", qfx.replace("<DTPOSTED>20261201120000", "<DTPOSTED>20261131120000")))
  await expect(imports(page).first()).toContainText("isn't a real date, so nothing was imported from this file.")
  await expect(imports(page).first()).toHaveClass("problematic")
})
