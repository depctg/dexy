import { test, expect, type Page, type WebSocketRoute } from "@playwright/test"

const button = (page: Page, name: string) => page.getByRole("button", { name, exact: true })
const message = (page: Page) => page.getByRole("textbox", { name: "Message", exact: true })
const file = { name: "draft.txt", mimeType: "text/plain", buffer: Buffer.from("keep me") }

async function chat(page: Page) {
  const requests: { socket: number; op: string; thread?: string; temporary?: boolean; target?: string }[] = []
  const sockets: WebSocketRoute[] = []
  const items = [{ id: "parent", title: "Original" }]
  let fork!: (error?: string) => void
  let finish!: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    const socket = sockets.push(ws) - 1
    const publish = (id: string, view: number, text: string, turn?: string) =>
      ws.send(
        JSON.stringify({
          event: "state",
          view,
          reset: true,
          at: 0,
          remove: 0,
          state: {
            id,
            title: items.find((t) => t.id === id)?.title || "Temporary",
            connected: true,
            idle: !turn,
            turn,
            commands: [],
            features: ["fork", "attachments", "files", "steer"],
          },
          rows: text ? [{ id: "row", role: "user", message: { kind: "text", text } }] : [],
        }),
      )
    ws.onMessage((raw) => {
      const request = JSON.parse(String(raw))
      requests.push({ socket, ...request })
      const { id, op, thread, temporary, view } = request
      const reply = (result: unknown = {}, error?: string) => ws.send(JSON.stringify({ id, result, error }))
      if (op === "targets") reply({ items: [{ id: "workspace", name: "Workspace" }] })
      else if (op === "list") reply({ items })
      else if (op === "open") {
        const current = thread || (view === 0 ? "parent" : "new")
        publish(
          current,
          view,
          current === "new" ? "" : "Shared context",
          current === "parent" ? "work" : undefined,
        )
        finish = () => publish(current, view, "Parent finished")
        reply()
      } else if (op === "fork" && temporary) {
        publish("side", 0, "")
        reply({ id: "side" })
      } else if (op === "fork") {
        fork = (error) => {
          if (!error) items.unshift({ id: "branch", title: "Saved fork" })
          reply({ id: "branch" }, error)
        }
      } else if (op === "send") {
        publish(thread, 0, "Answered " + request.value)
        reply({ accepted: true })
      } else reply()
    })
  })
  await page.goto("/")
  await expect(button(page, "Fork")).toBeEnabled()
  await message(page).fill("Parent draft")
  await page.locator('input[type="file"]').setInputFiles(file)
  await expect(button(page, "Remove draft.txt")).toBeVisible()
  return { requests, sockets, finish: () => finish(), fork: (error?: string) => fork(error) }
}

test.beforeEach(async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  page.on("pageerror", (error) => {
    throw error
  })
})

test("Fork opens a saved branch and restores the parent's latest draft and file on return", async ({
  page,
  isMobile,
}) => {
  const mock = await chat(page)
  await button(page, "Fork").click()
  await expect
    .poll(() => mock.requests.find((r) => r.op === "fork"))
    .toMatchObject({ socket: 0, thread: "parent" })
  await expect(button(page, "Fork")).toBeDisabled()
  await message(page).fill("Latest parent draft")
  mock.fork()
  await expect(page.locator(".top .title")).toContainText("Saved fork")
  await expect(page.locator("article")).toContainText("Shared context")
  await expect(message(page)).toHaveValue("")
  await expect(button(page, "Remove draft.txt")).toHaveCount(0)
  expect(mock.requests.find((r) => r.op === "fork")?.temporary).toBeFalsy()
  if (isMobile) await button(page, "Open sidebar").click()
  await button(page, "Original").click()
  await expect(message(page)).toHaveValue("Latest parent draft")
  await expect(button(page, "Remove draft.txt")).toBeVisible()
})

