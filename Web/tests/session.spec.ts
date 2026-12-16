import { test, expect, type Page } from "@playwright/test"

const button = (p: Page, name: string) => p.getByRole("button", { name, exact: true })
async function settings(p: Page) {
  if (await button(p, "Chat menu").count()) {
    await button(p, "Chat menu").click()
    await button(p, "Settings").click()
  } else await p.locator(".title").click()
}
async function send(p: Page, message: string) {
  await p.getByLabel("Message", { exact: true }).fill(message)
  await button(p, "Send").click()
}
test.beforeEach(async ({ page }) => {
  page.on("pageerror", (e) => {
    throw e
  })
  await page.goto("/")
  await expect(button(page, "Add photos")).toBeEnabled()
})

test("file previews and folding preserve the chat", async ({ page: p, isMobile }) => {
  await send(p, "Show the preview fixture.")
  await button(p, "fixture report").click()
  await expect(p.getByText("Dexy fetched this text from the server.")).toBeVisible()
  await button(p, "Close").click()
  await button(p, "fixture PDF").click()
  await expect(p.locator("canvas.pdf")).toHaveAttribute("width", /^[1-9]\d{2,}$/)
  await expect(p.locator("canvas.pdf")).not.toHaveAttribute("width", "300")
  await button(p, "Close").click()
  await p.getByLabel("Message", { exact: true }).fill("Draft")
  await button(p, "fixture image").click()
  const image = p.locator(".yarl__slide_image").first()
  await expect(image).toBeVisible()
  await expect.poll(() => image.evaluate((el) => (el as HTMLImageElement).naturalWidth)).toBeGreaterThan(0)
  if (isMobile)
    for (const [width, height] of [
      [466, 678],
      [669, 951],
      [951, 669],
      [466, 678],
    ]) {
      await p.setViewportSize({ width, height })
      await expect(image).toBeVisible()
      expect(await p.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width)
    }
  if (!isMobile) {
    const preview = p.getByLabel("File preview")
    await expect(p.locator("main")).toBeVisible()
    expect((await preview.boundingBox())!.x).toBeGreaterThan(700)
    await button(p, "Expand preview").click()
    await expect(p.locator("main")).not.toBeVisible()
    await button(p, "Restore preview").click()
    await expect(p.locator("main")).toBeVisible()
  }
  await button(p, "Close").click()
  await expect(p.getByLabel("Message", { exact: true })).toHaveValue("Draft")
  await expect(
    p.locator(".scroll").evaluate((el) => el.scrollWidth - el.clientWidth),
  ).resolves.toBeLessThanOrEqual(1)
  if (isMobile) await button(p, "Chat menu").click()
  await button(p, "Find in chat").click()
  await p.getByPlaceholder("Find in chat").fill("fixture PDF")
  await expect(p.locator("article.hit")).toContainText("fixture PDF")
  await button(p, "Close search").click()
})

test("model, reasoning, directory, command and interruption", async ({ page: p }) => {
  await send(p, "/model")
  await p.getByRole("combobox", { name: "Model" }).selectOption("dexy-fixture-alternate")
  await p.getByRole("combobox", { name: "Reasoning effort" }).selectOption("medium")
  const directory = p.getByLabel("Working directory")
  const path = await directory.inputValue()
  await directory.fill(path + "/alternate")
  await button(p, "Apply").click()
  await expect(button(p, "Apply")).toBeDisabled()
  await button(p, "Close").click()
  await send(p, "Dexy selection fixture")
  await expect(p.locator(".final")).toContainText("Selected dexy-fixture-alternate at medium.")
  await send(p, "/pwd")
  await expect(directory).toHaveValue(path + "/alternate")
  await button(p, "Close").click()
  await send(p, "Dexy composer hold for stop")
  await expect(p.getByText("**Interrupted reply** with details.", { exact: true })).toBeVisible()
  await button(p, "Stop").click()
  await expect(p.locator(".final strong").last()).toHaveText("Interrupted reply")
  await expect(p.getByText("You stopped this turn")).toBeVisible()
})

