import { readFile } from "node:fs/promises"
import { expect, type Page, test } from "./support/test.ts"

const demo = "src/sample/household.json"

const openDemo = async (page: Page) => {
  await page.goto("/?today=2026-12-07")
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles(demo)
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
  await page.getByRole("button", { name: "Cash flow", exact: true }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Cash flow")
}
const account = (page: Page, name: string) => page.locator(".account", { hasText: name })
const setBalance = async (page: Page, amount: string) => {
  await page.getByRole("button", { name: "Update balance…" }).click()
  await page.getByRole("dialog").getByRole("textbox").fill(amount)
  await page.getByRole("button", { name: "Save", exact: true }).click()
}

test("a version 5 file opens with the balances the Mac app shows", async ({ page }) => {
  await openDemo(page)
  for (const [name, balance] of [
    ["Everyday Chequing", "$3,184.52"], ["High-Interest Savings", "$12,640.18"], ["Rewards Visa", "−$3,606.88"],
    ["Cashback Mastercard", "$0.00"], ["Wealthsimple Cash", "$2,542.49"]
  ] as const) await expect(account(page, name)).toContainText(balance)
})

test("the balance ahead is shown, and follows a change", async ({ page }) => {
  await openDemo(page)
  const stat = (label: string) => page.locator(".stats > div", { hasText: label }).locator(".figure")
  await expect(stat("Lowest")).toHaveText("$420")
  await expect(page.locator("tr.expected").filter({ hasText: "Rewards Visa payment" }).first()).toContainText("−$1,798.83")
  await setBalance(page, "1,184.52")
  await expect(stat("Lowest")).toHaveText("−$1,580")
})

test("a new balance is saved by itself, can be undone, and is there after a reload", async ({ page }) => {
  await openDemo(page)
  await setBalance(page, "3,000.00")
  await expect(account(page, "Everyday Chequing")).toContainText("$3,000.00")
  await page.getByRole("button", { name: "Undo" }).click()
  await expect(account(page, "Everyday Chequing")).toContainText("$3,184.52")
  await setBalance(page, "2,500.00")
  await expect(account(page, "Everyday Chequing")).toContainText("$2,500.00")
  await expect(page.locator(".saving")).toHaveCount(0)
  await page.reload()
  await expect(account(page, "Everyday Chequing")).toContainText("$2,500.00")
  await expect(page.getByRole("button", { name: "Undo" })).toHaveCount(0)
})

test("OD-07: what's owed on a card is typed without a minus sign", async ({ page }) => {
  await openDemo(page)
  await account(page, "Rewards Visa").click()
  await setBalance(page, "350")
  await expect(account(page, "Rewards Visa")).toContainText("−$350.00")
})

test("something that isn't an amount isn't saved", async ({ page }) => {
  await openDemo(page)
  await setBalance(page, "lots")
  await expect(page.getByText("Type an amount, such as 1,250.00.")).toBeVisible()
  await page.getByRole("dialog").getByRole("textbox").fill("1,000,000,000.01")
  await expect(page.getByText("a billion dollars at most")).toBeVisible()
})

test("a change in one tab shows in another, and neither writes over the other", async ({ context, page }) => {
  await openDemo(page)
  const other = await context.newPage()
  await other.goto("/?today=2026-12-07")
  await other.getByRole("button", { name: "Cash flow", exact: true }).click()
  await setBalance(other, "1,111.00")
  await expect(account(page, "Everyday Chequing")).toContainText("$1,111.00", { timeout: 15_000 })
  await expect(page.getByRole("status")).toContainText("This file was changed somewhere else")
})

test("a file that isn't a household is refused in plain words", async ({ page }) => {
  await page.goto("/")
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()
  ])
  await chooser.setFiles({ name: "x.json", mimeType: "application/json", buffer: Buffer.from(`{"version": 99}`) })
  await expect(page.getByRole("alert")).toContainText("made by a newer Financy (file version 99")
})

test("an exported copy opens again with the same balances", async ({ page }) => {
  await openDemo(page)
  await page.getByRole("button", { name: "Household" }).click()
  const [download] = await Promise.all([
    page.waitForEvent("download"), page.getByRole("menuitem", { name: "Export a copy…" }).click()
  ])
  expect(download.suggestedFilename()).toBe("Financy backup 2026-12-07.json")
  const text = await readFile(await download.path(), "utf8")
  expect(JSON.parse(text)).toMatchObject({ version: 6 })
  await page.getByLabel("Financy file").setInputFiles({ name: "copy.json", mimeType: "application/json", buffer: Buffer.from(text) })
  await expect(page.getByText("Opened another household")).toBeVisible()
  await expect(account(page, "Everyday Chequing")).toContainText("$3,184.52")

  // The one that was open before is kept, and can be had as a file.
  await page.getByRole("button", { name: "Household" }).click()
  await page.getByRole("menuitem", { name: "Kept copies…" }).click()
  const [kept] = await Promise.all([page.waitForEvent("download"), page.getByRole("button", { name: /^Download household \(/ }).click()])
  expect(kept.suggestedFilename()).toMatch(/^household \(before opening another .*\)\.json$/)
  expect(await readFile(await kept.path(), "utf8")).toBe(text)
})

test("a balance can't be dated ahead of today", async ({ page }) => {
  await openDemo(page)
  await page.getByRole("button", { name: "Update balance…" }).click()
  await page.getByRole("spinbutton", { name: /year/ }).fill("2027")
  await page.getByRole("button", { name: "Save", exact: true }).click()
  await expect(page.getByText("Pick today or an earlier day.")).toBeVisible()
})

test("the app asks nothing of the network", async ({ page }) => {
  const elsewhere: Array<string> = []
  page.on("request", (r) => { if (!/^(http:\/\/localhost:4173|blob:|data:)/.test(r.url())) elsewhere.push(r.url()) })
  const problems: Array<string> = []
  page.on("console", (m) => { if (m.type() === "error") problems.push(m.text()) })
  page.on("pageerror", (e) => problems.push(e.message))
  await page.goto("/?today=2026-12-07")
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await expect(page.getByRole("heading", { level: 1 })).toHaveText("Overview")
  expect(elsewhere).toEqual([])
  expect(problems).toEqual([])
})
