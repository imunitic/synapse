// Values the Vite dev server, the host and the browser all have to agree on.

export const WEB_PORT = 5173
export const SERVER_PORT = 5174

// The end-to-end tests run beside a dev build, on ports of their own.
export const E2E_WEB_PORT = 5183
export const E2E_SERVER_PORT = 5184

// Every API request carries the per-launch token in this header.
export const TOKEN_HEADER = 'x-synapse-desktop-token'

// The bus: one WebSocket carrying the messages between the page and the host.
export const BUS_PATH = '/api/bus'

// Close codes the private gateway ends a browser's bus connection with, so that the page can
// tell why. A newer connection of the same login took this one's place: the page waits until
// the person asks to use it here, so open tabs do not keep replacing each other.
export const CLOSE_REPLACED = 4001
// The account already has as many open connections as the gateway allows: the page says so
// and retries with growing waits.
export const CLOSE_TOO_MANY = 4029

// The most lines of one followed conversation a host keeps, and so the most a page holds: lines
// older than these cannot be loaded again.
export const MAX_KEPT_TRANSCRIPT_LINES = 5000
