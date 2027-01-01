import { expect, test, type Page } from "@playwright/test"

async function chat(page: Page, isMobile: boolean, kind: "request" | "assistant") {
  const blocking = kind === "request"
  let currentView: number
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
  let publish!: (resolution?: string, state?: object) => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, key, answers } = JSON.parse(String(raw))
      const reply = (result = {}, error?: string) => ws.send(JSON.stringify({ id, result, error }))
      if (op === "targets") return reply({ items: [{ id: "work", name: "Work" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "open") {
        currentView = view
        publish = (resolution, state) => {
          const rows = ["one", "two"].map((id) => ({
            id,
            turn: "active",
            message: { kind: "lazyAction", count: 1 },
          }))
          const row = blocking
            ? { id: "prompt", turn: "active", message: { kind: "input", id: "ask", questions, resolution } }
            : {
                id: "reply",
                role: "assistant",
                final: true,
                message: { kind: "markdown", text: "Ready for export." },
                prompt: {
                  kind: "input",
                  id: "reply",
                  questions: [{ ...questions[1], id: "0", header: "" }],
                  resolution,
                },
              }
          ws.send(
            JSON.stringify({
              event: "state",
              view,
              reset: true,
              at: 0,
              remove: 0,
              rows: blocking ? [...rows, row] : [row],
              state: {
                id: "chat",
                title: "Chat",
                turn: blocking ? "active" : undefined,
                idle: !blocking,
                connected: true,
                features: [],
                commands: [],
                ...state,
              },
            }),
          )
        }
        publish()
      }
      if (op === "respond" || op === "answer") {
        replies.push({ op, key, answers, view })
        complete = (error) => reply({}, error)
        return
      }
      reply()
    })
  })

  await page.goto("/")
  return {
    replies,
    complete: (error?: string) => complete(error),
    publish: (resolution?: string, state?: object) => publish(resolution, state),
    get view() {
      return currentView
    },
  }
}

test("answer inline questions beside folded actions and retry a rejected reply", async ({
  page,
  isMobile,
}) => {
  const session = await chat(page, isMobile, "request")
  const { replies, complete, publish } = session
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
  await expect(custom).toHaveValue("")
  await other.check()
  await expect(custom).toHaveValue("JSON lines")
  await expect(both).toBeChecked()

  const response = {
    op: "respond",
    key: "ask",
    view: session.view,
    answers: { scope: "Both", format: "JSON lines" },
  }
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

test("reply to assistant questions without replacing the composer draft", async ({ page, isMobile }) => {
  const session = await chat(page, isMobile, "assistant")
  await expect(page.getByText("Ready for export.")).toBeVisible()
  const composer = page.getByLabel("Message", { exact: true })
  await composer.fill("Keep this draft")
  await page.getByRole("radio", { name: /CSV/ }).check()
  await page.getByRole("button", { name: "Submit" }).click()
  await expect
    .poll(() => session.replies)
    .toEqual([{ op: "answer", key: "reply", view: session.view, answers: { "0": "CSV" } }])
  session.complete()
  session.publish("Answer sent")
  await expect(page.getByText("Answer sent")).toBeVisible()
  await expect(composer).toHaveValue("Keep this draft")
})

test("assistant questions follow chat permissions during a turn", async ({ page, isMobile }) => {
  const session = await chat(page, isMobile, "assistant")
  const csv = page.getByRole("radio", { name: /CSV/ })
  await csv.check()
  const submit = page.getByRole("button", { name: "Submit" })
  session.publish(undefined, { readOnly: true })
  await expect(csv).toBeDisabled()
  const running = { turn: "active", idle: false }
  session.publish(undefined, running)
  await expect(submit).toBeDisabled()
  session.publish(undefined, { ...running, features: ["steer"] })
  await expect(submit).toBeEnabled()
  await submit.click()
  await expect.poll(() => session.replies).toHaveLength(1)
  session.complete()
  session.publish("Closed")
  await expect(submit).toHaveCount(0)
})
