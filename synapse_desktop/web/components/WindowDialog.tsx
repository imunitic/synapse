// A dialog over the whole window, with a bar of its name, its actions and Close. It closes with
// Escape, with Close and with a click beside it.

import {
  useLayoutEffect,
  useRef,
  useState,
  type KeyboardEvent,
  type MouseEvent,
  type ReactNode,
} from 'react'
import { createPortal } from 'react-dom'

const onBackdrop = (event: MouseEvent<HTMLDialogElement>) => event.target === event.currentTarget

// A modal dialog that fills the window, with a bar that names it and closes it.
export function WindowDialog({
  label,
  name,
  actions,
  onKeyDown,
  onClose,
  children,
}: {
  // The dialog's accessible name.
  label: string
  // What the bar says at its start.
  name: ReactNode
  // Buttons of the bar before Close.
  actions?: ReactNode
  onKeyDown?: (event: KeyboardEvent<HTMLDialogElement>) => void
  onClose: () => void
  children: (close: () => void) => ReactNode
}) {
  const dialog = useRef<HTMLDialogElement>(null)
  // Whether the mouse went down on the backdrop. Text selected by dragging out of the dialog ends
  // in a click on the backdrop too, and must not close it.
  const pressedBackdrop = useRef(false)
  // The content waits for the open dialog: an editor made in a closed one cannot measure itself.
  const [open, setOpen] = useState(false)

  useLayoutEffect(() => {
    dialog.current?.showModal()
    setOpen(true)
  }, [])

  const close = () => dialog.current?.close()
  return createPortal(
    <dialog
      ref={dialog}
      className="window-dialog"
      aria-label={label}
      // What happens in here is not for what the dialog was opened from, which may be a dialog too:
      // React passes events on to it through the portal, even `close`.
      onClose={(event) => {
        event.stopPropagation()
        onClose()
      }}
      onMouseDown={(event) => {
        pressedBackdrop.current = onBackdrop(event)
      }}
      onClick={(event) => {
        event.stopPropagation()
        if (pressedBackdrop.current && onBackdrop(event)) close()
      }}
      onKeyDown={(event) => {
        event.stopPropagation()
        onKeyDown?.(event)
      }}
    >
      <header className="window-dialog-bar">
        <span className="window-dialog-name">{name}</span>
        {actions}
        <button className="secondary small" onClick={close}>
          Close
        </button>
      </header>
      {open && children(close)}
    </dialog>,
    document.body,
  )
}