test("first server on launch and no backend credentials or native frames", async ({ page: p, isMobile }) => {
  const wire: string[] = []
  p.on("websocket", (ws) => ws.on("framereceived", ({ payload }) => wire.push(String(payload))))
  await p.reload()
  if (isMobile) await button(p, "Open sidebar").click()
  await expect(p.locator(".profile")).toContainText("Workspace")
  await p.locator(".profile").click()
  await button(p, "Offline").click()
  await expect(p.getByText(/couldn.t connect to the server/i)).toBeVisible()
  await p.reload()
  await expect(button(p, "Add photos")).toBeEnabled()
  if (isMobile) await button(p, "Open sidebar").click()
  await expect(p.locator(".profile")).toContainText("Workspace")
  expect(wire.join("")).not.toMatch(
    /bearerToken|accessClientSecret|ws:\/\/127|thread\/start|item\/completed|jsonrpc/,
  )
  const manifest = await (await p.request.get("/manifest.webmanifest")).json()
  expect(manifest.display).toBe("standalone")
  expect(await p.evaluate(async () => !!(await navigator.serviceWorker.ready).active)).toBe(true)
})

test("photo attachments and structured input", async ({ page: p, isMobile }) => {
  await p.locator("input[type=file]").setInputFiles(["public/icon-180.png", "public/icon-192.png"])
  await expect(p.locator(".attachments img")).toHaveCount(2)
  await button(p, "Send").click()
  await expect(p.locator(".final")).toContainText("received 2 images")
  if (!isMobile) {
    const thumbnails = p.locator("article.user img")
    const image = p.locator(".yarl__slide_image").first()
    for (const index of [0, 1]) {
      await thumbnails.nth(index).click()
      await expect
        .poll(() => image.evaluate((el) => (el as HTMLImageElement).naturalWidth))
        .toBe(index ? 192 : 180)
    }
    await button(p, "Close").click()
  }
  await send(p, "Dexy input fixture")
  await p.getByText("Use the first fixture.").click()
  await button(p, "Submit").click()
  await expect(p.locator(".final").last()).toContainText("response from local Codex")
})

test("approval and completed activity folding", async ({ page: p }) => {
  await send(p, "Dexy approval fixture")
  await button(p, "Approve").click()
  await expect(p.locator(".final")).toBeVisible()
  await settings(p)
  await p.getByLabel("Fold completed turn activities").check()
  await button(p, "Close").click()
  await p.getByText(/Activity ·/).click()
  await expect(p.locator(".final")).toBeVisible()
})

test("history, search, archive and confirmed deletion", async ({ page: p, isMobile }) => {
  const title = "A test chat " + Date.now()
  await send(p, title)
  await expect(p.locator(".final")).toBeVisible()
  await p.reload()
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Search chats").click()
  await p.getByPlaceholder("Search chats and directories").fill(title)
  const match = p.getByRole("dialog").locator(".thread").filter({ hasText: title })
  await match.locator("button").first().click()
  await expect(p.locator("article.user")).toContainText(title)
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Options for " + title).click()
  await button(p, "Archive").click()
  await expect(p.getByRole("dialog")).toHaveCount(0)
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Archives").click()
  await match.locator("button").first().click()
  await expect(p.getByText("Archived · Session details")).toBeVisible()
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Archives").click()
  await match.locator(".icon").click()
  await button(p, "Delete").click()
  await expect(p.getByText("Delete chat?")).toBeVisible()
  await button(p, "Delete").click()
  await expect(p.getByRole("dialog")).toHaveCount(0)
  await expect(p.locator(".banner")).toHaveCount(0)
})

test("retry replaces rows and retains the active draft", async ({ page: p }) => {
  const text = "Session retry " + Date.now()
  await send(p, text)
  await expect(p.locator(".final")).toBeVisible()
  await p.locator("textarea").fill("Not sent")
  await settings(p)
  await button(p, "Reconnect").click()
  await expect(button(p, "Send")).toBeEnabled()
  await expect(p.locator("article.user")).toHaveCount(1)
  await expect(p.locator(".final")).toHaveCount(1)
  await expect(p.locator("textarea")).toHaveValue("Not sent")
})

