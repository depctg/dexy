import { expect, test } from "@playwright/test"

test("reading progress follows a chat across switches and reloads until reaching the end", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const targets = ["North", "South"].map((name) => ({ name, id: name }))
  let total = 60
  let sends = 0
  let hold = ""
  let pauseHistory = false
  let continueHistory: (() => void) | undefined
  function releaseHistory() {
    continueHistory!()
  }
  let resume: (() => void) | undefined
  await page.routeWebSocket("**/ws", (ws) => {
    let server = "North",
      view = 0,
      start = 0
    ws.onMessage((raw) => {
      const request = JSON.parse(String(raw))
      const { op, id, thread, target } = request
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "send") {
        sends++
        return reply({ accepted: true })
      }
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
      const delayed = reset && title === hold
      const deliver = (connecting = false) => {
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: delayed ? connecting : reset,
            at: 0,
            remove: 0,
            rows: connecting ? [] : rows,
            state: {
              id: thread || "new",
              title,
              earlier: !connecting && start > 0,
              connecting,
              connected: !connecting,
              idle: !connecting,
              features: [],
              commands: [],
            },
          }),
        )
        if (!connecting) reply()
      }
      if (request.restore && pauseHistory) {
        pauseHistory = false
        continueHistory = deliver
      } else if (delayed) {
        deliver(true)
        resume = deliver
      } else deliver()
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
  const connecting = page.locator("footer .work").filter({ hasText: "Connecting" })
  const whileOpening = async (title: string, check: () => Promise<void>) => {
    hold = title
    resume = undefined
    await open(title)
    await expect.poll(() => !!resume).toBe(true)
    await expect(connecting).toBeVisible()
    await expect(page.locator(".welcome")).toHaveCount(0)
    await check()
    hold = ""
    resume!()
    await expect(connecting).toBeHidden()
  }
  const scroll = page.locator(".scroll")
  const atEnd = async (title: string) => {
    // A retained read-only prefix can precede the host’s 20 live rows.
    await expect(scroll.locator("article:not([inert])")).toHaveCount(20)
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
  if (isMobile) await expect(page.locator("nav")).toBeHidden()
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
  const message = page.getByLabel("Message", { exact: true })
  pauseHistory = true
  await whileOpening("North shared", async () => {
    await restored()
    await message.fill("Ready to send")
    await expect(button("Send")).toBeDisabled()
  })
  await expect.poll(() => !!continueHistory).toBe(true)
  await expect(button("Send")).toBeEnabled()
  await expect(scroll.locator(".transcript[inert]")).toBeVisible()
  await restored()
  releaseHistory()
  continueHistory = undefined
  await expect(scroll.locator("article").last()).toContainText("North shared line 99")
  await restored()

  // A cold open on another server must not show the same-ID chat from North.
  await whileOpening("South shared", async () => {
    await expect(scroll.locator("article")).toHaveCount(0)
    await expect(button("Send")).toBeDisabled()
  })
  await atEnd("South shared")
  await page.reload()
  await whileOpening("North shared", restored)
  await expect(scroll.locator(".transcript[inert]")).toHaveCount(0)
  await restored()
  await button("Jump to latest").click()
  await expect(button("Jump to latest")).toBeHidden()
  await open("North other")
  await atEnd("North other")
  await page.reload()
  // At the end we keep only the recent messages and follow the live tail.
  total++
  await whileOpening("North shared", async () => {
    const latest = scroll.locator(".transcript[inert] article").last()
    await expect(latest).toContainText("North shared line 99")
    await expect(latest).toBeInViewport()
    await expect(scroll.getByText("North shared line 20")).toHaveCount(0)
    await expect(scroll.getByText("North other", { exact: false })).toHaveCount(0)
    await message.fill("Draft during reconnect")
    await expect(button("Send")).toBeDisabled()
    await message.press(isMobile ? "Control+Enter" : "Enter")
  })
  await atEnd("North shared")
  await expect(message).toHaveValue("Draft during reconnect")
  await expect(button("Send")).toBeEnabled()
  expect(sends).toBe(0)

  // A warm return to an unchanged tail keeps its position on screen as
  // Connecting is replaced with the live composer's controls.
  await open("North other")
  await atEnd("North other")
  let cachedBottom = 0
  const last = scroll.locator("article").last()
  await whileOpening("North shared", async () => {
    await expect(last).toBeInViewport()
    cachedBottom = await last.evaluate((node) => node.getBoundingClientRect().bottom)
  })
  await atEnd("North shared")
  expect(await last.evaluate((node) => node.getBoundingClientRect().bottom)).toBeCloseTo(cachedBottom, 0)

  // Sending during a second restoration must reveal the live conversation
  // immediately. A late prepend must never drag the reader back up.
  await scroll.evaluate((el) => {
    el.scrollTop = 0
  })
  await expect(button("Jump to latest")).toBeVisible()
  await open("North other")
  await atEnd("North other")
  total += 30
  pauseHistory = true
  await open("North shared")
  await expect.poll(() => !!continueHistory).toBe(true)
  await message.fill("Send now")
  await button("Send").click()
  await expect.poll(() => sends).toBe(1)
  await atEnd("North shared")
  releaseHistory()
  await expect(scroll.locator("article")).toHaveCount(21)
  await expect(scroll.locator("article").last()).toBeInViewport()
  await expect(button("Jump to latest")).toBeHidden()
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
  await expect(page.locator("footer .work")).toBeHidden()
  // Let the final resize pin the transcript to the bottom before scrolling away.
  await page.evaluate(
    () => new Promise<void>((done) => requestAnimationFrame(() => requestAnimationFrame(() => done()))),
  )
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

test("commands and tools load deferred output only on expansion and reuse it during search", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const requests: string[][] = []
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, keys, lazyOutput, lazyToolOutput } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "output") {
        requests.push(keys)
        if (keys.length > 1) return reply({ split: true })
        return reply({ outputs: Object.fromEntries(keys.map((k: string) => [k, "Result for " + k])) })
      }
      if (op === "open" && lazyOutput && lazyToolOutput) {
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: true,
            at: 0,
            remove: 0,
            state: { id: "chat", connected: true, idle: true, title: "Run", features: [], commands: [] },
            rows: ["one", "two", "three"].map((id) => ({
              id,
              message:
                id === "three"
                  ? { kind: "run", status: "completed", summary: "ls", command: "ls", outputKey: id }
                  : {
                      kind: "detail",
                      category: "tool",
                      title: "MCP · " + id,
                      summary: "Completed",
                      outputKey: id,
                    },
            })),
          }),
        )
      }
      reply()
    })
  })
  await page.goto("/")
  await page.locator("article > details > summary").click()
  const runs = page.locator("[data-action-id] details")
  await expect(runs).toHaveCount(3)
  expect(requests).toEqual([])
  await runs.first().locator("summary").click()
  await expect(runs.first().locator(".code")).toContainText("Result for one")
  expect(requests).toEqual([["one"]])
  await page.getByRole("button", { name: "Find in chat" }).click()
  const find = page.getByPlaceholder("Find in chat")
  await find.fill("Result for two")
  await expect(runs.nth(1)).toContainText("Result for two")
  await find.fill("Result for three")
  await expect(runs.last()).toContainText("Result for three")
  expect(requests).toEqual([["one"], ["two", "three"], ["two"], ["three"]])
})

