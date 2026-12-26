import { defineConfig } from "@playwright/test"

export default defineConfig({
  testDir: "e2e",
  workers: 2,
  reporter: "list",
  use: { baseURL: "http://localhost:4173", viewport: { width: 1360, height: 900 }, locale: "en-CA" },
  webServer: { command: "npm run preview", url: "http://localhost:4173", reuseExistingServer: !process.env.CI }
})
