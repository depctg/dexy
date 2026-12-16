import { defineConfig } from "@playwright/test"
const port = Number(process.env.DEXY_WEB_PORT || 8371)
const baseURL = "http://127.0.0.1:" + port
export default defineConfig({
  testDir: "tests",
  workers: 1,
  timeout: 60000,
  expect: { timeout: 12000 },
  use: { baseURL, screenshot: "only-on-failure" },
  webServer: {
    command: "cd .. && exec ./scripts/web-fixture",
    url: baseURL,
    timeout: 130000,
    gracefulShutdown: { signal: "SIGTERM", timeout: 5000 },
    reuseExistingServer: process.env.DEXY_REUSE_FIXTURE === "1",
  },
  projects: [
    {
      name: "desktop",
      use: {
        browserName: "chromium",
        channel: "chrome",
        viewport: { width: 1456, height: 868 },
        colorScheme: "dark",
      },
    },
    {
      name: "mobile",
      use: {
        browserName: "webkit",
        hasTouch: true,
        isMobile: true,
        viewport: { width: 402, height: 874 },
        colorScheme: "light",
      },
    },
  ],
})