test("recent and bookmarked previews store only action summaries after expansion and search", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const command = {
    kind: "run",
    status: "completed",
    summary: "check task",
    command: "check task --long-script",
    output: "transient command log",
  }
  const rows = [
    { id: "intro", role: "user", message: { kind: "text", text: "start" } },
    {
      id: "prior",
      message: {
        kind: "activities",
        rows: [
          { id: "nested", message: command },
          { id: "thought", message: { kind: "reasoning", steps: ["transient"], duration: 2, running: false } },
          {
            id: "diff",
            message: {
              kind: "edits",
              batches: [{
                changes: [{ path: "src/example.ts", diff: "transient".repeat(240_000) }],
                output: "transient",
                status: "completed",
              }],
            },
          },
          {
            id: "agent",
            message: {
              kind: "detail",
              category: "agent",
              title: "Spawned agent",
              summary: "transient",
              body: { kind: "text", text: "transient" },
            },
          },
          {
            id: "search",
            message: {
              kind: "detail",
              category: "search",
              title: "Web access",
              actions: [1, 2].map(id => ({
                id: String(id),
                sites: ["example.org"],
                summary: "transient",
                siteURLs: { "example.org": "https://example.org/transient" },
              })),
            },
          },
        ],
      },
    },
    { id: "result", message: { kind: "detail", category: "tool", title: "Saved tool", outputKey: "result" } },
    { id: "live", message: command },
    { id: "end", role: "assistant", message: { kind: "markdown", text: "tail\n\n".repeat(70) } },
  ]
  let revert!: () => void
  let replace!: () => void
  let remove!: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, thread } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [{ id: "saved", title: "Saved", status: "idle", time: 1 }] })
      if (op === "output") return reply({ outputs: { result: "transient tool log" } })
      if (op === "open") {
        const publish = (messages: typeof rows) =>
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              reset: true,
              at: 0,
              remove: 0,
              state: { id: thread, connected: true, idle: true, title: "Chat", features: [], commands: [] },
              rows: messages,
            }),
          )
        publish(thread ? rows : [])
        if (thread) {
          revert = () => ws.send(JSON.stringify({ event: "reverted", view, thread }))
          replace = () =>
            publish([{ id: "edited", role: "user", message: { kind: "text", text: "replacement" } }])
          remove = () => ws.send(JSON.stringify({ event: "sessions", target: "test", deleted: thread }))
        }
      }
      reply()
    })
  })
  const cached = () =>
    page.evaluate(
      () =>
        new Promise<{ first?: string; rows: unknown[] } | undefined>((resolve) => {
          const db = indexedDB.open("roxy.transcripts")
          db.onsuccess = () => {
            const messages = db.result.transaction("messages").objectStore("messages")
            const read = messages.get('roxy.reading.["test","saved"]')
            const legacy = messages.get("legacy")
            legacy.onsuccess = () => resolve(legacy.result ?? read.result)
            db.result.close()
          }
        }),
    )
  const sidebar = async () => {
    if (isMobile) await page.getByRole("button", { name: "Open sidebar" }).click()
  }
  await page.route("**/seed", route => route.fulfill({ contentType: "text/html", body: "seed" }))
  await page.goto("/seed")
  await page.evaluate(() => new Promise<void>((resolve) => {
    const db = indexedDB.open("roxy.transcripts", 1)
    db.onupgradeneeded = () => {
      db.result.createObjectStore("messages").put({ rows: ["old output"] }, "legacy")
      db.result.createObjectStore("usage").put([{ key: "legacy", bytes: 16 }], "lru")
    }
    db.onsuccess = () => {
      db.result.close()
      resolve()
    }
  }))
  await page.goto("/")
  for (const bookmark of [false, true]) {
    await sidebar()
    await page.locator("nav .thread button").first().click()
    await expect(page.locator(".transcript:not([inert]) article").first()).toHaveText("start")
    if (bookmark) {
      await page.locator(".scroll").evaluate((el) => {
        el.scrollTop = 0
      })
      await expect(page.getByRole("button", { name: "Jump to latest" })).toBeVisible()
      await page.locator("[data-action-group] summary").first().click()
      await page.getByText("Saved tool", { exact: true }).click()
      await expect(page.getByText("transient tool log")).toBeVisible()
      await page.getByRole("button", { name: "Find in chat" }).click()
      await page.getByPlaceholder("Find in chat").fill("transient tool log")
      await expect(page.locator(".hit").first()).toBeVisible()
      await page.getByRole("button", { name: "Close search" }).click()
    }
    await sidebar()
    await page.getByRole("button", { name: "New chat", exact: true }).click()
    await expect.poll(async () => {
      const snapshot = await cached()
      return snapshot && !!snapshot.first
    }).toBe(bookmark)
    const snapshot = JSON.stringify((await cached())!.rows)
    expect(snapshot.match(/"kind":"lazyAction"/g)).toHaveLength(6)
    expect(snapshot).toContain("start")
    expect(snapshot).not.toMatch(/check task|Saved tool|example.ts|Spawned agent|Web access|example.org/)
    expect(snapshot).toContain('"count":2')
    expect(snapshot).not.toMatch(/long-script|transient/)
  }

  // A remote edit clears the bookmark and old rows but allows a new snapshot.
  await sidebar()
  await page.locator("nav .thread button").first().click()
  await expect(page.locator(".transcript:not([inert]) article").first()).toHaveText("start")
  revert()
  await expect.poll(cached).toBeUndefined()
  expect(await page.evaluate(() => localStorage.getItem('roxy.reading.["test","saved"]'))).toBeNull()
  replace()
  await expect(page.locator(".transcript:not([inert]) article").first()).toHaveText("replacement")
  await page.evaluate(() => window.dispatchEvent(new Event("pagehide")))
  await expect.poll(async () => (await cached())?.rows).toEqual([expect.objectContaining({ id: "edited" })])

  // A list observer can report deletion before the active view closes.
  // A subsequent departure must not put its stale rows back in storage.
  remove()
  await expect.poll(cached).toBeUndefined()
  await sidebar()
  await page.getByRole("button", { name: "New chat", exact: true }).click()
  await expect(page.locator(".transcript article")).toHaveCount(0)
  expect(await cached()).toBeUndefined()
})

