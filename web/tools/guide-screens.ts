import { mkdtemp, rm } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { _electron, type Locator, type Page } from "@playwright/test"
import { Days } from "../src/shared-kernel/index.ts"

/*
 * Takes the guide's pictures (site/src/assets/screens) from the desktop app: `npm run guide-screens`, after `npm run build:desktop`. On Linux without
 * a screen, put `xvfb-run -a -s "-screen 0 2800x1800x24"` before it. Every household in them is made up.
 */

const into = join(import.meta.dirname, "../../site/src/assets/screens"), size = { width: 1280, height: 720 }, today = "2026-12-07"

const withApp = async (work: (page: Page, take: (name: string) => Promise<void>) => Promise<void>, on = today): Promise<void> => {
  const folder = await mkdtemp(join(tmpdir(), "fin-"))
  const app = await _electron.launch({
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "--force-device-scale-factor=2", "--lang=en-CA", "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: on }
  })
  try {
    const page = await app.firstWindow()
    // Activity says when things were done, which FINANCY_TODAY doesn't change.
    await page.clock.setFixedTime(new Date(`${on}T10:24:00`))
    await page.emulateMedia({ reducedMotion: "reduce", colorScheme: "light" })
    await app.evaluate(({ BrowserWindow }, { height, width }) => {
      const window = BrowserWindow.getAllWindows()[0]!
      window.setMenuBarVisibility(false)
      window.setContentSize(width, height)
    }, size)
    await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0]!.webContents.insertCSS("* { scrollbar-width: none !important }"))
    await page.waitForFunction(({ height, width }) => innerWidth === width && innerHeight === height, size)
    await work(page, async (name) => {
      await page.mouse.move(0, 0)
      await page.evaluate(() => (document.activeElement instanceof HTMLElement ? document.activeElement.blur() : undefined))
      // What fades or slides in has done so by then.
      await page.waitForTimeout(600)
      await page.screenshot({ path: join(into, `${name}.jpg`), type: "jpeg", quality: 82 })
      console.log(name)
    })
  } finally {
    // It would ask about what isn't saved yet.
    app.process().kill()
    await rm(folder, { recursive: true, force: true, maxRetries: 5 })
  }
}

// ── Downloads from a made-up bank ────────────────────────────────────────────────────────────

const day = (iso: string): Days.Day => Days.fromIso(iso)!, last = day("2026-12-05")
type Row = readonly [on: Days.Day, amount: number, name: string]
/** On a day of each month from June. */
const monthly = (on: number, amount: number, name: string): ReadonlyArray<Row> =>
  [6, 7, 8, 9, 10, 11, 12].map((m): Row => [day(`2026-${String(m).padStart(2, "0")}-${String(on).padStart(2, "0")}`), amount, name]).filter(([d]) => d <= last)
const purchases = (names: ReadonlyArray<string>): ReadonlyArray<Row> =>
  Array.from({ length: 70 }, (_, i): Row => [Days.addDays(day("2026-06-02"), (i * i * 5 + i * 3) % 185), -(8 + (i * 37) % 71 + 0.25 * (i % 4)), names[(i * 7) % names.length]!])

const ofx = (kind: "CHECKING" | "SAVINGS" | "card", number: string, balance: string, rows: ReadonlyArray<Row>): string => {
  const isCard = kind === "card", stamp = (d: Days.Day) => Days.toIso(d).replaceAll("-", "")
  const [set, one] = isCard ? ["CREDITCARDMSGSRSV1", "CCSTMT"] : ["BANKMSGSRSV1", "STMT"]
  return `OFXHEADER:100
DATA:OFXSGML

<OFX><${set}><${one}TRNRS><${one}RS><CURDEF>CAD
${isCard ? `<CCACCTFROM><ACCTID>${number}</CCACCTFROM>` : `<BANKACCTFROM><BANKID>000100000<ACCTID>${number}<ACCTTYPE>${kind}</BANKACCTFROM>`}
<BANKTRANLIST>
${rows.toSorted(([a], [b]) => a - b).map(([on, amount, name], i) => `<STMTTRN><TRNTYPE>${amount < 0 ? "DEBIT" : "CREDIT"}<DTPOSTED>${stamp(on)}<TRNAMT>${amount.toFixed(2)}<FITID>${number.slice(-4)}${i}<NAME>${name}</STMTTRN>`).join("\n")}
</BANKTRANLIST>
<LEDGERBAL><BALAMT>${balance}<DTASOF>${stamp(last)}</LEDGERBAL>
</${one}RS></${one}TRNRS></${set}></OFX>`
}
const pays = Array.from({ length: 14 }, (_, i): Row => [Days.addDays(day("2026-06-05"), i * 14), 2_480.12, "PAYROLL NORTHWIND LOGISTICS"])
const downloads = [
  ["chequing.qfx", ofx("CHECKING", "000-7781234", "3184.52", [
    ...pays, ...monthly(1, -1_650, "RENT MAPLE COURT"), ...monthly(15, -92, "PRAIRIE MOBILE"), ...monthly(12, -96.1, "CITY HYDRO"),
    ...monthly(2, -300, "TFR-TO SAVINGS 9001"), ...monthly(20, -640, "VISA PAYMENT 5560")
  ])],
  ["visa.qfx", ofx("card", "4500000000005560", "-742.18", [
    ...purchases(["CORNER GROCER", "FAMILY MARKET", "NOODLE HOUSE", "CITY TRANSIT", "CORNER GROCER", "BOOK NOOK"]), ...monthly(4, -16.99, "STREAMBOX"), ...monthly(9, -42, "IRON GYM"),
    ...monthly(20, 640, "PAYMENT - THANK YOU")
  ])],
  ["savings.qfx", ofx("SAVINGS", "000-4419001", "8404.10", [...monthly(2, 300, "TFR-FROM CHEQUING 1234"), ...monthly(28, 14.2, "INTEREST")])]
].map(([name, text]) => ({ name: name!, mimeType: "text/plain", buffer: Buffer.from(text!) }))

