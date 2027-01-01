import { test, expect, type Page } from "@playwright/test"

const button = (p: Page, name: string) => p.getByRole("button", { name, exact: true })
const setVisible = (p: Page, height: number, top: number) =>
  p.evaluate(
    ({ height, top }) => {
      Object.defineProperties(visualViewport, {
        height: { configurable: true, value: height },
        offsetTop: { configurable: true, value: top },
      })
      visualViewport!.dispatchEvent(new Event("resize"))
      visualViewport!.dispatchEvent(new Event("scroll"))
    },
    { height, top },
  )

async function settings(p: Page) {
  if (await button(p, "Open sidebar").isVisible()) await button(p, "Open sidebar").click()
  await button(p, "Profile and servers").click()
  await button(p, "Settings").click()
}
async function send(p: Page, message: string) {
  await p.getByLabel("Message", { exact: true }).fill(message)
  await button(p, "Send").click()
}
test.beforeEach(async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  page.on("pageerror", (e) => {
    throw e
  })
  await page.goto("/")
  await expect(button(page, "Add files")).toBeEnabled()
})

test("file previews and folding preserve the chat", async ({ page: p, isMobile }) => {
  await send(p, "Show the preview fixture.")
  await button(p, "fixture report").click()
  await expect(p.getByText("Dexy fetched this text from the server.")).toBeVisible()
  await button(p, "Close").click()
  await button(p, "fixture PDF").click()
  const canvas = p.locator("canvas.pdf")
  const resolution = () =>
    canvas.evaluate((e) =>
      Math.abs(
        (e as HTMLCanvasElement).width - Math.round(e.getBoundingClientRect().width * devicePixelRatio),
      ),
    )
  await expect.poll(resolution).toBeLessThanOrEqual(1)
  const initialWidth = (await canvas.boundingBox())!.width
  const viewport = p.viewportSize()!
  if (isMobile) await p.setViewportSize({ width: 669, height: 951 })
  else await button(p, "Expand preview").click()
  await expect.poll(async () => (await canvas.boundingBox())!.width).toBeGreaterThan(initialWidth)
  await expect.poll(resolution).toBeLessThanOrEqual(1)
  if (isMobile) await p.setViewportSize(viewport)
  else await button(p, "Restore preview").click()
  await expect.poll(resolution).toBeLessThanOrEqual(1)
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
  await button(p, "Find in chat").click()
  await p.getByPlaceholder("Find in chat").fill("fixture PDF")
  await expect(p.locator("article.hit")).toContainText("fixture PDF")
  await button(p, "Close search").click()
})

const newWithSettings = "New chat with current settings"

test("New chat, Fork and Find stay in the toolbar", async ({ page: p, isMobile }) => {
  const group = p.getByRole("group", { name: "Chat actions" })
  for (const name of [newWithSettings, "Fork", "Find in chat"])
    await expect(group.getByRole("button", { name })).toBeInViewport({ ratio: 1 })
  if (isMobile) {
    await expect(group.getByRole("button")).toHaveCount(4)
    await button(p, "Chat menu").click()
    const menu = p.getByRole("dialog", { name: "Chat menu" })
    await expect(menu.getByRole("button", { name: /Fork|Find in chat|New chat/ })).toHaveCount(0)
  } else {
    await expect(button(p, "Chat menu")).toBeHidden()
    await expect(p.locator(".brand, .top .title")).toHaveText(["Roxy", "Roxy"])
    await expect(button(p, "Roxy")).toHaveCount(0)
    await expect(p.locator(".brand svg, .top .title svg")).toHaveCount(0)
  }
  await expect(button(p, "BTW")).toBeDisabled()
  await expect(button(p, "Share chat")).toBeHidden()
  await expect(button(p, "Outputs and sources")).toBeHidden()
  await button(p, "Session settings").click()
  await expect(p.getByRole("dialog", { name: "Session settings" })).toBeVisible()
  await expect(p.getByRole("textbox", { name: "Working directory" })).toBeVisible()
})

test("toolbar New chat keeps the live settings and leaves the original draft in Home", async ({
  page: p,
  isMobile,
}) => {
  const original = "Source chat " + Date.now()
  await send(p, original)
  await expect(p.locator(".final")).toBeVisible()
  await send(p, "/model")
  const directory = p.getByRole("textbox", { name: "Working directory" })
  const permissions = p.getByRole("combobox", { name: "Permissions" })
  const effort = p.getByRole("combobox", { name: "Reasoning effort" })
  const next = (await directory.inputValue()) + "/alternate"
  await directory.fill(next)
  await button(p, "Apply").click()
  await expect(button(p, "Apply")).toBeDisabled()
  await permissions.selectOption(":workspace")
  await expect(permissions).toHaveValue(":workspace")
  await p.getByRole("combobox", { name: "Model" }).selectOption("dexy-fixture-alternate")
  await effort.selectOption("medium")
  await expect(effort).toHaveValue("medium")
  await button(p, "Close").click()

  const input = p.getByLabel("Message", { exact: true })
  await input.fill("Original draft")
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Profile and servers").click()
  await p.locator(".profile-menu").getByRole("button", { name: "Home" }).click()
  await expect(p.locator(".top .title")).toContainText("Workspace")
  await button(p, newWithSettings).click()
  await expect(p.locator(".welcome")).toBeVisible()
  await expect(p.locator("article")).toHaveCount(0)
  await expect(input).toHaveValue("")
  await expect(p.locator(".top .title")).toContainText("Workspace")
  // Before its first turn, the empty child cannot be resumed by thread ID.
  await input.fill("/status")
  await expect(button(p, "Send")).toBeEnabled()
  await p.evaluate(() => window.dispatchEvent(new Event("offline")))
  await expect(button(p, "Send")).toBeDisabled()
  await expect(button(p, "Send")).toBeEnabled()
  await expect(input).toHaveValue("/status")
  await button(p, "Send").click()
  await expect(directory).toHaveValue(next)
  await expect(permissions).toHaveValue(":workspace")
  await expect(effort).toHaveValue("medium")
  await expect(p.getByRole("dialog").getByText("Approval policy").locator("..")).toContainText("On request")
  await button(p, "Close").click()
  await send(p, "Dexy selection fixture")
  await expect(p.locator(".final")).toHaveText(/Selected dexy-fixture-alternate at medium/)
  await expect(p.locator("article.user")).toHaveCount(1)
  if (isMobile) await button(p, "Open sidebar").click()
  await p.locator("nav .thread").filter({ hasText: original }).locator("button").first().click()
  await expect(input).toHaveValue("Original draft")
})

test("desktop chat actions stay available between two open panes", async ({ page: p, isMobile }) => {
  test.skip(!!isMobile)
  await p.setViewportSize({ width: 940, height: 660 })
  await send(p, "Show the preview fixture.")
  await button(p, "fixture image").click()
  const actions = ["BTW", "Notify when finished", "Share chat", "Outputs and sources", "Session settings"]
  const checkInline = async () => {
    await expect(button(p, "Chat menu")).toBeHidden()
    const group = p.getByRole("group", { name: "Chat actions" })
    for (const name of actions) await expect(group.getByRole("button", { name })).toBeInViewport({ ratio: 1 })
  }
  await checkInline()
  await button(p, "Open sidebar").click()
  await expect(p.getByLabel("File preview")).toBeVisible()
  await expect(button(p, "Close sidebar")).toBeVisible()
  for (const action of [newWithSettings, "Fork", "Find in chat"])
    await expect(button(p, action)).toBeInViewport({ ratio: 1 })
  await button(p, "Chat menu").click()
  for (const action of actions) await expect(button(p, action)).toBeInViewport({ ratio: 1 })
  await p.setViewportSize({ width: 1456, height: 868 })
  await checkInline()
  await expect(p.getByRole("dialog", { name: "Chat menu" })).toBeHidden()
  await button(p, "Outputs and sources").click()
  await expect(button(p, "Outputs and sources")).toHaveAttribute("aria-pressed", "true")
  await button(p, "Close outputs").click()
  await expect(p.locator(".files")).toBeHidden()
})

test("menus and sheets follow changing safe areas and the visible viewport", async ({
  page: p,
  isMobile,
}) => {
  test.skip(!isMobile)
  await p.setViewportSize({ width: 466, height: 678 })
  await p.addStyleTag({ content: ":root{--right:84px;--bottom:34px}" })
  const side = 466 - 84
  const rightEdge = async (selector: string) =>
    p.locator(selector).evaluate((el) => el.getBoundingClientRect().right)
  for (const name of ["Open sidebar", newWithSettings, "Fork", "Find in chat", "Chat menu"]) {
    await expect(button(p, name)).toBeInViewport({ ratio: 1 })
    expect((await button(p, name).boundingBox())!.x).toBeGreaterThanOrEqual(side)
  }
  await p.getByLabel("Message", { exact: true }).focus()
  await p.getByRole("button", { name: /Permissions / }).click()
  await expect.poll(() => rightEdge("dialog.choice-sheet")).toBeLessThanOrEqual(side)
  await button(p, "Close").click()
  await button(p, "Chat menu").click()
  await expect.poll(() => rightEdge(".more-menu")).toBeLessThanOrEqual(side)
  await button(p, "Session settings").click()
  await expect.poll(() => rightEdge("dialog")).toBeLessThanOrEqual(side)
  await expect.poll(async () => (await button(p, "Close").boundingBox())!.x).toBeGreaterThanOrEqual(side)
  await button(p, "Close").click()
  await send(p, "Show the preview fixture.")
  await button(p, "fixture image").click()
  await expect.poll(async () => (await button(p, "Close").boundingBox())?.x).toBeGreaterThanOrEqual(side)
  await button(p, "Close").click()
  await button(p, "Chat menu").click()
  await button(p, "Outputs and sources").click()
  await expect.poll(() => rightEdge(".files")).toBeLessThanOrEqual(side)
  await button(p, "Close outputs").click()
  await settings(p)
  await expect.poll(() => rightEdge("dialog")).toBeLessThanOrEqual(side)
  await expect.poll(async () => (await button(p, "Close").boundingBox())!.x).toBeGreaterThanOrEqual(side)
  await button(p, "Close").click()
  await button(p, "Search chats").click()
  const search = p.getByPlaceholder("Search chats and directories")
  await search.fill("fixture")
  await p.setViewportSize({ width: 678, height: 466 })
  await p.addStyleTag({ content: ":root{--left:84px;--right:0px}" })
  await setVisible(p, 305, 70)
  const sheet = p.getByRole("dialog")
  await expect
    .poll(async () =>
      sheet.evaluate((el) => {
        const r = el.getBoundingClientRect()
        return r.left >= 84 && r.right <= 678 && r.top >= 70 && r.bottom <= 375
      }),
    )
    .toBe(true)
  const before = await sheet.boundingBox()
  await search.blur()
  expect(await sheet.boundingBox()).toEqual(before)
  await button(p, "Close").click()
})