test("a deferred Run preserves its offset and folded output searches share one queue", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const tall = "saved output\n".repeat(160)
  let waiting: (() => void) | undefined
  let hold = false
  const batches: string[][] = []
  const run = (id: string) => ({
    id,
    message: { kind: "run", status: "completed", summary: "ls", command: "ls " + id, outputKey: id },
  })
  const rows = [
    run("tall"),
    { id: "tail", role: "user", message: { kind: "text", text: "after\n".repeat(60) } },
    {
      id: "fold",
      message: { kind: "activities", rows: Array.from({ length: 110 }, (_, i) => run("k" + i)) },
    },
  ]
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, keys, thread } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [{ id: "saved", title: "Saved", status: "idle", time: 1 }] })
      if (op === "output") {
        batches.push(keys)
        const deliver = () =>
          reply({
            outputs: Object.fromEntries(keys.map((k: string) => [k, k === "tall" ? tall : "match " + k])),
          })
        if (hold) waiting = deliver
        else deliver()
        return
      }
      if (op === "open") {
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: true,
            at: 0,
            remove: 0,
            state: {
              id: thread || "new",
              connected: true,
              idle: true,
              title: "Saved",
              features: [],
              commands: [],
            },
            rows: thread ? rows : [],
          }),
        )
      }
      reply()
    })
  })
  const sidebar = async () => {
    if (isMobile) await page.getByRole("button", { name: "Open sidebar" }).click()
  }
  const open = async () => {
    await sidebar()
    await page.locator("nav .thread button").first().click()
  }
  const reopen = async () => {
    await sidebar()
    await page.getByRole("button", { name: "New chat", exact: true }).click()
    await expect(page.locator("article")).toHaveCount(0)
    waiting = undefined
    hold = true
    await open()
    await expect.poll(() => !!waiting).toBe(true)
    await expect(page.getByText("Loading output…")).toBeVisible()
  }
  const article = page.locator("article[data-row-id=tall]")
  const offset = () =>
    article.evaluate(
      (item) => item.closest(".scroll")!.getBoundingClientRect().top - item.getBoundingClientRect().top,
    )
  await page.goto("/")
  await open()
  await article.locator("summary").click()
  await article.locator("[data-action-id] summary").click()
  await expect(article).toContainText("saved output")
  await article.evaluate((item) => {
    const el = item.closest(".scroll")!
    el.scrollTop += item.getBoundingClientRect().top - el.getBoundingClientRect().top + 1500
  })
  await expect.poll(offset).toBeCloseTo(1500, 0)
  await reopen()
  waiting!()
  await expect(article).toContainText("saved output")
  await expect.poll(offset).toBeCloseTo(1500, 0)

  await reopen()
  await page.getByRole("button", { name: "Jump to latest" }).click()
  waiting!()
  await expect(article).toContainText("saved output")
  await expect(page.locator("article").last()).toBeInViewport()

  // Matching the commands immediately reveals all 110 rows. No expansion
  // may compete with the two batches that are fetching the search text.
  batches.length = 0
  await page.getByRole("button", { name: "Find in chat" }).click()
  const find = page.getByPlaceholder("Find in chat")
  await find.fill("ls k")
  await expect(page.locator("article.hit details[open]")).toHaveCount(112)
  await expect.poll(() => batches.length).toBe(1)
  hold = false
  waiting!()
  await find.fill("match k109")
  await expect(page.locator("article.hit")).toContainText("match k109")
  expect(batches.map((batch) => batch.length)).toEqual([100, 10])
})

