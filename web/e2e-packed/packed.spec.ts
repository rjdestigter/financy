import { existsSync } from "node:fs"
import { mkdtemp, readFile, rm } from "node:fs/promises"
import { homedir, tmpdir } from "node:os"
import { dirname, join } from "node:path"
import { _electron, expect, test } from "@playwright/test"
import packed from "../package.json" with { type: "json" }
import { connector } from "../e2e/support/connector.ts"
import { householdFolder } from "../src/infrastructure/connector/places.ts"

const { env, platform } = process
// The installed one if it says where, and otherwise the one that was packed here.
const program = env["FINANCY_PROGRAM"] ?? {
  darwin: "dist/packed/mac-universal/Financy Desktop.app/Contents/MacOS/Financy Desktop",
  win32: "dist/packed/win-unpacked/Financy Desktop.exe",
  linux: "dist/packed/linux-unpacked/financy-desktop"
}[platform as string]!
const resources = platform === "darwin" ? join(dirname(program), "../Resources") : join(dirname(program), "resources")

test("the packed app keeps a household, and its own program lets an assistant in", async () => {
  // An installed app takes no folder for checks. Only Linux can be told to keep things elsewhere, so on other systems this is for CI's own computers.
  test.skip(platform !== "linux" && !env.CI, "It would use the household of whoever runs it.")
  const own = await mkdtemp(join(tmpdir(), "fin-")), at = platform === "linux" ? { XDG_CONFIG_HOME: own } : {}
  const folder = householdFolder({ platform, home: homedir(), env: { ...env, ...at } })
  expect(existsSync(folder), "nobody's household is there yet").toBe(false)

  const app = await _electron.launch({
    executablePath: program, args: process.getuid?.() === 0 ? ["--no-sandbox"] : [],
    // Otherwise Playwright turns it off on Linux. Only the installed one has Ubuntu's leave for it.
    chromiumSandbox: env["FINANCY_PROGRAM"] !== undefined && process.getuid?.() !== 0,
    env: { ...env as Record<string, string>, ...at, FINANCY_FOLDER: join(own, "not here"), FINANCY_TODAY: "2020-01-01" }
  })
  const page = await app.firstWindow()
  await page.getByRole("button", { name: "Try a sample household" }).click()
  await expect(page.locator(".account", { hasText: "Everyday Chequing" })).toBeVisible()
  expect(new URL(page.url()).searchParams.has("today"), "a day for checks is not listened to").toBe(false)
  await page.locator(".screens").getByRole("button", { name: "Settings" }).click()
  await page.getByRole("button", { name: "About Financy" }).click()
  await expect(page.locator(".version")).toHaveText(`Version ${packed.version}`)

  const claude = connector(program, join(resources, "app.asar/dist/electron/financy-mcp.js"), at)
  expect((await claude.ask("initialize", { protocolVersion: "2025-06-18", clientInfo: { name: "claude-ai" } })).serverInfo.name).toBe("financy")
  const refused = await claude.call("get_balances")
  expect(refused.isError).toBe(true)
  await expect(page.locator(".banner.asks")).toBeVisible()
  claude.stop()

  await app.close()
  expect(JSON.parse(await readFile(join(folder, "household.json"), "utf8")).version).toBe(6)
  await rm(own, { recursive: true })
})