test("installable app shell cold starts offline and retains unsent work", async ({ page: p, context }) => {
  const manifest = await p.request.get("/manifest.webmanifest")
  expect(manifest.headers()["content-type"]).toContain("application/manifest+json")
  await expect.poll(() => p.evaluate(() => !!navigator.serviceWorker.controller)).toBe(true)
  const cached = await p.evaluate(
    async () =>
      await Promise.all(
        (await caches.keys()).map(async (k) =>
          (await (await caches.open(k)).keys()).map((r) => new URL(r.url).pathname),
        ),
      ),
  )
  expect(cached.flat()).toContain("/index.html")
  expect(cached.flat()).not.toContain("/ws")
  // WebKit can still reach loopback WebSockets in offline emulation.
  let offline = true
  await p.routeWebSocket("**/ws", (ws) => {
    if (offline) return ws.close()
    ws.connectToServer()
  })
  await context.setOffline(true)
  await p.reload({ waitUntil: "domcontentloaded" })
  await p.getByLabel("Offline draft").fill("Saved in memory")
  offline = false
  await context.setOffline(false)
  await expect(button(p, "Send")).toBeEnabled()
  await expect(p.getByLabel("Message", { exact: true })).toHaveValue("Saved in memory")
  await expect(p.locator(".user")).toHaveCount(0)
})

test("formatted replies include math, tables, links and code", async ({ page: p, isMobile }) => {
  await send(p, "Dexy rich text fixture")
  const reply = p.locator(".final")
  await expect(reply.locator(".katex")).toHaveCount(2)
  await expect(reply.locator(".katex-display")).toHaveCount(1)
  await expect(reply.getByRole("link", { name: "reference" })).toHaveAttribute("href", "https://example.com/")
  await expect(reply.getByRole("cell", { name: "42" })).toBeVisible()
  await expect(reply.locator("pre code")).toHaveText("print(42)")
  if (isMobile) {
    await button(p, "Sources").click()
    await expect(p.locator(".reply-sources-menu a")).toHaveAttribute("href", "https://example.com/")
    await p.keyboard.press("Escape")
    const bubble = p.locator("article.user button.plain")
    await bubble.tap()
    await expect(p.locator("article.user .time")).toBeVisible()
    await bubble.tap()
    await expect(p.locator("article.user .time")).toHaveCount(0)
  }
})

test("composer reasoning menu and profile menu stay anchored", async ({ page: p, isMobile }) => {
  const model = button(p, "Model and reasoning")
  await model.click()
  const slider = p.getByRole("slider", { name: "Reasoning effort" })
  await expect(slider).toHaveAttribute("aria-valuetext", "High")
  await slider.press("ArrowLeft")
  if (isMobile) {
    await expect(button(p, "Session settings")).toContainText("Medium")
    await slider.press("ArrowRight")
    await expect(button(p, "Session settings")).toContainText("High")
  } else {
    await expect(model).toContainText("Medium")
    await button(p, "Reset reasoning effort").click()
    await expect(model).toContainText("High")
  }
  await button(p, "Session settings").click()
  await expect(p.getByLabel("Working directory")).toBeVisible()
  await button(p, "Close").click()
  if (isMobile) await button(p, "Open sidebar").click()
  const profile = button(p, "Profile and servers")
  await expect(profile.locator(".dot.online")).toBeVisible()
  await profile.click()
  const menu = p.locator(".profile-menu")
  expect((await menu.boundingBox())!.y).toBeLessThan((await profile.boundingBox())!.y)
  await button(p, "Settings").click()
  await expect(p.getByText(/Ready for offline launch/)).toBeVisible()
})

test("profile and session stay on the same server if assignments reorder", async ({ page: p, isMobile }) => {
  await p.getByLabel("Message", { exact: true }).fill("Draft before server restart")
  let reordered = false
  await p.routeWebSocket("**/ws", (ws) => {
    const backend = ws.connectToServer()
    backend.onMessage((raw) => {
      const data = JSON.parse(String(raw))
      if (data.result?.items?.[0]?.name === "Workspace") {
        data.result.items.reverse()
        reordered = true
      }
      ws.send(JSON.stringify(data))
    })
  })
  await p.evaluate(() => window.dispatchEvent(new Event("offline")))
  await expect.poll(() => reordered).toBe(true)
  await expect(button(p, "Send")).toBeEnabled()
  await expect(p.getByLabel("Message", { exact: true })).toHaveValue("Draft before server restart")
  if (isMobile) await button(p, "Open sidebar").click()
  await expect(p.locator(".profile")).toContainText("Workspace")
})

