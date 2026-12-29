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
  const thinking = {
    kind: "reasoning",
    running: false,
    start: started + 8,
    duration: 4,
    steps: ["Hidden thought"],
  }
  let think: () => void
  let finish: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "open") {
        const update = (phase: "command" | "thinking" | "reply") => {
          const running = phase !== "reply"
          const executing = phase === "command"
          const rows = [
            {
              id: "completed",
              message: {
                kind: "activities",
                rows: [
                  run("one", "closed"),
                  run("two", "closed"),
                  text,
                  {
                    id: "compact",
                    turn: "closed",
                    message: {
                      kind: "detail",
                      category: "compression",
                      title: "Context compression",
                      status: "completed",
                      duration: 3,
                    },
                  },
                  run("three", "closed"),
                  { id: "final-reasoning", message: thinking },
                ],
              },
            },
            { id: "alone", message: { kind: "activities", rows: [{ id: "only", message: thinking }] } },
            run("separate turn", "previous"),
            run("pwd", "turn"),
            tool,
            text,
            { ...run("build", "turn"), actionEnd: started },
            run(latest, "turn", executing),
            ...(executing
              ? []
              : [
                  {
                    id: "reason",
                    turn: "turn",
                    message: running
                      ? { ...thinking, running: true, duration: undefined }
                      : { kind: "group", items: [thinking, { kind: "text", text: "Ready to confirm." }] },
                  },
                ]),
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
        update("command")
        think = () => update("thinking")
        finish = () => update("reply")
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
  await expect(headers.nth(1)).toContainText("Web access · example.com")
  await headers.nth(1).click()
  const site = page.locator("article[data-row-id=pwd]").getByRole("link", { name: "example.com" })
  await expect(site).toHaveAttribute("href", "https://example.com/guide")
  await page.context().route("https://example.com/**", (route) => route.fulfill({ body: "Guide" }))
  const popup = page.waitForEvent("popup")
  await site.click()
  const opened = await popup
  await expect(opened).toHaveURL("https://example.com/guide")
  await opened.close()
  await headers.nth(1).click()
  await expect(page.locator("article[data-row-id=pwd] details[open]")).toHaveCount(0)
  await expect(page.locator(".prose")).toHaveText("Now checking the tests.")
  const current = headers.last()
  await expect(current).toContainText(latest)
  await expect(current.getByRole("img", { name: "In progress" })).toBeVisible()
  await page.clock.fastForward(3000)
  await expect(current.locator(".run-status")).toHaveText("3s")
  await page.clock.fastForward(5000)
  think!()
  await page.clock.fastForward(2000)
  await expect(current.locator(".run-status")).toHaveText("10s")
  await expect(current.locator(".action-count")).toHaveText("Run 2 actions")
  await expect(page.locator(".transcript")).not.toContainText(/Thinking|Hidden thought/)
  await expect(page.locator("article[data-row-id=alone]")).toHaveCount(0)
  expect(await current.evaluate((el) => el.scrollWidth <= el.clientWidth && el.clientHeight < 48)).toBe(true)
  await current.click()
  const expanded = page.locator("article[data-row-id=build] [data-action-id]")
  await expect(expanded).toHaveCount(2)
  finish!()
  await expect(button("Approve")).toBeVisible()
  await expect(expanded).toHaveCount(2)
  await page.clock.fastForward(10000)
  await expect(current.locator(".run-status")).toHaveText("12s")
  await expect(page.getByText("Ready to confirm.")).toBeVisible()
  await expect(current.getByRole("img", { name: "Finished" })).toBeVisible()
  const completed = page.locator("article[data-row-id=completed]")
  await completed.locator("summary").click()
  await expect(completed.locator(".action-count")).toHaveText(["Run 2 actions", "Run 1 action"])
  await expect(completed.locator("summary .activity-label")).toHaveText(["two", "three"])
  await expect(completed.locator(".prose")).toHaveText("Now checking the tests.")
  await expect(completed.locator(".activity-event")).toContainText("Compressed context")
  await expect(completed.locator(".activity-event .run-status")).toHaveText("3s")
  await expect(completed.locator(".run-status").last()).toHaveText("12s")
  await expect(page.locator(".transcript")).not.toContainText(/Thought for|Hidden thought/)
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

test("folded actions request details only on demand and batch live additions", async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const requests: { open: boolean; keys?: string[]; all?: boolean }[] = []
  let append!: () => void
  let foldTurn!: () => void
  let optedIn = false
  await page.routeWebSocket("**/ws", (ws) => {
    let count = 10
    let nested = false
    const expanded = new Set<string>()
    let all = false
    ws.onMessage((raw) => {
      const request = JSON.parse(String(raw))
      const { op, id, view, open, keys } = request
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [] })
      const publish = (remove: number) => {
        const rows = Array.from({ length: count }, (_, i) => ({
          id: String(i),
          turn: "turn",
          actionStart: 100 + i,
          actionEnd: 101 + i,
          message: all || expanded.has(String(i))
            ? { kind: "run", status: "completed", command: "test " + i, summary: "test " + i }
            : { kind: "lazyAction", count: 1 },
        }))
        ws.send(JSON.stringify({
          event: "state", view, at: 0, remove, reset: remove === 0,
          rows: nested ? [{ id: "completed", message: { kind: "activities", rows } }] : rows,
          state: {
            id: "chat", connected: true, title: "Test", features: [], commands: [],
            lazyActions: true, allActions: all,
          },
        }))
      }
      if (op === "open") {
        optedIn = request.lazyActions && !request.all
        append = () => publish(count++)
        foldTurn = () => {
          nested = true
          publish(count)
        }
        publish(0)
      }
      if (op === "actions") {
        requests.push({ open, keys, all: request.all })
        if (request.all) all = open
        else for (const key of keys) open ? expanded.add(key) : expanded.delete(key)
        publish(nested ? 1 : count)
      }
      reply()
    })
  })
  await page.goto("/")
  const header = page.locator("article[data-action-group] > details > summary")
  await expect(header).toContainText("Run 10 actions")
  await expect(header).toContainText("10s")
  await expect(header.locator(".activity-label")).toHaveCount(0)
  expect(optedIn).toBe(true)
  expect(requests).toEqual([])
  await header.click()
  await expect(page.locator("[data-action-id]")).toHaveCount(10)
  await expect(header.locator(".activity-label")).toHaveText("test 9")
  await expect(header).toContainText("10s")
  expect(requests).toEqual([{ open: true, keys: Array.from({ length: 10 }, (_, i) => String(i)) }])
  append()
  await expect(page.locator("[data-action-id]")).toHaveCount(11)
  expect(requests.slice(1)).toEqual([{ open: true, keys: ["10"] }])
  await header.click()
  await expect.poll(() => requests[2]?.keys?.length).toBe(11)
  expect(requests[2].open).toBe(false)
  await expect(header).toContainText("11s")
  await expect(header.locator(".activity-label")).toHaveText("test 10")
  append()
  await expect(header).toContainText("Run 12 actions")
  await expect(header.locator(".activity-label")).toHaveCount(0)
  expect(requests).toHaveLength(3)
  await page.getByRole("button", { name: "Find in chat" }).click()
  await page.getByPlaceholder("Find in chat").fill("test 7")
  await expect(page.locator(".hit").first()).toBeVisible()
  await expect(header.locator(".activity-label")).toHaveText("test 11")
  expect(requests[3]).toEqual({ open: true, all: true })
  await page.getByRole("button", { name: "Close search" }).click()
  await expect.poll(() => requests.filter(r => r.all)).toEqual([
    { open: true, all: true }, { open: false, all: true },
  ])

  // Folding a completed turn and hiding/reopening the outer Activity must
  // neither lose its known label nor subscribe to inner action details.
  foldTurn()
  const activity = page.locator("article[data-row-id=completed] > details > summary")
  const last = page.locator("article[data-row-id=completed] .activity-label")
  await activity.click()
  await expect(last).toHaveText("test 11")
  const calls = requests.length
  await activity.click()
  await expect(last).toHaveCount(0)
  await activity.click()
  await expect(last).toHaveText("test 11")
  expect(requests).toHaveLength(calls)
})
