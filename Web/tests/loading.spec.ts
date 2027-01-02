import { expect, test } from "@playwright/test"

test("composer controls and effort picker keep their place while loading", async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  await page.emulateMedia({ reducedMotion: "reduce" })
  let connect!: (weekly?: number) => void
  let loadModels!: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { id, op, view } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ id: "work", name: "Work" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "models") {
        loadModels = () => reply({ items: [{ id: "test", name: "Test", efforts: ["low", "high"] }] })
        return
      }
      if (op === "open") {
        const state = { id: "chat", title: "Chat", commands: [], features: ["models"] }
        const publish = (reset: boolean, data: object) =>
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              reset,
              at: 0,
              remove: 0,
              rows: [],
              state: { ...state, ...data },
            }),
          )
        connect = (weekly) => {
          publish(false, {
            model: "test",
            effort: "low",
            directory: "/work/demo",
            connected: true,
            idle: true,
            weekly,
          })
          if (weekly == null) reply()
        }
        publish(true, { connecting: true })
        return
      }
      reply()
    })
  })
  await page.goto("/")
  await expect(page.locator("footer .work")).toContainText("Connecting")
  const message = page.getByLabel("Message", { exact: true })
  await message.fill("Keep typing")
  const send = page.getByRole("button", { name: "Send", exact: true })
  const model = page.getByRole("button", { name: "Model and reasoning" })
  const weekly = page.locator("footer .weekly")
  const pendingSend = await send.boundingBox()
  await expect(send).toBeDisabled()
  await expect(model).toHaveCount(0)
  await expect(page.getByRole("button", { name: /Working directory/ })).toHaveCount(0)
  for (const slot of [".workspace", ".status-controls"]) {
    const reserved = page.locator("footer " + slot)
    await expect(reserved).toHaveCount(1)
    const size = await reserved.evaluate((el) => el.getBoundingClientRect().toJSON())
    expect(size.width).toBeGreaterThan(0)
    expect(size.height).toBeGreaterThan(0)
  }

  connect()
  await expect(send).toBeEnabled()
  await expect(page.getByRole("button", { name: /Working directory .*demo/ })).toBeVisible()
  await expect(model).toBeVisible()
  expect(await send.boundingBox()).toEqual(pendingSend)
  const pendingQuota = await weekly.boundingBox()
  connect(0.38)
  await expect(page.getByRole("button", { name: "Weekly usage 38%" })).toBeVisible()
  expect(await weekly.boundingBox()).toEqual(pendingQuota)

  await model.click()
  const picker = page.getByRole("dialog", { name: "Model and reasoning" })
  await expect(picker).toBeVisible()
  await expect.poll(() => !!loadModels).toBe(true)
  const pendingPicker = await picker.boundingBox()
  loadModels()
  await expect(picker.getByRole("slider")).toBeEnabled()
  expect(await picker.boundingBox()).toEqual(pendingPicker)
})

