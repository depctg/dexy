import { expect, test } from "@playwright/test"

test("Hide other servers scopes Home and reconnects to the chat's server only", async ({ page, isMobile }) => {
  await page.clock.install()
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "standalone", { value: true })
    localStorage["roxy.home"] ??= "true"
    localStorage["roxy.lastServer"] ??= "Workspace"
  })
  let servers = ["Workspace", "Studio", "Remote"]
  const requests: string[] = []
  const closed: string[] = []
  await page.routeWebSocket("**/ws", (ws) => {
    let server = servers[0]
    let observer = false
    ws.onClose(() => {
      if (observer) closed.push(server)
    })
    ws.onMessage((raw) => {
      const { id, op, target, thread, view, home } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: servers.map((name) => ({ id: name, name })) })
      if (op === "select") server = target
      requests.push(server + "/" + op)
      if (op === "list") {
        observer = home
        if (server === "Remote") return ws.send(JSON.stringify({ id, error: "Unavailable" }))
        return reply({
          items: [{ id: "shared", title: "Shared", directory: "/project", status: "idle", time: 1 }],
        })
      }
      if (op === "open")
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: true,
            at: 0,
            remove: 0,
            state: {
              id: thread || "new",
              title: server,
              connected: true,
              idle: true,
              commands: [],
              features: [],
            },
            rows: thread ? [{ id: "user", role: "user", message: { kind: "text", text: server } }] : [],
          }),
        )
      reply()
    })
  })
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  const menu = button("Profile and servers")
  const sidebar = async () => {
    if (isMobile) await button("Open sidebar").click()
  }
  const settings = async () => {
    await menu.click()
    await button("Settings").click()
  }
  const toggle = page.getByRole("switch", { name: "Hide other servers" })
  const rows = page.locator("nav .thread")
  const draft = page.getByLabel("Message", { exact: true })

  await page.goto("/")
  await sidebar()
  await expect(menu).toContainText("2 of 3 online")
  await expect.poll(() => closed).toContain("Remote")
  await rows.filter({ hasText: "Studio" }).locator("button").first().click()
  await expect(page.locator("article.user")).toHaveText(/Studio/)
  await draft.fill("Keep on Studio")
  await sidebar()
  await settings()
  await expect(toggle).not.toBeChecked()
  requests.length = 0
  await toggle.click()
  await expect(toggle).toBeChecked()
  await expect.poll(() => closed).toContain("Workspace")
  await button("Close").click()
  await expect(draft).toHaveValue("Keep on Studio")
  await expect(menu).toContainText("1 of 1 online")
  await expect(rows).toHaveCount(1)
  await expect(rows).toContainText("Studio")
  await button("New chat").click()
  await expect(button("Studio")).toBeEnabled()
  await expect(page.locator("dialog")).not.toContainText(/Workspace|Remote/)
  await button("Close").click()
  await menu.click()
  await expect(page.locator(".profile-menu")).toContainText("Studio")
  await expect(page.locator(".profile-menu")).not.toContainText(/Workspace|Remote/)
  // Pass even the longest retry delay before checking for hidden server traffic.
  await page.clock.fastForward(31_000)
  expect(requests).not.toContain("Studio/open")
  await page.reload()
  await sidebar()
  await expect(menu).toContainText("1 of 1 online")
  await expect(rows).toContainText("Studio")
  await expect.poll(() => requests).toContain("Studio/open")
  expect(requests).toContain("Studio/list")
  expect(requests.filter((request) => !request.startsWith("Studio/"))).toEqual([])

  // The remembered assignment disappeared. Don't silently contact a fallback.
  servers = ["Workspace"]
  requests.length = 0
  await page.reload()
  await expect(page.getByText(/This server is unavailable/)).toBeVisible()
  await button("Dismiss").click()
  await expect(page.getByRole("heading", { name: "Server unavailable" })).toBeVisible()
  await expect(page.locator(".welcome")).toContainText("Turn off Hide other servers in Settings")
  await expect(page.getByText("Connecting…", { exact: true })).toHaveCount(0)
  await sidebar()
  await settings()
  await expect(toggle).toBeChecked()
  expect(requests).toEqual([])
  await toggle.click()
  await expect.poll(() => requests).toContain("Workspace/open")
  await expect.poll(() => requests).toContain("Workspace/list")
})
