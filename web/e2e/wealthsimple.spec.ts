import { mkdtemp, readFile, rm } from "node:fs/promises"
import { createServer } from "node:http"
import type { AddressInfo } from "node:net"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { _electron, expect, type Page, test } from "@playwright/test"
import { standIn, type World } from "../tests/support/wealthsimple.ts"

/* The desktop app, talking to what stands in for Wealthsimple. A copy for checks never reaches the real one. */

const serve = async (world: World) => {
  const at = standIn(world)
  const server = createServer((request, response) => {
    void (async () => {
      const chunks: Array<Buffer> = []
      for await (const chunk of request) chunks.push(chunk as Buffer)
      const to = new URL(request.url!, "http://stand-in").searchParams.get("to")!, body = Buffer.concat(chunks).toString()
      const answer = await at.fetch(to, { method: request.method!, headers: request.headers as Record<string, string>, ...(body === "" ? {} : { body }) })
      response.writeHead(answer.status, { "content-type": "application/json" }).end(await answer.text())
    })()
  })
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done))
  return { ...at, address: `http://127.0.0.1:${(server.address() as AddressInfo).port}`, close: () => new Promise((done) => server.close(done)) }
}
const start = async (folder: string, address?: string) => {
  const app = await _electron.launch({
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07", ...(address === undefined ? {} : { FINANCY_WEALTHSIMPLE: address }) }
  })
  const page = await app.firstWindow()
  page.setDefaultTimeout(8000)
  return { app, page }
}
const toWealthsimple = async (page: Page) => {
  await page.locator(".screens").getByRole("button", { name: "Settings", exact: true }).click()
  return page.getByRole("region", { name: "Wealthsimple", exact: true }).first()
}
const world = (): World => ({
  code: "123456",
  accounts: [{ id: "cash", type: "CASH", name: "Everyday Chequing", value: 4200 }, { id: "tfsa", type: "SELF_DIRECTED_TFSA", name: "TFSA: self-directed", value: 9000, put: 8000 }, { id: "rrsp", type: "SELF_DIRECTED_RRSP", value: 5000 }],
  feed: [{ id: "a", account: "cash", type: "SPEND", dollars: -12.5, day: "2026-12-03" }, { id: "b", account: "cash", type: "INTEREST", dollars: 3, day: "2026-12-04" }]
})

test("signing in with a password and a code syncs, and signing out keeps what was read", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), there = await serve(world()), { app, page } = await start(folder, there.address)
  await page.getByRole("button", { name: "Try a sample household" }).click()
  const section = await toWealthsimple(page), banner = page.locator(".banner .message"), dialog = page.getByRole("dialog")
  await expect(section).toContainText("Not connected.")
  await section.getByRole("button", { name: "Sign in to Wealthsimple…" }).click()
  await dialog.getByRole("radio", { name: "Email and password" }).click()
  await expect(dialog.getByRole("button", { name: "Sign in", exact: true })).toBeDisabled()
  await dialog.getByRole("textbox", { name: "Email" }).fill("sam@example.org")
  await dialog.getByLabel("Password").fill("right")
  await page.keyboard.press("Enter")
  await dialog.getByRole("textbox", { name: "Two-step code" }).fill("000000")
  await dialog.getByRole("button", { name: "Verify" }).click()
  await expect(dialog.getByRole("alert")).toContainText("the email, password or code wasn't accepted")
  await expect(dialog.getByLabel("Password")).toHaveValue("")
  await expect(dialog.getByLabel("Password")).toBeFocused()
  await dialog.getByLabel("Password").fill("right")
  await page.keyboard.press("Enter")
  // Another password is another try, and needs no code yet.
  await expect(dialog.getByRole("textbox", { name: "Two-step code" })).toBeFocused()
  await dialog.getByLabel("Password").fill("righ")
  await expect(dialog.getByRole("textbox", { name: "Two-step code" })).toHaveCount(0)
  await dialog.getByLabel("Password").pressSequentially("t")
  await page.keyboard.press("Enter")
  await expect(dialog.getByRole("textbox", { name: "Two-step code" })).toBeFocused()
  await page.keyboard.type("123456")
  await page.keyboard.press("Enter")
  await expect(dialog).toHaveCount(0)
  await expect(banner).toContainText("Wealthsimple: Updated")
  await expect(banner).toContainText("$0.00 to RRSPs, $3.00 investment income")
  await expect(section).toContainText("Signed in as sam@example.org")
  await expect(section).toContainText("Synced just now.")

  // Which account it keeps, and whether deposits come off pay.
  // The one that has the same name was found by itself.
  const keeps = section.getByRole("button", { name: /The account that Everyday Chequing keeps up to date/ })
  await expect(keeps).toContainText("Everyday Chequing")
  await keeps.click()
  await page.getByRole("option", { name: "Not linked" }).click()
  await expect(banner).toHaveText("Everyday Chequing isn't linked any more.")
  await keeps.click()
  await page.getByRole("option", { name: "Everyday Chequing" }).click()
  await expect(banner).toHaveText("Everyday Chequing keeps Everyday Chequing up to date from the next sync.")
  await section.getByRole("checkbox", { name: "Through payroll: RRSP: self-directed" }).check({ force: true })
  await expect(banner).toContainText("deposits come off your pay")
  const asked = there.asked.length
  await section.getByRole("button", { name: "Sync now" }).click()
  await expect(banner).toContainText("Updated")
  await expect(page.locator(".account", { hasText: "Everyday Chequing" })).toContainText("$4,200.00")
  expect(there.asked.length).toBeGreaterThan(asked)

  await section.getByRole("button", { name: "Sign out" }).click()
  await expect(section).toContainText("Not connected.")
  await expect(section.getByRole("row", { name: /RRSP: self-directed/ })).toBeVisible()
  await app.close()
  // Nothing of the sign-in is anywhere in what's kept.
  const kept = await readFile(join(folder, "household", "household.json"), "utf8"), log = await readFile(join(folder, "browser", "wealthsimple.log"), "utf8")
  for (const text of [kept, log]) expect(text).not.toMatch(/access-\d|refresh-\d|app-token|"right"|123456/)
  await there.close()
  await rm(folder, { recursive: true })
})

