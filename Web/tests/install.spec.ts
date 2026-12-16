import { test, expect } from "@playwright/test"

test.use({
  userAgent:
    "Mozilla/5.0 (iPhone; CPU iPhone OS 27_3 like Mac OS X) AppleWebKit/605.1.15 Version/27.3 Mobile/15E148 Safari/604.1",
})

test("iPhone browser shows setup without opening a backend connection", async ({ page }) => {
  const sockets: string[] = []
  page.on("websocket", (ws) => sockets.push(ws.url()))
  await page.goto("/")
  await expect(page.getByRole("heading", { name: "Roxy for iPhone" })).toBeVisible()
  await expect(page.getByText("Open as Web App")).toBeVisible()
  await expect(page.locator(".app")).toHaveCount(0)
  expect(sockets).toEqual([])
  await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  await page.reload()
  await expect(page.getByRole("button", { name: "Add photos" })).toBeEnabled()
  await expect(page.locator(".phone-install")).toHaveCount(0)
  expect(sockets).toHaveLength(1)
})
