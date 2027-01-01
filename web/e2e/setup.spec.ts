import { expect, type Page, test } from "./support/test.ts"
import { bareCard, bareChequing, halfAYear, purchasesPositive } from "../tests/support/setting-up.ts"
import { cardOfx } from "../tests/support/statements.ts"

const file = (name: string, text: string) => ({ name, mimeType: "text/plain", buffer: Buffer.from(text) })
const start = async (page: Page, ...files: ReadonlyArray<ReturnType<typeof file>>) => {
  await page.goto("/?today=2026-12-07")
  await add(page, /Drop your bank downloads here/, ...files)
  await expect(heading(page)).toHaveText("Add 6 months from each account")
}
const add = async (page: Page, zone: RegExp, ...files: ReadonlyArray<ReturnType<typeof file>>) => {
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: zone }).click()])
  await chooser.setFiles([...files])
}
const heading = (page: Page) => page.getByRole("heading", { level: 1 })
const press = (page: Page, name: string) => page.getByRole("button", { name, exact: true }).click()

test("from two downloads to the next six weeks, and then to what's left to do", async ({ page }) => {
  await start(page, file("chequing.qfx", halfAYear), file("visa.ofx", cardOfx))
  const chequing = page.getByRole("listitem", { name: "Chequing ••1234" })
  await expect(chequing).toContainText("6 months, Jun 1 to Dec 4, from chequing.qfx")
  await expect(chequing).toContainText("$3,184.52")
  await expect(page.getByRole("listitem", { name: "Credit card ••5560" })).toContainText("$1,286.44 owed")
  await chequing.getByLabel("Account name").fill("Everyday")
  await press(page, "Continue")
  await expect(heading(page)).toBeFocused()
  await expect(page.getByRole("checkbox")).toHaveCount(4)
  // Only the step scrolls, not the page around it too.
  await page.setViewportSize({ width: 1280, height: 300 })
  expect(await page.evaluate(() => document.documentElement.scrollHeight)).toBe(300)
  await page.setViewportSize({ width: 1280, height: 720 })
  await expect(page.getByRole("status")).toContainText("4 of 4 will be scheduled.")
  await page.getByText("Prairie Mobile").click()
  await expect(page.getByRole("status")).toContainText("3 of 4 will be scheduled.")
  await press(page, "Show my forecast")
  await expect(page.getByRole("heading", { name: "Lowest balance: Saturday, December 12" })).toBeVisible()
  await expect(page.getByText(/^Everyday is at \$3,08\d\.\d\d, before money comes in on Friday, December 18\.$/)).toBeVisible()
  const pays = page.getByRole("radiogroup", { name: "How do you pay Credit card ••5560?" })
  await expect(pays.getByRole("radio", { name: "In full each month" })).toBeChecked()
  await expect(page.getByRole("button", { name: "The 20th Paid on" })).toBeVisible()
  await pays.getByText("Another way, or not sure yet").click()
  await expect(page.getByText("Payments to Credit card ••5560 aren't in this forecast.")).toBeVisible()
  await press(page, "Open Financy")
  await expect(heading(page)).toHaveText("Overview")
  const next = page.getByRole("region", { name: "Next steps" })
  await expect(next).toContainText("2 of 4 done")
  await expect(next.getByRole("listitem").nth(2)).toContainText("Add an older download of Credit card ••5560")
  await press(page, "Hide next steps")
  await expect(page.locator(".banner")).toContainText("Next steps hidden.")
  await expect(next).toHaveCount(0)
  await press(page, "Undo")
  await expect(next).toBeVisible()
  await expect(page.locator(".saving")).toHaveCount(0)
  await page.reload()
  await expect(heading(page)).toHaveText("Overview")
})

test("UB-57: what's found since What repeats was looked at has to be seen first", async ({ page }) => {
  await start(page, file("visa.ofx", cardOfx))
  await press(page, "Continue")
  await expect(page.getByText("Nothing repeats yet")).toBeVisible()
  await press(page, "Show my forecast")
  await press(page, "Step 1: Your accounts, done")
  await add(page, /Drag more here/, file("chequing.qfx", halfAYear))
  await press(page, "Step 3: Your forecast")
  await expect(page.getByText("4 regular items were found since you looked. Check them before opening Financy.")).toBeVisible()
  await press(page, "Check what repeats")
  await press(page, "Show my forecast")
  await expect(page.getByRole("button", { name: "Open Financy" })).toBeVisible()
})

