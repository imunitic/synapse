// Where the app starts: what has to be in place before the first drawing, then the drawing.

import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { App } from './App.tsx'
import './index.css'
import { startTheme } from '../state/theme.ts'
import { startPlainTyping } from '../state/plain-typing.ts'
import { startFileDropGuard } from '../state/file-drop.ts'
import { inTauri } from '../transport/tauri-link.ts'
import { registerServiceWorker } from './service-worker.ts'

const root = document.getElementById('root')
if (root === null) throw new Error('index.html has no #root element')

// The theme is put on the page before it is drawn, so that it does not jump or flash.
startTheme()
// What is typed in a field stays as typed: no capitalizing or correcting by macOS.
startPlainTyping()
// A file dropped beside the place that takes it does not replace the app.
startFileDropGuard()
// A production build in a browser caches its hashed assets; the desktop app and development do not.
registerServiceWorker({
  production: import.meta.env.PROD,
  inDesktopApp: inTauri(),
  serviceWorker: navigator.serviceWorker,
})

createRoot(root).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