test("thinking starts at one second and hides zero-second reasoning in replies and folded turns", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const now = new Date("2026-01-01T00:00:00Z")
  await page.clock.install({ time: now })
  await page.clock.pauseAt(new Date(now.getTime() + 1000))
  await page.addInitScript(() => (localStorage.foldActions = "false"))
  const brief = { kind: "reasoning", running: false, duration: 0, steps: ["brief note"] }
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "open") {
        const rows = [
          brief,
          { kind: "group", items: [{ ...brief, duration: 0.999 }, { kind: "text", text: "Reply" }] },
          { kind: "activities", rows: [{ id: "zero", message: brief }] },
          { ...brief, duration: 4, steps: ["  "] },
          { ...brief, duration: 1, steps: ["Useful summary"] },
          { ...brief, duration: undefined },
          { ...brief, running: true, start: now.getTime() / 1000 + 1 },
        ].map((message, i) => ({ id: String(i), message }))
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: true,
            at: 0,
            remove: 0,
            state: { id: "chat", connected: true, idle: true, title: "Test", features: [], commands: [] },
            rows,
          }),
        )
      }
      reply()
    })
  })
  await page.goto("/")
  const chat = page.locator(".transcript")
  await expect(chat.getByText("Reply", { exact: true })).toBeVisible()
  await expect(chat.locator("article")).toHaveCount(4)
  await expect(chat.locator(".thought")).toHaveText(["Thought for 4s", "Thought for 1s"])
  await expect(chat.locator(".thought svg")).toHaveCount(0)
  await expect(chat.getByText("Useful summary")).toBeVisible()
  await expect(chat.locator("summary")).toHaveText(["Reasoning"])
  await page.clock.fastForward(1000)
  await expect(chat.locator("summary").last()).toContainText("Thinking 1s")
})

