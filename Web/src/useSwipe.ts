import { useRef, type Touch, type TouchEvent } from "react"

// Passive touch handlers leave vertical scrolling, zoom and system gestures to Safari.
export function useSwipe(direction: "left" | "right" | "down" | false, action: () => void) {
  const start = useRef<Touch | null>(null)
  if (!direction) return {}
  function clear() {
    start.current = null
  }
  return {
    onTouchStart(e: TouchEvent) {
      clear()
      if (e.touches.length !== 1 || window.getSelection()?.type === "Range") return
      if (
        direction !== "down" &&
        (e.target as Element).closest("input, textarea, select, dialog, .popup, pre, .table, .attachments")
      )
        return
      start.current = e.touches[0]
    },
    onTouchCancel: clear,
    onTouchEnd(e: TouchEvent) {
      const from = start.current
      clear()
      const to = e.changedTouches[0]
      if (!from || !to || to.identifier !== from.identifier || e.touches.length) return
      const dx = to.clientX - from.clientX
      const dy = to.clientY - from.clientY
      const distance = direction === "down" ? dy : direction === "left" ? -dx : dx
      const drift = direction === "down" ? dx : dy
      if (distance > Math.max(e.currentTarget.clientWidth * 0.15, Math.abs(drift) * 2)) action()
    },
  }
}