test("Projects follows the current working directory in Home and on the original server", async ({
  page: p,
  isMobile,
}) => {
  const title = "Move project " + Date.now()
  await send(p, title)
  await expect(p.locator(".final")).toBeVisible()

  const observer = await p.context().newPage()
  if (isMobile)
    await observer.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  await observer.goto("/")
  if (isMobile) await button(observer, "Open sidebar").click()
  await button(observer, "Profile and servers").click()
  await observer.locator(".profile-menu").getByRole("button", { name: "Home" }).click()
  if (isMobile) await button(observer, "Open sidebar").click()
  await button(observer, "Projects").click()
  const group = (page: Page) =>
    page.locator("dialog .thread").filter({ hasText: title }).locator("..").locator(".option strong")
  await expect(group(observer)).toHaveText(/workspace$/)

  await send(p, "/cd")
  const directory = p.getByRole("textbox", { name: "Working directory" })
  const next = (await directory.inputValue()) + "/alternate"
  await directory.fill(next)
  await button(p, "Apply").click()
  await expect(directory).toBeHidden()
  await expect(group(observer)).toHaveText("Workspace · " + next)
  await button(observer, "Close").click()
  await button(observer, "Profile and servers").click()
  await button(observer, "Workspace").click()
  await observer.close()

  await p.reload()
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Projects").click()
  await expect(group(p)).toHaveText(next)
})

test("model, reasoning, directory, command and interruption", async ({ page: p }) => {
  await expect(p.locator(".welcome")).toBeVisible()
  await expect(p.locator("article")).toHaveCount(0)
  await send(p, "/model")
  await p.getByRole("combobox", { name: "Model" }).selectOption("dexy-fixture-alternate")
  await p.getByRole("combobox", { name: "Reasoning effort" }).selectOption("medium")
  const directory = p.getByRole("textbox", { name: "Working directory" })
  const path = await directory.inputValue()
  await directory.fill(path + "/alternate")
  await button(p, "Apply").click()
  await expect(button(p, "Apply")).toBeDisabled()
  await button(p, "Close").click()
  await send(p, "Dexy selection fixture")
  await expect(p.locator(".final")).toContainText("Selected dexy-fixture-alternate at medium.")
  await expect(p.locator(".top .title")).toContainText("Dexy selection fixture")
  await send(p, "/cd")
  await expect(p.getByRole("dialog", { name: "Workspace" })).toBeVisible()
  await expect(directory).toHaveValue(path + "/alternate")
  await button(p, "Close").click()
  await send(p, "Dexy composer hold for stop")
  await expect(p.locator(".activity .prose strong")).toHaveText("Interrupted reply")
  await expect(button(p, "Stop")).toBeEnabled()
  const message = p.getByLabel("Message", { exact: true })
  await message.fill("One more thing")
  await expect(button(p, "Send follow-up")).toBeVisible()
  await message.fill("")
  await button(p, "Stop").click()
  await expect(button(p, "Send")).toBeDisabled()
  await expect(p.locator(".final strong").last()).toHaveText("Interrupted reply")
  await expect(p.getByText("You stopped this turn")).toBeVisible()
})

test("remember the selected server while it is assigned", async ({ page: p, isMobile }) => {
  if (isMobile) await button(p, "Open sidebar").click()
  const profile = button(p, "Profile and servers")
  await expect(profile).toContainText("Workspace")
  await profile.click()
  await button(p, "Offline").click()
  const unavailable = p.getByText(/couldn.t connect to the server/i)
  await expect(unavailable).toBeVisible()
  await p.reload()
  await expect(unavailable).toBeVisible()
  if (isMobile) await button(p, "Open sidebar").click()
  await expect(profile).toContainText("Offline")

  // Removing the saved server clears the preference, even if it returns later.
  let removed = true
  await p.routeWebSocket("**/ws", (ws) => {
    const backend = ws.connectToServer()
    backend.onMessage((raw) => {
      const data = JSON.parse(String(raw))
      if (removed && data.result?.items?.[0]?.name === "Workspace") data.result.items.pop()
      ws.send(JSON.stringify(data))
    })
  })
  await p.reload()
  await expect(button(p, "Add files")).toBeEnabled()
  removed = false
  await p.reload()
  await expect(button(p, "Add files")).toBeEnabled()
  if (isMobile) await button(p, "Open sidebar").click()
  await expect(profile).toContainText("Workspace")
  await profile.click()
  await expect(button(p, "Offline")).toBeVisible()
})

test("web app manifest and no backend credentials or native frames", async ({ page: p, isMobile }) => {
  const wire: string[] = []
  p.on("websocket", (ws) => ws.on("framereceived", ({ payload }) => wire.push(String(payload))))
  await p.reload()
  if (isMobile) await button(p, "Open sidebar").click()
  await expect(p.locator(".profile")).toContainText("Workspace")
  await p.locator(".profile").click()
  await button(p, "Offline").click()
  await expect(p.getByText(/couldn.t connect to the server/i)).toBeVisible()
  expect(wire.join("")).not.toMatch(
    /bearerToken|accessClientSecret|ws:\/\/127|thread\/start|item\/completed|jsonrpc/,
  )
  const manifest = await (await p.request.get("/manifest.webmanifest")).json()
  expect(manifest.display).toBe("standalone")
  await expect(p).toHaveTitle("Roxy")
  await expect(p.locator('meta[name="apple-mobile-web-app-title"]')).toHaveAttribute("content", "Roxy")
  expect(manifest.name).toBe("Roxy")
  expect(manifest.short_name).toBe("Roxy")
  expect(manifest.icons.some((icon: { purpose: string }) => icon.purpose === "maskable")).toBe(true)
  for (const { src, sizes } of manifest.icons) {
    expect(
      await p.evaluate(async (src) => {
        const image = new Image()
        image.src = src
        await image.decode()
        return image.naturalWidth + "x" + image.naturalHeight
      }, src),
    ).toBe(sizes)
  }
  expect(await p.evaluate(async () => !!(await navigator.serviceWorker.ready).active)).toBe(true)
})

async function checkUploadTitle(p: Page, isMobile: boolean, title: string) {
  await expect(p.locator(".title.titled .truncate")).toHaveText(title)
  await p.reload()
  if (isMobile) await button(p, "Open sidebar").click()
  const latest = p.locator("nav .thread button:first-child .truncate").first()
  await expect(latest).toHaveText(title)
  await latest.click()
  await expect(p.locator(".title.titled .truncate")).toHaveText(title)
}

test("the native picker sends arbitrary files alone or with photos", async ({ page: p, isMobile }) => {
  const opened = p.waitForEvent("filechooser")
  await button(p, "Add files").click()
  const chooser = await opened
  expect(chooser.isMultiple()).toBe(true)
  expect(await chooser.element().getAttribute("accept")).toBeNull()
  const binary = { name: "attachment-fixture.bin", mimeType: "", buffer: Buffer.from([0, 255, 128, 88]) }
  const empty = { name: "empty.txt", mimeType: "text/plain", buffer: Buffer.alloc(0) }
  await chooser.setFiles([binary, empty])
  await expect(p.locator(".attachments").getByText(binary.name, { exact: true })).toBeVisible()
  await button(p, "Remove " + empty.name).click()
  if (isMobile) {
    for (const width of [466, 669, 466]) {
      await p.setViewportSize({ width, height: width === 466 ? 678 : 951 })
      await expect(button(p, "Remove " + binary.name)).toBeInViewport({ ratio: 1 })
      await expect(button(p, "Send")).toBeInViewport({ ratio: 1 })
    }
  }
  await button(p, "Send").click()
  await expect(p.locator(".final")).toContainText("The attached binary matches.")
  await expect(p.locator(".attachments")).toHaveCount(0)
  await expect(p.locator("article.user .file")).toHaveText(binary.name)
  await expect(p.locator("article.user")).not.toContainText(empty.name)

  const picker = p.locator("input[type=file]")
  await picker.setInputFiles([binary, empty])
  await expect(p.locator(".attached-file")).toHaveCount(2)
  await picker.setInputFiles("public/icon-180.png")
  await expect(p.locator(".attachments img")).toHaveCount(1)
  await expect(button(p, "Add files")).toBeDisabled()
  await send(p, "Check the attachments")
  await expect(p.locator(".final").last()).toContainText("received an image. The attached binary matches.")
  await expect(p.locator("article.user").last()).toContainText(empty.name)
  await checkUploadTitle(p, isMobile, binary.name)
})

test("uploaded documents can be opened from chat and Sources", async ({ page: p, isMobile }) => {
  const note = { name: "notes.txt", mimeType: "text/plain", buffer: Buffer.from("Read my notes.") }
  const plain = "Attached file: /repo/roxy-uploads/ordinary.txt"
  await p.locator("input[type=file]").setInputFiles(note)
  await expect(p.locator(".attached-file")).toHaveText(note.name)
  await send(p, plain)
  await expect(p.locator("article.user")).toContainText(plain)
  await p.locator("article.user .file").click()
  await expect(p.locator(".preview-body")).toContainText("Read my notes.")
  await expect(p.getByRole("link", { name: "Download" })).toHaveAttribute("download", note.name)
  await button(p, "Close").click()
  if (isMobile) {
    await button(p, "Chat menu").click()
    await button(p, "Outputs and sources").click()
  }
  await p.locator(".files").getByText(note.name, { exact: true }).click()
  await expect(p.locator(".preview-body")).toContainText("Read my notes.")
  await button(p, "Close").click()
  await checkUploadTitle(p, isMobile, plain)
})

