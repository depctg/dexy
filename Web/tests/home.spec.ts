import { expect, test, type WebSocketRoute } from "@playwright/test"

test("Home merges independent server lists and routes identical chat IDs to their owners", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const targets = ["Workspace", "Studio", "Remote"].map((name) => ({ id: name, name }))
  const requests: string[] = []
  let active!: WebSocketRoute
  let remoteList!: WebSocketRoute
  let offline = true
  let studioTitle = "Shared"
  await page.routeWebSocket("**/ws", (ws) => {
    let server = "Workspace"
    ws.onMessage((raw) => {
      const { id, op, target, thread, view, archived, cursor, value, home } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: targets })
      if (op === "select") server = target
      if (op === "list") {
        if (server === "Remote" && home) remoteList = ws
        if (server === "Studio" && !home) requests.push("Studio/list")
        if (server === "Remote" && offline) return ws.send(JSON.stringify({ id, error: "Unavailable" }))
        const common = { id: "shared", directory: "/project", status: "idle" }
        if (archived) return reply({ items: [{ ...common, title: "Archive", time: 1 }] })
        if (server === "Workspace") {
          const items = Array.from({ length: 30 }, (_, i) => ({
            ...common,
            id: i ? String(i) : "shared",
            title: i ? "Chat " + i : "Shared",
            time: 100 - i,
          }))
          if (cursor) return reply({ items: [{ ...common, id: "old", title: "Older", time: 2 }] })
          return reply({ items, canRename: true, cursor: "next" })
        }
        const title = server === "Studio" ? studioTitle : "Recovered"
        return reply({ items: [{ ...common, title, time: 101 }], canRename: true })
      }
      requests.push([server, op, thread].join("/"))
      if (op === "rename" && server === "Studio") studioTitle = value
      if (op === "open") {
        if (value) requests.push(server + "/directory/" + value)
        active = ws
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
              archived: !!archived,
              idle: true,
              commands: [],
              features: ["attachments", "files"],
            },
            rows: thread ? [{ id: "user", role: "user", message: { kind: "text", text: server } }] : [],
          }),
        )
      }
      reply()
    })
  })
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  const menu = button("Profile and servers")
  const sidebar = async () => {
    if (isMobile) await button("Open sidebar").click()
  }
  const draft = page.getByLabel("Message", { exact: true })
  const rows = page.locator("nav .thread")
  await page.goto("/")
  await draft.fill("Keep me")
  await sidebar()
  if (isMobile) {
    await button("Home").tap()
    await expect(page.locator("nav")).toBeHidden()
    await sidebar()
  } else await button("Roxy Home").locator("img").click()
  await expect(menu).toContainText("2 of 3 online")
  expect(requests.filter((request) => request === "Workspace/unlist/")).toHaveLength(1)
  await expect(rows).toHaveCount(30)
  await expect(rows.nth(0)).toContainText("Studio")
  await expect(rows.nth(1)).toContainText("Workspace")
  await button("Show more").click()
  await expect(rows).toHaveCount(32)
  await button("Options for Shared on Studio").click()
  await button("Rename").click()
  await page.getByLabel("Chat name").fill("Updated")
  await button("Save").click()
  await expect(rows.first()).toContainText("Updated")
  expect(requests).toContain("Studio/rename/shared")
  await expect(draft).toHaveValue("Keep me")
  await rows.nth(1).locator("button").first().click()
  await expect(page.locator("article.user")).toHaveText(/Workspace/)
  await draft.fill("Stay on Workspace")
  await page.locator("input[type=file]").setInputFiles({
    name: "notes.txt",
    mimeType: "text/plain",
    buffer: Buffer.from("Workspace only"),
  })
  await expect(button("Remove notes.txt")).toBeVisible()
  await sidebar()
  await rows.first().locator("button").first().click()
  await expect(page.locator("article.user")).toHaveText(/Studio/)
  await expect(draft).toHaveValue("")
  await expect(button("Remove notes.txt")).toHaveCount(0)
  await draft.fill("Stay on Studio")
  const openCount = () => requests.filter((s) => s === "Studio/open/shared").length
  expect(openCount()).toBe(1)
  await active.close()
  await expect.poll(openCount).toBe(2)
  expect(requests).not.toContain("Studio/list")
  await expect(draft).toHaveValue("Stay on Studio")
  await sidebar()
  await expect(rows).toHaveCount(32)
  await expect(page.locator("nav .thread.selected")).toContainText("Studio")
  await rows.nth(1).locator("button").first().click()
  await expect(draft).toHaveValue("Stay on Workspace")
  await expect(button("Remove notes.txt")).toBeVisible()
  await sidebar()
  await rows.first().locator("button").first().click()
  await expect(draft).toHaveValue("Stay on Studio")
  await expect(button("Remove notes.txt")).toHaveCount(0)
  await sidebar()
  await button("Projects").click()
  await expect(page.locator(".option strong")).toHaveText(["Studio · /project", "Workspace · /project"])
  await page.locator(".option").filter({ hasText: "Studio · /project" }).getByText("Pin").click()
  await button("Close").click()
  const project = button("Studio · project")
  const create = button("New chat in /project on Studio")
  await expect(project).toBeVisible()
  if (isMobile) await expect(create).toHaveCount(0)
  else {
    await page.mouse.move(600, 100)
    await expect(create).toHaveCSS("opacity", "0")
    await project.hover()
    await expect(create).toHaveCSS("opacity", "1")
    await project.focus()
    await page.mouse.move(600, 100)
    await page.keyboard.press("Tab")
    await expect(create).toBeFocused()
    await expect(create).toHaveCSS("opacity", "1")
  }
  await button("Archives").click()
  await expect(page.locator("dialog .thread")).toHaveCount(2)
  await button("Close").click()
  await button("New chat").click()
  await expect(page.getByRole("button", { name: /Remote/ })).toBeDisabled()
  await button("Workspace").click()
  await expect(page.locator(".top .title")).toHaveText("Workspace")
  await expect(draft).toHaveValue("")
  if (!isMobile) {
    await project.hover()
    await create.click()
    await expect
      .poll(() => requests.filter((r) => r.includes("/directory/")))
      .toEqual(["Studio/directory//project"])
    await expect(page.locator(".top .title")).toHaveText("Studio")
    await project.click()
    await button("Unpin").click()
    await button("Close").click()
    await expect(project).toHaveCount(0)
  }
  offline = false
  await sidebar()
  await expect(menu).toContainText("3 of 3 online")
  // Only the upstream list socket was lost. The active Roxy chat stays connected.
  const remoteRows = rows.filter({ hasText: "Recovered" })
  await expect(remoteRows).toHaveCount(1)
  offline = true
  remoteList.send(JSON.stringify({ event: "sessions", target: "Remote", unavailable: true }))
  await expect(menu).toContainText("2 of 3 online")
  await expect(remoteRows).toHaveCount(0)
  await button("New chat").click()
  await expect(page.getByRole("button", { name: /Remote/ })).toBeDisabled()
  await button("Close").click()
  offline = false
  await expect(menu).toContainText("3 of 3 online")
  await expect(remoteRows).toHaveCount(1)
  await page.reload()
  await sidebar()
  await expect(menu).toContainText("Home")
  await expect(rows.first()).toContainText("Studio")
  await menu.click()
  await button("Studio").click()
  await sidebar()
  await expect(menu).toContainText("Studio")
  await expect(rows).toHaveCount(1)
})

test("Home follows real session changes while another assignment is offline", async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  await page.goto("/")
  await expect(button("Add files")).toBeEnabled()
  if (isMobile) await button("Open sidebar").click()
  await button("Profile and servers").click()
  await page.locator(".profile-menu").getByRole("button", { name: "Home" }).click()
  if (isMobile) {
    await expect(page.locator("nav")).toBeHidden()
    await button("Open sidebar").click()
  }
  await expect(button("Profile and servers")).toContainText("1 of 2 online")
  if (isMobile) await button("Close sidebar").click()
  const title = "Home test " + Date.now()
  await page.getByLabel("Message", { exact: true }).fill(title)
  await button("Send").click()
  await expect(page.locator(".final")).toBeVisible()
  if (isMobile) await button("Open sidebar").click()
  const row = page.locator("nav .thread").filter({ hasText: title })
  await expect(row).toContainText("Workspace")
  await button("Options for " + title + " on Workspace").click()
  await button("Archive").click()
  await expect(row).toHaveCount(0)
  if (isMobile) await button("Open sidebar").click()
  await button("Archives").click()
  await expect(page.locator("dialog .thread").filter({ hasText: title })).toContainText("Workspace")
})
