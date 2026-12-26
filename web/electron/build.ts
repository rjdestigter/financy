import { build, type BuildOptions } from "esbuild"

const shared = { bundle: true, platform: "node", target: "node22", external: ["electron"] } satisfies BuildOptions

await build({ ...shared, entryPoints: ["electron/main.ts"], outfile: "dist/electron/main.js", format: "esm" })
// A page's sandbox only takes the older kind of module.
await build({ ...shared, entryPoints: ["electron/preload.ts"], outfile: "dist/electron/preload.cjs", format: "cjs" })