// ── The pictures ─────────────────────────────────────────────────────────────────────────────

const press = (page: Page, name: string): Promise<void> => page.getByRole("button", { name, exact: true }).first().click()
/** Puts something a little below the top of the window. */
const toTop = (what: Locator): Promise<void> => what.evaluate((e) => {
  e.scrollIntoView({ block: "start" })
  e.closest("main")?.scrollBy(0, -24)
})

await withApp(async (page, take) => {
  await page.getByText("Try a sample household").waitFor()
  await take("welcome")
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: /Drop your bank downloads here/ }).click()])
  await chooser.setFiles(downloads)
  await page.getByRole("list", { name: "Accounts" }).waitFor()
  await take("setup-accounts")
  await press(page, "Continue")
  await take("setup-regular")
  await press(page, "Show my forecast")
  await page.getByRole("img", { name: /over the next six weeks/ }).waitFor()
  await take("setup-forecast")
  await press(page, "Open Financy")
  await page.getByRole("region", { name: "Next steps" }).waitFor()
  await take("next-steps")
})

await withApp(async (page, take) => {
  await press(page, "Let an AI assistant set it up")
  await page.getByRole("heading", { name: "Let your assistant do the setup" }).waitFor()
  await take("setup-assistant")
})

await withApp(async (page, take) => {
  await press(page, "Try a sample household")
  await page.getByRole("heading", { level: 1, name: "Overview" }).waitFor()
  const open = async (name: string): Promise<void> => {
    await press(page, name)
    await page.getByRole("heading", { level: 1 }).first().waitFor()
  }
  /** What a screen needs before its picture, to show what the guide tells about it. */
  const ready: Readonly<Record<string, () => Promise<void>>> = {
    Calendar: () => page.getByText("Fri", { exact: true }).first().click(),
    // It opens at today, with the past above it.
    "Cash flow": () => page.locator("main").evaluate((e) => e.scrollTo(0, 0)),
    // Next to your plan takes a moment.
    Investments: () => page.getByText("Working it out…").waitFor({ state: "hidden" }),
    Plan: () => page.locator(".river svg").first().waitFor(),
    Import: () => press(page, "Show rules")
  }
  await take("overview")
  for (const [screen, name] of [
    ["Cash flow", "cashflow"], ["Calendar", "calendar"], ["Where it went", "where-it-went"], ["Scheduled", "scheduled"], ["Bills", "bills"], ["Pay", "pay"], ["Investments", "investments"],
    ["Items", "items"], ["Mortgage", "mortgage"], ["Plan", "plan"], ["Import", "import"], ["Settings", "settings"]
  ] as const) {
    await open(screen)
    await ready[screen]?.()
    await take(name)
  }
  await open("Budget")
  await toTop(page.getByRole("heading", { name: "Day to day" }))
  await take("budget")
})

/** A card's statement with payees that Financy hasn't seen. Its number ends as the sample's Rewards Visa does. */
const card = { name: "card.qfx", mimeType: "text/plain", buffer: Buffer.from(ofx("card", "4500000000004510", "-3606.88", [
  [day("2026-12-04"), -31, "BOOK NOOK"], [day("2026-12-03"), -18.5, "NOODLE HOUSE"], [day("2026-12-02"), -64.25, "GARDEN SHED"], [day("2026-12-01"), -98.65, "SAFEWAY 1204"]
])) }

await withApp(async (page, take) => {
  await press(page, "Try a sample household")
  await page.getByRole("heading", { level: 1, name: "Overview" }).waitFor()
  const choose = async (of: Locator, choice: string): Promise<void> => {
    await of.click({ button: "right" })
    await page.getByRole("menuitem", { name: choice, exact: true }).click()
  }
  const sidebarToTop = (): Promise<void> => page.locator(".sidebar").evaluate((e) => e.scrollTo(0, 0))
  const account = (name: string): Locator => page.locator(".account", { hasText: name })
  await choose(account("High-Interest Savings"), "Move to a new section…")
  await page.getByRole("textbox", { name: "Name" }).fill("Savings")
  await page.getByRole("button", { name: "Add", exact: true }).click()
  await choose(account("Wealthsimple Cash"), "Move to Savings")
  await page.locator(".new-section").scrollIntoViewIfNeeded()
  await take("sidebar-section")
  await press(page, "Import")
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Choose files…" }).click()])
  await chooser.setFiles(card)
  await page.locator(".to-review").first().waitFor()
  await page.locator("main").evaluate((e) => e.scrollTo(0, 0))
  await sidebarToTop()
  await take("to-review")
  await page.locator(".to-review", { hasText: "NOODLE HOUSE" }).getByRole("button", { name: /^File as/ }).click()
  await page.getByRole("menuitem", { name: /Takeout|Restaurants/ }).first().click()
  await press(page, "Activity")
  await page.getByRole("heading", { level: 1, name: "Activity" }).waitFor()
  await sidebarToTop()
  await take("activity")
})

await withApp(async (page, take) => {
  await press(page, "Try a sample household")
  await page.getByRole("region", { name: "Payday check-in" }).waitFor()
  await take("payday-check-in")
}, "2026-12-11")
