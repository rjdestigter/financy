import { test as base } from "@playwright/test"

export { expect, type FileChooser, type Locator, type Page } from "@playwright/test"

/**
 * Playwright takes over the file picker only while something listens for it. Turning that off and on again between two files loses
 * the second picker now and then, so here it's on all the time.
 */
export const test = base.extend({
  page: async ({ page }, use) => {
    page.on("filechooser", () => {})
    await use(page)
  }
})