test("Fork failures and late responses never replace the current chat", async ({ page, isMobile }) => {
  const mock = await chat(page)
  await button(page, "Fork").click()
  await expect.poll(() => mock.requests.filter((r) => r.op === "fork")).toHaveLength(1)
  mock.fork("Fork unavailable")
  await expect(page.getByText("Fork unavailable")).toBeVisible()
  await expect(message(page)).toHaveValue("Parent draft")
  await button(page, "Fork").click()
  await expect.poll(() => mock.requests.filter((r) => r.op === "fork")).toHaveLength(2)
  if (isMobile) await button(page, "Open sidebar").click()
  await button(page, "New chat").click()
  await message(page).fill("Different chat")
  mock.fork()
  await expect.poll(() => mock.requests.filter((r) => r.op === "list").length).toBeGreaterThan(1)
  await expect(message(page)).toHaveValue("Different chat")
  await expect(button(page, "Fork")).toBeDisabled()
})

test("BTW stays separate while the main turn finishes and never reconnects a temporary chat", async ({
  page,
  isMobile,
}) => {
  const mock = await chat(page)
  await button(page, "Chat menu").click()
  await button(page, "BTW").click()
  const side = page.getByRole("main")
  await expect(page.getByRole("dialog")).toHaveCount(0)
  await expect(side.getByText("Temporary chat")).toBeVisible()
  await expect(button(page, "Fork")).toBeDisabled()
  await expect(side.getByText("Shared context")).toHaveCount(0)
  await expect(side.getByRole("textbox")).toHaveValue("")
  await expect(side.getByText("draft.txt")).toHaveCount(0)
  for (const question of ["First", "Follow-up"]) {
    await side.getByRole("textbox").fill(question)
    await side.getByRole("button", { name: "Send", exact: true }).click()
    await expect(side.getByText("Answered " + question)).toBeVisible()
  }
  expect(mock.requests.filter((r) => r.socket === 1)).toMatchObject([
    { op: "select", target: "workspace" },
    { op: "fork", thread: "parent", temporary: true },
    { op: "send", thread: "side", value: "First", files: [] },
    { op: "send", thread: "side", value: "Follow-up", files: [] },
  ])
  mock.finish()
  await side.getByRole("textbox").fill("Unsent side draft")
  await mock.sockets[1].close()
  await expect(side.getByRole("alert")).toContainText("disconnected")
  await expect(side.getByRole("textbox")).toHaveValue("Unsent side draft")
  await expect(side.getByRole("button", { name: "Send", exact: true })).toBeDisabled()
  await button(page, "← Original chat").click()
  await expect(page.getByText("Parent finished")).toBeVisible()
  await expect(message(page)).toHaveValue("Parent draft")
  await expect(button(page, "Remove draft.txt")).toBeVisible()
  if (isMobile) await button(page, "Open sidebar").click()
  await expect(page.locator("nav").getByRole("button", { name: "Original", exact: true })).toBeVisible()
  await expect(page.locator("nav")).not.toContainText("Temporary")
  expect(mock.sockets).toHaveLength(2)
})

test("Leaving BTW from the sidebar keeps the hidden parent draft and file", async ({ page, isMobile }) => {
  await chat(page)
  await button(page, "Chat menu").click()
  await button(page, "BTW").click()
  await expect(page.getByText("Temporary chat")).toBeVisible()
  await message(page).fill("Temporary draft")
  await button(page, "Chat menu").click()
  await expect(page.getByRole("dialog").getByRole("button", { name: "BTW" })).toBeDisabled()
  await button(page, "Settings").click()
  await expect(page.getByRole("button", { name: /Notifications/ })).toBeDisabled()
  await expect(page.getByRole("button", { name: /Reconnect/ })).toBeDisabled()
  await button(page, "Close").click()
  if (isMobile) await button(page, "Open sidebar").click()
  await button(page, "New chat").click()
  await expect(message(page)).toHaveValue("")
  if (isMobile) await button(page, "Open sidebar").click()
  await button(page, "Original").click()
  await expect(message(page)).toHaveValue("Parent draft")
  await expect(button(page, "Remove draft.txt")).toBeVisible()
})
