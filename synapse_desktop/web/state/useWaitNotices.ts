// A system notification when a run starts waiting for a person, while the app's window is not in
// front and the setting is on. Every run in the work directory counts, started here or not. The
// runs are read only while the setting is on, and a wait already there when reading starts never
// notifies. In the desktop app it goes through the notification plugin, which on desktop does not
// report a click, so the run is opened from the Executions sidebar there. In a browser it is the
// page's own Notification, and a click on it brings the page to the front and opens the run's page.

import { useCallback, useEffect, useRef } from 'react'
import {
  isPermissionGranted,
  requestPermission,
  sendNotification,
} from '@tauri-apps/plugin-notification'
import { listExecutions } from '../domain/executions.ts'
import { WaitWatch, type WaitNotice } from '../domain/wait-notices.ts'
import { inTauri } from '../transport/tauri-link.ts'
import { transport } from '../transport/index.ts'
import { useConfig } from './config.tsx'
import { useWatch } from './useWatch.ts'

const POLL_MS = 2500

async function notifyInApp(notice: WaitNotice): Promise<void> {
  const granted = (await isPermissionGranted()) || (await requestPermission()) === 'granted'
  if (granted) sendNotification({ title: notice.title, body: notice.body })
}

async function notifyInBrowser(notice: WaitNotice, open: (id: string) => void): Promise<void> {
  if (typeof Notification === 'undefined') return
  // Asked the first time a run waits, not when the page loads.
  const permission =
    Notification.permission === 'default'
      ? await Notification.requestPermission()
      : Notification.permission
  if (permission !== 'granted') return
  const shown = new Notification(notice.title, { body: notice.body, tag: notice.key })
  shown.onclick = () => {
    window.focus()
    open(notice.id)
    shown.close()
  }
}

// `open` shows a run's execution page.
export function useWaitNotices(open: (id: string) => void): void {
  const { state: config } = useConfig()
  const enabled = config.status === 'ready' && config.config.notifyWhenWaiting
  const latest = useRef({ enabled, open })
  useEffect(() => {
    latest.current = { enabled, open }
  })
  // The waits already seen, shown or not: a wait seen while the window was in front never
  // notifies later.
  const watch = useRef(new WaitWatch())

  const read = useCallback(async () => {
    if (!latest.current.enabled) return
    const runs = await listExecutions(transport).catch(() => null)
    if (runs === null || !latest.current.enabled) return
    const notices = watch.current.read(runs)
    if (document.hasFocus()) return
    for (const notice of notices) {
      const shown = inTauri()
        ? notifyInApp(notice)
        : notifyInBrowser(notice, (id) => latest.current.open(id))
      shown.catch((error: unknown) => console.error(error))
    }
  }, [])

  useWatch('work', () => void read())
  useEffect(() => {
    if (!enabled) {
      watch.current.pause()
      return
    }
    void read()
    const timer = setInterval(() => void read(), POLL_MS)
    return () => clearInterval(timer)
  }, [enabled, read])
}
