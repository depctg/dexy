// Rasterize the SVG at each install size with the same Chrome used by the browser suite.
import { chromium } from "@playwright/test"
import { readFile, writeFile } from "node:fs/promises"

const svg = await readFile("public/icon.svg", "utf8")
const browser = await chromium.launch({ channel: "chrome" })
try {
  const page = await browser.newPage()
  for (const [filename, size, mask] of [
    ["icon-180", 180],
    ["icon-192", 192],
    ["icon-512", 512],
    ["icon-maskable", 512, true],
  ]) {
    // Keep the emblem inside the launcher's safe circle. The shaft runs to the edge.
    const source = mask
      ? svg.replace('id="mark"', 'id="mark" transform="translate(169 169) scale(.73)"')
      : svg
    const data = await page.evaluate(
      async ({ source, size }) => {
        const image = new Image()
        image.src = "data:image/svg+xml," + encodeURIComponent(source)
        await image.decode()
        const canvas = document.createElement("canvas")
        canvas.width = canvas.height = size
        const ctx = canvas.getContext("2d", { alpha: false })
        ctx.imageSmoothingQuality = "high"
        ctx.drawImage(image, 0, 0, size, size)
        return canvas.toDataURL().split(",")[1]
      },
      { source, size },
    )
    await writeFile("public/" + filename + ".png", Buffer.from(data, "base64"))
  }
} finally {
  await browser.close()
}
