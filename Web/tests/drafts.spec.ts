import { expect, test, type Page } from "@playwright/test"

async function setup(page: Page, isMobile: boolean) {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const archived = new Set<string>()
  const items = ["First", "Second"].map((title) => ({ id: title, title }))
  const sends: ((accepted: boolean) => void)[] = []
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((data) => {
      const { id, op, thread, view } = JSON.parse(String(data))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ id: "studio", name: "Studio" }] })
      if (op === "list") return reply({ items })
      if (op === "send") {
        sends.push((accepted) => reply({ accepted }))
        return
      }
      if (op === "open") {
        const chat = thread ?? "First"
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: true,
            at: 0,
            remove: 0,
            state: {
              id: chat,
              title: chat,
              connected: true,
              idle: true,
              commands: [],
              features: ["attachments", "files"],
              archived: archived.has(chat),
              readOnly: archived.has(chat),
            },
            rows: [{ id: "row", role: "user", message: { kind: "text", text: chat } }],
          }),
        )
      }
      reply()
    })
  })
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  const input = page.getByLabel("Message", { exact: true })
  async function open(name: string) {
    if (isMobile) await button("Open sidebar").click()
    await button(name).click()
    await expect(page.locator("article.user")).toContainText(name)
  }
  return { button, input, open, sends, archived }
}

test("a delayed send clears only the submitted draft while switching chats", async ({ page, isMobile }) => {
  const { button, input, open, sends } = await setup(page, isMobile)
  await page.goto("/")
  await expect(page.locator("article.user")).toContainText("First")
  await input.fill("Sent message")
  await button("Send").click()
  await expect.poll(() => sends.length).toBe(1)
  await open("Second")
  await expect(input).toHaveValue("")
  await input.fill("Still editing")
  sends[0](true)
  await open("First")
  await expect(input).toHaveValue("")
  await open("Second")
  await expect(input).toHaveValue("Still editing")

  await button("Send").click()
  await expect.poll(() => sends.length).toBe(2)
  await open("First")
  await open("Second")
  await expect(button("Send")).toBeDisabled()
  sends[1](false)
  await expect(button("Send")).toBeEnabled()
  await expect(input).toHaveValue("Still editing")
})

test("an inactive draft holds an automatic update", async ({ page, isMobile }) => {
  const { input, open } = await setup(page, isMobile)
  await page.addInitScript(() => Reflect.deleteProperty(Navigator.prototype, "serviceWorker"))
  let revision = 1
  await page.route("**/", (route) =>
    route.request().method() === "HEAD"
      ? route.fulfill({ headers: { ETag: `"release-${revision}"` } })
      : route.continue(),
  )
  const checked = () => page.waitForResponse((response) => response.request().method() === "HEAD")
  await Promise.all([checked(), page.goto("/")])
  await expect(page.locator("article.user")).toContainText("First")
  await input.fill("Kept in background")
  await open("Second")
  revision++
  await Promise.all([checked(), page.evaluate(() => window.dispatchEvent(new Event("offline")))])
  await expect(page.locator(".work")).toHaveCount(0)
  await open("First")
  await expect(input).toHaveValue("Kept in background")
  await Promise.all([page.waitForEvent("load"), input.fill("")])
  await expect(page.locator("article.user")).toContainText("First")
})

test("discarding a read-only draft requires confirmation and only clears that chat", async ({
  page,
  isMobile,
}) => {
  const { button, input, open, sends, archived } = await setup(page, isMobile)
  await page.goto("/")
  await expect(page.locator("article.user")).toContainText("First")
  await input.fill("Keep until copied")
  await page.locator("input[type=file]").setInputFiles({
    name: "notes.txt",
    mimeType: "text/plain",
    buffer: Buffer.from("local"),
  })
  await button("Send").click()
  await expect.poll(() => sends.length).toBe(1)
  await open("Second")
  await input.fill("Other draft")
  archived.add("First")
  await open("First")
  const discard = button("Discard draft")
  await expect(discard).toBeDisabled()
  sends[0](false)
  await discard.click()
  await page.getByRole("dialog").getByRole("button", { name: "Close" }).click()
  await expect(page.getByLabel("Unsent draft")).toHaveValue("Keep until copied")
  await expect(page.locator(".attached-file")).toHaveText("notes.txt")
  await discard.click()
  await button("Discard").click()
  await expect(discard).toHaveCount(0)
  await open("Second")
  await expect(input).toHaveValue("Other draft")
  await open("First")
  await expect(page.getByLabel("Unsent draft")).toHaveCount(0)
  await expect(page.locator(".attached-file")).toHaveCount(0)
})
