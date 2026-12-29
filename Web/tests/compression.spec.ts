import { expect, test } from "@playwright/test"

test("context compression separates action groups and keeps its own progress and elapsed time", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const now = new Date("2026-01-01T00:00:00Z")
  await page.clock.install({ time: now })
  await page.clock.pauseAt(new Date(now.getTime() + 1000))
  let finish: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "open") {
        const start = now.getTime() / 1000 + 1
        const emit = (running: boolean) => {
          const message = {
            kind: "detail",
            title: "Context compression",
            category: "compression",
            start,
            status: running ? "running" : "completed",
            duration: running ? undefined : 4,
          }
          const command = (id: string) => ({
            id,
            turn: "turn",
            message: {
              kind: "run",
              command: id,
              summary: id,
              status: "completed",
            },
          })
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              reset: running,
              at: running ? 0 : 1,
              remove: running ? 0 : 1,
              state: {
                id: "chat",
                connected: true,
                idle: !running,
                turn: running ? "turn" : null,
                title: "Test",
                features: [],
                commands: [],
              },
              rows: [
                ...(running ? [command("before")] : []),
                {
                  id: "turn/compact",
                  turn: "turn",
                  message,
                  actionStart: start,
                  actionRunning: running,
                  actionEnd: running ? undefined : start + 4,
                },
                ...(running ? [] : [command("after")]),
              ],
            }),
          )
        }
        emit(true)
        finish = () => emit(false)
      }
      reply()
    })
  })
  await page.goto("/")
  const row = page.locator('article[data-row-id="turn/compact"]')
  const groups = page.locator(".transcript .action-count")
  await expect(groups).toHaveText(["Run 1 action"])
  await expect(row.locator("details")).toHaveCount(0)
  await expect(row.locator(".lucide-minimize-2")).toBeVisible()
  await expect(row).toContainText("Compressing context")
  await expect(row.getByRole("img", { name: "In progress" })).toBeVisible()
  for (const target of [page.locator(".work"), row]) {
    await expect(target.locator(".lucide-loader-circle")).toHaveCSS("animation-name", "spin")
    await expect(target.locator(".working-label")).toHaveCSS("animation-name", "shimmer")
  }
  await page.clock.fastForward(3000)
  await expect(row).toContainText("3s")
  const compression = row.locator(".activity-event")
  await expect(compression.locator(".working-label")).toHaveText("Compressing context")
  await page.emulateMedia({ reducedMotion: "reduce" })
  await expect(compression.locator(".spin")).toHaveCSS("animation-name", "none")
  await expect(compression.locator(".working-label")).toHaveCSS("animation-name", "none")
  finish!()
  await expect(row).toContainText("Compressed context")
  await expect(row.locator(".lucide-minimize-2")).toBeVisible()
  await expect(groups).toHaveText(["Run 1 action", "Run 1 action"])
  await expect(row.getByRole("img", { name: "In progress" })).toHaveCount(0)
  await page.clock.fastForward(3000)
  await expect(row).toContainText("4s")
})
