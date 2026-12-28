// The dialog about a link that is not simply opened.

import { useEffect, useRef } from 'react'
import type { LinkMessage } from '../state/useAppLinks.ts'

// The most characters of a link's own text that are shown.
const SHOWN_CHARACTERS = 300

function cut(text: string): string {
  const characters = [...text]
  if (characters.length <= SHOWN_CHARACTERS) return text
  return `${characters.slice(0, SHOWN_CHARACTERS - 1).join('')}…`
}

// What the app says about a link it did not simply open. It is a modal dialog so that it is above a
// dialog that is open, and can be used there. Escape leaves everything as it is.
export function LinkDialog({
  message,
  onShow,
  onClose,
}: {
  message: LinkMessage
  onShow: () => void
  onClose: (message: LinkMessage) => void
}) {
  const dialog = useRef<HTMLDialogElement>(null)

  // Also for a newer message, which can come when the dialog has just been closed.
  useEffect(() => {
    if (dialog.current?.open === false) dialog.current.showModal()
  }, [message])

  const close = () => dialog.current?.close()
  return (
    <dialog
      ref={dialog}
      className="dialog link-dialog"
      aria-labelledby="link-title"
      // The browser says so a moment later, when a newer message can have opened the dialog again.
      onClose={() => {
        if (dialog.current?.open !== true) onClose(message)
      }}
    >
      <h2 id="link-title" className="card-title">
        Link
      </h2>
      {message.kind === 'problem' ? (
        <p>{cut(message.message)}</p>
      ) : (
        <p>
          A link wants to open {cut(message.what)}. A dialog is open, and it stays as it is. Showing
          the link closes that dialog.
        </p>
      )}
      <div className="row end dialog-actions">
        {message.kind === 'problem' ? (
          <button type="button" className="secondary" onClick={close}>
            Close
          </button>
        ) : (
          <>
            <button type="button" className="secondary" onClick={close}>
              Keep what is open
            </button>
            <button type="button" className="primary" onClick={onShow}>
              Show it
            </button>
          </>
        )}
      </div>
    </dialog>
  )
}
