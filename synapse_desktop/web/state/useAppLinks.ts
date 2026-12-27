// Shows what a link of the app asks to see. A link never takes a person's work away: while a
// dialog is open, it only says what it wants to open, and the person decides.

import { useEffect, useState, type Dispatch } from 'react'
import { resolveAppLink, type LinkOutcome } from '../domain/open-link.ts'
import { transport } from '../transport/index.ts'
import { useConfig } from './config.tsx'
import { onAppLink } from './link-source.ts'
import { scrollWhenShown } from './note-headings.ts'
import { pageTitle, type Action } from './state.ts'

// What the dialog about a link says: why there is nothing to show, or what waits to be shown.
export type LinkMessage =
  { kind: 'problem'; message: string } | { kind: 'waiting'; what: string; shows: Shown }

type Shown = Extract<LinkOutcome, { kind: 'show' }>

// What the app shows about links that arrive.
export interface AppLinks {
  message: LinkMessage | null
  // Shows what waits, in place of every dialog that is open.
  show: () => void
  // Takes this message away, and not a newer one that has come in its place.
  dismiss: (message: LinkMessage) => void
}

const OTHER_DIALOGS = 'dialog[open]:not(.link-dialog)'

function nameOf({ page, run }: Shown): string {
  if (run !== undefined) return `the run dialog of ${run.pipeline}`
  switch (page.kind) {
    case 'note':
      return `the note ${pageTitle(page)}`
    case 'execution':
      return `the run ${pageTitle(page)}`
    case 'definition':
      return `the pipeline ${pageTitle(page)}`
    case 'view':
      return `the view ${page.id}`
    case 'report':
      return `the report ${page.id}`
    case 'schema':
      return `the schema ${page.id}`
    default:
      return pageTitle(page)
  }
}

// Closes every other dialog. Each one says that it closed a moment later, and only then is what it
// was opened from done with it.
async function closeOtherDialogs(): Promise<void> {
  const open = [...document.querySelectorAll<HTMLDialogElement>(OTHER_DIALOGS)]
  await Promise.all(
    open.map(
      (dialog) =>
        new Promise<void>((resolve) => {
          dialog.addEventListener('close', () => resolve(), { once: true })
          dialog.close()
        }),
    ),
  )
}

// A link for a run opens the run dialog over the page that shows, as the Run button of the
// pipeline list does; any other link opens its page.
// What it says once the page shows, such as a heading the note does not have; null for nothing.
function showIt(
  dispatch: Dispatch<Action>,
  { page, run, heading, notice }: Shown,
): LinkMessage | null {
  if (run !== undefined) dispatch({ type: 'openRunDialog', ...run })
  else dispatch({ type: 'openPage', page })
  if (heading !== undefined && page.kind === 'note') scrollWhenShown(page.path, heading)
  return notice === undefined ? null : { kind: 'problem', message: notice }
}

// Opens the page of each link that arrives, or says why it cannot.
export function useAppLinks(dispatch: Dispatch<Action>): AppLinks {
  const { state: config } = useConfig()
  const loading = config.status === 'loading'
  // An object of its own for each link, so that the same link is opened again when it comes again.
  const [arrived, setArrived] = useState<{ link: string } | null>(null)
  const [message, setMessage] = useState<LinkMessage | null>(null)

  useEffect(() => onAppLink((link) => setArrived({ link })), [])

  useEffect(() => {
    if (arrived === null || loading) return
    let newest = true
    void resolveAppLink(transport, arrived.link).then((outcome) => {
      if (!newest) return
      if (outcome.kind === 'problem') {
        setMessage(outcome)
      } else if (document.querySelector(OTHER_DIALOGS) !== null) {
        setMessage({ kind: 'waiting', what: nameOf(outcome), shows: outcome })
      } else {
        setMessage(showIt(dispatch, outcome))
      }
    })
    return () => {
      newest = false
    }
  }, [arrived, loading, dispatch])

  return {
    message,
    show: () => {
      if (message?.kind !== 'waiting') return
      const { shows } = message
      setMessage(null)
      void closeOtherDialogs().then(() => setMessage(showIt(dispatch, shows)))
    },
    dismiss: (dismissed) => setMessage((now) => (now === dismissed ? null : now)),
  }
}