test("a running chat keeps its prompt and progress beyond a long tail of commands", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const prompt = "Investigate the slow build"
  const progress = "I found a cache miss and am checking the build logs."
  const turn = "build"
  const items = [
    { id: "older", turn: "older", role: "user", message: { kind: "text", text: "Older request" } },
    { id: "prior", turn: "prior", role: "user", message: { kind: "text", text: "Previous question" } },
    { id: "answer", turn: "prior", role: "assistant", message: { kind: "markdown", text: "Previous answer" } },
    { id: "prompt", turn, role: "user", message: { kind: "text", text: prompt } },
    { id: "update", turn, role: "assistant", message: { kind: "markdown", text: progress } },
    ...Array.from({ length: 550 }, (_, i) => ({
      id: "command-" + i,
      actionStart: 1000 + i,
      actionEnd: 1001 + i,
      turn,
      message: {
        kind: "run",
        command: "check " + i,
        summary: "check " + i,
        status: "completed",
        // A single large log must not crowd out the actual conversation.
        output: i === 150 ? "x".repeat(2 * 1024 * 1024 + 1) : "",
      },
    })),
  ]
  let append: (reply?: string) => void
  let backfill!: (loading?: boolean) => void
  let opens = 0
  let resume: (() => void) | undefined
  await page.routeWebSocket("**/ws", (ws) => {
    let start = 0,
      view = 0
    ws.onMessage((raw) => {
      const request = JSON.parse(String(raw))
      const { op, id, thread } = request
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ id: "test", name: "Test" }] })
      if (op === "list")
        return reply({
          items: ["Build", "Other"].map((title) => ({ id: title, title, time: 1, status: "idle" })),
        })
      if (op !== "open" && op !== "earlier") return reply()
      const reset = op === "open"
      if (reset) view = request.view
      const active = thread === "Build"
      if (active && reset) opens++
      const end = active ? (reset ? items.length : start) : 0
      // Live deltas accumulated during the first visit. Later visits start with a single page.
      const pageSize = reset ? (opens === 1 ? items.length - 1 : 29) : 100
      start = Math.max(0, end - pageSize)
      const rows = items.slice(start, end)
      if (active && reset) {
        const summary = "live check " + opens
        rows.push({
          id: "current",
          actionStart: 1550,
          actionEnd: 1550,
          turn,
          message: { kind: "run", command: summary, summary, status: "running", output: "" },
        })
      }
      if (active && reset) {
        append = (reply) =>
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              at: items.length - start + 1,
              remove: 0,
              rows: reply
                ? [{ id: "reply", turn, role: "assistant", message: { kind: "stream", text: reply } }]
                : [{ ...rows.at(-1), id: "appended" }],
              state: {
                id: thread,
                title: thread,
                connected: true,
                earlier: true,
                idle: false,
                turn,
                features: [],
                commands: [],
              },
            }),
          )
      }
      const deliver = () => {
        const loadingRecent = active && reset && opens > 1
        if (loadingRecent)
          backfill = (loading = false) => {
            const earlier = items.slice(1, start)
            start = 1
            ws.send(
              JSON.stringify({
                event: "state",
                view,
                at: 0,
                remove: 0,
                rows: earlier,
                state: {
                  id: thread,
                  title: thread,
                  connected: true,
                  earlier: true,
                  loadingEarlier: loading,
                  loadingRecent: loading,
                  idle: false,
                  turn,
                  features: [],
                  commands: [],
                },
              }),
            )
          }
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
              title: thread || "New chat",
              connected: true,
              earlier: start > 0,
              idle: !active,
              turn: active ? turn : null,
              loadingRecent,
              loadingEarlier: loadingRecent,
              features: [],
              commands: [],
            },
          }),
        )
        reply({ advanced: true })
      }
      if (active && reset && opens > 1) resume = deliver
      else deliver()
    })
  })
  const open = async (title: string) => {
    if (isMobile) await page.getByRole("button", { name: "Open sidebar" }).click()
    await page.locator("nav .thread").filter({ hasText: title }).locator("button").first().click()
  }
  const transcript = page.locator(".scroll")
  const check = async (visit: number) => {
    await expect(transcript.getByText("Run 551 actions")).toBeInViewport()
    const summary = transcript.locator("[data-action-group] summary")
    await expect(summary.getByText("live check " + visit, { exact: true })).toBeVisible()
    await expect(transcript.getByText(progress)).toBeInViewport()
    await expect(transcript.getByText(prompt)).toBeInViewport()
  }
  await page.goto("/")
  await open("Build")
  await check(1)
  for (const visit of [1, 2]) {
    await open("Other")
    await expect(transcript.getByText(prompt)).toHaveCount(0)
    if (visit === 2) await page.reload()
    resume = undefined
    await open("Build")
    await expect.poll(() => !!resume).toBe(true)
    await expect(transcript.getByText(prompt)).toBeInViewport()
    await expect(transcript.getByText(progress)).toBeInViewport()
    await expect(transcript.locator("[data-action-group] .run-status")).toHaveText("9m 10s")
    await expect(transcript.getByText(/live check/)).toHaveCount(0)
    const previousAnswer = transcript.locator('article[data-row-id="answer"]')
    await expect(previousAnswer).toBeVisible()
    const cached = await previousAnswer.elementHandle()
    const top = await previousAnswer.evaluate((node) => node.getBoundingClientRect().top)
    resume!()
    await check(visit + 1)
    await expect(transcript.locator(".transcript[inert]")).toHaveCount(0)
    // A partial live page should not replace cached messages with an excerpt
    // while the host catches up, or remount the same rows a moment later.
    expect(await cached!.evaluate((node) => node.isConnected)).toBe(true)
    await expect(previousAnswer).toHaveAttribute("inert", "")
    expect(await previousAnswer.evaluate((node) => node.getBoundingClientRect().top)).toBeCloseTo(top, 0)
    await expect(transcript.getByText(/Earlier in this turn/)).toHaveCount(0)
    if (visit === 1) {
      // A reply can end automatic history loading before an older page arrives.
      append!("The build is passing.")
      await expect(transcript.getByText("The build is passing.")).toBeInViewport()
      expect(await cached!.evaluate((node) => node.isConnected)).toBe(true)
      expect(await previousAnswer.evaluate((node) => node.getBoundingClientRect().top)).toBeCloseTo(top, 0)
      const run = transcript.getByText("Run 551 actions")
      await run.click()
      await expect(transcript.locator("[data-action-id]")).toHaveCount(30)
      await expect(transcript.getByText(/see older actions/)).toBeVisible()
      await run.click()
    } else {
      // The server can catch up to cached rows while still loading older ones.
      backfill(true)
      await expect(previousAnswer).not.toHaveAttribute("inert")
      expect(await previousAnswer.evaluate((node) => node.getBoundingClientRect().top)).toBeCloseTo(top, 0)
    }
    backfill()
    await expect(previousAnswer).not.toHaveAttribute("inert")
    await expect(transcript.locator('article[data-row-id="prior"]')).toBeVisible()
    await expect(transcript.locator('article[data-row-id="update"]')).toContainText(progress)
    await expect(transcript.locator('article[data-row-id="prompt"]')).toContainText(prompt)
    await expect(transcript.locator("article.user")).toHaveCount(2)
    await expect(transcript.getByText("Run 551 actions")).toBeVisible()
    expect(await cached!.evaluate((node) => node.isConnected)).toBe(true)
    await expect(transcript.locator(".transcript > :first-child")).toHaveText("Load earlier messages")
  }
  // Reading the prior answer above expanded commands creates a mid-chat bookmark.
  await transcript.locator("[data-action-group] summary").first().click()
  await expect(transcript.locator("[data-action-id]")).toHaveCount(551)
  await transcript.evaluate((el) => {
    el.scrollTop = 0
  })
  await expect(page.getByRole("button", { name: "Jump to latest" })).toBeVisible()
  const previous = transcript.locator('article[data-row-id="answer"]')
  await expect(previous).toBeInViewport()
  const top = await previous.evaluate((el) => el.getBoundingClientRect().top)
  append!()
  await expect(transcript.locator("[data-action-id]")).toHaveCount(552)
  await expect(previous).toBeInViewport()
  expect(await previous.evaluate((el) => el.getBoundingClientRect().top)).toBeCloseTo(top, 0)
  await open("Other")
  resume = undefined
  await open("Build")
  await expect.poll(() => !!resume).toBe(true)
  await expect(previous).toBeInViewport()
  resume!()
  await expect(previous).toBeInViewport()
  backfill()
  await expect(transcript.locator(".transcript[inert]")).toHaveCount(0)
  await expect(previous).toBeInViewport()
  const earlier = transcript.getByRole("button", {
    name: "Load earlier messages",
  })
  await earlier.click()
  await expect(transcript.getByText("Older request")).toBeVisible()
  await expect(transcript.getByText(prompt)).toHaveCount(1)
  await expect(transcript.getByText(progress)).toHaveCount(1)
})

