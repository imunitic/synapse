// Opening a web address outside the app: through the opener plugin in the desktop app's window,
// and in a new tab when the page runs in a browser.

import { openUrl } from '@tauri-apps/plugin-opener'
import { outsideUrl } from '../domain/web-links.ts'
import { inTauri } from '../transport/tauri-link.ts'

// Opens a web address in the system browser; any other address is not opened.
export function openWebAddress(url: string): void {
  if (outsideUrl(url) === '') return
  if (inTauri()) {
    // The app's capability matches the scheme in lower case only.
    openUrl(url.replace(/^https?/i, (scheme) => scheme.toLowerCase())).catch((error: unknown) =>
      console.error(error),
    )
  } else {
    window.open(url, '_blank', 'noopener,noreferrer')
  }
}