test("files that ask something, that can't be read, or that don't say what's in the account", async ({ page }) => {
  await start(page, file("statement.pdf", "%PDF-1.7 …"), file("chequing.csv", bareChequing), file("card.csv", bareCard))
  const notes = page.getByRole("list", { name: "Files to look at" }), accounts = page.getByRole("list", { name: "Accounts" }).getByRole("listitem")
  await expect(notes.getByRole("listitem", { name: "statement.pdf" })).toContainText("A PDF needs an AI assistant to read it.")
  await press(page, "Take out statement.pdf")
  await expect(notes.getByRole("listitem")).toHaveCount(1)
  await expect(heading(page)).toBeFocused()
  await expect(accounts).toHaveCount(2)
  await expect(accounts.first()).toContainText("Check the kind: the file doesn't say.")
  await press(page, "More of New account")
  await expect(accounts).toHaveCount(1)
  await press(page, "Its own account")
  await expect(accounts).toHaveCount(2)
  // UB-54, and what's in it is typed.
  await add(page, /Drag more here/, file("other.csv", purchasesPositive))
  await expect(accounts).toHaveCount(2)
  await press(page, "No, money out")
  await expect(accounts).toHaveCount(3)
  await expect(accounts.last()).toContainText("not in the file")
  // The answer can be changed.
  await expect(page.getByRole("button", { name: "No, money out" })).toHaveAttribute("aria-pressed", "true")
  await accounts.last().getByPlaceholder("Type it in").fill("250")
  await press(page, "Add it by hand")
  await page.getByLabel("Name", { exact: true }).fill("Cash jar")
  await page.getByLabel("Balance today", { exact: true }).fill("120")
  await press(page, "Add account")
  await expect(accounts.last()).toContainText("Added by hand")
  await expect(accounts.nth(2).getByPlaceholder("Type it in")).toHaveValue("250.00")
})

test("without downloads it starts with an empty account, and nothing is cut off on a phone", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 700 })
  await page.goto("/?today=2026-12-07")
  const fits = () => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)
  expect(await fits()).toBe(true)
  await add(page, /Drop your bank downloads here/, file("chequing.qfx", halfAYear), file("card.csv", bareCard))
  await expect(page.getByRole("list", { name: "Accounts" })).toBeVisible()
  expect(await fits()).toBe(true)
  await press(page, "Continue")
  expect(await fits()).toBe(true)
  await press(page, "Show my forecast")
  await expect(page.getByRole("img", { name: /over the next six weeks/ })).toBeVisible()
  expect(await fits()).toBe(true)
  await page.reload()
  await page.getByRole("button", { name: "No downloads? Start without" }).click()
  await press(page, "Skip for now")
  await press(page, "Show my forecast")
  await expect(heading(page)).toHaveText("You're in. The forecast starts with your first download.")
  await press(page, "Open Financy")
  await expect(heading(page)).toHaveText("Overview")
  await expect(page.getByRole("region", { name: "Next steps" })).toContainText("Add your bank downloads")
})

test("with no balance to start from it asks for it, and makes no forecast of nothing", async ({ page }) => {
  await start(page, file("other.csv", purchasesPositive))
  await press(page, "No, money out")
  await press(page, "Continue")
  await press(page, "Show my forecast")
  await expect(heading(page)).toHaveText("One thing is missing.")
  await expect(page.getByRole("img", { name: /over the next six weeks/ })).toHaveCount(0)
  await press(page, "Type in the balance")
  await page.getByPlaceholder("Type it in").fill("250")
  await press(page, "Continue")
  await press(page, "Show my forecast")
  await expect(heading(page)).toHaveText("You're set. Here are your next six weeks.")
})

test("a card whose files don't say what's owed leaves something missing, until it's typed in", async ({ page }) => {
  await start(page, file("chequing.qfx", halfAYear), file("visa.csv", purchasesPositive))
  await press(page, "No, money out")
  await page.getByRole("list", { name: "Accounts" }).getByRole("listitem").last().getByRole("button", { name: "Kind of account" }).click()
  await page.getByRole("option", { name: /^Credit card/ }).click()
  await press(page, "Continue")
  await press(page, "Show my forecast")
  await page.getByRole("radiogroup", { name: /How do you pay/ }).getByText("In full each month").click()
  await expect(heading(page)).toHaveText("Your next six weeks, but one thing is missing.")
  await expect(page.getByText(/don't say what you owe on it, so paying that isn't in this yet/)).toBeVisible()
  await expect(page.getByRole("img", { name: /over the next six weeks/ })).toBeVisible()
  await page.getByRole("radiogroup", { name: /How do you pay/ }).getByText("Another way, or not sure yet").click()
  await expect(heading(page)).toHaveText("You're set. Here are your next six weeks.")
  await page.getByRole("radiogroup", { name: /How do you pay/ }).getByText("In full each month").click()
  await press(page, "Type in the balance")
  await page.getByPlaceholder("Type it in").fill("250")
  await press(page, "Continue")
  await press(page, "Show my forecast")
  await expect(heading(page)).toHaveText("You're set. Here are your next six weeks.")
})

