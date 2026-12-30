// Opt-in, loopback-only Chromium smoke test for the detached private gateway.
// Requires `npm run build` and `npx playwright install chromium`.
// Does NOT enable remote host mode, contact the VPS or start a public listener.
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { join } from 'node:path'
import { chromium } from '@playwright/test'
import { WebSocketServer } from 'ws'
import { BUS_PATH, TOKEN_HEADER } from '../shared/constants.ts'
import { DEFAULT_MAX_CONNECTIONS_PER_USER } from '../server/gateway.ts'
import { attachPrivateGateway } from '../server/gateway-private-entry.ts'
import { hashGatewayPassword } from '../server/gateway-password-verifier.ts'
import { createGatewaySessions, sessionCookie } from '../server/gateway-sessions.ts'
import { loadViteProtectedAssets } from '../server/gateway-vite-assets.ts'

const assets = await loadViteProtectedAssets(join(import.meta.dirname, '..', 'dist'))
const scriptPath = [...assets.keys()].find(
  (path) => path.startsWith('/assets/') && path.endsWith('.js'),
)
assert.ok(scriptPath, 'missing production JavaScript bundle')

const backendToken = 'browser-test-internal-credential'
const backendOrigin = 'http://gateway.internal'
const backend = createServer((_request, response) => response.writeHead(404).end())
const backendSockets = new WebSocketServer({ noServer: true })
let backendConnections = 0
const fakeTerminals = new Map<string, Record<string, unknown>>()
const terminalScreens = new Map<string, string>()
let terminalStarts = 0
let terminalAttaches = 0
// While true, the fake host refuses connections, as a stopped container would.
let backendDown = false
backend.on('upgrade', (request, socket, head) => {
  if (backendDown) {
    socket.end('HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\n\r\n')
    return
  }
  if (
    request.url !== BUS_PATH ||
    request.headers[TOKEN_HEADER] !== backendToken ||
    request.headers.origin !== backendOrigin ||
    request.headers.cookie !== undefined
  ) {
    socket.end('HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n')
    return
  }
  backendSockets.handleUpgrade(request, socket, head, (ws) => {
    backendConnections++
    ws.send(
      JSON.stringify({
        kind: 'hello',
        protocol: 1,
        capabilities: { host: 'node', shell: true, installActions: false },
      }),
    )
    ws.on('message', (data, binary) => {
      if (binary) return
      let message: unknown
      try {
        message = JSON.parse(data.toString()) as unknown
      } catch {
        return
      }
      if (!message || typeof message !== 'object') return
      const received = message as {
        kind?: string
        id?: string
        name?: string
        session?: string
        params?: { session?: string; title?: string; kind?: string }
        data?: { type?: string; data?: string }
      }
      if (received.kind === 'request' && received.id) {
        let result: unknown = null
        if (received.name === 'config.get') {
          result = {
            config: {
              workDir: null,
              definitionPaths: [],
              defaultHarness: null,
              defaultModels: {},
              env: {},
              recentVaults: [],
              terminalFolder: null,
              graphRepos: {},
            },
            paths: { definitionDirs: [], skillsDir: null, recordsDir: null },
          }
        } else if (received.name === 'terminal.list') {
          result = { sessions: [...fakeTerminals.values()] }
        } else if (received.name === 'terminal.start' && received.params?.session) {
          terminalStarts++
          const terminal = {
            session: received.params.session,
            title: received.params.title ?? 'Shell',
            kind: 'Shell',
            cwd: '/tmp',
            loaded: false,
            note: '',
            exited: null,
          }
          fakeTerminals.set(terminal.session, terminal)
          terminalScreens.set(terminal.session, 'Synapse PWA terminal ready\r\n')
          result = terminal
        } else if (received.name === 'terminal.attach' && received.params?.session) {
          terminalAttaches++
          result = fakeTerminals.get(received.params.session) ?? null
        } else if (received.name === 'terminal.close' && received.params?.session) {
          fakeTerminals.delete(received.params.session)
          terminalScreens.delete(received.params.session)
        } else if (received.name === 'changes.snapshot') {
          ws.send(
            JSON.stringify({
              kind: 'reply',
              id: received.id,
              error: { code: 'unavailable', message: 'test snapshot unavailable' },
            }),
          )
          return
        }
        ws.send(JSON.stringify({ kind: 'reply', id: received.id, result }))
        if (received.name === 'terminal.start' && received.params?.session) {
          ws.send(
            JSON.stringify({
              kind: 'stream',
              session: received.params.session,
              data: {
                type: 'output',
                data: terminalScreens.get(received.params.session) ?? '',
              },
            }),
          )
        }
        if (received.name === 'terminal.attach' && received.params?.session) {
          ws.send(
            JSON.stringify({
              kind: 'stream',
              session: received.params.session,
              data: {
                type: 'snapshot',
                data: terminalScreens.get(received.params.session) ?? '',
              },
            }),
          )
        }
        return
      }
      if (
        received.kind === 'stream' &&
        received.session &&
        received.data?.type === 'input' &&
        typeof received.data.data === 'string'
      ) {
        if (!terminalScreens.has(received.session)) return
        terminalScreens.set(
          received.session,
          (terminalScreens.get(received.session) ?? '') + received.data.data,
        )
        ws.send(
          JSON.stringify({
            kind: 'stream',
            session: received.session,
            data: { type: 'output', data: received.data.data },
          }),
        )
        return
      }
      ws.send(data.toString())
    })
  })
})

