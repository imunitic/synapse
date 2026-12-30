// Unauthenticated liveness endpoint for the private PWA gateway.
// It answers before Host, Origin and login checks so that container
// healthchecks and the deployment script can reach it. It reveals nothing
// beyond the fact that the gateway process handles HTTP requests.
import type { IncomingMessage, ServerResponse } from 'node:http'

export const GATEWAY_HEALTH_PATH = '/healthz'

const BODY = '{"status":"ok"}'

export function handleGatewayHealth(request: IncomingMessage, response: ServerResponse): void {
  const headers = {
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
  }
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    response.writeHead(405, { ...headers, Allow: 'GET, HEAD', 'Content-Length': 0 })
    response.end()
    return
  }
  response.writeHead(200, {
    ...headers,
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(BODY),
  })
  response.end(request.method === 'HEAD' ? undefined : BODY)
}
