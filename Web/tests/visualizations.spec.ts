import { test, expect } from "@playwright/test"
import { references } from "../src/references"

const marker = (path: string) => "\uE200visualize\uE202" + JSON.stringify({ path }) + "\uE201"
const outputs = (text: string) => references({ kind: "markdown", text })

test("visualizations use the same preview paths as Markdown links", () => {
  const first = marker("/workspace/chart.html")
  expect(outputs(first.slice(0, -1))).toEqual([])
  expect(outputs(first + "\n\n**See** " + marker("results/a #1?.html") + " and [notes](notes.md)")).toEqual([
    { path: "/workspace/chart.html", title: "chart.html" },
    { path: "results/a%20%231%3F.html", title: "a #1?.html" },
    { path: "notes.md", title: "notes.md" },
  ])
})

test("examples, malformed markers and external paths do not become preview links", () => {
  const entry = marker("/workspace/chart.html")
  expect(outputs("`" + entry + "`\n\n~~~\n" + entry + "\n~~~\n\n[" + entry + "](notes.md)")).toEqual([
    { path: "notes.md", title: "notes.md" },
  ])
  expect(
    outputs(
      [
        "\uE200visualize\uE202{}\uE201",
        "\uE200visualize\uE202{broken}\uE201",
        marker("javascript:bad.html"),
        marker("//example.invalid/page.html"),
        marker("https://example.invalid/page.html"),
        marker("bad\nfile.html"),
        entry,
      ].join("\n\n"),
    ),
  ).toEqual([{ path: "/workspace/chart.html", title: "chart.html" }])
})

test("JSON paths preserve Markdown punctuation and escaped characters", () => {
  const path = '/workspace/**a** "v1" 99%.html'
  expect(outputs(marker(path))).toEqual([
    { path: "/workspace/**a**%20%22v1%22%2099%25.html", title: '**a** "v1" 99%.html' },
  ])
})
