import { useState, type ReactNode } from "react"
import {
  autoUpdate,
  flip,
  FloatingFocusManager,
  FloatingPortal,
  offset,
  shift,
  size,
  useClick,
  useDismiss,
  useFloating,
  useInteractions,
  useRole,
} from "@floating-ui/react"

// The app frame follows Safari's safe insets. Use the same clipping boundary
// for every floating menu, including portals opened by the side toolbar.
const bounds = { boundary: document.getElementById("root")!, padding: 8 }

export function Popover({
  label,
  className,
  trigger,
  children,
}: {
  label: string
  className: string
  trigger: ReactNode
  children: (close: () => void) => ReactNode
}) {
  const [open, setOpen] = useState(false)
  const { refs, floatingStyles, context } = useFloating({
    open,
    onOpenChange: setOpen,
    placement: "top",
    whileElementsMounted: autoUpdate,
    middleware: [
      offset(6),
      flip(bounds),
      shift(bounds),
      size({
        ...bounds,
        apply({ availableHeight, availableWidth, elements }) {
          Object.assign(elements.floating.style, {
            maxHeight: Math.max(0, availableHeight) + "px",
            maxWidth: Math.max(0, availableWidth) + "px",
          })
        },
      }),
    ],
  })
  const { getReferenceProps, getFloatingProps } = useInteractions([
    useClick(context),
    useDismiss(context),
    useRole(context),
  ])
  return (
    <>
      <button ref={refs.setReference} className={className} aria-label={label} {...getReferenceProps()}>
        {trigger}
      </button>
      {open && (
        <FloatingPortal>
          <FloatingFocusManager context={context} initialFocus={refs.floating} modal={false}>
            <div
              ref={refs.setFloating}
              style={floatingStyles}
              className={"popup " + className + "-menu"}
              aria-label={label}
              {...getFloatingProps()}
            >
              {children(() => setOpen(false))}
            </div>
          </FloatingFocusManager>
        </FloatingPortal>
      )}
    </>
  )
}