test("a passkey signs in by way of the browser, and a sign-in elsewhere isn't this household's", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), there = await serve(world()), { app, page } = await start(folder, there.address)
  await page.getByRole("button", { name: "Try a sample household" }).click()
  const section = await toWealthsimple(page), dialog = page.getByRole("dialog"), clipboard = () => app.evaluate(({ clipboard }) => clipboard.readText())
  await section.getByRole("button", { name: "Sign in to Wealthsimple…" }).click()
  await dialog.getByRole("button", { name: "Copy the snippet" }).click()
  await dialog.getByRole("button", { name: "Paste and sign in" }).click()
  await expect(dialog.getByRole("alert")).toContainText("The clipboard doesn't hold the passkey's answer yet.")
  await expect(dialog.getByRole("button", { name: "Paste and sign in" })).toBeFocused()
  expect(await clipboard()).toContain(`"challenge":"sign-this"`)
  await app.evaluate(({ clipboard }) => clipboard.writeText(JSON.stringify({ type: "public-key", id: "a", rawId: "a", response: { authenticatorData: "b", clientDataJSON: "c", signature: "d" } })))
  await dialog.getByRole("button", { name: "Paste and sign in" }).click()
  await expect(section).toContainText("Signed in with your passkey")
  expect(await clipboard()).toBe("")
  await expect(section).toContainText("Synced just now.")

  // Another household here has nothing to do with it, until someone says so.
  await expect(async () => {
    // Not while this one is still being saved.
    await page.getByLabel("Financy file").setInputFiles("src/sample/household.json")
    await expect(page.getByText("Opened another household")).toBeVisible({ timeout: 1000 })
  }).toPass({ timeout: 8000 })
  await expect(section).toContainText("This computer is signed in to Wealthsimple, but not for this household.")
  await section.getByRole("button", { name: "Use it here" }).click()
  await expect(section).toContainText("Signed in with your passkey")
  await app.close()
  await there.close()
  await rm(folder, { recursive: true })
})

test("RI-83: a redirect to anywhere else isn't followed, and a copy for checks reaches nobody by itself", async () => {
  let elsewhereAsked = 0
  const elsewhere = createServer((_, response) => { elsewhereAsked += 1; response.end("{}") }), sends = createServer((_, response) => {
    response.writeHead(302, { location: `http://127.0.0.1:${(elsewhere.address() as AddressInfo).port}/` }).end()
  })
  for (const server of [elsewhere, sends]) await new Promise<void>((done) => server.listen(0, "127.0.0.1", done))
  for (const address of [`http://127.0.0.1:${(sends.address() as AddressInfo).port}`, undefined]) {
    const folder = await mkdtemp(join(tmpdir(), "financy-e2e-")), { app, page } = await start(folder, address)
    await page.getByRole("button", { name: "Try a sample household" }).click()
    const section = await toWealthsimple(page), dialog = page.getByRole("dialog")
    await section.getByRole("button", { name: "Sign in to Wealthsimple…" }).click()
    await dialog.getByRole("button", { name: "Copy the snippet" }).click()
    await expect(dialog.getByRole("alert")).toContainText("Wealthsimple couldn't be reached.")
    await app.close()
    await rm(folder, { recursive: true })
  }
  expect(elsewhereAsked).toBe(0)
  for (const server of [elsewhere, sends]) server.close()
})
