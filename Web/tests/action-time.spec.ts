import { expect, test } from "@playwright/test"

test("Run group keeps earlier timestamps when the final action takes over", async ({ page, isMobile }) => {
  if (isMobile) await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const now = new Date("2026-01-01T00:00:00Z")
  await page.clock.install({ time: now })
  await page.clock.pauseAt(new Date(now.getTime() + 1000))
  const start = now.getTime() / 1000 + 1
  let finish: () => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { id, op, view } = JSON.parse(String(raw))
      const reply = (result = {}) => ws.send(JSON.stringify({ id, result }))
      if (op === "targets") return reply({ items: [{ name: "Test", id: "test" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "open") {
        const row = {
          turn: "t",
          message: { kind: "actionSummary", count: 1, label: "step" },
        }
        const update = (running: boolean) =>
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              reset: true,
              at: 0,
              remove: 0,
              state: {
                id: "chat",
                connected: true,
                title: "Test",
                features: [],
                commands: [],
              },
              rows: [
                { ...row, id: "early", turn: "prev", actionDuration: 20 },
                { ...row, id: "overlap", turn: "prev", actionDuration: 8 },
                { ...row, id: "late", turn: "prev", actionStart: start - 2, actionEnd: start },
                { ...row, id: "one", actionEnd: start - 10 },
                {
                  ...row,
                  id: "two",
                  actionStart: start - 7,
                  actionEnd: start - 1,
                },
                {
                  ...row,
                  id: "three",
                  actionStart: start - 2,
                  actionRunning: running,
                  actionEnd: running ? undefined : start + 3.9999998,
                },
              ],
            }),
          )
        update(true)
        finish = () => update(false)
      }
      reply()
    })
  })
  await page.goto("/")
  const timers = page.locator("article[data-action-group] > details > summary .run-status")
  await expect(timers.first()).toHaveText("20s")
  const timer = timers.last()
  await expect(timer).toHaveText("10s")
  await page.clock.fastForward(4000)
  finish!()
  await expect(timer).toHaveText("14s")
  await page.clock.fastForward(5000)
  await expect(timer).toHaveText("14s")
})
