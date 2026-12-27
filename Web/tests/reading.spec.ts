import { expect, test } from "@playwright/test"

test("reading progress follows a chat across switches and reloads until reaching the end", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const targets = ["North", "South"].map((name) => ({ name, id: name }))
  let total = 60
  let hold = false
  let resume: (() => void) | undefined
  await page.routeWebSocket("**/ws", (ws) => {
    let server = "North",
      view = 0,
      start = 0
    ws.onMessage((raw) => {
      const request = JSON.parse(String(raw))
      const { op, id, thread, target } = request
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: targets })
      if (op === "select") server = target
      if (op === "list")
        return reply({
          items: ["shared", "other"].map((id) => ({
            id,
            title: server + " " + id,
            status: "idle",
            time: 1,
          })),
        })
      if (op !== "open" && op !== "earlier") return reply()
      const reset = op === "open"
      if (reset) view = request.view
      const title = thread ? server + " " + thread : "New chat"
      const end = reset ? (thread ? total : 0) : start
      // The host may return only one previous turn per request.
      const size = !reset && total > 60 ? 1 : 20
      start = Math.max(0, end - size)
      const rows = Array.from({ length: end - start }, (_, i) => ({
        id: String(start + i),
        role: "user",
        message: { kind: "text", text: title + " line " + (start + i) },
      }))
      const deliver = () => {
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset,
            at: 0,
            remove: 0,
            rows,
            state: {
              id: thread || "new",
              title,
              earlier: start > 0,
              connected: true,
              idle: true,
              features: [],
              commands: [],
            },
          }),
        )
        reply()
      }
      if (hold && reset && thread === "shared" && server === "North") resume = deliver
      else deliver()
    })
  })
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  const sidebar = async () => {
    if (isMobile) await button("Open sidebar").click()
  }
  const open = async (title: string) => {
    await sidebar()
    await page.locator("nav .thread").filter({ hasText: title }).locator("button").first().click()
  }
  const scroll = page.locator(".scroll")
  const atEnd = async (title: string) => {
    await expect(scroll.locator("article")).toHaveCount(20)
    await expect(scroll.locator("article").last()).toContainText(title + " line " + (total - 1))
    await expect
      .poll(() => scroll.evaluate((el) => el.scrollHeight - el.scrollTop - el.clientHeight))
      .toBeLessThan(2)
  }
  const anchor = scroll.locator("article").filter({ hasText: "North shared line 26" })
  const offset = () =>
    anchor.evaluate(
      (el) => el.getBoundingClientRect().top - el.closest(".scroll")!.getBoundingClientRect().top,
    )
  const restored = async () => {
    await expect(scroll.getByText("North shared line 20", { exact: true })).toHaveCount(1)
    await expect.poll(async () => Math.abs((await offset()) + 17)).toBeLessThan(2)
  }
  await page.goto("/")
  await sidebar()
  await button("Profile and servers").click()
  await page.locator(".profile-menu").getByRole("button", { name: "Home" }).click()
  if (isMobile) await button("Close sidebar").click()
  await open("North shared")
  await atEnd("North shared")
  await button("Load earlier messages").click()
  await anchor.evaluate((el) => {
    const box = el.closest(".scroll")!
    box.scrollTop += el.getBoundingClientRect().top - box.getBoundingClientRect().top + 17
  })
  await expect(button("Jump to latest")).toBeVisible()
  await restored()

  await open("North other")
  await atEnd("North other")
  // The saved position now requires more than 30 prepends. The previous
  // number of Load earlier clicks doesn't predict the range to restore.
  total += 40
  hold = true
  await open("North shared")
  await expect.poll(() => !!resume).toBe(true)
  await restored()
  hold = false
  resume!()
  await expect(scroll.locator("article").last()).toContainText("North shared line 99")
  await restored()

  await open("South shared")
  await atEnd("South shared")
  await page.reload()
  await open("North shared")
  await restored()
  await button("Jump to latest").click()
  await expect(button("Jump to latest")).toBeHidden()
  await open("North other")
  await atEnd("North other")
  await open("North shared")
  await atEnd("North shared")
})

test("a live message remains anchored when reopened from saved history", async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  const sidebar = async () => {
    if (isMobile) await button("Open sidebar").click()
  }
  await page.goto("/")
  const title = "Read " + Date.now()
  await page.getByLabel("Message", { exact: true }).fill(title + "\n" + "older content\n".repeat(80))
  await button("Send").click()
  await expect(page.locator(".final")).toBeVisible()
  const anchor = page.locator("article.user")
  const offset = () =>
    anchor.evaluate(
      (el) => el.getBoundingClientRect().top - el.closest(".scroll")!.getBoundingClientRect().top,
    )
  await anchor.evaluate((el) => {
    const box = el.closest(".scroll")!
    box.scrollTop += el.getBoundingClientRect().top - box.getBoundingClientRect().top + 85
  })
  await expect(button("Jump to latest")).toBeVisible()
  await sidebar()
  await button("New chat").click()
  await expect(page.locator(".final")).toHaveCount(0)
  await sidebar()
  await page.locator("nav .thread").filter({ hasText: title }).locator("button").first().click()
  await expect(page.locator(".transcript:not([inert]) article.user")).toBeVisible()
  await expect.poll(async () => Math.abs((await offset()) + 85)).toBeLessThan(2)
})
