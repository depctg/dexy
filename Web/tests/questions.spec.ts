import { expect, test } from "@playwright/test"

test("answer inline questions beside folded actions and retry a rejected reply", async ({
  page,
  isMobile,
}) => {
  if (isMobile)
    await page.addInitScript(() => Object.defineProperty(navigator, "standalone", { value: true }))
  const questions = [
    {
      id: "scope",
      header: "Scope",
      question: "Which clients?",
      other: false,
      secret: false,
      options: [
        { label: "Both", detail: "Desktop and phone" },
        { label: "Desktop", detail: "Web only" },
      ],
    },
    {
      id: "format",
      header: "Format",
      question: "Which file format?",
      other: true,
      secret: false,
      options: [{ label: "CSV", detail: "Spreadsheet" }],
    },
  ]
  const replies: object[] = []
  let complete!: (error?: string) => void
  let publish!: (resolution?: string) => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, key, answers } = JSON.parse(String(raw))
      const reply = (result = {}, error?: string) => ws.send(JSON.stringify({ id, result, error }))
      if (op === "targets") return reply({ items: [{ id: "work", name: "Work" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "open") {
        publish = (resolution) => {
          const rows = ["one", "two"].map((id) => ({
            id,
            turn: "active",
            message: { kind: "lazyAction", count: 1 },
          }))
          const input = { kind: "input", id: "ask", questions, resolution }
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              reset: true,
              at: 0,
              remove: 0,
              rows: [...rows, { id: "prompt", turn: "active", message: input }],
              state: {
                id: "chat",
                title: "Chat",
                turn: "active",
                connected: true,
                features: [],
                commands: [],
              },
            }),
          )
        }
        publish()
      }
      if (op === "respond") {
        replies.push({ key, answers })
        complete = (error) => reply({}, error)
        return
      }
      reply()
    })
  })

  await page.goto("/")
  await expect(page.getByText("Run 2 actions")).toBeVisible()
  await expect(page.getByText("Which clients?")).toBeVisible()
  await expect(page.getByText("Desktop and phone")).toBeVisible()
  const submit = page.getByRole("button", { name: "Submit" })
  const both = page.getByRole("radio", { name: /Both/ })
  const csv = page.getByRole("radio", { name: /CSV/ })
  const custom = page.getByPlaceholder("Your answer")
  await both.check()
  await expect(submit).toBeDisabled()
  await csv.check()
  await expect(submit).toBeEnabled()
  await custom.fill("   ")
  await expect(csv).not.toBeChecked()
  await expect(submit).toBeDisabled()
  await custom.fill("JSON lines")
  const other = page.getByRole("radio", { name: "Other", exact: true })
  await expect(other).toBeChecked()
  await csv.check()
  await expect(other).not.toBeChecked()
  await other.check()
  await expect(custom).toHaveValue("JSON lines")
  await expect(both).toBeChecked()

  const response = { key: "ask", answers: { scope: "Both", format: "JSON lines" } }
  await submit.click()
  await expect.poll(() => replies).toEqual([response])
  await expect(submit).toBeDisabled()
  complete("Could not deliver reply")
  await expect(page.getByText("Could not deliver reply")).toBeVisible()
  await expect(custom).toHaveValue("JSON lines")
  await submit.click()
  await expect.poll(() => replies).toEqual([response, response])
  complete()
  await expect(submit).toBeDisabled()
  publish("Answered")
  await expect(page.getByText("Answered")).toBeVisible()
  await expect(submit).toHaveCount(0)
  await expect(custom).toHaveCount(0)
})