for (const fold of [false, true]) {
  test(`automatic history preserves the visible command with folding ${fold ? "on" : "off"}`, async ({ page, isMobile }) => {
    await page.addInitScript(({ fold, isMobile }) => {
      if (isMobile) Object.defineProperty(navigator, "standalone", { value: true })
      localStorage.foldActions = String(fold)
    }, { fold, isMobile })
    let prepend!: () => void
    await page.routeWebSocket("**/ws", (ws) => {
      ws.onMessage((raw) => {
        const { op, id, view } = JSON.parse(String(raw))
        if (op === "open") {
          const send = (reset: boolean) => ws.send(JSON.stringify({
            event: "state", view, reset, at: 0, remove: 0,
            state: { id: "chat", title: "Test", connected: true, idle: false, turn: "run",
              loadingRecent: reset, loadingEarlier: reset, earlier: reset, features: [], commands: [] },
            rows: Array.from({ length: reset ? 30 : 100 }, (_, index) => {
              const command = "check " + (index + (reset ? 100 : 0))
              return { id: command, turn: "run", message: {
                kind: "run", command, summary: command, output: "checked", status: "completed",
              } }
            }),
          }))
          prepend = () => send(false)
          send(true)
        }
        const result = op === "targets" ? { items: [{ id: "test", name: "Test" }] } : { items: [] }
        ws.send(JSON.stringify({ id, result }))
      })
    })
    await page.goto("/")
    if (fold) await page.locator("[data-action-group] summary").first().click()
    const commands = page.locator(fold ? "[data-action-id]" : "article[data-row-id]")
    await expect(commands).toHaveCount(30)
    const current = commands.filter({ hasText: "check 104" })
    await current.locator("summary").click()
    await expect(current.getByText("checked")).toBeVisible()
    await current.evaluate((node) => node.scrollIntoView({ block: "start" }))
    await expect(page.getByRole("button", { name: "Jump to latest" })).toBeVisible()
    const top = await current.evaluate((el) => el.getBoundingClientRect().top)
    prepend()
    await expect(commands).toHaveCount(130)
    await expect(current.getByText("checked")).toBeVisible()
    await expect(current).toBeInViewport()
    expect(await current.evaluate((el) => el.getBoundingClientRect().top)).toBeCloseTo(top, 0)
  })
}

