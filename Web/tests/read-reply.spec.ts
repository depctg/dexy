import { expect, test } from "@playwright/test"

test.beforeEach(async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, thread } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ id: "test", name: "Test" }] })
      if (op === "list") return reply({ items: [{ id: "other", title: "Other", time: 2 }] })
      if (op === "open") {
        const rows = ["**Hello** [world](https://example.com).", "这是中文回复。".repeat(42)].map(
          (text, index) => ({
            id: String(index),
            role: "assistant",
            final: true,
            message: { kind: "markdown", text },
          }),
        )
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: true,
            at: 0,
            remove: 0,
            state: {
              id: thread || "chat",
              title: "Test",
              connected: true,
              idle: true,
              features: [],
              commands: [],
            },
            rows,
          }),
        )
      }
      reply()
    })
  })
})

test("Read aloud unavailable without browser speech synthesis", async ({ page }) => {
  await page.addInitScript(() => Object.defineProperty(window, "speechSynthesis", { value: undefined }))
  await page.goto("/")
  await expect(page.getByRole("button", { name: "Read aloud unavailable" }).first()).toBeDisabled()
  await expect(page.getByRole("button", { name: "Copy reply" }).first()).toBeEnabled()
})

test("Probe speech once per web app version, even with multiple replies", async ({ page }) => {
  await page.addInitScript(() => {
    Object.defineProperty(window, "speechSynthesis", {
      get() {
        sessionStorage.lookups = Number(sessionStorage.lookups || 0) + 1
        if (!sessionStorage.missing) return { speak() {}, cancel() {} }
      },
    })
    Object.defineProperty(window, "SpeechSynthesisUtterance", { value: class {} })
  })
  const read = page.getByRole("button", { name: "Read aloud", exact: true })
  const lookups = () => page.evaluate(() => Number(sessionStorage.lookups))
  await page.goto("/")
  await expect(read).toHaveCount(2)
  expect(await lookups()).toBe(1)
  await page.evaluate(() => {
    sessionStorage.missing = "true"
  })
  await page.reload()
  await expect(read).toHaveCount(2)
  expect(await lookups()).toBe(1)
  await read.first().click()
  await expect(page.getByText(/Couldn’t read aloud/)).toBeVisible()
  expect(await lookups()).toBe(2)
  await page.evaluate(() => {
    localStorage.setItem("roxy.speech", JSON.stringify({ build: "older.js", available: true }))
  })
  await page.reload()
  await expect(page.getByRole("button", { name: "Read aloud unavailable" }).first()).toBeDisabled()
  expect(await lookups()).toBe(3)
  await page.reload()
  await expect(page.getByRole("button", { name: "Read aloud unavailable" }).first()).toBeDisabled()
  expect(await lookups()).toBe(3)
})

test("Read the displayed reply, handle interruptions and stop on chat switch", async ({ page, isMobile }) => {
  await page.addInitScript(() => {
    const parts: SpeechSynthesisUtterance[] = []
    Object.defineProperty(window, "SpeechSynthesisUtterance", {
      value: class {
        constructor(public text: string) {}
      },
    })
    Object.defineProperty(window, "speechSynthesis", {
      value: {
        getVoices: () => [{ lang: "zh-CN", localService: true }],
        speak: (part: SpeechSynthesisUtterance) => parts.push(part),
        cancellations: 0,
        cancel() {
          this.cancellations++
        },
        parts,
      },
    })
  })
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  const read = page.locator('[aria-label="Copy reply"] + button')
  const parts = () =>
    page.evaluate(() =>
      (speechSynthesis as any).parts.map((p: SpeechSynthesisUtterance) => [p.text, p.lang, p.voice?.lang]),
    )
  await page.goto("/")
  await read.first().click()
  await expect(button("Stop reading")).toBeVisible()
  if (isMobile) {
    for (const size of [
      { width: 466, height: 678 },
      { width: 876, height: 852 },
      { width: 402, height: 874 },
    ]) {
      await page.setViewportSize(size)
      await expect(read.first()).toHaveAccessibleName("Stop reading")
      expect(await read.first().evaluate((el) => el.getBoundingClientRect().right <= innerWidth)).toBe(true)
    }
  }
  expect((await parts())[0].slice(0, 2)).toEqual(["Hello world.", "en"])
  await read.last().click()
  await expect(read.first()).toHaveAccessibleName("Read aloud")
  await page.evaluate(() => (speechSynthesis as any).parts[0].onerror())
  await expect(read.last()).toHaveAccessibleName("Stop reading")
  expect((await parts())[1].slice(1)).toEqual(["zh-CN", "zh-CN"])
  await page.evaluate(() => (speechSynthesis as any).parts[1].onend())
  expect(
    (await parts())
      .slice(1)
      .map((p: string[]) => p[0])
      .join(""),
  ).toEqual("这是中文回复。".repeat(42))
  await button("Stop reading").click()
  await expect(button("Stop reading")).toHaveCount(0)
  await read.first().click()
  await page.evaluate(() => (speechSynthesis as any).parts.at(-1).onerror())
  await expect(page.getByText(/Couldn’t read aloud/)).toBeVisible()
  await button("Dismiss").click()
  await read.first().click()
  if (isMobile) await button("Open sidebar").click()
  await page.locator("nav .thread button").first().click()
  await expect(button("Stop reading")).toHaveCount(0)
  await expect.poll(() => page.evaluate(() => (speechSynthesis as any).cancellations)).toBe(3)
})