test("a sample that's still loading doesn't take the place of what's being set up", async ({ page }) => {
  let letGo = () => {}
  const held = new Promise<void>((done) => (letGo = done))
  await page.route(/household-/, async (route) => {
    await held
    await route.continue()
  })
  await page.goto("/?today=2026-12-07")
  const asked = page.waitForRequest(/household-/)
  await press(page, "Try a sample household")
  const got = (await asked).response()
  await press(page, "No downloads? Start without")
  letGo()
  await got
  await press(page, "Skip for now")
  await expect(heading(page)).toHaveText("These look regular. Keep the ones that are.")
})

test("what was set up is still there when it can't be saved", async ({ page }) => {
  await start(page, file("chequing.qfx", halfAYear))
  await press(page, "Continue")
  await press(page, "Show my forecast")
  await page.evaluate(() => {
    const own = IDBObjectStore.prototype.put
    IDBObjectStore.prototype.put = () => {
      throw new DOMException("Full", "QuotaExceededError")
    }
    Object.assign(window, { letSave: () => (IDBObjectStore.prototype.put = own) })
  })
  await press(page, "Open Financy")
  await expect(page.getByRole("alert")).toBeVisible()
  await expect(heading(page)).toHaveText("You're set. Here are your next six weeks.")
  await page.evaluate(() => (window as unknown as { letSave: () => void }).letSave())
  await press(page, "Open Financy")
  await expect(heading(page)).toHaveText("Overview")
})

/** Holds back reading a file with this name until it's let go. */
const holdFile = (page: Page, name: string) => page.evaluate((name) => {
  const own = Blob.prototype.arrayBuffer
  let letGo = () => {}
  const held = new Promise<void>((done) => (letGo = done))
  Blob.prototype.arrayBuffer = async function() {
    if (this instanceof File && this.name === name) await held
    return own.call(this)
  }
  Object.assign(window, { letGo })
}, name)
const letFileGo = (page: Page) => page.evaluate(() => (window as unknown as { letGo: () => void }).letGo())

test("nor when they come back to where they asked for it", async ({ page }) => {
  let letGo = () => {}
  const held = new Promise<void>((done) => (letGo = done))
  await page.route(/household-/, async (route) => {
    await held
    await route.continue()
  })
  await page.goto("/?today=2026-12-07")
  const asked = page.waitForRequest(/household-/)
  await press(page, "Try a sample household")
  const got = (await asked).response()
  await press(page, "No downloads? Start without")
  await press(page, "Back")
  letGo()
  await got
  await expect(page.getByRole("button", { name: "Try a sample household" })).toBeEnabled()
  await expect(heading(page)).toHaveText("See your next six weeks.")
  await press(page, "Try a sample household")
  await expect(page.getByRole("navigation", { name: "Setting up" })).toBeHidden()
})
test("a sample that's still loading doesn't win from files that are being read", async ({ page }) => {
  let letGo = () => {}
  const held = new Promise<void>((done) => (letGo = done))
  await page.route(/household-/, async (route) => {
    await held
    await route.continue()
  })
  await page.goto("/?today=2026-12-07")
  await holdFile(page, "chequing.qfx")
  const asked = page.waitForRequest(/household-/)
  await press(page, "Try a sample household")
  const got = (await asked).response()
  await add(page, /Drop your bank downloads here/, file("chequing.qfx", halfAYear))
  letGo()
  await got
  await expect(page.getByRole("button", { name: "Try a sample household" })).toBeEnabled()
  await letFileGo(page)
  await expect(page.getByRole("list", { name: "Accounts" })).toBeVisible()
})

