import { build, type BuildOptions } from "esbuild"
import { catalogue } from "../src/application/assistant/catalogue.ts"

const shared = { bundle: true, platform: "node", target: "node22", external: ["electron"] } satisfies BuildOptions

await build({ ...shared, entryPoints: ["electron/main.ts"], outfile: "dist/electron/main.js", format: "esm" })
// A page's sandbox only takes the older kind of module.
await build({ ...shared, entryPoints: ["electron/preload.ts"], outfile: "dist/electron/preload.cjs", format: "cjs" })
// What an AI app starts. It takes along the list of tools, for while the app itself isn't running.
await build({ ...shared, entryPoints: ["electron/connector.ts"], outfile: "dist/electron/financy-mcp.js", format: "esm", define: { builtInCatalogue: JSON.stringify(catalogue) } })
