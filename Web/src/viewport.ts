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
    let layoutWidth = innerWidth
    let restingHeight = innerHeight
    let accessory = false
    function keyboard() {
      const editing = document.activeElement?.matches("textarea,input,[contenteditable=true]")
      if (!editing || innerWidth !== layoutWidth) {
        layoutWidth = innerWidth
        restingHeight = innerHeight
        accessory = false
      }
      // Some WebKit versions resize both viewports for the keyboard. Others
      // shrink only the visual viewport. Ignore pinch zoom and pose transients.
      const focused = editing && viewport?.scale === 1
      const keyboardOpen =
        focused && viewport.height > 0 && Math.round(viewport.height) < Math.max(innerHeight, restingHeight)
      // On a Duo with a hardware keyboard, the floating input bar can shift
      // the viewport past the layout bounds without reducing its height.
      if (keyboardOpen) accessory = false
      else if (focused && (viewport.height <= 0 || viewport.offsetTop < 0)) accessory = true
      // Folding while typing can scroll the document beyond the visual
      // viewport, separating the caret from the text. Chat scrolls separately.
      if (focused && (scrollY < 0 || scrollY > viewport.offsetTop)) window.scrollTo(0, 0)
      root.toggleAttribute("data-keyboard", !!keyboardOpen)
      root.toggleAttribute("data-accessory", !!(focused && accessory))
      if (focused && (keyboardOpen || accessory)) {
        // The layout viewport stays valid even if the Duo returns a negative
        // visual viewport height after folding with the input bar open.
        const height = accessory ? root.clientHeight : Math.min(root.clientHeight, viewport.height)
        root.style.setProperty("--keyboard-height", height + "px")
        root.style.setProperty("--keyboard-top", (accessory ? 0 : Math.max(0, viewport.offsetTop)) + "px")
      } else {
        root.style.removeProperty("--keyboard-height")
        root.style.removeProperty("--keyboard-top")
      }
    }
    // Measure the space WebKit actually reserves. Safari tabs may already
    // exclude it, while a standalone window can expose it as a side inset.
    const app = document.querySelector<HTMLElement>(".app")!
    const observer = new ResizeObserver(() => {
      const style = getComputedStyle(app)
      const side = parseFloat(style.paddingRight) - parseFloat(style.paddingLeft)
      const toolbar = app.querySelector("header.top")
      root.toggleAttribute(
        "data-side",
        mobile.matches && !!toolbar && side >= parseFloat(getComputedStyle(toolbar).height),
      )
      keyboard()
    })
    observer.observe(app)
    viewport?.addEventListener("resize", keyboard)
    viewport?.addEventListener("scroll", keyboard)
    window.addEventListener("scroll", keyboard)
    document.addEventListener("focusin", keyboard)
    document.addEventListener("focusout", keyboard)
    return () => {
      observer.disconnect()
      viewport?.removeEventListener("resize", keyboard)
      viewport?.removeEventListener("scroll", keyboard)
      window.removeEventListener("scroll", keyboard)
      document.removeEventListener("focusin", keyboard)
      document.removeEventListener("focusout", keyboard)
    }
  }, [])
}