test("what's turned off while another download is read stays off", async ({ page }) => {
  await start(page, file("chequing.qfx", halfAYear))
  await press(page, "Continue")
  await holdFile(page, "late.csv")
  await page.evaluate((text) => {
    const dataTransfer = new DataTransfer()
    dataTransfer.items.add(new File([text], "late.csv"))
    for (const type of ["dragenter", "dragover", "drop"]) window.dispatchEvent(new DragEvent(type, { dataTransfer, bubbles: true, cancelable: true }))
  }, bareCard)
  const all = page.locator("label.regular"), name = (await all.first().innerText()).split("\n")[0]!, first = all.filter({ hasText: name })
  await expect(first.getByRole("checkbox")).toBeChecked()
  await first.click()
  await expect(first.getByRole("checkbox")).not.toBeChecked()
  await letFileGo(page)
  await expect(page.getByRole("list", { name: "Accounts" })).toBeVisible()
  await page.getByRole("button", { name: /^Step 2/ }).click()
  await expect(first.getByRole("checkbox")).not.toBeChecked()
})

/** In the page: a save isn't done while something is still asked of its store. */
const neverSaved = () => {
  const keepBusy = (store: IDBObjectStore) => store.count().addEventListener("success", () => keepBusy(store))
  IDBObjectStore.prototype.put = function(this: IDBObjectStore) {
    keepBusy(this)
    return { addEventListener: () => {} } as unknown as IDBRequest<IDBValidKey>
  }
}
test("a sample that's being put in place can't be walked away from", async ({ page }) => {
  await page.goto("/?today=2026-12-07")
  await page.evaluate(neverSaved)
  await press(page, "Try a sample household")
  await expect(page.locator(".setup-page")).toHaveAttribute("inert", "")
  await expect(heading(page)).toHaveText("See your next six weeks.")
})

test("nor do files that were still being read take someone away from it", async ({ page }) => {
  await page.goto("/?today=2026-12-07")
  await page.evaluate(neverSaved)
  await holdFile(page, "chequing.qfx")
  await add(page, /Drop your bank downloads here/, file("chequing.qfx", halfAYear))
  await press(page, "Try a sample household")
  await expect(page.locator(".setup-page")).toHaveAttribute("inert", "")
  await letFileGo(page)
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))))
  await expect(heading(page)).toHaveText("See your next six weeks.")
})

test("nothing can be changed while it's being saved", async ({ page }) => {
  await start(page, file("chequing.qfx", halfAYear))
  await press(page, "Continue")
  await press(page, "Show my forecast")
  await page.evaluate(neverSaved)
  await press(page, "Open Financy")
  await expect(page.getByRole("button", { name: "Back" })).toBeDisabled()
  await expect(page.getByRole("button", { name: /^Step 1/ })).toBeDisabled()
  await expect(page.locator(".setup-page")).toHaveAttribute("inert", "")
})

test("what each is for is asked, so the first budget has the pay in it, and what's left unsaid is never called over", async ({ page }) => {
  const setUp = async (without: boolean) => {
    await start(page, file("chequing.qfx", halfAYear))
    await press(page, "Continue")
    const pay = page.getByRole("button", { name: /What Payroll Northwind Logistics is for/ })
    await expect(pay).toContainText("Income › Salary")
    await expect(page.getByRole("button", { name: /What Prairie Mobile is for/ })).toContainText("Pick a category")
    if (without) {
      await pay.click()
      await page.getByRole("option", { name: "Pick a category" }).click()
      await expect(pay).toContainText("Pick a category")
    }
    await press(page, "Show my forecast")
    await press(page, "Open Financy")
    await expect(heading(page)).toHaveText("Overview")
    await page.getByRole("navigation").getByText("Budget", { exact: true }).click()
  }
  await setUp(true)
  const hero = page.locator(".budget-hero")
  await expect(hero).toContainText("Not known yet")
  await expect(hero).toContainText("$2,480 that came in and $2,480 scheduled to come in have no category, so they aren't counted.")
  await expect(page.locator("main")).not.toContainText(/\bover\b/)
  // Filing the pay that came in gives the scheduled one its category.
  await press(page, "File what came in")
  await page.getByRole("button", { name: /^File as: Payroll Northwind Logistics/i }).first().click()
  await page.getByRole("menuitem", { name: /Salary/ }).or(page.getByRole("option", { name: /Salary/ })).first().click()
  await expect(page.locator(".banner")).toContainText("on Scheduled is under Income › Salary now too.")
  await page.getByRole("navigation").getByText("Budget", { exact: true }).click()
  await expect(hero).toContainText("left")
  await expect(page.locator(".stats")).toContainText("$2,480 in · $2,480 to come")
})