test("excess files leave existing attachments intact", async ({ page: p }) => {
  const picker = p.locator("input[type=file]")
  const file = { name: "notes.md", mimeType: "text/markdown", buffer: Buffer.from("Draft") }
  await picker.setInputFiles(file)
  await expect(p.locator(".attached-file")).toHaveText(file.name)
  await picker.setInputFiles([file, file, file])
  await expect(p.getByText("Attach up to three files")).toBeVisible()
  await picker.setInputFiles({ ...file, buffer: Buffer.alloc(6 * 1024 * 1024) })
  await expect(p.getByText("Attach up to 6 MiB in total")).toBeVisible()
  await expect(p.locator(".attached-file")).toHaveText(file.name)
})

for (const intro of [true, false]) {
  test(`inline emphasized question ${intro ? "keeps its introduction" : "replaces the duplicate"}`, async ({
    page: p,
    isMobile,
  }) => {
    const title = "Roxy inline question fixture" + (intro ? "" : " without context")
    await send(p, title)
    await expect(p.locator(".questions").getByText("Which format?")).toBeVisible()
    if (intro) await expect(p.getByText("Ready.", { exact: true })).toBeVisible()
    await expect(p.getByText("Which format?")).toHaveCount(1)
    await p.getByText("A spreadsheet.").click()
    await expect(p.locator(".final")).toContainText("response from local Codex")
    await p.reload()
    await expect(button(p, "Add files")).toBeEnabled()
    if (isMobile) await button(p, "Open sidebar").click()
    await button(p, title).first().click()
    await expect(button(p, "Add files")).toBeEnabled()
    await expect(p.locator(".questions").getByText("CSV", { exact: true })).toBeVisible()
    await expect(p.getByText("Which format?")).toHaveCount(1)
    if (intro) await expect(p.getByText("Ready.", { exact: true })).toBeVisible()
  })
}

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
  await expect(p.locator(".final").last()).toContainText("response from local Codex")
  await expect(p.getByText("Which fixture variant?")).toBeVisible()
  await expect(p.locator(".questions").getByText("First", { exact: true })).toBeVisible()
  await expect(p.getByText("Use the first fixture.")).toHaveCount(0)
})

test("approval and completed activity folding", async ({ page: p, isMobile }) => {
  await send(p, "Dexy approval fixture")
  await button(p, "Approve").click()
  await expect(p.locator(".final")).toBeVisible()
  await settings(p)
  const fold = p.getByRole("switch", { name: "Fold completed turn activities" })
  await expect(fold).not.toBeChecked()
  if (isMobile) await p.getByText("Fold completed turn activities").tap()
  else await fold.press("Space")
  await expect(fold).toBeChecked()
  await button(p, "Close").click()
  if (isMobile) await button(p, "Close sidebar").click()
  await p.getByText(/Activity ·/).click()
  await expect(p.locator(".final")).toBeVisible()
})

test("sidebar return and chat taps preserve the current draft", async ({ page: p, isMobile }) => {
  test.skip(!isMobile)
  const title = "Sidebar test " + Date.now()
  const menu = button(p, "Open sidebar")
  const item = (name: string) => p.locator("nav").getByRole("button", { name, exact: true })
  const message = p.getByLabel("Message", { exact: true })
  await send(p, title)
  await expect(p.locator(".final")).toBeVisible()
  await menu.tap()
  await item("New chat").tap()
  await expect(p.locator(".welcome")).toBeVisible()
  await menu.tap()
  await item(title).tap()
  await expect(p.locator("article.user")).toContainText(title)
  await message.fill("Unsent draft")
  await message.blur()
  for (const target of ["Close sidebar", title, "Home", "Home"]) {
    await menu.tap()
    await item(target).tap()
    await expect(p.locator("nav")).toBeHidden()
    await expect(message).toHaveValue("Unsent draft")
  }
  await menu.tap()
  await expect(item("Profile and servers")).toContainText("Home")
  await p.locator("nav .thread.selected").filter({ hasText: title }).locator("button").first().tap()
  await expect(p.locator("nav")).toBeHidden()
  await expect(message).toHaveValue("Unsent draft")
})

test("swiping opens and dismisses one phone panel at a time", async ({ page: p, isMobile }) => {
  test.skip(!isMobile)
  const swipe = (selector: string, dx: number, dy = 0) =>
    p.locator(selector).evaluate(
      (target, { dx, dy }) => {
        // Mobile WebKit doesn't expose a constructible Touch.
        const from = { identifier: 1, clientX: 200, clientY: 300 }
        const to = { ...from, clientX: from.clientX + dx, clientY: from.clientY + dy }
        target.dispatchEvent(Object.assign(new Event("touchstart", { bubbles: true }), { touches: [from] }))
        target.dispatchEvent(
          Object.assign(new Event("touchend", { bubbles: true }), { touches: [], changedTouches: [to] }),
        )
      },
      { dx, dy },
    )
  const outputs = p.getByRole("complementary", { name: "Outputs and sources" })
  const sidebar = p.locator("nav")
  const message = p.getByLabel("Message", { exact: true })
  await swipe(".welcome", -150)
  await send(p, "Dexy rich text fixture")
  await expect(p.locator(".final")).toBeVisible()
  await message.fill("Keep my draft")
  await message.blur()
  await swipe(".message", -150)
  await swipe(".final pre", -150)
  await swipe(".scroll", -100, 200)
  await expect(outputs).toBeHidden()
  await swipe(".scroll", -150)
  await expect(outputs).toBeVisible()
  await expect(sidebar).toBeHidden()
  await swipe(".files", 150)
  await expect(outputs).toBeHidden()
  await expect(sidebar).toBeHidden()
  await swipe(".scroll", 150)
  await expect(sidebar).toBeVisible()
  await swipe(".nav-list", -150)
  await expect(sidebar).toBeHidden()
  await expect(outputs).toBeHidden()
  await expect(message).toHaveValue("Keep my draft")
})

test("reading a chat preserves Recents until a new user message", async ({ page: p, isMobile }) => {
  const first = "Older " + Date.now()
  const second = "Newer " + Date.now()
  const recent = p.locator("nav .thread button:first-child .truncate")
  async function checkOrder(a: string, b: string) {
    if (isMobile) await button(p, "Open sidebar").click()
    await expect(recent.nth(0)).toHaveText(a)
    await expect(recent.nth(1)).toHaveText(b)
  }
  await send(p, first)
  await expect(p.locator(".final")).toBeVisible()
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "New chat").click()
  await expect(p.locator(".welcome")).toBeVisible()
  await send(p, second)
  await expect(p.locator(".final")).toBeVisible()
  await checkOrder(second, first)
  await recent.nth(1).click()
  await expect(p.locator("article.user")).toContainText(first)
  await checkOrder(second, first)
  if (isMobile) await button(p, "Close sidebar").click()
  await send(p, "Follow up")
  await expect(p.locator(".final")).toHaveCount(2)
  await checkOrder(first, second)
})

test("chat options rename saved chats without changing the active draft", async ({ page: p, isMobile }) => {
  const other = "Other " + Date.now()
  const active = "Current " + Date.now()
  const renamed = (title: string) => p.locator("nav").getByRole("button", { name: "Renamed " + title, exact: true })
  await send(p, other)
  await expect(p.locator(".final")).toBeVisible()
  await expect(p).toHaveTitle("Roxy - " + other)
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "New chat").click()
  await expect(p.locator(".welcome")).toBeVisible()
  await expect(p).toHaveTitle("Roxy")
  await send(p, active)
  await expect(p.locator(".final")).toBeVisible()
  await expect(p).toHaveTitle("Roxy - " + active)
  const draft = p.getByLabel("Message", { exact: true })
  await draft.fill("Unsent message")
  if (isMobile) await button(p, "Open sidebar").click()
  for (const title of [other, active]) {
    await button(p, "Options for " + title).click()
    const options = p.getByRole("dialog", { name: "Chat options" }).locator(".option")
    await expect(options).toHaveText(["Rename", "Archive", "Delete"])
    for (const option of await options.all()) {
      const gap = await option.evaluate((row) => {
        const text = document.createRange()
        text.selectNodeContents(row.lastChild!)
        return text.getBoundingClientRect().left - row.querySelector("svg")!.getBoundingClientRect().right
      })
      expect(gap).toBeGreaterThan(0)
      expect(gap).toBeLessThanOrEqual(16)
    }
    await button(p, "Rename").click()
    const name = p.getByLabel("Chat name")
    await expect(name).toHaveValue(title)
    await expect(button(p, "Save")).toBeDisabled()
    await name.fill("   ")
    await expect(button(p, "Save")).toBeDisabled()
    await name.fill("  Renamed " + title + "  ")
    await button(p, "Save").click()
    await expect(renamed(title)).toBeVisible()
  }
  if (isMobile) await button(p, "Close sidebar").click()
  await expect(p.locator(".title")).toHaveText("Renamed " + active)
  await expect(p).toHaveTitle("Roxy - Renamed " + active)
  await expect(p.locator("article.user")).toContainText(active)
  await expect(draft).toHaveValue("Unsent message")
  await p.reload()
  if (isMobile) await button(p, "Open sidebar").click()
  for (const title of [active, other]) await expect(renamed(title)).toBeVisible()
})