test("cached messages stay in place as history and composer controls arrive", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const chats = ["Editable", "Read only", "Archived", "Running", "Approval", "Question"]
  let backfill!: () => void
  let hold = false
  let resume: (() => void) | undefined
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, thread } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ id: "s", name: "Server" }] })
      if (op === "list")
        return reply({ items: chats.map((title) => ({ id: title, title, time: 1, status: "idle" })) })
      if (op !== "open" || !thread) return reply()
      // Short chat: the Edit buttons appear beside a timestamp and in an empty
      // time row. Long chats: the read-only footer changes the space at the end.
      const running = thread === "Running" || thread === "Approval" || thread === "Question"
      const readOnly = thread === "Read only" || thread === "Archived"
      const messages = Array.from({ length: thread === "Editable" ? 4 : 20 }, (_, i) => ({
        turn: running ? "active" : undefined,
        id: String(i),
        role: i % 2 ? "assistant" : "user",
        time: i === 2 ? undefined : 1000 + i,
        editable: !running && i % 2 === 0,
        final: !running && i % 2 === 1,
        message: { kind: i % 2 ? "markdown" : "text", text: thread + " line " + i },
      }))
      // The last 32 rows of a running turn may fit into just a few lines.
      const rows = running
        ? [
            ...messages,
            ...Array.from({ length: 28 }, (_, i) => ({
              id: "action" + i,
              turn: "active",
              message: { kind: "lazyAction", count: 1 },
            })),
          ]
        : messages
      const latest = thread === "Approval"
        ? { kind: "approval", id: "confirm", title: "Allow action?", choices: ["approve"] }
        : thread === "Question"
          ? {
              kind: "group",
              items: [
                { kind: "text", text: "Before continuing" },
                { kind: "input", id: "ask", questions: [{ id: "q", question: "Which?", options: [] }] },
              ],
            }
          : { kind: "lazyAction", count: 1 }
      const publish = (connecting: boolean, gap = false) =>
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: connecting,
            at: 0,
            remove: 0,
            rows: connecting
              ? []
              : gap
                ? [{ id: "next", turn: "active", message: latest }]
                : rows,
            state: {
              id: thread,
              title: thread,
              features: [],
              commands: [],
              connecting,
              connected: !connecting,
              idle: !connecting && !running,
              earlier: gap,
              loadingRecent: gap,
              loadingEarlier: gap,
              ...(!connecting && {
                turn: running ? "active" : undefined,
                editRevision: "rev",
                readOnly,
                archived: thread === "Archived",
                issue: thread === "Read only" ? "Another client owns this session." : undefined,
              }),
            },
          }),
        )
      publish(true)
      const deliver = () => {
        publish(false, running && hold)
        backfill = () => publish(false)
        reply()
      }
      if (hold) resume = deliver
      else deliver()
    })
  })
  await page.goto("/")
  const last = page.locator(".transcript article:not([data-action-group])").last()
  for (const delayed of [false, true]) {
    hold = delayed
    for (const title of chats) {
      resume = undefined
      if (isMobile) await page.getByRole("button", { name: "Open sidebar" }).click()
      await page.locator("nav .thread").filter({ hasText: title }).locator("button").first().click()
      await expect(last).toContainText(title)
      await expect(last).toBeInViewport()
      if (delayed) {
        await expect.poll(() => !!resume).toBe(true)
        await expect(page.locator(".transcript[inert]")).toBeVisible()
        const cached = await last.elementHandle()
        const top = await last.evaluate((el) => el.getBoundingClientRect().top)
        resume!()
        // A live request must be actionable even if no further pages arrive.
        if (title === "Approval" || title === "Question") {
          await expect(page.locator(".transcript[inert]")).toHaveCount(0)
          if (title === "Question") await page.getByPlaceholder("Your answer").fill("Yes")
          await expect(page.getByRole("button", { name: title === "Approval" ? "Approve" : "Submit" })).toBeEnabled()
          continue
        }
        if (title === "Running") {
          // The first page consists entirely of newer actions. Don't drop
          // the visible chat while the server fetches the missing history.
          await expect(page.locator("footer")).toContainText("Working")
          await expect(page.locator(".transcript[inert]")).toBeVisible()
          expect(await cached!.evaluate((el) => el.isConnected)).toBe(true)
          backfill()
          await expect(page.locator(".transcript")).toContainText("Run 29 actions")
        }
        await expect(page.locator(".transcript[inert]")).toHaveCount(0)
        expect(await cached!.evaluate((el) => el.isConnected)).toBe(true)
        const live = await last.evaluate((el) => el.getBoundingClientRect().top)
        expect.soft(live, title).toBeCloseTo(top, 0)
      }
    }
  }
})

test("a live tail without saved history leaves the last complete preview intact", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  let failed = false
  let stream!: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { id, op, view, thread } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ id: "s", name: "Server" }] })
      if (op === "list") return reply({ items: [{ id: "t", title: "Saved", time: 1, status: "idle" }] })
      if (op === "open" && thread) {
        const publish = (reset: boolean, text?: string) =>
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              reset,
              at: 0,
              remove: 0,
              state: {
                id: thread,
                title: "Saved",
                features: [],
                commands: [],
                connected: true,
                historyUnavailable: failed,
                issue: failed ? "History unavailable" : undefined,
              },
              rows: text ? [{ id: text, role: "assistant", message: { kind: "markdown", text } }] : [],
            }),
          )
        publish(true, failed ? undefined : "Full history")
        stream = () => publish(false, "Live only")
      }
      reply()
    })
  })
  const open = async (chat: boolean) => {
    if (isMobile) await page.getByRole("button", { name: "Open sidebar" }).click()
    if (chat) await page.locator("nav .thread button").first().click()
    else await page.getByRole("button", { name: "New chat", exact: true }).click()
  }
  await page.goto("/")
  await open(true)
  await expect(page.locator(".transcript:not([inert])")).toContainText("Full history")
  await open(false)
  failed = true
  await open(true)
  await expect(page.locator("footer")).toContainText("History unavailable")
  await expect(page.locator(".transcript[inert]")).toContainText("Full history")
  stream()
  await expect(page.locator(".transcript:not([inert])")).toContainText("Live only")
  await open(false)
  await page.reload()
  await open(true)
  await expect(page.locator(".transcript[inert]")).toContainText("Full history")
})
