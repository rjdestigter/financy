import { defineConfig } from "@playwright/test"

/** Tries the app that `npm run pack:desktop` made, as someone who installed it has it. */
export default defineConfig({ testDir: "e2e-packed", workers: 1, reporter: "list" })
