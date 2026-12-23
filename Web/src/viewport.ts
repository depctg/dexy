import { useLayoutEffect, useSyncExternalStore } from "react"

// Keep the inner and outer Duo views in the same touch layout. On desktop,
// the third pane opens by default when there's room for both sidebars.
const compact = matchMedia("(max-width: 56.25rem), (max-width: 64rem) and (pointer: coarse)")
const wide = matchMedia("(min-width: 72rem)")

function subscribe(update: () => void) {
  window.addEventListener("resize", update)
  compact.addEventListener("change", update)
  wide.addEventListener("change", update)
  return () => {
    window.removeEventListener("resize", update)
    compact.removeEventListener("change", update)
    wide.removeEventListener("change", update)
  }
}

function layout() {
  return compact.matches ? "compact" : wide.matches ? "wide" : "regular"
}

export function useViewport(theme: string) {
  const mode = useSyncExternalStore(subscribe, layout)
  const phone = mode === "compact"
  useLayoutEffect(() => {
    document.documentElement.dataset.theme = theme
    localStorage.theme = theme
    // System changes are handled by the media conditions in index.html.
    for (const meta of document.querySelectorAll<HTMLMetaElement>('meta[name="theme-color"]')) {
      const dark = theme === "system" ? meta.media.includes("dark") : theme === "dark"
      meta.content = dark ? "#000000" : "#ffffff"
    }
  }, [theme])

  useLayoutEffect(() => {
    if (!phone) return
    const root = document.documentElement
    root.toggleAttribute("data-compact", true)
    const viewport = window.visualViewport
    // Safari can pan as well as resize the visible rectangle. Leave pinch
    // zoom to the browser and fall back to CSS during invalid measurements.
    function update() {
      const visible = viewport?.scale === 1 && viewport.height > 0
      root.style.setProperty("--visible-height", visible ? viewport.height + "px" : "")
      root.style.setProperty("--visible-top", visible ? viewport.offsetTop + "px" : "")
    }
    // Both Duo displays can stay compact while the window changes size.
    window.addEventListener("resize", update)
    viewport?.addEventListener("resize", update)
    viewport?.addEventListener("scroll", update)
    update()
    return () => {
      window.removeEventListener("resize", update)
      viewport?.removeEventListener("resize", update)
      viewport?.removeEventListener("scroll", update)
      root.removeAttribute("data-compact")
      root.style.removeProperty("--visible-height")
      root.style.removeProperty("--visible-top")
    }
  }, [phone])
  return mode
}