test("editing an earlier message cancels safely or replaces the rest of the saved chat", async ({
  page: p,
  isMobile,
}) => {
  const first = "Edit history " + Date.now()
  const original = "Original second message"
  const later = "Later message"
  const replacement = "Dexy selection fixture"
  const input = p.getByLabel("Message", { exact: true })
  const messages = p.locator("article.user")
  const replies = p.locator("article.final")
  async function reopen() {
    await p.reload()
    await expect(button(p, "Add files")).toBeEnabled()
    if (isMobile) await button(p, "Open sidebar").click()
    await p.locator("nav .thread").filter({ hasText: first }).locator("button").first().click()
    // Wait for live history, since a cached preview may still show the old turn.
    await expect(button(p, "Fork")).toBeEnabled()
  }
  async function edit() {
    const row = messages.filter({ hasText: original })
    if (isMobile) await row.locator("button.plain").tap()
    await row.locator(".time").getByRole("button", { name: "Edit message" }).click()
    await expect(input).toHaveValue(original)
    await expect(messages).toHaveCount(1)
    await expect(messages).toContainText(first)
    await expect(replies).toHaveCount(1)
  }

  for (const [i, text] of [first, original, later].entries()) {
    await send(p, text)
    await expect(replies).toHaveCount(i + 1)
  }
  await input.fill("Unsent draft")
  await edit()
  await input.fill("Discarded edit")
  await button(p, "Cancel edit").click()
  await expect(input).toHaveValue("Unsent draft")
  await expect(messages).toContainText([first, original, later])
  await expect(replies).toHaveCount(3)

  await reopen()
  await input.fill("Keep this draft")
  await edit()
  await send(p, replacement)
  await expect(input).toHaveValue("Keep this draft")
  async function expectReplacement() {
    await expect(messages).toHaveCount(2)
    await expect(messages).toContainText([first, replacement])
    await expect(replies).toHaveCount(2)
    await expect(replies.last()).toContainText("Selected dexy-fixture-")
  }
  await expectReplacement()
  await reopen()
  await expectReplacement()
})

test("reconnecting preserves the edit but blocks an outdated rollback", async ({ page: p, isMobile }) => {
  const input = p.getByLabel("Message", { exact: true })
  await send(p, "Original prompt")
  await expect(p.locator(".final")).toBeVisible()
  if (isMobile) await p.locator("article.user button.plain").tap()
  await button(p, "Edit message").click()
  await input.fill("Pending edit")
  await settings(p)
  await p.getByRole("button", { name: /^Reconnect\b/ }).click()
  if (isMobile) await button(p, "Close sidebar").click()
  await expect(p.getByText(/Chat changed/)).toBeVisible()
  await expect(button(p, "Send")).toBeDisabled()
  await expect(input).toHaveValue("Pending edit")
  await button(p, "Cancel edit").click()
  await expect(input).toHaveValue("")
  await expect(p.locator("article.user")).toContainText("Original prompt")
})

test("retrying after a revert sends slash text literally without a second rollback", async ({
  page: p,
  isMobile,
}) => {
  // Simulate a confirmed rollback with a failed replacement. Let the real
  // host handle the retry so a slash command would open Session settings.
  let edits = 0
  await p.routeWebSocket("**/ws", (ws) => {
    const server = ws.connectToServer()
    ws.onMessage((raw) => {
      const { id, op } = JSON.parse(String(raw))
      if (op !== "edit") return server.send(raw)
      edits++
      ws.send(JSON.stringify({ id, result: { accepted: false, rolledBack: true } }))
    })
  })
  await p.reload()
  await send(p, "Original for retry")
  await expect(p.locator(".final")).toBeVisible()
  if (isMobile) await p.locator("article.user button.plain").tap()
  await button(p, "Edit message").click()
  await send(p, "/status")
  await expect(p.getByText(/Send again to retry/)).toBeVisible()
  await expect(p.getByLabel("Message", { exact: true })).toHaveValue("/status")
  await button(p, "Send").click()
  await expect(p.locator("article.user").last()).toContainText("/status")
  await expect(p.getByRole("dialog")).toHaveCount(0)
  await expect(button(p, "Cancel edit")).toHaveCount(0)
  expect(edits).toBe(1)
})

test("editing the first message keeps its uploaded file and image", async ({ page: p }) => {
  const binary = { name: "attachment-fixture.bin", mimeType: "", buffer: Buffer.from([0, 255, 128, 88]) }
  const picker = p.locator("input[type=file]")
  await picker.setInputFiles([binary])
  await expect(p.locator(".attached-file")).toHaveCount(1)
  await picker.setInputFiles("public/icon-180.png")
  await expect(p.locator(".attachments img")).toHaveCount(1)
  await send(p, "Check my files")
  const summary = "received an image. The attached binary matches."
  await expect(p.locator(".final")).toContainText(summary)
  await button(p, "Edit message").click()
  await expect(p.locator("article")).toHaveCount(0)
  await expect(p.getByLabel("Message", { exact: true })).toHaveValue("Check my files")
  await expect(p.locator(".attachments img")).toHaveCount(1)
  await expect(button(p, "Remove " + binary.name)).toBeEnabled()
  await send(p, "Check those files again")
  await expect(p.locator("article.user")).toContainText("Check those files again")
  await expect(p.locator(".final")).toContainText(summary)
})

test("history, search, archive and confirmed deletion", async ({ page: p, isMobile }) => {
  const title = "A test chat " + Date.now()
  await send(p, title)
  await expect(p.locator(".final")).toBeVisible()
  await p.reload()
  await expect(button(p, "Add files")).toBeEnabled()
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
  // The options sheet closes before the server acknowledges the archive.
  // Wait for the chat to reset so it won't dismiss the Archives sheet.
  await expect(p.locator("article.user")).toHaveCount(0)
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Archives").click()
  await match.locator("button").first().click()
  await expect(p.getByText("Archived · Session details")).toBeVisible()
  if (isMobile) await p.locator("article.user button.plain").tap()
  await expect(p.locator("article.user .time")).toBeVisible()
  await expect(button(p, "Edit message")).toHaveCount(0)
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Archives").click()
  await match.locator(".icon").click()
  await button(p, "Delete").click()
  await expect(p.getByText("Delete chat?")).toBeVisible()
  await button(p, "Delete").click()
  await expect(p.getByRole("dialog")).toHaveCount(0)
  await expect(p.locator(".banner")).toHaveCount(0)
})

test("retry replaces rows and retains the active draft", async ({ page: p, isMobile }) => {
  const text = "Session retry " + Date.now()
  await send(p, text)
  await expect(p.locator(".final")).toBeVisible()
  await p.locator("textarea").fill("Not sent")
  await settings(p)
  await p.getByRole("button", { name: /^Reconnect\b/ }).click()
  if (isMobile) await button(p, "Close sidebar").click()
  await expect(button(p, "Send")).toBeEnabled()
  await expect(p.locator("article.user")).toHaveCount(1)
  await expect(p.locator(".final")).toHaveCount(1)
  await expect(p.locator("textarea")).toHaveValue("Not sent")
})

