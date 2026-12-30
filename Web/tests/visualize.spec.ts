import { test, expect } from "@playwright/test"

test("visualize markers open local HTML in an isolated preview", async ({ page, isMobile }) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))

  const file = "/workspace/build/timeline.html"
  const marker = 'visualize{"path":"' + file + '"}'
  let html = `<section>
    <style>h1 { color: rgb(1, 2, 3); background: url(/unexpected-style) }</style>
    <h1>Timeline</h1>
    <svg><rect width="42" height="20"/></svg>
    <img src="/unexpected-image">
    <a href="/unexpected-link">Open</a>
    <script>
      const svg = document.querySelector("svg")
      const label = document.createElementNS(svg.namespaceURI, "text")
      label.textContent = "Running"
      label.setAttribute("y", "40")
      svg.append(label)
      try { top.document.title = "Unexpected" } catch { label.textContent = "Isolated" }
      label.addEventListener("click", () => label.textContent = "Clicked")
      fetch("/unexpected-script").catch(() => {})
      top.location = "/unexpected-top"
    </script>
  </section>`
  const requests: string[] = []
  const previews: string[] = []
  await page.route("**/unexpected-*", (route) => {
    requests.push(route.request().url())
    return route.abort()
  })
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, value } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "preview") {
        previews.push(value)
        return reply({ title: "timeline.html", ext: "html", data: Buffer.from(html).toString("base64") })
      }
      if (op === "open") {
        ws.send(
          JSON.stringify({
            event: "state",
            view,
            reset: true,
            at: 0,
            remove: 0,
            state: { id: "chat", connected: true, idle: true, title: "Test", features: [], commands: [] },
            rows: [
              { id: "reply", role: "assistant", message: { kind: "markdown", text: "Chart\n\n" + marker } },
            ],
          }),
        )
      }
      reply()
    })
  })
  await page.goto("/")
  const button = (name: string) => page.getByRole("button", { name, exact: true })
  const link = button("Preview timeline.html")
  await expect(link).toBeVisible()
  expect(previews).toEqual([])
  await link.click()
  const frame = page.frameLocator("aside.preview iframe")
  await expect(frame.getByRole("heading")).toHaveText("Timeline")
  await expect(frame.getByRole("heading")).toHaveCSS("color", "rgb(1, 2, 3)")
  await expect(frame.locator("rect")).toHaveAttribute("width", "42")
  await expect(frame.locator("a[href],script,meta[http-equiv=refresh]")).toHaveCount(0)
  await expect(page.locator("aside.preview iframe")).toHaveAttribute("sandbox", "")
  if (isMobile) {
    for (const size of [
      { width: 466, height: 678 },
      { width: 876, height: 852 },
    ]) {
      await page.setViewportSize(size)
      await expect(frame.getByRole("heading")).toBeInViewport()
    }
  } else await button("Expand preview").click()
  await button("Show HTML source").click()
  await expect(page.locator(".preview-body pre")).toContainText("unexpected-script")
  await button("Show HTML preview").click()
  await expect(frame.getByRole("heading")).toHaveText("Timeline")
  await button("Run interactive HTML").click()
  const chart = frame.frameLocator("iframe").locator("svg text")
  await expect(chart).toHaveText("Isolated")
  await chart.click()
  await expect(chart).toHaveText("Clicked")
  if (!isMobile) {
    await button("Restore preview").click()
    html = html.replace("Timeline", "Revised timeline")
    await link.click()
    await expect(frame.getByRole("heading")).toHaveText("Revised timeline")
    await expect(page.locator("aside.preview iframe")).toHaveAttribute("sandbox", "")
    await expect(button("Run interactive HTML")).toBeVisible()
  }
  await page.locator("aside.preview").getByRole("button", { name: "Close", exact: true }).click()
  await expect(link).toBeVisible()
  expect(previews).toEqual(isMobile ? [file] : [file, file])
  expect(requests).toEqual([])
})
