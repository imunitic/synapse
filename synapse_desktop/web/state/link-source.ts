// The links of the app, `synapse://...`, as they reach the page: in a browser from the fragment
// of its address, `#open=synapse://...`, in the desktop app from the app, which the system hands
// them to.

import { Channel, invoke } from '@tauri-apps/api/core'
import { transport } from '../transport/index.ts'
import { inTauri } from '../transport/tauri-link.ts'

const FRAGMENT = '#open='

// Keeps the newest link until a handler takes it.
export class LinkSource {
  private waiting: string | null = null
  private handler: ((link: string) => void) | null = null

  // Takes a link that has arrived; it replaces one that still waits.
  arrive(link: string): void {
    this.waiting = link
    this.deliverSoon()
  }

  // The handler takes the place of the one before it. Returns what ends the subscription.
  subscribe(handler: (link: string) => void): () => void {
    this.handler = handler
    this.deliverSoon()
    return () => {
      if (this.handler === handler) this.handler = null
    }
  }

  // In a microtask, to the handler there is by then: in development React mounts a component,
  // unmounts it and mounts it again, and the link has to reach the one that stays.
  private deliverSoon(): void {
    queueMicrotask(() => {
      if (this.waiting === null || this.handler === null) return
      const link = this.waiting
      this.waiting = null
      this.handler(link)
    })
  }
}

// The link in a fragment, as it is there: it is decoded where it is read.
export function fragmentLink(hash: string): string | null {
  return hash.startsWith(FRAGMENT) ? hash.slice(FRAGMENT.length) : null
}

// The links the host sends from its terminals. The host gives a link to the page that subscribed
// last, so the page subscribes again when its window gets the focus: the one the person looks at
// shows it.
function startHostSource(source: LinkSource): void {
  const watch = transport.watchLinks?.bind(transport)
  if (watch === undefined) return
  let stop = watch((link) => source.arrive(link))
  window.addEventListener('focus', () => {
    stop()
    stop = watch((link) => source.arrive(link))
  })
}

function startBrowserSource(source: LinkSource): void {
  const take = () => {
    const link = fragmentLink(location.hash)
    if (link === null) return
    // A reload does not open it again.
    history.replaceState(null, '', location.pathname + location.search)
    source.arrive(link)
  }
  window.addEventListener('hashchange', take)
  take()
}

function startTauriSource(source: LinkSource): void {
  const channel = new Channel<string>()
  channel.onmessage = (link) => source.arrive(link)
  void invoke('links_listen', { onLink: channel })
}

let pageSource: LinkSource | null = null

function source(): LinkSource {
  if (pageSource === null) {
    pageSource = new LinkSource()
    if (inTauri()) startTauriSource(pageSource)
    else {
      startBrowserSource(pageSource)
      startHostSource(pageSource)
    }
  }
  return pageSource
}

// Calls the handler with each link that reaches the page. Returns what ends the subscription.
export function onAppLink(handler: (link: string) => void): () => void {
  return source().subscribe(handler)
}

// A link from inside the page, such as one clicked in a terminal: it is shown as one from the
// system is, without leaving the page.
export function arriveAppLink(link: string): void {
  source().arrive(link)
}
