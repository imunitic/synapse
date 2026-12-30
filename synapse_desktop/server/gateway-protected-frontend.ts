// Detached authenticated frontend delivery for the future private PWA gateway.
// The operator provides a *fixed* build manifest: no URL-to-filesystem lookup,
// path traversal, directory listing, implicit index fallback, or dynamic proxy.
import type { IncomingMessage, Server, ServerResponse } from 'node:http'
import { BUS_PATH } from '../shared/constants.ts'
import { GATEWAY_HEALTH_PATH } from './gateway-health.ts'
import { AUTH_PATHS } from './gateway-http-auth.ts'
import type { createGatewaySessions } from './gateway-sessions.ts'
import {
  chooseEncoding,
  etagOf,
  IMMUTABLE_CACHE,
  notModified,
  prepareAsset,
} from './gateway-asset-encodings.ts'

type SessionStore = Pick<ReturnType<typeof createGatewaySessions>, 'authenticate'>

export interface ProtectedAsset {
  readonly content: Buffer | string
  readonly contentType: string
}

export interface ProtectedFrontendOptions {
  readonly publicHost: string
  readonly sessions: SessionStore
  readonly assets: ReadonlyMap<string, ProtectedAsset>
}

const CSP =
  "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self' data:; base-uri 'none'; object-src 'none'; frame-ancestors 'none'"

// The app icons, served without a login. iPadOS fetches the apple-touch-icon for a home-screen
// icon without the session cookie, so behind the login it gets a 401 and shows a placeholder.
// They are the desktop app's public artwork; the manifest, sw.js and the app keep the login.
export const PUBLIC_ICON_PATHS: readonly string[] = [
  '/favicon.ico',
  '/apple-touch-icon.png',
  '/icon-192.png',
  '/icon-512.png',
  '/icon-maskable-512.png',
]

// Paths other handlers own, from their own definitions, so that a route added there is reserved here.
const RESERVED: readonly string[] = [...AUTH_PATHS, GATEWAY_HEALTH_PATH, BUS_PATH]

function validPath(path: string): boolean {
  return (
    path.startsWith('/') &&
    path.length <= 1024 &&
    !path.includes('?') &&
    !path.includes('#') &&
    !path.includes('\\') &&
    !path.includes('%') &&
    !path.includes('//') &&
    !path.includes('/./') &&
    !path.includes('/../') &&
    !path.endsWith('/.') &&
    !path.endsWith('/..') &&
    !/[^\x20-\x7e]/.test(path)
  )
}

export function createProtectedFrontendHandler(options: ProtectedFrontendOptions) {
  if (options.assets.size === 0 || !options.assets.has('/')) {
    throw new Error('missing protected frontend index')
  }
  for (const [path, asset] of options.assets) {
    if (
      !validPath(path) ||
      RESERVED.includes(path) ||
      path.startsWith('/auth/') ||
      path.startsWith('/api/') ||
      !asset.contentType ||
      /[\r\n]/.test(asset.contentType)
    ) {
      throw new Error('invalid protected frontend manifest')
    }
  }
  // Compressed and tagged once, here, not on each request.
  const prepared = new Map(
    [...options.assets].map(([path, asset]) => [
      path,
      prepareAsset(path, asset.content, asset.contentType),
    ]),
  )

  return (request: IncomingMessage, response: ServerResponse) => {
    const path = request.url ?? ''
    // The auth endpoints and /healthz have separate HTTP request handlers.
    // The WebSocket bus is handled by an upgrade listener, not plain HTTP.
    if (RESERVED.includes(path) && path !== BUS_PATH) return

    const respond = (status: number, body = '', extra: Readonly<Record<string, string>> = {}) => {
      response.writeHead(status, {
        ...extra,
        'Content-Type': 'text/plain; charset=utf-8',
        'Content-Length': Buffer.byteLength(body),
        'Cache-Control': 'no-store',
        'X-Content-Type-Options': 'nosniff',
      })
      response.end(body)
    }

    if (request.headers.host !== options.publicHost) {
      respond(403)
      return
    }
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      respond(405, '', { Allow: 'GET, HEAD' })
      return
    }
    if (!validPath(path)) {
      respond(404)
      return
    }

    void (async () => {
      try {
        // Navigation and static asset requests often have no Origin header.
        // They must rely on the exact Host and an authenticated HttpOnly cookie,
        // but for the public app icons.
        const open = PUBLIC_ICON_PATHS.includes(path)
        const session = open ? null : await options.sessions.authenticate(request)
        if (!open && !session) {
          // Only an ordinary browser navigation to the application root may
          // discover the public login page. Never redirect scripts or APIs.
          if (
            path === '/' &&
            request.method === 'GET' &&
            request.headers.accept?.split(',').some((value) => value.trim().startsWith('text/html'))
          ) {
            response.writeHead(302, {
              Location: '/login',
              'Cache-Control': 'no-store',
              'X-Content-Type-Options': 'nosniff',
            })
            response.end()
            return
          }
          respond(401)
          return
        }
        // Only after the login is checked: a kept file is still asked for, and refused, without it.
        const asset = prepared.get(path)
        if (!asset) {
          respond(404)
          return
        }
        const encoding = chooseEncoding(request.headers['accept-encoding'], asset.encoded)
        const bytes =
          encoding === null ? asset.identity : (asset.encoded[encoding] ?? asset.identity)
        const kept = asset.cacheControl === IMMUTABLE_CACHE
        const headers = {
          'Cache-Control': asset.cacheControl,
          // The same path is sent compressed or not by what the browser accepts.
          ...(Object.keys(asset.encoded).length > 0 ? { Vary: 'Accept-Encoding' } : {}),
          ...(kept ? { ETag: etagOf(asset, encoding) } : {}),
          'X-Content-Type-Options': 'nosniff',
          'Content-Security-Policy': CSP,
        }
        if (kept && notModified(request.headers['if-none-match'], asset)) {
          response.writeHead(304, headers)
          response.end()
          return
        }
        response.writeHead(200, {
          ...headers,
          'Content-Type': asset.contentType,
          'Content-Length': bytes.length,
          ...(encoding === null ? {} : { 'Content-Encoding': encoding }),
        })
        response.end(request.method === 'HEAD' ? undefined : bytes)
      } catch {
        if (!response.headersSent && !response.destroyed) respond(503)
      }
    })()
  }
}

export function attachProtectedFrontend(server: Server, options: ProtectedFrontendOptions): void {
  server.on('request', createProtectedFrontendHandler(options))
}
