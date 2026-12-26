import { expect, type Page, test } from "./support/test.ts"

/** The sample household, two months after its last statements. */
const open = async (page: Page, today: string) => {
  await page.goto(`/?today=${today}`)
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.getByRole("button", { name: "Open a Financy file…" }).click()])
  await chooser.setFiles("src/sample/household.json")
}
const headline = (page: Page) => page.locator(".headline")
const account = (page: Page, name: string) => page.locator("button.account", { hasText: name })

test("an account's statements are up to date, until they aren't", async ({ page }) => {
  await open(page, "2026-12-07")
  const statements = page.getByRole("region", { name: "Statements" })
  await expect(statements.getByRole("listitem")).not.toHaveCount(0)
  await expect(page.getByRole("img", { name: "Out of date" })).toHaveCount(0)
  await expect(headline(page)).not.toContainText("This may be off")

  await page.goto("/?today=2027-02-15")
  await expect(headline(page)).toContainText("This may be off:")
  await expect(account(page, "Everyday Chequing").getByRole("img", { name: "Out of date" })).toBeVisible()
  await expect(account(page, "Everyday Chequing")).toHaveAttribute("title", /Statements through .*, 2026, out of date/)
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), headline(page).getByRole("button", { name: "Import statements" }).click()])
  expect(chooser.isMultiple()).toBe(true)
})

test("the page an account's statements are on is kept, offered, opened outside and forgotten", async ({ context, page }) => {
  await context.route("https://bank.example.com/**", (route) => route.fulfill({ contentType: "text/html", body: "Made-up bank" }))
  await open(page, "2027-02-15")
  await account(page, "Everyday Chequing").click({ button: "right" })
  await page.getByRole("menuitem", { name: "Add the download page…" }).click()
  const sheet = page.getByRole("dialog", { name: "Download page for Everyday Chequing" }), field = sheet.getByRole("textbox", { name: "Page" }), save = sheet.getByRole("button", { name: "Save" })
  await expect(field).toBeFocused()
  await expect(save).toBeDisabled()
  await field.fill("http://bank.example.com/statements")
  await expect(sheet).toContainText("The link must start with https://.")
  await expect(save).toBeDisabled()
  await field.fill("bank.example.com/statements")
  await save.click()
  await expect(sheet).toHaveCount(0)
  await expect(page.locator(".banner .message")).toHaveText("Kept the page Everyday Chequing's statements are on.")

  // Straight from the list, from the Import screen and from the menu.
  const opens = async (press: () => Promise<void>) => {
    const [other] = await Promise.all([context.waitForEvent("page"), press()])
    await expect(other).toHaveURL("https://bank.example.com/statements")
    expect(await other.evaluate(() => window.opener)).toBeNull()
    await other.close()
  }
  await opens(() => page.getByRole("region", { name: "Statements" }).getByRole("link", { name: /^Download from bank.example.com/ }).click())
  await page.locator(".screens button", { hasText: "Import" }).click()
  await opens(() => page.getByRole("region", { name: "Your accounts" }).getByRole("link", { name: /^Download from bank.example.com/ }).click())
  await account(page, "Everyday Chequing").click({ button: "right" })
  await opens(() => page.getByRole("menuitem", { name: /^Download from bank.example.com/ }).click())

  await account(page, "Everyday Chequing").click({ button: "right" })
  await page.getByRole("menuitem", { name: "Change the download page…" }).click()
  await expect(field).toHaveValue("https://bank.example.com/statements")
  await field.fill("")
  await field.press("Enter")
  await expect(page.locator(".banner .message")).toHaveText("Removed Everyday Chequing's download page.")
  await expect(page.getByRole("link", { name: /^Download from bank.example.com/ })).toHaveCount(0)
})
