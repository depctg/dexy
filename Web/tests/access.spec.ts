import { test, expect } from "@playwright/test"
import { preview } from "vite"

// Exercise real HTTP redirects and failed upgrades with the service worker active.
// Only the access layer is simulated. All allowed requests reach the Swift fixture.
test("the chat resumes its draft after Access login", async ({ page, context, baseURL, isMobile }) => {
  let login: string
  let callback: string
  let failure: 401 | 302 | 502 | undefined
  let probes = 0
  let refused = 0
  const gateway = await preview({
    configFile: false,
    preview: {
      host: "127.0.0.1",
      port: 0,
      proxy: {
        "/": {
          target: baseURL,
          ws: true,
          bypass(req, res) {
            if (!failure) return
            if (!res) {
              refused++
              return false
            }
            if (req.url === "/login") {
              res.writeHead(200, { "Content-Type": "text/html" }).end(`<a href="${callback}">Finish sign-in</a>`)
              return req.url
            }
            if (req.url !== "/sign-in.html") return
            if (req.headers["x-requested-with"] === "XMLHttpRequest") {
              probes++
              if (failure === 302) res.setHeader("Location", login)
              res.writeHead(failure).end()
              if (failure === 502) failure = undefined
            } else {
              res.writeHead(302, { Location: login }).end()
            }
            return req.url
          },
        },
      },
    },
  })
  try {
    const origin = gateway.resolvedUrls!.local[0]
    callback = new URL("/sign-in.html", origin).href
    login = new URL("/login", origin.replace("127.0.0.1", "localhost")).href
    if (isMobile)
      await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
    await page.goto(origin)
    const button = (name: string) => page.getByRole("button", { name, exact: true })
    const draft = page.getByLabel("Message", { exact: true })
    await expect.poll(() => page.evaluate(() => !!navigator.serviceWorker.controller)).toBe(true)
    expect((await page.request.get(callback)).headers()["cache-control"]).toContain("no-store")
    const text = "Sign-in test " + Date.now()
    await draft.fill(text)
    await expect(button("Send")).toBeEnabled()
    await button("Send").click()
    await expect(page.locator(".final")).toBeVisible()
    await draft.fill("Still editing")
    await page.locator('input[type="file"]').setInputFiles({
      name: "draft.txt",
      mimeType: "text/plain",
      buffer: Buffer.from("Unsent attachment"),
    })
    const attachment = page.locator(".attachments")
    await expect(attachment).toContainText("draft.txt")

    const disconnect = () => page.evaluate(() => window.dispatchEvent(new Event("offline")))
    failure = 401
    await disconnect()
    await expect(button("Sign in")).toBeVisible()
    await expect(button("Send")).toBeDisabled()
    expect(context.pages()).toHaveLength(1)
    const opened = context.waitForEvent("page")
    await button("Sign in").click()
    const popup = await opened
    const finish = popup.getByRole("link", { name: "Finish sign-in" })
    await expect(finish).toBeVisible()
    expect(new URL(popup.url()).origin).not.toBe(new URL(origin).origin)
    expect(await popup.evaluate(() => window.opener === null)).toBe(true)
    expect(refused).toBe(1)
    failure = undefined
    await finish.click()
    await expect.poll(() => popup.isClosed()).toBe(true)
    await expect(button("Send")).toBeEnabled()
    await expect(draft).toHaveValue("Still editing")
    await expect(attachment).toContainText("draft.txt")
    await expect(page.locator("article.user")).toContainText(text)
    await expect(page.locator(".final")).toHaveCount(1)

    failure = 302
    await disconnect()
    await expect(button("Sign in")).toBeVisible()
    failure = undefined
    await button("Retry").click()
    await expect(button("Send")).toBeEnabled()

    failure = 502
    await disconnect()
    await expect.poll(() => probes).toBe(3)
    await expect(button("Send")).toBeEnabled()
    await expect(button("Sign in")).toHaveCount(0)
    await expect(draft).toHaveValue("Still editing")
    await expect(attachment).toContainText("draft.txt")
    await button("Send").click()
    await expect(page.locator("article.user").last()).toContainText("draft.txt")
    await expect(attachment).toHaveCount(0)
  } finally {
    await page.close()
    await gateway.close()
  }
})
