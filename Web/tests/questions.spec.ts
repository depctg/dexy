import { expect, test, type Page } from "@playwright/test"

type Update = { resolution?: string; answers?: Record<string, string>; state?: object }

async function chat(page: Page, isMobile: boolean, kind: "request" | "assistant" | "secret", text = "") {
  const blocking = kind !== "assistant"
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
      secret: kind === "secret",
      options: kind === "secret" ? [] : [{ label: "CSV", detail: "Spreadsheet" }],
    },
  ]
  const replies: object[] = []
  let complete!: (error?: string) => void
  let publish!: (update?: Update) => void
  await page.routeWebSocket("**/ws", (ws) => {
    ws.onMessage((raw) => {
      const { op, id, view, key, answers } = JSON.parse(String(raw))
      const reply = (result = {}, error?: string) => ws.send(JSON.stringify({ id, result, error }))
      if (op === "targets") return reply({ items: [{ id: "work", name: "Work" }] })
      if (op === "list") return reply({ items: [] })
      if (op === "open") {
        currentView = view
        publish = ({ resolution, state, answers } = {}) => {
          const rows = ["one", "two"].map((id) => ({
            id,
            turn: "active",
            message: { kind: "lazyAction", count: 1 },
          }))
          const row = blocking
            ? {
                id: "prompt",
                turn: "active",
                message: { kind: "input", id: "ask", questions, resolution, answers },
              }
            : {
                id: "reply",
                role: "assistant",
                final: true,
                message: { kind: "markdown", text },
                prompt: {
                  kind: "input",
                  id: "reply",
                  questions: [{ ...questions[1], id: "0", header: "" }],
                  resolution,
                  answers,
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
    publish: (update: Update) => publish(update),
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
  const both = page.getByRole("button", { name: /Both/ })
  const custom = page.getByPlaceholder("Your answer")
  await both.click()
  await custom.fill("   ")
  await expect(submit).toBeDisabled()
  await custom.fill("JSON lines")
  await expect(submit).toBeEnabled()
  expect(replies).toEqual([])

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
  publish({ resolution: "Answer sent", answers: response.answers })
  const cards = page.locator(".questions fieldset")
  await expect(cards.filter({ hasText: "Which clients?" })).toContainText("Both")
  await expect(cards.filter({ hasText: "Which file format?" })).toContainText("JSON lines")
  await expect(submit).toHaveCount(0)
  await expect(custom).toHaveCount(0)
  await expect(both).toHaveCount(0)
})

test("the final suggestion sends all answers and keeps secrets masked", async ({ page, isMobile }) => {
  const session = await chat(page, isMobile, "secret")
  const custom = page.getByPlaceholder("Your answer")
  await expect(custom).toHaveAttribute("type", "password")
  await custom.fill("private-value")
  await page.getByRole("button", { name: /Both/ }).click()
  await expect
    .poll(() => session.replies)
    .toEqual([
      { op: "respond", key: "ask", view: session.view, answers: { scope: "Both", format: "private-value" } },
    ])
  session.complete()
  session.publish({ resolution: "Answer sent", answers: { scope: "Both" } })
  await expect(custom).toHaveCount(0)
  await expect(page.locator(".questions")).toContainText("Both")
  await expect(page.locator(".questions")).toContainText("••••••")
  await expect(page.locator("body")).not.toContainText("private-value")
})

test("a single tap answers an assistant question and preserves prose and composer draft", async ({
  page,
  isMobile,
}) => {
  const session = await chat(page, isMobile, "assistant", "Ready for export.")
  await expect(page.getByText("Ready for export.")).toBeVisible()
  const composer = page.getByLabel("Message", { exact: true })
  await composer.fill("Keep this draft")
  const csv = page.getByRole("button", { name: /CSV/ })
  await csv.click()
  await expect
    .poll(() => session.replies)
    .toEqual([{ op: "answer", key: "reply", view: session.view, answers: { "0": "CSV" } }])
  await expect(csv).toBeDisabled()
  session.complete()
  session.publish({ resolution: "Answer sent", answers: { "0": "CSV" } })
  await expect(csv).toHaveCount(0)
  await expect(page.locator(".questions")).toContainText("CSV")
  await expect(page.getByText("Ready for export.")).toBeVisible()
  await expect(composer).toHaveValue("Keep this draft")
})

test("question-only replies stay visible once and respect chat permissions", async ({ page, isMobile }) => {
  // The host removes duplicate prose, leaving empty Markdown beside the prompt.
  const session = await chat(page, isMobile, "assistant")
  const question = page.getByText("Which file format?")
  await expect(question).toBeVisible()
  const csv = page.getByRole("button", { name: /CSV/ })
  session.publish({ state: { readOnly: true } })
  await expect(csv).toBeDisabled()
  const running = { turn: "active", idle: false }
  session.publish({ state: running })
  await expect(csv).toBeDisabled()
  session.publish({ state: { ...running, features: ["steer"] } })
  await expect(csv).toBeEnabled()
  await page.getByPlaceholder("Your answer").fill("TSV")
  await page.getByRole("button", { name: "Submit" }).click()
  await expect
    .poll(() => session.replies)
    .toEqual([{ op: "answer", key: "reply", view: session.view, answers: { "0": "TSV" } }])
  session.complete()
  session.publish({ resolution: "Answer sent", answers: { "0": "TSV" } })
  await expect(page.locator(".questions")).toContainText("TSV")
  await expect(question).toBeVisible()
  await expect(csv).toHaveCount(0)
})

test("search finds the saved answer without adding it to copied replies", async ({ page, isMobile }) => {
  const session = await chat(page, isMobile, "assistant")
  const find = page.getByPlaceholder("Find in chat")
  await page.getByRole("button", { name: "Find in chat" }).click()
  await find.fill("CSV")
  await expect(page.locator("article.hit")).toHaveCount(1)
  session.publish({ resolution: "Answer sent", answers: { "0": "JSON lines" } })
  await expect(page.locator(".questions")).toContainText("JSON lines")
  await expect(page.locator("article.hit")).toHaveCount(0)
  await find.fill("JSON lines")
  await expect(page.locator("article.hit")).toHaveCount(1)
  await page.evaluate(() => Object.defineProperty(navigator, "clipboard", { value: undefined }))
  await page.getByRole("button", { name: "Copy reply" }).click()
  await expect(page.getByLabel("Text to copy")).toHaveValue("Which file format?")
})
