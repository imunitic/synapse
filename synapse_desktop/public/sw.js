// Synapse service worker. It caches only hashed /assets/* files and never
// answers a navigation from cache. The build stamps CACHE with a name taken
// from the Vite manifest, so a new build drops the old cache on activate.
const CACHE = '__SYNAPSE_BUILD__'

const UNREACHABLE_PAGE = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <meta http-equiv="refresh" content="5" />
    <title>Synapse</title>
  </head>
  <body>
    <p>Synapse host unreachable, retrying</p>
  </body>
</html>
`

self.addEventListener('install', () => {
  self.skipWaiting()
})

self.addEventListener('activate', (event) => {
  event.waitUntil(
    Promise.all([
      self.clients.claim(),
      caches
        .keys()
        .then((names) =>
          Promise.all(names.filter((name) => name !== CACHE).map((name) => caches.delete(name))),
        ),
    ]),
  )
})

async function cacheFirst(request) {
  const cache = await caches.open(CACHE)
  const cached = await cache.match(request)
  if (cached) return cached
  const response = await fetch(request)
  if (response.status === 200) await cache.put(request, response.clone())
  return response
}

async function navigate(request) {
  try {
    return await fetch(request)
  } catch {
    return new Response(UNREACHABLE_PAGE, {
      headers: {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-store',
      },
    })
  }
}

self.addEventListener('fetch', (event) => {
  const request = event.request
  if (request.mode === 'navigate') {
    event.respondWith(navigate(request))
    return
  }
  const url = new URL(request.url)
  if (
    request.method === 'GET' &&
    url.origin === self.location.origin &&
    url.pathname.startsWith('/assets/')
  ) {
    event.respondWith(cacheFirst(request))
  }
})
