import { mkdtemp, readdir, readFile, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { _electron, expect, test } from "@playwright/test"

const start = async (folder: string) => {
  const app = await _electron.launch({
    // A container has no user for Chromium's own sandbox to drop to; the page's sandbox stays on.
    args: [...(process.getuid?.() === 0 ? ["--no-sandbox"] : []), "."],
    env: { ...process.env as Record<string, string>, FINANCY_FOLDER: folder, FINANCY_TODAY: "2026-12-07" }
  })
  return { app, page: await app.firstWindow() }
}

test("the desktop app keeps the household in a file, saves on closing, and refuses a damaged one", async () => {
  const folder = await mkdtemp(join(tmpdir(), "financy-e2e-"))
  const file = join(folder, "household", "household.json")

  const first = await start(folder)
  await first.page.getByRole("button", { name: "Look around a sample household" }).click()
  await expect(first.page.getByRole("option", { name: "Everyday Chequing" })).toContainText("$3,184.52")
  await first.page.getByRole("button", { name: "Update balance…" }).click()
  await first.page.getByRole("textbox").fill("2,000.00")
  await first.page.getByRole("button", { name: "Save" }).click()
  // Closed before the 400 ms are up.
  await first.app.close()
  expect(JSON.parse(await readFile(file, "utf8")).ledger.accounts[0].known.amount).toBe(200_000)
  expect((await readdir(join(folder, "household"))).toSorted()).toEqual(["household.backup.json", "household.json"])

  const second = await start(folder)
  await expect(second.page.getByRole("option", { name: "Everyday Chequing" })).toContainText("$2,000.00")
  expect(await second.page.evaluate(() => "require" in globalThis || "process" in globalThis)).toBe(false)
  const refused = await second.page.evaluate(() =>
    window.financyDesktop!.folder.read("../../../etc/passwd").then(() => "read", (e: Error) => e.message))
  expect(refused).toContain("isn't one of the household's files")
  await second.app.close()

  await writeFile(file, "{ damaged")
  const third = await start(folder)
  await expect(third.page.getByRole("alert")).toContainText("Financy couldn't read this data file.")
  await third.app.close()
  expect(await readFile(file, "utf8")).toBe("{ damaged")
})