test("restoring an Activity waits for the bookmarked command before opening later groups", async ({
  page, isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const requested: string[][] = []
  let deliver!: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, keys, open, thread } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [{ id: "saved", title: "Saved", status: "idle", time: 1 }] })
      const placeholder = { kind: "lazyAction", count: 1 }
      const command = {
        kind: "run", status: "completed", summary: "list", command: "ls", output: "saved output\n".repeat(160),
      }
      const publish = (expanded: boolean) => {
        const rows = [
          { id: "first", message: expanded ? command : placeholder },
          { id: "text", message: { kind: "text", text: "Between groups" } },
          { id: "last", message: placeholder },
        ]
        ws.send(JSON.stringify({
          event: "state", view, reset: !expanded, at: 0, remove: expanded ? 1 : 0,
          state: {
            id: thread || "new", connected: true, idle: true, title: "Saved",
            lazyActions: true, features: [], commands: [],
          },
          rows: thread ? [{ id: "fold", message: { kind: "activities", rows } }] : [],
        }))
        reply()
      }
      if (op === "open") return publish(false)
      if (op === "actions" && open) {
        requested.push(keys)
        deliver = () => publish(true)
        if (requested.length === 1) deliver()
        return
      }
      reply()
    })
  })
  const sidebar = async () => {
    if (isMobile) await page.getByRole("button", { name: "Open sidebar" }).click()
  }
  const open = async () => {
    await sidebar()
    await page.locator("nav .thread button").first().click()
  }
  await page.goto("/")
  await open()
  const article = page.locator("article[data-row-id=fold]")
  await article.locator("summary").first().click()
  await article.locator(".action-count").first().click()
  await article.locator("[data-action-id] summary").click()
  await expect(article).toContainText("saved output")
  await page.locator(".scroll").evaluate((el) => { el.scrollTop = 1500 })
  await expect(page.getByRole("button", { name: "Jump to latest" })).toBeVisible()
  await sidebar()
  await page.getByRole("button", { name: "New chat", exact: true }).click()
  await expect(article).toHaveCount(0)
  await open()
  await expect(article).toContainText("Loading actions")
  await expect.poll(() => requested).toEqual([["first"], ["first"]])
  deliver()
  await expect(article).toContainText("saved output")
  await expect.poll(() => page.locator(".scroll").evaluate((el) => el.scrollTop)).toBeCloseTo(1500, 0)
  expect(requested).toEqual([["first"], ["first"]])
})

test("streaming and finishing a reply leave previous live messages in place", async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  let publish!: (at: number, remove: number, rows: object[], idle?: boolean) => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view } = JSON.parse(String(raw))
      if (op === "open") {
        publish = (at, remove, rows, idle = false) =>
          ws.send(JSON.stringify({
            event: "state", view, at, remove, rows, reset: at === 0,
            state: { id: "chat", title: "Live", connected: true, idle, turn: idle ? undefined : "new",
              features: [], commands: [] },
          }))
        publish(0, 0, [
          { id: "prior", turn: "old", role: "user", message: { kind: "text", text: "Question" } },
          { id: "answer", turn: "old", role: "assistant", final: true,
            message: { kind: "markdown", text: "Previous **answer**" } },
        ], true)
      }
      const result = op === "targets" ? { items: [{ id: "test", name: "Test" }] } : { items: [] }
      ws.send(JSON.stringify({ id, result }))
    })
  })
  await page.goto("/")
  const previous = page.locator('[data-row-id="answer"] strong')
  await expect(previous).toBeInViewport()
  const node = await previous.elementHandle()
  const top = await previous.evaluate((el) => el.getBoundingClientRect().top)
  const check = async () => {
    expect(await node!.evaluate((el) => el.isConnected)).toBe(true)
    await expect(previous).toBeInViewport()
    expect(await previous.evaluate((el) => el.getBoundingClientRect().top)).toBeCloseTo(top, 0)
  }
  publish(2, 0, [{ id: "next", turn: "new", role: "user", message: { kind: "text", text: "Next question" } }])
  await expect(page.getByText("Next question")).toBeInViewport()
  await check()
  const reply = { id: "result", turn: "new", role: "assistant" }
  publish(3, 0, [{ ...reply, message: { kind: "stream", text: "**Checking**" } }])
  await expect(page.locator('[data-row-id="result"] strong')).toBeInViewport()
  await check()
  publish(3, 1, [{ ...reply, final: true, message: { kind: "markdown", text: "Done" } }], true)
  await expect(page.locator('[data-row-id="result"].final')).toContainText("Done")
  await check()
})