test("reconnecting resumes a saved chat once", async ({ page: p }) => {
  const text = "Resume chat " + Date.now()
  await send(p, text)
  await expect(p.locator(".final")).toBeVisible()
  await p.getByLabel("Message", { exact: true }).fill("Still editing")
  await p.evaluate(() => window.dispatchEvent(new Event("offline")))
  await expect(p.getByRole("status")).toContainText("Reconnecting")
  await expect(button(p, "Send")).toBeEnabled()
  await expect(p.locator("article.user")).toHaveText(new RegExp(text))
  await expect(p.locator(".final")).toHaveCount(1)
  await expect(p.getByLabel("Message", { exact: true })).toHaveValue("Still editing")
})

test("phone composer stays at the bottom with a draft through keyboard and Duo pose changes", async ({
  page: p,
  isMobile,
}) => {
  test.skip(!isMobile)
  // Model the CSS safe-area values observed in the installed Duo window.
  await p.addStyleTag({
    content: `
    :root { --right:84px; --bottom:34px; --bottom-gap:max(24px,calc(var(--bottom) - 10px)) }
    @media(min-width:600px){:root { --right:0px }}
  `,
  })
  const chat = p.getByLabel("Message", { exact: true })
  const box = p.locator(".composer")
  await p.setViewportSize({ width: 466, height: 678 })
  await expect(p.locator("html")).toHaveAttribute("data-side", "")
  await expect.poll(() => box.boundingBox()).toMatchObject({ x: 24, y: 608, width: 352, height: 46 })
  const menu = button(p, "Open sidebar")
  expect((await menu.boundingBox())!.x).toBeGreaterThan(382)
  await chat.fill("Keep this draft")
  await p.evaluate(() => {
    Object.defineProperty(visualViewport, "height", { configurable: true, value: 305 })
    visualViewport!.dispatchEvent(new Event("resize"))
  })
  await expect.poll(() => box.boundingBox()).toMatchObject({ y: 251, height: 46 })
  await p.evaluate(() => {
    Object.defineProperty(visualViewport, "height", { configurable: true, value: -33554432 })
    visualViewport!.dispatchEvent(new Event("resize"))
  })
  await expect.poll(() => box.boundingBox()).toMatchObject({ y: 608 })
  await chat.blur()
  for (const [width, height] of [
    [669, 951],
    [951, 669],
    [466, 678],
  ]) {
    await p.setViewportSize({ width, height })
    await expect
      .poll(async () => {
        const rect = (await box.boundingBox())!
        return height - rect.y - rect.height
      })
      .toBe(24)
    await expect(chat).toHaveValue("Keep this draft")
    if (width > 600) expect((await menu.boundingBox())!.x).toBeLessThan(40)
  }
  await chat.fill("a\nb\nc\nd")
  await expect.poll(async () => (await box.boundingBox())!.height).toBeGreaterThan(100)
  await expect
    .poll(async () => {
      const rect = (await box.boundingBox())!
      return rect.y + rect.height
    })
    .toBe(654)
  await chat.fill("")
  await expect.poll(() => box.boundingBox()).toMatchObject({ y: 608, height: 46 })
})

test("system appearance changes in place and explicit overrides persist", async ({ page: p }) => {
  const root = p.locator("html")
  await p.emulateMedia({ colorScheme: "dark" })
  await expect(root).toHaveCSS("background-color", "rgb(0, 0, 0)")
  await settings(p)
  const appearance = p.getByLabel("Appearance")
  await expect(appearance).toHaveValue("system")
  await p.emulateMedia({ colorScheme: "light" })
  await expect(root).toHaveCSS("background-color", "rgb(255, 255, 255)")
  await appearance.selectOption("dark")
  await expect(root).toHaveCSS("background-color", "rgb(0, 0, 0)")
  await expect(p.locator('meta[name="theme-color"]').first()).toHaveAttribute("content", "#000000")
  await p.reload()
  await expect(root).toHaveAttribute("data-theme", "dark")
  await expect(root).toHaveCSS("background-color", "rgb(0, 0, 0)")
  await settings(p)
  await appearance.selectOption("system")
  await expect(root).toHaveCSS("background-color", "rgb(255, 255, 255)")
})