test("installable app shell cold starts offline and retains unsent work", async ({ page: p, context }) => {
  await expect(p.locator('meta[name="viewport"]')).toHaveAttribute(
    "content",
    /interactive-widget=resizes-content/,
  )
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
  expect(cached.flat()).not.toContain("/sign-in.html")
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

test("a burst of Codex events arrives in order without disconnecting the chat", async ({ page: p }) => {
  let reconnects = 0
  p.on("websocket", () => reconnects++)
  const sequence = Array.from({ length: 4096 }, (_, i) => String(i).padStart(4, "0")).join("")
  await send(p, "Roxy burst fixture")
  // The completed item repeats the text and could mask a dropped or reordered delta.
  await expect(p.locator(".activity .prose")).toHaveText(sequence)
  await expect(p.locator(".final .prose")).toHaveText(sequence + " done")
  await send(p, "Continue")
  await expect(p.locator(".final").last()).toContainText("response from local Codex")
  expect(reconnects).toBe(0)
})

test("streaming replies render Markdown as a code block grows", async ({ page: p }) => {
  const line = String.raw`print("\(literal\)")` + " # ".repeat(300)
  const start = "**Example**\n\n```python\n" + line
  let update: ((text: string, final?: boolean) => void) | undefined
  await p.routeWebSocket("**/ws", (ws) => {
    const backend = ws.connectToServer()
    backend.onMessage((raw) => {
      const packet = JSON.parse(String(raw))
      if (packet.event === "state" && packet.state.connected) {
        if (update) return
        update = (text, final = false) => {
          const message = { kind: final ? "markdown" : "stream", text }
          const rows = [{ id: "answer", role: "assistant", final, message }]
          ws.send(JSON.stringify({ ...packet, reset: true, rows }))
        }
        update(start)
      } else ws.send(raw)
    })
  })
  await p.reload()
  await expect(p.locator(".activity strong")).toHaveText("Example")
  const code = p.locator("article pre")
  await expect(code).toContainText(String.raw`print("\(literal\)")`)
  await code.evaluate((el) => (el.scrollLeft = 50))
  const more = start + "\nprint(42)"
  update!(more)
  await expect(code).toContainText("print(42)")
  expect(await code.evaluate((el) => el.scrollLeft)).toBeGreaterThan(0)
  update!(more + "\n```\n\n[Done](https://example.com/)", true)
  await expect(p.locator(".final a")).toHaveAttribute("href", "https://example.com/")
  await expect(code).toHaveCount(1)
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
  if (isMobile) await p.getByLabel("Message", { exact: true }).focus()
  const model = button(p, "Model and reasoning")
  await model.click()
  const slider = p.getByRole("slider", { name: "Reasoning effort" })
  if (isMobile) await expect(p.locator("dialog > section")).toBeFocused()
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
  await p.getByRole("dialog").getByRole("button", { name: "Session settings" }).click()
  await expect(p.getByRole("textbox", { name: "Working directory" })).toBeVisible()
  await expect(p.getByRole("switch", { name: "Plan mode" })).toBeVisible()
  await button(p, "Close").click()
  if (isMobile) await button(p, "Open sidebar").click()
  const profile = button(p, "Profile and servers")
  await expect(profile.locator(".dot.online")).toBeVisible()
  await profile.click()
  const menu = p.locator(".profile-menu")
  expect((await menu.boundingBox())!.y).toBeLessThan((await profile.boundingBox())!.y)
  await menu.getByRole("button", { name: "Settings" }).click()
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

test("a LAN update waits for the draft and resumes the chat", async ({ page: p }) => {
  // Loopback is a secure context. Model a plain HTTP host without service workers.
  await p.addInitScript(() => Reflect.deleteProperty(Navigator.prototype, "serviceWorker"))
  let revision = 1
  await p.route("**/", (route) =>
    route.request().method() === "HEAD"
      ? route.fulfill({ headers: { ETag: `"release-${revision}"` } })
      : route.continue(),
  )
  const checked = () => p.waitForResponse((response) => response.request().method() === "HEAD")
  await Promise.all([checked(), p.reload()])
  const title = "Update test " + Date.now()
  await send(p, title)
  await expect(p.locator(".final")).toBeVisible()
  const draft = p.getByLabel("Message", { exact: true })
  await draft.fill("Unsent")
  revision++
  await Promise.all([checked(), p.evaluate(() => window.dispatchEvent(new Event("offline")))])
  await expect(button(p, "Send")).toBeEnabled()
  await expect(draft).toHaveValue("Unsent")
  await Promise.all([p.waitForEvent("load"), draft.fill("")])
  await expect(p.locator("article.user")).toContainText(title)
  await expect(p.locator(".final")).toHaveCount(1)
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

test("window resize alone keeps a focused draft visible across Duo displays", async ({ page, isMobile }) => {
  test.skip(!isMobile)
  await page.setViewportSize({ width: 669, height: 951 })
  const message = page.getByLabel("Message", { exact: true })
  await message.fill("Keep this draft")
  await expect(page.locator("html")).toHaveCSS("--visible-height", "951px")
  // Both displays use the compact layout. Exercise a window resize without
  // a breakpoint change or a separate visual viewport notification.
  await page.evaluate(() => {
    for (const event of ["resize", "scroll"])
      visualViewport!.addEventListener(event, (e) => e.stopImmediatePropagation(), true)
  })
  for (const [width, height] of [
    [466, 678],
    [951, 669],
    [466, 678],
  ]) {
    await page.setViewportSize({ width, height })
    await expect(message).toBeFocused()
    await expect(message).toHaveValue("Keep this draft")
    await expect(button(page, "Send")).toBeInViewport({ ratio: 1 })
    await expect(page.locator("html")).toHaveCSS("--visible-height", height + "px")
  }
})

test("phone keeps the working timer in the folded field or beside the workspace", async ({
  page: p,
  isMobile,
}) => {
  test.skip(!isMobile)
  await p.routeWebSocket("**/ws", (ws) => {
    const server = ws.connectToServer()
    server.onMessage((raw) => {
      const packet = JSON.parse(String(raw))
      if (packet.state?.connected)
        Object.assign(packet.state, {
          turn: "active",
          start: Date.now() / 1000 - 50000,
          canStop: true,
          directory: "/project/" + "long-directory-".repeat(10),
        })
      ws.send(JSON.stringify(packet))
    })
  })
  await p.reload()
  const field = p.getByLabel("Message", { exact: true })
  const work = p.locator(".work")
  const workspace = p.locator(".workspace")
  await p.setViewportSize({ width: 320, height: 678 })
  await expect(work).toHaveText(/Working.*13h/)
  await expect(work).toBeVisible()
  await expect(workspace).toBeHidden()
  await expect(button(p, "Stop")).toBeEnabled()
  const placeholder = () => field.evaluate((el) => getComputedStyle(el, "::placeholder").opacity)
  expect(await placeholder()).toBe("0")
  const folded = (await field.boundingBox())!
  const label = (await work.boundingBox())!
  expect(label.x).toBeGreaterThanOrEqual(folded.x)
  expect(label.x + label.width).toBeLessThanOrEqual(folded.x + folded.width)
  expect(Math.abs(folded.y + folded.height / 2 - label.y - label.height / 2)).toBeLessThan(1)
  await field.tap()
  await expect(field).toBeFocused()
  expect(await placeholder()).toBe("1")
  await field.fill("Follow up")
  await field.blur()
  await expect(button(p, "Send follow-up")).toBeVisible()
  await workspace.click({ trial: true })
  for (const width of [320, 669, 466]) {
    await p.setViewportSize({ width, height: 678 })
    await expect(workspace).toBeInViewport({ ratio: 1 })
    await expect(work).toBeInViewport({ ratio: 1 })
    const dir = (await workspace.boundingBox())!
    const timer = (await work.boundingBox())!
    expect(dir.x + dir.width).toBeLessThanOrEqual(timer.x + 1)
    expect(Math.abs(dir.y + dir.height / 2 - timer.y - timer.height / 2)).toBeLessThan(1)
  }
  await field.fill("")
  await field.blur()
  await expect(workspace).toBeHidden()
  await expect(work).toBeVisible()
})

test("phone composer stays at the bottom with a draft through keyboard and Duo pose changes", async ({
  page: p,
  isMobile,
}) => {
  test.skip(!isMobile)
  await expect(p.locator(".welcome")).toBeVisible()
  // Model the CSS safe-area values observed in the installed Duo window.
  await p.addStyleTag({
    content: `
    :root { --right:84px; --bottom:34px; }
    @media(min-width:600px){:root { --right:0px }}
  `,
  })
  const chat = p.getByLabel("Message", { exact: true })
  const box = p.locator(".composer")
  await p.setViewportSize({ width: 466, height: 678 })
  await expect.poll(() => box.boundingBox()).toMatchObject({ x: 24, y: 598, width: 334, height: 46 })
  const menu = button(p, "Open sidebar")
  await expect.poll(async () => (await menu.boundingBox())!.x).toBeGreaterThan(382)
  // A pose change can move the safe area without changing the content width.
  const symmetric = await p.addStyleTag({ content: ":root {--left:42px;--right:42px}" })
  await expect.poll(async () => (await menu.boundingBox())!.x).toBeLessThan(100)
  await symmetric.evaluate((el) => el.parentNode?.removeChild(el))
  await expect.poll(async () => (await menu.boundingBox())!.x).toBeGreaterThan(382)
  await expect(button(p, "Send")).toBeVisible()
  await expect(button(p, "Send")).toBeDisabled()
  await expect(p.locator(".status-controls")).toBeHidden()
  await expect(p.locator(".workspace")).toBeHidden()
  await chat.focus()
  await expect(p.locator(".welcome")).toBeHidden()
  const focusedBox = { x: 12, y: 566, width: 358, height: 100 }
  await expect.poll(() => box.boundingBox()).toMatchObject(focusedBox)
  await expect(p.locator(".workspace")).toBeVisible()
  await expect(p.locator(".tools .model-status")).toContainText("High")
  await chat.fill("Keep this draft")
  // Safari can pan the visual viewport independently of the layout viewport.
  await setVisible(p, 305, 100)
  await expect(p.locator(".top")).toBeHidden()
  await expect.poll(() => box.boundingBox()).toMatchObject({ y: 100 + 305 - 12 - 100 })
  await setVisible(p, 212, 0)
  await chat.fill("/")
  const suggestions = p.locator(".suggestions")
  await expect(suggestions).toBeInViewport({ ratio: 1 })
  await expect(suggestions.locator("button").first()).toBeInViewport({ ratio: 1 })
  await chat.fill("Keep this draft")
  await setVisible(p, 0, 0)
  await expect.poll(() => box.boundingBox()).toMatchObject(focusedBox)
  await p.evaluate(() => {
    Reflect.deleteProperty(visualViewport!, "height")
    Reflect.deleteProperty(visualViewport!, "offsetTop")
    visualViewport!.dispatchEvent(new Event("resize"))
  })
  // Fold and rotate without dismissing the keyboard.
  for (const [width, height] of [
    [466, 305],
    [951, 337],
    [678, 168],
    [669, 450],
    [466, 305],
  ]) {
    await p.setViewportSize({ width, height })
    await expect(chat).toBeFocused()
    await expect(chat).toBeInViewport({ ratio: 1 })
    await expect(chat).toHaveValue("Keep this draft")
    await p.locator(".workspace").click({ trial: true })
    await expect(button(p, "Send")).toBeInViewport({ ratio: 1 })
    await expect
      .poll(async () => {
        const rect = (await box.boundingBox())!
        return height - rect.y - rect.height
      })
      .toBe(12)
  }
  await chat.fill("Long draft\n".repeat(12))
  await p.locator("input[type=file]").setInputFiles("public/icon-180.png")
  await expect(p.locator(".attachments img")).toHaveCount(1)
  await expect(p.locator(".workspace")).toBeInViewport({ ratio: 1 })
  await expect.poll(async () => (await box.boundingBox())!.y).toBeGreaterThanOrEqual(46)
  for (const h of [305, 202]) {
    await p.setViewportSize({ width: 466, height: h })
    await expect
      .poll(async () => {
        const send = (await button(p, "Send").boundingBox())!
        return send.y + send.height
      })
      .toBeLessThanOrEqual(h)
    expect((await chat.boundingBox())!.height).toBeGreaterThanOrEqual(44)
  }
  await button(p, "Remove image").click()
  await expect(p.locator(".attachments")).toHaveCount(0)
  await chat.fill("Keep this draft")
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
      .toBe(34)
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
    .toBe(666)
  await chat.fill("")
  await chat.blur()
  await expect(p.locator(".status-controls")).toBeHidden()
  await expect.poll(() => box.boundingBox()).toMatchObject({ y: 598, height: 46 })
  for (const [left, right, bottom] of [
    [0, 0, 0],
    [0, 76, 48],
    [55, 55, 27],
  ]) {
    await p.addStyleTag({
      content: ":root {--left:" + left + "px;--right:" + right + "px;--bottom:" + bottom + "px}",
    })
    await expect
      .poll(async () => {
        const r = (await box.boundingBox())!
        return [r.x - left, 466 - right - r.x - r.width, 678 - r.y - r.height]
      })
      .toEqual([24, 24, Math.max(24, bottom)])
  }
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

test("composer shows the weekly quota independently of context and opens permissions", async ({
  page: p,
  isMobile,
}) => {
  await p.routeWebSocket("**/ws", (socket) => {
    const server = socket.connectToServer()
    server.onMessage((raw) => {
      const packet = JSON.parse(String(raw))
      if (packet.state)
        Object.assign(packet.state, {
          weekly: 0.38,
          weeklyReset: 1_800_000_000,
          context: 0.83,
          mode: "Full Access",
          profile: "custom",
          effort: "xhigh",
        })
      socket.send(JSON.stringify(packet))
    })
  })
  await p.reload()
  if (isMobile) await p.getByLabel("Message", { exact: true }).focus()
  const weekly = button(p, "Weekly usage 38%")
  await expect(weekly).toBeVisible()
  await expect(p.locator(".tools")).not.toContainText("83%")
  await weekly.click()
  await expect(p.locator(".weekly-menu")).toContainText("38% used")
  const reset = await p.evaluate(() =>
    new Date(1_800_000_000_000).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }),
  )
  await expect(p.locator(".weekly-menu")).toContainText("Resets " + reset)
  await p.keyboard.press("Escape")
  await send(p, "/status")
  await expect(p.getByRole("dialog").getByText("Weekly reset").locator("..")).toContainText(reset)
  await button(p, "Close").click()
  if (isMobile) await p.getByLabel("Message", { exact: true }).focus()
  const permissions = p.getByRole("button", { name: /Permissions .*Full Access/ })
  await permissions.click()
  const sheet = p.getByRole("dialog", { name: "Permissions" })
  await expect(sheet.locator("section")).toBeFocused()
  await expect(sheet.getByRole("button", { name: /Full Access/ })).toBeVisible()
  await expect(sheet.getByRole("combobox", { name: "Model" })).toHaveCount(0)
  await button(p, "Close").click()
  await p.emulateMedia({ reducedMotion: "reduce" })
  await p.getByLabel("Message", { exact: true }).fill("Test draft")
  await expect(p.locator(".effort")).toHaveCSS("animation-name", "none")
  for (const width of isMobile ? [320, 390, 440, 669] : [1025, 1456]) {
    await p.setViewportSize({ width, height: 840 })
    const controls = p.locator(".status-controls")
    await expect(controls).toContainText("Extra high")
    await expect(weekly).toBeVisible()
    await expect(permissions).toBeVisible()
    await expect(button(p, "Send")).toBeEnabled()
    const bounds = await controls.evaluate((el) => ({
      overflow: el.scrollWidth - el.clientWidth,
      ringOverlap:
        el.querySelector(".effort")!.getBoundingClientRect().right -
        el.querySelector(".weekly svg")!.getBoundingClientRect().left,
      overlap:
        el.getBoundingClientRect().right - document.querySelector(".submit")!.getBoundingClientRect().left,
    }))
    expect(bounds.ringOverlap).toBeLessThanOrEqual(0)
    expect(bounds.overflow).toBeLessThanOrEqual(1)
    expect(bounds.overlap).toBeLessThanOrEqual(1)
  }
})

test("a draft reflows across desktop and compact layouts without reconnecting", async ({ page: p }) => {
  const chat = p.getByLabel("Message", { exact: true })
  const files = p.locator(".files")
  let connections = 0
  p.on("websocket", () => connections++)
  await p.setViewportSize({ width: 1400, height: 820 })
  await send(p, "Show the preview fixture.")
  await expect(p.locator(".final")).toBeVisible()
  await expect(files).toBeVisible()
  const draft = "Keep this message when the panes move. ".repeat(5)
  await chat.fill(draft)
  await p.setViewportSize({ width: 1080, height: 820 })
  await expect(files).toBeHidden()
  await button(p, "Outputs and sources").click()
  await expect(files).toBeVisible()
  await p.setViewportSize({ width: 1400, height: 820 })
  await button(p, "Outputs and sources").click()
  await p.setViewportSize({ width: 1080, height: 820 })
  await p.setViewportSize({ width: 1400, height: 820 })
  await expect(files).toBeHidden()
  const wide = (await chat.boundingBox())!.height
  await p.setViewportSize({ width: 320, height: 640 })
  await expect(button(p, "Chat menu")).toBeVisible()
  await expect.poll(async () => (await chat.boundingBox())!.height).toBeGreaterThan(wide)
  await expect(button(p, "Send")).toBeInViewport({ ratio: 1 })
  await button(p, "Open sidebar").click()
  const newChat = p.locator(".new-chat")
  const profile = button(p, "Profile and servers")
  await expect(profile).toBeInViewport({ ratio: 1 })
  expect((await newChat.boundingBox())!.x + (await newChat.boundingBox())!.width).toBeLessThan(
    (await profile.boundingBox())!.x,
  )
  await button(p, "Close sidebar").click()
  await p.setViewportSize({ width: 1400, height: 820 })
  await expect(files).toBeVisible()
  await expect(chat).toHaveValue(draft)
  expect(connections).toBe(0)
})

test("copy and share offer selectable text without secure browser APIs", async ({ page: p, isMobile }) => {
  await p.evaluate(() => {
    Object.defineProperties(navigator, { clipboard: { value: undefined }, share: { value: undefined } })
  })
  await send(p, "Dexy rich text fixture")
  await button(p, "Copy code").click()
  const selection = p.getByLabel("Text to copy")
  await expect(selection).toHaveValue("print(42)")
  await expect
    .poll(() =>
      selection.evaluate((node) => {
        const text = node as HTMLTextAreaElement
        return text.value.slice(text.selectionStart, text.selectionEnd)
      }),
    )
    .toBe("print(42)")
  await p.keyboard.press("Escape")
  await expect(selection).toHaveCount(0)
  await button(p, "Copy reply").click()
  await expect(selection).toHaveValue(/print\(42\)/)
  await button(p, "Close").click()
  if (isMobile) await button(p, "Chat menu").click()
  await button(p, "Share chat").click()
  await expect(selection).toHaveValue(/Dexy rich text fixture/)
  await p.mouse.click(3, 3)
  await expect(selection).toHaveCount(0)
})

test("a pending first connection keeps the same draft field", async ({ page: p }) => {
  let release: (() => void) | undefined
  await p.routeWebSocket("**/ws", (ws) => {
    const backend = ws.connectToServer()
    backend.onMessage((raw) => {
      const packet = JSON.parse(String(raw))
      if (packet.result?.items?.[0]?.name === "Workspace") release = () => ws.send(raw)
      else ws.send(raw)
    })
  })
  await p.reload()
  const input = p.getByLabel("Message", { exact: true })
  await expect.poll(() => !!release).toBe(true)
  await expect(button(p, "Send")).toBeDisabled()
  await input.fill("Keep my unsent message")
  const field = await input.elementHandle()
  release!()
  await expect(button(p, "Send")).toBeEnabled()
  await expect(input).toHaveValue("Keep my unsent message")
  expect(await field!.evaluate((node) => node.isConnected)).toBe(true)
  await expect(p.locator(".user")).toHaveCount(0)
})

test("manual reconnect keeps the draft and ignores another tab's server switch", async ({
  page: p,
  isMobile,
}) => {
  let attempts = 0
  await p.routeWebSocket("**/ws", (ws) => {
    if (++attempts > 1) ws.connectToServer()
  })
  await p.reload()
  const input = p.getByLabel("Message", { exact: true })
  await input.fill("Waiting for the server")
  await expect(button(p, "Send")).toBeDisabled()
  const other = await p.context().newPage()
  if (isMobile)
    await other.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  await other.goto("/")
  await expect(button(other, "Add files")).toBeEnabled()
  if (isMobile) await button(other, "Open sidebar").click()
  await button(other, "Profile and servers").click()
  await button(other, "Offline").click()
  await expect(other.getByText(/couldn.t connect to the server/i)).toBeVisible()
  await other.close()
  await settings(p)
  await p.getByRole("button", { name: /^Reconnect\b/ }).click()
  if (isMobile) await button(p, "Close sidebar").click()
  await expect(button(p, "Send")).toBeEnabled()
  await expect(input).toHaveValue("Waiting for the server")
  expect(attempts).toBe(2)
})

test("a late archive response leaves a newer chat and draft intact", async ({ page: p, isMobile }) => {
  let release: (() => void) | undefined
  let refreshed = false
  await p.routeWebSocket("**/ws", (ws) => {
    const backend = ws.connectToServer()
    let archive: number | undefined
    ws.onMessage((raw) => {
      const { op, id } = JSON.parse(String(raw))
      if (op === "archive") archive = id
      if (op === "list" && release) refreshed = true
      backend.send(raw)
    })
    backend.onMessage((raw) => {
      const { id } = JSON.parse(String(raw))
      if (archive && archive === id) release = () => ws.send(raw)
      else ws.send(raw)
    })
  })
  await p.reload()
  const title = "Archive while switching " + Date.now()
  await send(p, title)
  await expect(p.locator(".final")).toBeVisible()
  if (isMobile) await button(p, "Open sidebar").click()
  await button(p, "Options for " + title).click()
  await button(p, "Archive").click()
  await expect.poll(() => !!release).toBe(true)
  await button(p, "New chat").click()
  const input = p.getByLabel("Message", { exact: true })
  await input.fill("Draft in the new chat")
  await expect(button(p, "Send")).toBeEnabled()
  release!()
  await expect.poll(() => refreshed).toBe(true)
  await expect(input).toHaveValue("Draft in the new chat")
  await expect(button(p, "Send")).toBeEnabled()
})

test("the working bar counts active subagents and Outputs opens read-only conversations", async ({
  page: p,
  isMobile,
}) => {
  let finish: () => void
  let parentReset: (restored: boolean) => void
  const previews: string[] = []
  let subagent = false
  await p.routeWebSocket("**/ws", (ws) => {
    if (subagent) {
      ws.onMessage((raw) => {
        const { id, op, thread } = JSON.parse(String(raw))
        if (op === "observe" && thread === "child") {
          ws.send(
            JSON.stringify({
              event: "state",
              reset: true,
              state: { id: "child", connected: true, readOnly: true },
              rows: [
                { id: "reply", message: { kind: "text", text: "Child response" } },
                { id: "file", message: { kind: "preview", title: "Child notes", path: "notes.txt" } },
              ],
            }),
          )
        }
        if (op === "preview") {
          previews.push(thread)
          ws.send(JSON.stringify({ id, result: { title: "notes.txt", text: "Child file" } }))
        } else ws.send(JSON.stringify({ id, result: {} }))
      })
      return
    }
    subagent = true
    const backend = ws.connectToServer()
    ws.onMessage((raw) => {
      if (JSON.parse(String(raw)).op === "preview") previews.push("main")
      backend.send(raw)
    })
    backend.onMessage((raw) => {
      const packet = JSON.parse(String(raw))
      if (packet.event === "state" && packet.state.connected) {
        packet.state.turn = "working"
        packet.state.agents = [
          { id: "child", name: "reviewer", status: "running", hasThread: true },
          { id: "saved", name: "research", status: "completed", hasThread: false },
        ]
        packet.reset = true
        packet.rows = [
          { id: "prompt", role: "user", message: { kind: "text", text: "Main thread" } },
          {
            id: "event",
            message: { kind: "detail", category: "agent", title: "Research finished", agentIDs: ["saved"] },
          },
        ]
        parentReset = (restored) => {
          const state = restored ? packet.state : { ...packet.state, agents: [], connected: false }
          ws.send(JSON.stringify({ ...packet, state }))
        }
        finish = () => {
          packet.state.agents[0].status = "completed"
          ws.send(JSON.stringify(packet))
        }
      }
      ws.send(JSON.stringify(packet))
    })
  })
  await p.reload()
  const agents = p.getByRole("complementary", { name: "Agents" })
  const count = p.locator(".work").getByRole("img", { name: "1 active subagent" })
  async function showAgents() {
    if (isMobile) {
      await button(p, "Chat menu").click()
      await button(p, "Outputs and sources").click()
    }
    await expect(p.locator(".files")).toBeVisible()
    await expect(agents).toBeInViewport()
  }
  async function select(name: RegExp) {
    await agents.getByRole("button", { name }).click()
    if (isMobile) await expect(p.locator(".chat-side")).toBeHidden()
  }
  await expect(count).toBeVisible()
  const input = p.getByLabel("Message", { exact: true })
  await input.fill("Keep this draft")
  await input.blur()
  const note = { name: "draft.txt", mimeType: "text/plain", buffer: Buffer.from("Draft attachment") }
  await p.locator("input[type=file]").setInputFiles(note)
  await expect(p.locator(".attached-file")).toHaveText(note.name)
  await showAgents()
  await expect(agents.getByRole("button", { name: /Main agent/ })).toHaveAttribute("aria-pressed", "true")
  await select(/reviewer/)
  await expect(p.getByText("Child response")).toBeVisible()
  await expect(input).toBeHidden()
  await expect(button(p, "Fork")).toBeDisabled()
  const back = button(p, "← Main agent")
  await expect(back).toBeInViewport({ ratio: 1 })
  const top = (await p.locator(".top").boundingBox())!
  expect((await back.boundingBox())!.y).toBeGreaterThanOrEqual(top.y + top.height)
  finish!()
  await showAgents()
  const reviewer = agents.getByRole("button", { name: /reviewer.*completed/i })
  await expect(reviewer).toHaveAttribute("aria-pressed", "true")
  await select(/research/)
  await p.getByText("Run 1 action", { exact: true }).click()
  await expect(p.getByText("Research finished")).toBeVisible()
  await expect(p.locator(".chat").getByText("Main thread")).toHaveCount(0)
  await showAgents()
  await select(/Main agent/)
  await expect(input).toHaveValue("Keep this draft")
  await expect(p.locator(".attached-file")).toHaveText(note.name)
  await expect(count).toHaveCount(0)
  await showAgents()
  await select(/reviewer/)
  const childFile = p.locator(".chat").getByRole("button", { name: "Child notes" })
  await childFile.click()
  await expect(p.locator(".preview-body")).toContainText("Child file")
  parentReset!(false)
  await expect(p.getByLabel("File preview")).toHaveCount(0)
  parentReset!(true)
  await expect(childFile).toBeVisible()
  await expect(p.getByLabel("File preview")).toHaveCount(0)
  await childFile.click()
  await expect(p.locator(".preview-body")).toContainText("Child file")
  const original = p.viewportSize()!
  for (const [width, height] of [
    [466, 678],
    [669, 951],
    [951, 669],
    [466, 678],
  ]) {
    await p.setViewportSize({ width, height })
    await expect(p.locator(".preview-body")).toContainText("Child file")
  }
  expect(previews).toEqual(["child", "child"])
  await button(p, "Close").click()
  await expect(childFile).toBeVisible()
  await p.setViewportSize(original)
  if (!isMobile) await button(p, "Close outputs").click()
  await back.click()
  await expect(input).toHaveValue("Keep this draft")
  await expect(p.locator(".attached-file")).toHaveText(note.name)
})

test("web actions share a counted globe disclosure and keep search details", async ({ page: p }) => {
  const web = { kind: "detail", category: "search", title: "Web search" }
  const search = {
    id: "web",
    title: "Search",
    summary: "compiler releases",
    sites: ["swift.org", "unsafe.test"],
    siteURLs: {
      "swift.org": "https://swift.org/releases/?version=6",
      "unsafe.test": "javascript:alert(1)",
    },
    status: "completed",
  }
  const open = {
    id: "open",
    title: "Open page",
    summary: "https://swift.org/download/",
    sites: ["swift.org"],
    status: "running",
  }
  const find = {
    id: "find",
    title: "Find in page",
    status: "completed",
    summary: "https://docs.example.org/guide\nrelease notes",
    sites: ["docs.example.org"],
  }
  const actions = [search, open]
  const rows = [{ id: "web", final: false, message: { ...web, summary: search.summary, actions } }]
  let finish: () => void
  await p.evaluate(() => {
    localStorage.foldActions = "false"
  })
  await p.routeWebSocket("**/ws", (ws) => {
    const backend = ws.connectToServer()
    backend.onMessage((raw) => {
      const packet = JSON.parse(String(raw))
      if (packet.event === "state" && packet.state.connected) {
        packet.reset = true
        packet.rows = rows
        finish = () => {
          open.status = "completed"
          actions.push(find)
          packet.rows.push(
            { id: "reply", final: false, message: { kind: "text", text: "Checking the next version." } },
            // Cached web activity from before the host supplied structured actions.
            { id: "later", final: false, message: { ...web, summary: "next version" } },
          )
          ws.send(JSON.stringify(packet))
        }
      }
      ws.send(JSON.stringify(packet))
    })
  })
  await p.reload()
  const summaries = p.locator("summary:has(.lucide-globe)")
  await expect(summaries).toHaveCount(1)
  const first = summaries.first()
  await expect(first).toContainText(/Web access 2.*swift\.org/)
  await expect(first).not.toContainText("Web search")
  await expect(first.locator("small")).toHaveText("running")
  await expect(first.locator(".lucide-globe + .activity-label")).toContainText("Web access 2")
  expect(await first.evaluate((el) => el.scrollWidth <= el.clientWidth && el.clientHeight < 48)).toBe(true)
  const site = first.getByRole("link", { name: "swift.org" })
  await expect(site).toHaveAttribute("href", search.siteURLs["swift.org"])
  await expect(site).toHaveAttribute("rel", "noopener noreferrer")
  await expect(first.getByRole("link", { name: "unsafe.test" })).toHaveCount(0)
  await p.context().route("https://swift.org/**", (route) => route.fulfill({ body: "Opened" }))
  const popup = p.waitForEvent("popup")
  await site.click()
  const opened = await popup
  await expect(opened).toHaveURL(search.siteURLs["swift.org"])
  await opened.close()
  await expect(p.getByText(search.summary)).toBeHidden()
  await first.locator(".lucide-globe").click()
  await expect(p.getByText(search.summary)).toBeVisible()
  const expanded = p.locator(".web-actions")
  await expect(expanded.getByRole("link", { name: "swift.org", exact: true })).toHaveAttribute(
    "href",
    search.siteURLs["swift.org"],
  )
  await expect(expanded.getByRole("link", { name: open.summary })).toHaveAttribute("href", open.summary)
  finish!()
  await expect(summaries).toHaveCount(2)
  await expect(first).toContainText(/Web access 3.*swift\.org.*docs\.example\.org/)
  await expect(first.locator("small")).toHaveCount(0)
  expect((await first.innerText()).match(/swift\.org/g)).toHaveLength(1)
  await expect(summaries.last()).toContainText("next version")
  await expect(first.getByRole("link", { name: "docs.example.org" })).toHaveAttribute(
    "href",
    "https://docs.example.org/guide",
  )
  await expect(p.getByText("release notes")).toBeVisible()
  await first.locator(".lucide-globe").click()
  await expect(p.getByText(search.summary)).toBeHidden()
  await button(p, "Find in chat").click()
  await p.getByPlaceholder("Find in chat").fill("release notes")
  await expect(p.locator("article.hit")).toContainText("release notes")
})

test("subagent events show their status and update open details in place", async ({ page: p }) => {
  const prompt = "Review the changes. ".repeat(30).trim()
  let finish: () => void
  await p.evaluate(() => {
    localStorage.foldActions = "false"
  })
  await p.routeWebSocket("**/ws", (ws) => {
    const backend = ws.connectToServer()
    backend.onMessage((raw) => {
      const packet = JSON.parse(String(raw))
      if (packet.event === "state" && packet.state.connected) {
        const activity = { kind: "detail", category: "agent" }
        const call = { ...activity, title: "Spawn Agent", summary: prompt, status: "running" }
        packet.reset = true
        packet.rows = [
          { id: "call", final: false, message: call },
          {
            id: "created",
            final: false,
            message: { ...activity, title: "Subagent", summary: "/root/check", status: "started" },
          },
          { id: "wait", final: false, message: { ...activity, title: "Wait", status: "interrupted" } },
        ]
        finish = () => {
          packet.rows[0].message = { ...call, status: "completed", body: { kind: "code", text: "Ready" } }
          ws.send(JSON.stringify(packet))
        }
      }
      ws.send(JSON.stringify(packet))
    })
  })
  await p.reload()
  const call = p.locator("details").filter({ hasText: "Spawn Agent" })
  await expect(call.locator("summary small")).toHaveText("running")
  await expect(call.locator("summary svg").first()).toBeVisible()
  await expect(call.locator(".truncate")).toHaveCSS("text-overflow", "ellipsis")
  await expect(call.locator("pre")).toHaveCount(0)
  await expect(p.locator("summary").filter({ hasText: "/root/check" }).locator("small")).toHaveText("started")
  await expect(p.locator(".activity-event small")).toHaveText("interrupted")
  await call.locator("summary").click()
  await expect(call.locator("pre code")).toHaveText(prompt)
  finish!()
  await expect(call.locator("summary small")).toHaveText("completed")
  await expect(call.locator("pre code")).toHaveText([prompt, "Ready"])
})

test("long runs keep their entire status on one line and leave the composer visible", async ({
  page: p,
  isMobile,
}) => {
  const command = "example-tool " + "a-very-long-argument".repeat(24)
  await p.evaluate(() => {
    localStorage.foldActions = "false"
  })
  await p.routeWebSocket("**/ws", (ws) => {
    const backend = ws.connectToServer()
    backend.onMessage((raw) => {
      const packet = JSON.parse(String(raw))
      if (packet.event === "state" && packet.state.connected) {
        packet.reset = true
        packet.rows = ["running", "completed", "failed", "declined", "interrupted"].map((status, id) => ({
          id: String(id),
          final: false,
          message: {
            kind: "run",
            command,
            summary: status === "interrupted" ? "pwd" : command,
            status,
            output: "Example output",
            exit: 0,
          },
        }))
        packet.rows.push({
          id: "image",
          final: false,
          message: {
            kind: "detail",
            category: "image",
            title: "Viewed image",
            body: {
              kind: "preview",
              title: "long-name-".repeat(12) + "image.png",
              path: "preview.png",
            },
          },
        })
      }
      ws.send(JSON.stringify(packet))
    })
  })
  await p.reload()
  await p.emulateMedia({ colorScheme: "dark" })
  const runs = p.locator("details:has(> summary > .run-status)")
  await expect(runs).toHaveCount(5)
  for (const [width, height, right] of isMobile
    ? [
        [466, 678, 84],
        [669, 951, 0],
        [951, 669, 84],
        [382, 580, 0],
        [466, 678, 84],
      ]
    : [
        [1025, 700, 0],
        [1456, 860, 0],
      ]) {
    await p.setViewportSize({ width, height })
    await p.addStyleTag({ content: ":root {--right:" + right + "px;--bottom:34px}" })
    await expect(button(p, "Send")).toBeInViewport({ ratio: 1 })
    await expect(runs.locator("summary small")).toHaveText([
      "running",
      "completed",
      "failed",
      "declined",
      "interrupted",
    ])
    await expect(runs.first().locator("summary .truncate")).toHaveText("Running " + command)
    await expect(runs.nth(1).locator("summary .truncate")).toHaveText("Ran " + command)
    const fits = await runs.locator("summary").evaluateAll((rows) =>
      rows.every((el) => {
        const label = el.querySelector("svg")!.getBoundingClientRect()
        const status = el.querySelector("small")!
        const command = el.querySelector<HTMLElement>(".truncate")!
        const box = command.getBoundingClientRect()
        const mark = status.getBoundingClientRect()
        return (
          box.left >= label.right &&
          box.right <= mark.left &&
          box.top < label.bottom &&
          box.bottom > mark.top &&
          status.scrollWidth <= status.clientWidth &&
          mark.height < box.height * 2 &&
          command.clientWidth > 0 &&
          (status.textContent === "interrupted" || command.scrollWidth > command.clientWidth) &&
          getComputedStyle(command).textOverflow === "ellipsis" &&
          el.scrollWidth <= el.clientWidth + 1
        )
      }),
    )
    expect(fits).toBe(true)
    expect(
      await p
        .locator(".scroll")
        .evaluate(
          (el) =>
            el.getBoundingClientRect().bottom <=
            document.querySelector(".composer")!.getBoundingClientRect().top + 1,
        ),
    ).toBe(true)
    if (isMobile)
      await expect
        .poll(async () => (await button(p, "Open sidebar").boundingBox())!.x >= width - right)
        .toBe(right > 0)
  }
  for (const row of [runs.last().locator("summary"), p.locator(".image-activity")]) {
    const aligned = await row.evaluate((el) => {
      const right = el.getBoundingClientRect().right
      const arrow = el.lastElementChild!.getBoundingClientRect()
      return Math.abs(arrow.right - right) < 1
    })
    expect(aligned).toBe(true)
  }
  const image = p.getByRole("button", { name: /Viewed image/ })
  await expect(image.locator(".truncate")).toHaveCSS("text-overflow", "ellipsis")
  await image.click()
  await expect(p.locator(".yarl__slide_image").first()).toBeVisible()
  await button(p, "Close").click()
  await runs.nth(1).locator("summary").click()
  await expect(runs.nth(1).locator("pre code")).toHaveText(command)
  await expect(runs.nth(1)).toContainText("Example output")
  await expect(runs.nth(1)).toContainText("Exit code 0")
})

test("another window updates Recents, open titles and Archives without disturbing drafts", async ({
  page,
  context,
  isMobile,
}) => {
  const writer = await context.newPage()
  if (isMobile)
    await writer.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  await writer.goto("/")
  await expect(button(writer, "Add files")).toBeEnabled()
  const title = "Shared " + Date.now()
  const updated = title + " renamed"
  const draft = page.getByLabel("Message", { exact: true })
  await draft.fill("Still drafting")
  await draft.blur()
  if (isMobile) await button(page, "Open sidebar").click()
  await send(writer, title)
  await expect(writer.locator(".final")).toBeVisible()
  const row = page.locator("nav .thread").filter({ hasText: title })
  await expect(row).toHaveCount(1)
  await expect(draft).toHaveValue("Still drafting")
  await row.locator("button").first().click()
  await expect(page.locator("article.user")).toContainText(title)
  await send(writer, "/rename " + updated)
  await expect(page.locator("main header .truncate").first()).toHaveText(updated)
  await draft.fill("Rescue this draft")
  await draft.blur()
  await page.locator("input[type=file]").setInputFiles({
    name: "notes.txt",
    mimeType: "text/plain",
    buffer: Buffer.from("Keep this attachment"),
  })
  await expect(button(page, "Remove notes.txt")).toBeVisible()
  if (isMobile) {
    await button(page, "Open sidebar").click()
    await button(writer, "Open sidebar").click()
  }
  await expect(row).toContainText(updated)
  await button(page, "Archives").click()
  const archive = page.getByRole("dialog").locator(".thread").filter({ hasText: updated })
  await expect(archive).toHaveCount(0)
  await button(writer, "Options for " + updated).click()
  await button(writer, "Archive").click()
  await expect(archive).toHaveCount(1)
  await expect(row).toHaveCount(0)
  await page.getByRole("dialog").getByRole("button", { name: "Close", exact: true }).click()
  if (isMobile) await button(page, "Close sidebar").click()
  await expect(page.getByText("Archived · Session details")).toBeVisible()
  const unsent = page.getByLabel("Unsent draft")
  await expect(unsent).toHaveValue("Rescue this draft")
  await expect(unsent).not.toBeEditable()
  await unsent.selectText()
  await expect(unsent.evaluate((el: HTMLTextAreaElement) => el.selectionEnd - el.selectionStart)).resolves.toBe(
    "Rescue this draft".length,
  )
  await expect(page.getByText("notes.txt")).toBeVisible()
  await expect(button(page, "Send")).toHaveCount(0)

  await expect(writer.locator(".welcome")).toBeVisible()
  if (isMobile) await button(writer, "Open sidebar").click()
  await button(writer, "Archives").click()
  await button(writer, "Options for " + updated).click()
  await button(writer, "Delete").click()
  await button(writer, "Delete").click()
  await expect(page.getByText("Session deleted.")).toBeVisible()
  await expect(unsent).toHaveValue("Rescue this draft")
  await expect(page.getByText("notes.txt")).toBeVisible()
  await expect(button(page, "Send")).toHaveCount(0)
  await writer.close()
})

for (const email of ["a.long.name.for.testing+notifications@example.com", undefined]) {
  test(`settings show ${email ? "the full email" : "No account"} across sheets`, async ({ page: p, isMobile }) => {
    await p.routeWebSocket("**/ws", (socket) => {
      const server = socket.connectToServer()
      server.onMessage((raw) => {
        const packet = JSON.parse(String(raw))
        if (packet.state) packet.state.account = email
        socket.send(JSON.stringify(packet))
      })
    })
    await p.reload()
    await expect(button(p, "Add files")).toBeEnabled()
    await send(p, "/model")
    const dialog = p.getByRole("dialog")
    await expect(dialog.getByText("Weekly reset")).toHaveCount(0)
    const account = dialog.getByText(email || "No account", { exact: true })
    const checkAccount = async () => {
      await expect(account).toBeVisible()
      expect(await account.evaluate((el) => el.scrollWidth <= el.clientWidth)).toBe(true)
    }
    await checkAccount()
    if (isMobile && email) {
      await p.getByRole("textbox", { name: "Working directory" }).focus()
      await setVisible(p, 360, 54)
      await expect
        .poll(() => dialog.evaluate((el) => el.getBoundingClientRect().bottom))
        .toBeLessThanOrEqual(414)
      await setVisible(p, p.viewportSize()!.height, 0)
    }
    await button(p, "Close").click()
    await settings(p)
    await checkAccount()
    await dialog.getByRole("button", { name: /^Account/ }).click()
    await expect(p.getByRole("dialog", { name: "App information" })).toBeVisible()
    await checkAccount()
  })
}