test("only live rows show progress while a running turn is restored", async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const turn = "build"
  const prefix = (running: boolean) => [
    { id: "compress", turn, message: { kind: "detail", category: "compression",
      title: "Compression", status: running ? "running" : "completed" } },
    { id: "command", turn, actionRunning: running, actionStart: 1000,
      message: { kind: "lazyAction", count: 1 } },
    { id: "thought", turn, message: { kind: "reasoning", steps: [], running } },
  ]
  const tail = { id: "last", turn, actionEnd: 1005, message: { kind: "lazyAction", count: 1 } }
  let second = false
  let finish!: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    let backfill!: () => void
    ws.onMessage((raw) => {
      const { op, id, view, thread } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ id: "test", name: "Test" }] })
      if (op === "list")
        return reply({ items: ["Build", "Other"].map((title) => ({ id: title, title, time: 1, status: "idle" })) })
      if (op === "earlier") backfill()
      if (op === "open") {
        const send = (rows: object[], reset: boolean, idle: boolean, earlier: boolean) =>
          ws.send(JSON.stringify({
            event: "state", view, reset, at: 0, remove: 0, rows,
            state: { id: thread || "new", title: thread, connected: true, idle, earlier,
              turn: idle ? undefined : turn, features: [], commands: [] },
          }))
        backfill = () => send(prefix(false), false, true, false)
        if (thread !== "Build") send([], true, true, false)
        else {
          send(second ? [tail] : [...prefix(true), tail], true, false, second)
          finish = () => send([], false, true, true)
          second = true
        }
      }
      reply()
    })
  })
  await page.goto("/")
  const open = async (title: string) => {
    if (isMobile) await page.getByRole("button", { name: "Open sidebar" }).click()
    await page.locator("nav .thread").filter({ hasText: title }).locator("button").first().click()
  }
  const chat = page.locator(".transcript")
  await open("Build")
  await expect(chat.getByLabel("In progress")).toHaveCount(2)
  await open("Other")
  await expect(chat.getByLabel("In progress")).toHaveCount(0)
  await open("Build")
  await expect(chat.locator('[data-row-id="compress"][inert]')).toBeVisible()
  await expect(chat.getByLabel("In progress")).toHaveCount(0)
  await expect(chat.locator(".run-status")).toHaveText("5s")
  finish()
  await expect(chat.getByLabel("Finished")).toBeVisible()
  await expect(chat.getByLabel("In progress")).toHaveCount(0)
  await expect(chat.locator(".run-status")).toHaveText("5s")
  await chat.getByText("Load earlier messages").click()
  await expect(chat.getByText("Compressed context")).toBeVisible()
  await expect(chat.getByText("Run 2 actions")).toBeVisible()
})

test("reopening a running chat never replays a stale stream over fresh history", async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const turn = "build"
  const fragment = "I will check the"
  const current = "The tests are passing."
  const reply = (id: string, text: string) => ({ id, turn, role: "assistant", message: { kind: "stream", text } })
  let visits = 0
  let sends = 0
  let resume!: () => void
  let append!: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, thread } = JSON.parse(String(raw))
      const respond = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return respond({ items: [{ id: "test", name: "Test" }] })
      if (op === "list")
        return respond({ items: ["Build", "Other"].map((title) => ({ id: title, title, status: "idle", time: 1 })) })
      if (op === "send") sends++
      if (op === "open") {
        const running = thread === "Build"
        const visit = running ? ++visits : 0
        const send = (rows: object[], at = 0) =>
          ws.send(JSON.stringify({
            event: "state", view, reset: at === 0, at, remove: 0, rows,
            state: {
              id: thread || "new", title: thread, connected: true, idle: !running, earlier: running,
              turn: running ? turn : undefined, loadingRecent: visit === 3, features: [], commands: [],
            },
          }))
        // The old stream was abandoned. Later pages have no overlapping row.
        if (!running) send([])
        else if (visit === 1) send([reply("partial", fragment)])
        else {
          const action = (id: string, count = 1) => ({ id, turn, message: { kind: "lazyAction", count } })
          if (visit === 2) send([action("a"), action("b"), action("c")])
          if (visit === 3) send([action("work", 3)])
          if (visit === 4) resume = () => send([action("latest", 4)])
          append = () => send([reply("current", current)], 1)
        }
      }
      respond()
    })
  })
  const open = async (title: string) => {
    if (isMobile) await page.getByRole("button", { name: "Open sidebar" }).click()
    await page.locator("nav .thread").filter({ hasText: title }).locator("button").first().click()
  }
  const chat = page.locator(".transcript")
  await page.goto("/")
  await open("Build")
  await expect(chat.getByText(fragment)).toBeVisible()
  await open("Other")
  await open("Build")
  await expect(chat.getByText("Run 3 actions")).toBeVisible()
  await expect.soft(chat.getByText(fragment)).toHaveCount(0)
  await open("Other")
  await open("Build")
  await expect.poll(() => visits).toBe(3)
  // An incoming reply must be visible even if older history is still loading.
  append()
  await expect(chat.getByText(current)).toBeInViewport()
  await expect(chat.getByText("Run 3 actions")).toBeVisible()
  await expect(chat.getByText(fragment)).toHaveCount(0)
  // Switching during backfill must save the newer, shorter live tail.
  await open("Other")
  await open("Build")
  await expect.poll(() => visits).toBe(4)
  await expect(chat.getByText(current)).toBeInViewport()
  resume()
  await expect(chat.getByText("Run 4 actions")).toBeVisible()
  await expect(chat.getByText(current)).toHaveCount(0)
  expect(sends).toBe(0)
})
