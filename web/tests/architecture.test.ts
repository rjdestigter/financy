import { globSync, readFileSync } from "node:fs"
import { dirname, join, relative } from "node:path"
import { describe, expect, it } from "vitest"

/*
 * Which part may lean on which. The domain knows nothing of files, screens or browsers, and one domain uses another only
 * through what it offers in its index.
 */

const src = join(import.meta.dirname, "../src")
/** With forward slashes, on Windows too. */
const plain = (path: string): string => path.replaceAll("\\", "/")
const files = globSync("**/*.{ts,tsx}", { cwd: src }).map(plain).filter((f) => !f.endsWith(".d.ts"))
const importsOf = (file: string) =>
  [...readFileSync(join(src, file), "utf8").matchAll(/(?:from |import\(\s*)"([^"]+)"/g)].map(([, to = ""]) =>
    to.startsWith(".") ? plain(relative(src, join(src, dirname(file), to))) : `npm:${to}`)

const within = (folder: string) => files.filter((f) => f.startsWith(`${folder}/`)).flatMap((f) => importsOf(f).map((to) => ({ file: f, to })))
const layer = (path: string) => path.split("/")[0]!
const domain = (path: string) => path.split("/")[1]!

/** Each domain, and the ones it may use. */
const uses: Readonly<Record<string, ReadonlyArray<string>>> = {
  activity: [], calendar: [], ledger: [], purchases: ["ledger"], payroll: ["calendar", "scheduling"], retirement: ["calendar", "ledger"], investments: [], assistance: [], budgeting: ["ledger"],
  importing: ["ledger"], billing: ["calendar", "scheduling"], scheduling: ["calendar"], mortgage: ["calendar", "ledger", "scheduling"],
  forecast: ["budgeting", "calendar", "ledger", "mortgage", "retirement", "scheduling"],
  regularity: ["calendar", "ledger", "scheduling"],
  household: ["assistance", "billing", "budgeting", "calendar", "importing", "investments", "ledger", "mortgage", "payroll", "purchases", "retirement", "scheduling"]
}

describe("the shape of the code", () => {
  it("the shared kernel leans on nothing here", () => {
    expect(within("shared-kernel").filter(({ to }) => layer(to) !== "shared-kernel" && to !== "npm:effect")).toEqual([])
  })
  it("the domains lean only on the shared kernel, Effect, and the domains they're meant to", () => {
    expect(within("contexts").filter(({ file, to }) => {
      if (to === "npm:effect" || to === "shared-kernel/index.ts") return false
      if (layer(to) !== "contexts") return true
      if (domain(to) === domain(file)) return false
      return !(uses[domain(file)]?.includes(domain(to)) && to.endsWith("/index.ts"))
    })).toEqual([])
  })
  it("everything else reaches a domain through its index", () => {
    expect(files.filter((f) => layer(f) !== "contexts").flatMap((file) =>
      importsOf(file).filter((to) => layer(to) === "contexts" && !to.endsWith("/index.ts")).map((to) => ({ file, to })))).toEqual([])
  })
  it("use cases don't know how files or screens work, and screens don't know about files", () => {
    expect(within("application").filter(({ to }) => ["infrastructure", "ui"].includes(layer(to)))).toEqual([])
    expect(within("ui").filter(({ to }) => layer(to) === "infrastructure")).toEqual([])
    expect(within("infrastructure").filter(({ to }) => layer(to) === "ui")).toEqual([])
  })
  it("only the version 5 folder knows version 5's words", () => {
    expect(files.filter((f) => !f.startsWith("infrastructure/version-5/")).flatMap((file) =>
      importsOf(file).filter((to) => to.startsWith("infrastructure/version-5/") && to !== "infrastructure/version-5/index.ts"))).toEqual([])
  })
})
