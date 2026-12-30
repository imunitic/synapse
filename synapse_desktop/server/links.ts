// App links from programs in the host's own terminals, for the page that shows the app: a program
// such as `synapse-open` posts a `synapse://` link to `/links` with the links token, and the host
// pushes it on the `links` topic to the page that subscribed last, so the page shows it without a
// reload. A page subscribes again when its window gets the focus, which makes it the last.
//
// The links token lets its holder send a link and nothing else: it is not the page's token, which
// the terminals never get.

import { randomBytes } from 'node:crypto'
import type { IncomingMessage, ServerResponse } from 'node:http'

// As long a link as `synapse-open` makes and the app reads.
const MAX_LINK_LENGTH = 100_000

// Where the links posted to the host reach the page.
export interface LinkHub {
  // Calls `show` with each link sent while it is subscribed. Returns what ends the subscription.
  subscribe(show: (link: string) => void): () => void
  // Hands the link to the page that subscribed last; false when no page is subscribed.
  deliver(link: string): boolean
}

// A hub with no page subscribed.
export function createLinkHub(): LinkHub {
  const pages: ((link: string) => void)[] = []
  return {
    subscribe(show) {
      pages.push(show)
      return () => {
        const at = pages.lastIndexOf(show)
        if (at !== -1) pages.splice(at, 1)
      }
    },
    deliver(link) {
      const page = pages.at(-1)
      if (page === undefined) return false
      page(link)
      return true
    },
  }
}

// A new random links token.
export function newLinksToken(): string {
  return randomBytes(24).toString('hex')
}

// The variables a terminal of the host gets, so that `synapse-open` in it reaches the host.
// `address` is the one the host listens on: a private container does not listen on 127.0.0.1.
export function linksEnvironment(
  address: string,
  port: number,
  token: string,
): Record<string, string> {
  return {
    SYNAPSE_DESKTOP_LINKS: `http://${address}:${port}/links`,
    SYNAPSE_DESKTOP_LINKS_TOKEN: token,
  }
}

function answer(res: ServerResponse, status: number, body: object): void {
  res.writeHead(status, { 'content-type': 'application/json' })
  res.end(JSON.stringify(body))
}

// Whether the text is a link the app could be asked to show: it starts with `synapse://`, it is not
// too long and it has no control character. What it names is checked by the page, as for any link.
export function isAppLink(text: string): boolean {
  return /^synapse:\/\//i.test(text) && text.length <= MAX_LINK_LENGTH && !/\p{Cc}/u.test(text)
}

// Handles `POST /links` and answers true; any other request is left to the caller and answers
// false. The answer says whether a page took the link: `{"shown": true}` with 200, or 409 when no
// page is open. A wrong token is 401, a body that is no app link 400.
export function handleLinks(
  req: IncomingMessage,
  res: ServerResponse,
  hub: LinkHub,
  token: string,
): boolean {
  if (req.url !== '/links') return false
  if (req.method !== 'POST') {
    answer(res, 405, { error: 'only POST' })
    return true
  }
  if (req.headers.authorization !== `Bearer ${token}`) {
    req.resume()
    answer(res, 401, { error: 'not allowed' })
    return true
  }
  const chunks: Buffer[] = []
  let size = 0
  req.on('data', (chunk: Buffer) => {
    size += chunk.length
    if (size <= MAX_LINK_LENGTH * 4) chunks.push(chunk)
  })
  req.on('end', () => {
    const link = Buffer.concat(chunks).toString('utf8').trim()
    if (size > MAX_LINK_LENGTH * 4 || !isAppLink(link)) {
      answer(res, 400, { error: 'not an app link' })
      return
    }
    const shown = hub.deliver(link)
    answer(res, shown ? 200 : 409, { shown })
  })
  return true
}
