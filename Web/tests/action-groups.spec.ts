import { test, expect } from "@playwright/test"

test("fold actions between messages, inside completed activities and across live updates", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  const now = new Date("2026-01-01T00:00:00Z")
  await page.clock.install({ time: now })
  await page.clock.pauseAt(new Date(now.getTime() + 1000))
  const started = now.getTime() / 1000 + 1
  const run = (id: string, turn: string, running = false) => ({
    id,
    turn,
    actionStart: started,
    actionEnd: running ? undefined : started + 8,
    actionRunning: running,
    message: {
      kind: "run",
      command: id,
      summary: id,
      status: running ? "running" : "completed",
      output: "result of " + id,
    },
  })
  const text = { id: "text", message: { kind: "markdown", text: "Now checking the tests." } }
  const tool = {
    id: "web",
    turn: "turn",
    message: {
      kind: "detail",
      category: "search",
      title: "Web search",
      actions: ["example.org", "example.com"].map((site) => ({
        id: site,
        title: "Search",
        sites: [site],
        siteURLs: { [site]: "https://" + site + "/guide" },
      })),
    },
  }
  const latest = "swift test --filter " + "Reading".repeat(20)
  let finish: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "open") {
        const update = (running: boolean) => {
          const rows = [
            {
              id: "completed",
              message: {
                kind: "activities",
                rows: [run("one", "closed"), run("two", "closed"), text, run("three", "closed")],
              },
            },
            run("separate turn", "previous"),
            run("pwd", "turn"),
            tool,
            text,
            run("build", "turn"),
            run(latest, "turn", running),
            ...(!running
              ? [{ id: "required", message: { kind: "approval", title: "Confirm", choices: ["approve"] } }]
              : []),
          ]
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              reset: true,
              at: 0,
              remove: 0,
              rows,
              state: {
                id: "chat",
                connected: true,
                turn: running ? "turn" : null,
                title: "Test",
                features: [],
                commands: [],
              },
            }),
          )
        }
        update(true)
        finish = () => update(false)
      }
      reply()
    })
  })
  await page.goto("/")
  const headers = page.locator("article[data-action-group] > details > summary")
  await expect(headers.locator(".action-count")).toHaveText([
    "Run 1 action",
    "Run 3 actions",
    "Run 2 actions",
  ])
  await expect(headers.nth(1).locator(".last-action")).toHaveText("Web access · example.com")
  const site = headers.nth(1).getByRole("link", { name: "example.com" })
  await expect(site).toHaveAttribute("href", "https://example.com/guide")
  await page.context().route("https://example.com/**", (route) => route.fulfill({ body: "Guide" }))
  const popup = page.waitForEvent("popup")
  await site.click()
  const opened = await popup
  await expect(opened).toHaveURL("https://example.com/guide")
  await opened.close()
  await expect(page.locator("article[data-row-id=pwd] details[open]")).toHaveCount(0)
  await expect(page.locator(".prose")).toHaveText("Now checking the tests.")
  const current = headers.last()
  await expect(current).toContainText(latest)
  await expect(current.getByRole("img", { name: "In progress" })).toBeVisible()
  await page.clock.fastForward(3000)
  await expect(current.locator(".run-status")).toHaveText("3s")
  expect(await current.evaluate((el) => el.scrollWidth <= el.clientWidth && el.clientHeight < 48)).toBe(true)
  await current.click()
  const expanded = page.locator("article[data-row-id=build] [data-action-id]")
  await expect(expanded).toHaveCount(2)
  finish!()
  await expect(button("Approve")).toBeVisible()
  await expect(expanded).toHaveCount(2)
  await page.clock.fastForward(10000)
  await expect(current.locator(".run-status")).toHaveText("8s")
  await expect(current.getByRole("img")).toHaveCount(0)
  const completed = page.locator("article[data-row-id=completed]")
  await completed.locator("summary").click()
  await expect(completed.locator(".action-count")).toHaveText(["Run 2 actions", "Run 1 action"])
  await expect(completed.locator(".prose")).toHaveText("Now checking the tests.")
  await button("Find in chat").click()
  await page.getByPlaceholder("Find in chat").fill("result of pwd")
  await expect(page.locator("article.hit pre").last()).toHaveText("result of pwd")
  await button("Close search").click()
  if (isMobile) await button("Open sidebar").click()
  await button("Profile and servers").click()
  await button("Settings").click()
  const toggle = page.getByRole("switch", { name: "Fold actions between messages" })
  await expect(toggle).toBeChecked()
  await page.getByText("Fold actions between messages").click()
  await expect(toggle).not.toBeChecked()
  await page.reload()
  await expect(page.locator("article[data-row-id=pwd] summary")).toContainText("Ran pwd")
  await expect(headers).toHaveCount(0)
})