const server = createServer()
// Upgraded WebSocket connections are not closed by closeAllConnections, so the
// test tracks every socket to stop the gateway completely.
const gatewaySockets = new Set<import('node:net').Socket>()
server.on('connection', (socket) => {
  gatewaySockets.add(socket)
  socket.on('close', () => gatewaySockets.delete(socket))
})
let browser: Awaited<ReturnType<typeof chromium.launch>> | undefined
try {
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  if (!address || typeof address === 'string') throw new Error('invalid loopback address')
  const origin = `http://127.0.0.1:${address.port}`
  await new Promise<void>((resolve) => backend.listen(0, '127.0.0.1', resolve))
  const backendAddress = backend.address()
  if (!backendAddress || typeof backendAddress === 'string') {
    throw new Error('invalid test backend address')
  }
  const sessions = createGatewaySessions()
  attachPrivateGateway(server, {
    publicHost: `127.0.0.1:${address.port}`,
    publicOrigin: origin,
    sessions,
    accounts: [
      {
        username: 'browser-test',
        userId: 'browser-test',
        passwordHash: await hashGatewayPassword('browser-test-only-password'),
      },
      {
        username: 'browser-other',
        userId: 'browser-other',
        passwordHash: await hashGatewayPassword('browser-other-only-password'),
      },
    ],
    hosts: new Map([
      [
        'browser-test',
        {
          userId: 'browser-test',
          backend: `http://127.0.0.1:${backendAddress.port}`,
          backendToken,
          backendOrigin,
        },
      ],
    ]),
    recheckMs: 50,
    assets,
  })

  browser = await chromium.launch({ headless: true })
  const context = await browser.newContext()
  try {
    const page = await context.newPage()
    const pageErrors: string[] = []
    // Every bus connection the page tries, accepted or refused.
    let busAttempts = 0
    page.on('websocket', (socket) => {
      if (new URL(socket.url()).pathname === BUS_PATH) busAttempts++
    })
    page.on('pageerror', (error) => pageErrors.push(error.message))
    const beforeLogin = await context.request.get(`${origin}${scriptPath}`)
    assert.equal(beforeLogin.status(), 401, 'production bundle leaked before sign-in')
    const manifestBeforeLogin = await context.request.get(`${origin}/manifest.webmanifest`)
    assert.equal(manifestBeforeLogin.status(), 401, 'web app manifest leaked before sign-in')
    // iPadOS asks for the home-screen icon without the login cookie: it must load signed out.
    const touchIcon = await context.request.get(`${origin}/apple-touch-icon.png`)
    assert.equal(touchIcon.status(), 200, 'apple-touch-icon needs a login, iPadOS shows no icon')
    assert.equal(touchIcon.headers()['content-type'], 'image/png')
    await page.goto(origin, { waitUntil: 'domcontentloaded' })
    await page.locator('#login-form').waitFor()
    assert.equal(new URL(page.url()).pathname, '/login')
    await page.locator('#username').fill('browser-test')
    await page.locator('#password').fill('browser-test-only-password')
    await page.getByRole('button', { name: 'Sign in' }).click()
    await page.locator('.shell').waitFor({ timeout: 15_000 })
    assert.equal(new URL(page.url()).pathname, '/', 'login did not reach protected app')
    const bundle = await context.request.get(`${origin}${scriptPath}`)
    assert.equal(bundle.status(), 200, 'authenticated browser cannot fetch its JS')
    assert.match(
      bundle.headers()['content-security-policy'] ?? '',
      /default-src 'self'/,
      'protected bundle is missing CSP',
    )
    // The signed-in app is installable: its manifest and every icon load with the session.
    const install = await page.evaluate(async () => {
      const response = await fetch('/manifest.webmanifest', { credentials: 'include' })
      const manifest = (await response.json()) as {
        display?: string
        icons?: { src: string }[]
      }
      const icons = await Promise.all(
        (manifest.icons ?? []).map(async ({ src }) => {
          const icon = await fetch(src, { credentials: 'include' })
          return { src, status: icon.status, type: icon.headers.get('content-type') }
        }),
      )
      return { status: response.status, display: manifest.display, icons }
    })
    assert.equal(install.status, 200, 'signed-in browser cannot fetch the manifest')
    assert.equal(install.display, 'standalone', 'manifest does not ask for standalone display')
    assert.ok(install.icons.length > 0, 'manifest lists no icons')
    for (const icon of install.icons) {
      assert.equal(icon.status, 200, `manifest icon ${icon.src} did not load`)
      assert.equal(icon.type, 'image/png', `manifest icon ${icon.src} is not a PNG`)
    }
    // The service worker activates, and controls the page after one reload, so every
    // later check, the logout one included, runs with the worker in place.
    const workerState = await page.evaluate(async () => {
      const registration = await navigator.serviceWorker.ready
      return registration.active?.state
    })
    assert.equal(workerState, 'activated', 'service worker did not activate')
    await page.reload({ waitUntil: 'domcontentloaded' })
    await page.locator('.shell').waitFor({ timeout: 15_000 })
    assert.ok(
      await page.evaluate(() => navigator.serviceWorker.controller !== null),
      'service worker does not control the page after a reload',
    )
    // Exercise the actual React terminal component and xterm.js DOM using
    // the protected gateway and a deterministic protocol-level fake backend.
    await page.getByRole('button', { name: 'New shell' }).click()
    const terminalHost = page.locator('.terminal-host').first()
    await terminalHost.locator('.xterm-screen').waitFor({ timeout: 15_000 })
    await page.waitForFunction(() =>
      [...document.querySelectorAll('.xterm-rows')].some((element) =>
        element.textContent?.includes('Synapse PWA terminal ready'),
      ),
    )
    await terminalHost.locator('.xterm-helper-textarea').focus()
    await page.keyboard.type('browser-input-check')
    await page.waitForFunction(() =>
      [...document.querySelectorAll('.xterm-rows')].some((element) =>
        element.textContent?.includes('browser-input-check'),
      ),
    )
    // A browser reload must adopt the server-held terminal instead of
    // starting a duplicate. Its xterm.js view must restore the snapshot.
    assert.equal(terminalStarts, 1, 'unexpected number of terminal starts before reload')
    await page.reload({ waitUntil: 'domcontentloaded' })
    await page.locator('.shell').waitFor()
    await page.locator('section[aria-label="Running now"] button').last().click()
    await page.locator('.terminal-host .xterm-screen').first().waitFor()
    await page.waitForFunction(() =>
      [...document.querySelectorAll('.xterm-rows')].some((element) =>
        element.textContent?.includes('browser-input-check'),
      ),
    )
    assert.equal(terminalStarts, 1, 'browser reload started a duplicate terminal')
    assert.equal(fakeTerminals.size, 1, 'browser reload lost its existing terminal')
    assert.ok(terminalAttaches > 0, 'browser reload did not reattach to its terminal')
    // Check that typing still works after restoration, not just that the old
    // screen can be displayed.
    await page.locator('.terminal-host .xterm-helper-textarea').first().focus()
    await page.keyboard.type('after-reload-check')
    await page.waitForFunction(() =>
      [...document.querySelectorAll('.xterm-rows')].some((element) =>
        element.textContent?.includes('after-reload-check'),
      ),
    )
    assert.equal(fakeTerminals.size, 1, 'continued input created a second terminal')
    assert.deepEqual(pageErrors, [], 'uncaught page errors during application mount')
    // Exercise the real browser WebSocket path, with a private backend that
    // refuses direct access and requires a gateway-owned credential.
    const relay = page.evaluate(
      () =>
        new Promise<string>((resolve, reject) => {
          const socket = new WebSocket(`ws://${location.host}/api/bus`)
          const timeout = setTimeout(() => {
            socket.close()
            reject(new Error('gateway WebSocket echo timed out'))
          }, 5000)
          socket.onopen = () => socket.send(JSON.stringify({ kind: 'browser-smoke' }))
          socket.onmessage = (event) => {
            try {
              const message: unknown = JSON.parse(String(event.data))
              if (
                !message ||
                typeof message !== 'object' ||
                (message as { kind?: string }).kind !== 'browser-smoke'
              ) {
                return
              }
            } catch {
              return
            }
            clearTimeout(timeout)
            socket.close()
            resolve(String(event.data))
          }
          socket.onerror = () => {
            clearTimeout(timeout)
            reject(new Error('gateway WebSocket connection failed'))
          }
        }),
    )
    assert.deepEqual(JSON.parse(await relay), { kind: 'browser-smoke' })
    assert.ok(backendConnections > 0, 'authenticated browser did not reach its private backend')
    // A logged-out browser must lose an *already open* gateway connection,
    // not just access to new upgrades and protected HTTP assets.
    const revokedSocket = await page.evaluate(async () => {
      const socket = new WebSocket(`ws://${location.host}/api/bus`)
      await new Promise<void>((resolve, reject) => {
        socket.onopen = () => resolve()
        socket.onerror = () => reject(new Error('WebSocket failed before logout'))
      })
      const closed = new Promise<void>((resolve, reject) => {
        const deadline = setTimeout(() => {
          socket.close()
          reject(new Error('revoked WebSocket remained open'))
        }, 5000)
        socket.onclose = () => {
          clearTimeout(deadline)
          resolve()
        }
      })
      const response = await fetch('/auth/logout', {
        method: 'POST',
        credentials: 'same-origin',
      })
      if (response.status !== 200) throw new Error(`logout returned ${response.status}`)
      await closed
      return response.status
    })
    assert.equal(revokedSocket, 200)
    await page.goto(origin, { waitUntil: 'domcontentloaded' })
    await page.locator('#login-form').waitFor()
    assert.equal(
      new URL(page.url()).pathname,
      '/login',
      'logout did not revoke page access while the service worker controlled the page',
    )
    assert.equal(
      (await context.request.get(`${origin}${scriptPath}`)).status(),
      401,
      'logout did not revoke access to the bundle',
    )
    console.log('Chromium: protected production UI mounted, logout revoked access')

    // Login lifetime and connection feedback, on a new sign-in.
    await page.locator('#username').fill('browser-test')
    await page.locator('#password').fill('browser-test-only-password')
    await page.getByRole('button', { name: 'Sign in' }).click()
    await page.locator('.shell').waitFor({ timeout: 15_000 })
    await page.evaluate(() => {
      ;(window as unknown as { synapseMarker?: number }).synapseMarker = 1
    })
    const marker = () =>
      page.evaluate(() => (window as unknown as { synapseMarker?: number }).synapseMarker)

    // Real use is reported once, and not again within the interval.
    const activityRequests: string[] = []
    page.on('request', (request) => {
      if (new URL(request.url()).pathname === '/auth/activity')
        activityRequests.push(request.method())
    })
    const reported = page.waitForRequest(
      (request) => new URL(request.url()).pathname === '/auth/activity',
      { timeout: 15_000 },
    )
    await page.keyboard.press('Shift')
    await reported
    // More use within the interval reports nothing more.
    for (let i = 0; i < 3; i++) await page.keyboard.press('Shift')
    await page.waitForTimeout(1000)
    assert.deepEqual(activityRequests, ['POST'], 'activity was not reported exactly once')

    // A stopped host is told apart from an ended login, and recovers.
    backendDown = true
    for (const client of backendSockets.clients) client.terminate()
    await page
      .locator('.connection-notice[data-state="host-unavailable"]')
      .waitFor({ timeout: 15_000 })
    backendDown = false
    await page.locator('.connection-notice').waitFor({ state: 'detached', timeout: 30_000 })

    // A stopped gateway is told apart too, and the app reconnects once it is back.
    const stopped = new Promise<void>((resolve) => server.close(() => resolve()))
    for (const socket of gatewaySockets) socket.destroy()
    await stopped
    await page
      .locator('.connection-notice[data-state="gateway-unavailable"]')
      .waitFor({ timeout: 15_000 })
    await new Promise<void>((resolve) => server.listen(address.port, '127.0.0.1', resolve))
    await page.locator('.connection-notice').waitFor({ state: 'detached', timeout: 30_000 })
    assert.equal(await marker(), 1, 'the app reloaded while reconnecting')

    // An ended login shows the sign-in dialog, covers the app and stops retrying.
    sessions.revokeUser('browser-test')
    const dialog = page.getByRole('dialog', {
      name: 'Your session has expired. Please sign in again.',
    })
    await dialog.waitFor({ timeout: 15_000 })
    assert.equal(
      await page.locator('.app-root').getAttribute('inert'),
      '',
      'app behind the dialog is not inert',
    )
    assert.equal(
      await page.evaluate(() => document.activeElement?.id),
      'session-username',
      'dialog does not hold keyboard focus',
    )
    // What an expired page would send is a bus upgrade, which the gateway refuses before any
    // backend sees it: count those. Longer than the first two retry waits (1 s, then 2 s).
    const connectionsWhileExpired = backendConnections
    const attemptsWhileExpired = busAttempts
    await page.waitForTimeout(4000)
    assert.equal(busAttempts, attemptsWhileExpired, 'the app kept retrying after expiry')

    // Signing in again as the same account reconnects in place.
    await dialog.locator('#session-username').fill('browser-test')
    await dialog.locator('#session-password').fill('browser-test-only-password')
    await dialog.getByRole('button', { name: 'Sign in' }).click()
    await dialog.waitFor({ state: 'detached', timeout: 15_000 })
    assert.equal(await marker(), 1, 'signing in again reloaded the page')
    await page.waitForFunction(() => document.querySelector('.app-root[inert]') === null)
    const reconnected = backendConnections
    await page.waitForFunction(() => document.querySelector('.connection-notice') === null)
    assert.ok(reconnected > connectionsWhileExpired, 'the app did not reconnect after signing in')

    // Another account signing in through the dialog clears stored state and reloads.
    await page.evaluate(() => {
      sessionStorage.setItem('synapse-test', 'previous user')
      localStorage.setItem('synapse-test', 'previous user')
    })
    sessions.revokeUser('browser-test')
    await dialog.waitFor({ timeout: 15_000 })
    await dialog.locator('#session-username').fill('browser-other')
    await dialog.locator('#session-password').fill('browser-other-only-password')
    await dialog.getByRole('button', { name: 'Sign in' }).click()
    await page.waitForFunction(
      () => (window as unknown as { synapseMarker?: number }).synapseMarker === undefined,
      undefined,
      { timeout: 15_000 },
    )
    assert.deepEqual(
      await page.evaluate(() => [
        sessionStorage.getItem('synapse-test'),
        localStorage.getItem('synapse-test'),
      ]),
      [null, null],
      'stored state of the previous account survived',
    )
    assert.deepEqual(pageErrors, [], 'uncaught page errors during login lifetime checks')
    console.log('Chromium: activity, host and gateway failures, expiry and signing in again')
  } finally {
    await context.close()
  }

  // One tab more than the per-user cap: the oldest is replaced once and waits for the person,
  // instead of the tabs replacing each other in turn.
  const tabs = await browser.newContext()
  const device = await browser.newContext()
  try {
    // A login of its own for each browser, issued directly: the form is rate limited.
    const signIn = async (where: typeof tabs) => {
      const [name = '', value = ''] = (
        sessionCookie(sessions.issue('browser-test').token).split(';')[0] ?? ''
      ).split('=')
      await where.addCookies([{ name, value, url: origin, secure: true, httpOnly: true }])
      const page = await where.newPage()
      await page.goto(origin, { waitUntil: 'domcontentloaded' })
      await page.locator('.shell').waitFor({ timeout: 15_000 })
      return page
    }
    const connectedTabs = [await signIn(tabs)]
    for (let n = 1; n < DEFAULT_MAX_CONNECTIONS_PER_USER; n++) {
      const page = await tabs.newPage()
      await page.goto(origin, { waitUntil: 'domcontentloaded' })
      await page.locator('.shell').waitFor({ timeout: 15_000 })
      connectedTabs.push(page)
    }
    const replacedNotice = '.connection-notice[data-state="replaced"]'
    const oldest = connectedTabs[0]
    const newest = await tabs.newPage()
    await newest.goto(origin, { waitUntil: 'domcontentloaded' })
    await newest.locator('.shell').waitFor({ timeout: 15_000 })
    await oldest?.locator(replacedNotice).waitFor({ timeout: 15_000 })
    const settled = backendConnections
    await newest.waitForTimeout(3000)
    assert.equal(backendConnections, settled, 'open tabs kept replacing each other')
    // Using the replaced tab again replaces the next oldest one, once.
    await oldest?.getByRole('button', { name: 'Use here' }).click()
    await oldest?.locator('.connection-notice').waitFor({ state: 'detached', timeout: 15_000 })
    await connectedTabs[1]?.locator(replacedNotice).waitFor({ timeout: 15_000 })
    await newest.waitForTimeout(3000)
    assert.equal(backendConnections, settled + 1, 'using a replaced tab started a rotation')

    // Another device of the same account is told the account has too many connections, and
    // connects once a tab closes.
    const other = await signIn(device)
    await other.locator('.connection-notice[data-state="too-many"]').waitFor({ timeout: 15_000 })
    await newest.close()
    await other.locator('.connection-notice').waitFor({ state: 'detached', timeout: 40_000 })
    console.log('Chromium: connections over the per-user cap settle and say why')
  } finally {
    await tabs.close()
    await device.close()
  }
} finally {
  await browser?.close()
  server.closeAllConnections()
  await new Promise<void>((resolve) => server.close(() => resolve()))
  for (const socket of backendSockets.clients) socket.terminate()
  backend.closeAllConnections()
  await new Promise<void>((resolve) => backend.close(() => resolve()))
}
