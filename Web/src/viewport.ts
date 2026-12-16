import { useLayoutEffect } from "react"

export const mobile = matchMedia("(max-width: 900px), (max-width: 1024px) and (pointer: coarse)")

// Keep standalone layout in CSS, including through Duo transitions. The visual
// viewport can briefly report invalid sizes during a pose change.
export function useViewport(theme: string) {
  useLayoutEffect(() => {
    const root = document.documentElement
    root.dataset.theme = theme
    localStorage.theme = theme
    const system = matchMedia("(prefers-color-scheme: dark)")
    const update = () => {
      const dark = theme === "system" ? system.matches : theme === "dark"
      document.querySelectorAll<HTMLMetaElement>('meta[name="theme-color"]').forEach((meta) => {
        meta.content = dark ? "#000000" : "#ffffff"
      })
    }
    update()
    system.addEventListener("change", update)
    return () => system.removeEventListener("change", update)
  }, [theme])

  useLayoutEffect(() => {
    const root = document.documentElement
    const viewport = window.visualViewport
    function keyboard() {
      const editing = document.activeElement?.matches("textarea,input,[contenteditable=true]")
      const visible =
        editing &&
        viewport &&
        viewport.scale === 1 &&
        viewport.height > 0 &&
        viewport.height < innerHeight - 80
      root.toggleAttribute("data-keyboard", !!visible)
      if (visible) {
        root.style.setProperty("--keyboard-height", viewport.height + "px")
        root.style.setProperty("--keyboard-top", Math.max(0, viewport.offsetTop) + "px")
      } else {
        root.style.removeProperty("--keyboard-height")
        root.style.removeProperty("--keyboard-top")
      }
    }
    // Measure the space WebKit actually reserves. Safari tabs may already
    // exclude it, while a standalone window can expose it as a side inset.
    const app = document.querySelector<HTMLElement>(".app")!
    const observer = new ResizeObserver(() => {
      root.toggleAttribute(
        "data-side",
        parseFloat(getComputedStyle(app).paddingRight) >= 64 && innerWidth < 600,
      )
      keyboard()
    })
    observer.observe(app)
    viewport?.addEventListener("resize", keyboard)
    viewport?.addEventListener("scroll", keyboard)
    document.addEventListener("focusin", keyboard)
    document.addEventListener("focusout", keyboard)
    return () => {
      observer.disconnect()
      viewport?.removeEventListener("resize", keyboard)
      viewport?.removeEventListener("scroll", keyboard)
      document.removeEventListener("focusin", keyboard)
      document.removeEventListener("focusout", keyboard)
    }
  }, [])
}
