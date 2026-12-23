import { useRef, type Touch, type TouchEvent } from "react"

type SwipeActions = { left?: () => void; right?: () => void } | { down: () => void }

// Passive touch handlers leave vertical scrolling, zoom and system gestures to Safari.
export function useSwipe(actions: SwipeActions | false) {
  const start = useRef<Touch | null>(null)
  if (!actions) return {}
  const vertical = "down" in actions
  function clear() {
    start.current = null
  }
  return {
    onTouchStart(e: TouchEvent) {
      clear()
      if (e.touches.length !== 1 || window.getSelection()?.type === "Range") return
      if (
        !vertical &&
        ((window.visualViewport?.scale ?? 1) > 1 ||
          (e.target as Element).closest(
            "input, textarea, select, dialog, .popup, pre, .table, .katex-display, .attachments",
          ))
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
      if (window.getSelection()?.type === "Range") return
      const dx = to.clientX - from.clientX
      const dy = to.clientY - from.clientY
      const distance = vertical ? dy : Math.abs(dx)
      const drift = vertical ? dx : dy
      if (distance <= Math.max(e.currentTarget.clientWidth * 0.15, Math.abs(drift) * 2)) return
      if (vertical) actions.down()
      else if (dx < 0) actions.left?.()
      else actions.right?.()
    },
  }
}
