import { createServer, type Server } from 'node:http'
import type { AddressInfo } from 'node:net'
import { afterEach, describe, expect, it } from 'vitest'
import { agentRunsEnvironment } from './agent-runs.ts'
import { createLinkHub, handleLinks, isAppLink, linksEnvironment } from './links.ts'

describe('the link hub', () => {
  it('gives a link to the page that subscribed last, and says when there is none', () => {
    const hub = createLinkHub()
    expect(hub.deliver('synapse://note/a')).toBe(false)
    const first: string[] = []
    const second: string[] = []
    const stopFirst = hub.subscribe((link) => first.push(link))
    const stopSecond = hub.subscribe((link) => second.push(link))
    expect(hub.deliver('synapse://note/a')).toBe(true)
    expect([first, second]).toEqual([[], ['synapse://note/a']])
    // The page that subscribed last left: the one before it takes the next link.
    stopSecond()
    hub.deliver('synapse://note/b')
    expect([first, second]).toEqual([['synapse://note/b'], ['synapse://note/a']])
    stopFirst()
    expect(hub.deliver('synapse://note/c')).toBe(false)
  })
})

describe('an app link', () => {
  it('starts with synapse:// and has no control character', () => {
    expect(isAppLink('synapse://note/synapse-180')).toBe(true)
    expect(isAppLink('SYNAPSE://note/a')).toBe(true)
    expect(isAppLink('https://example.com')).toBe(false)
    expect(isAppLink('synapse://note/a\nb')).toBe(false)
    expect(isAppLink(`synapse://note/${'a'.repeat(100_000)}`)).toBe(false)
  })
})

describe('the links route', () => {
  let server: Server | null = null
  afterEach(() => {
    server?.close()
    server = null
  })

  async function serve(hub = createLinkHub()) {
    server = createServer((req, res) => {
      if (handleLinks(req, res, hub, 'secret')) return
      res.writeHead(404)
      res.end()
    })
    await new Promise<void>((resolve) => server!.listen(0, '127.0.0.1', resolve))
    const { port } = server.address() as AddressInfo
    const post = (body: string, token = 'secret', path = '/links') =>
      fetch(`http://127.0.0.1:${port}${path}`, {
        method: 'POST',
        headers: { authorization: `Bearer ${token}` },
        body,
      })
    return { hub, post, port }
  }

  it('hands a link to the page and says it was shown, or that no page took it', async () => {
    const { hub, post } = await serve()
    const none = await post('synapse://note/a')
    expect([none.status, await none.json()]).toEqual([409, { shown: false }])
    const shown: string[] = []
    hub.subscribe((link) => shown.push(link))
    const taken = await post('synapse://run/Develop_Feature?name=x\n')
    expect([taken.status, await taken.json()]).toEqual([200, { shown: true }])
    expect(shown).toEqual(['synapse://run/Develop_Feature?name=x'])
  })

  it('refuses a wrong token, a text that is no app link, and anything but POST', async () => {
    const { hub, post, port } = await serve()
    const shown: string[] = []
    hub.subscribe((link) => shown.push(link))
    expect((await post('synapse://note/a', 'wrong')).status).toBe(401)
    expect((await post('https://example.com')).status).toBe(400)
    expect((await fetch(`http://127.0.0.1:${port}/links`)).status).toBe(405)
    expect((await post('synapse://note/a', 'secret', '/other')).status).toBe(404)
    expect(shown).toEqual([])
  })
})

describe('the variables of a terminal', () => {
  it('name the route and the links token', () => {
    expect(linksEnvironment('127.0.0.1', 5174, 'tok')).toEqual({
      SYNAPSE_DESKTOP_LINKS: 'http://127.0.0.1:5174/links',
      SYNAPSE_DESKTOP_LINKS_TOKEN: 'tok',
    })
  })

  it('name the private address of a host that does not listen on 127.0.0.1', () => {
    expect(linksEnvironment('172.29.101.2', 5174, 'tok').SYNAPSE_DESKTOP_LINKS).toBe(
      'http://172.29.101.2:5174/links',
    )
    expect(agentRunsEnvironment('172.29.101.2', 5174, 'tok').SYNAPSE_DESKTOP_RUNS).toBe(
      'http://172.29.101.2:5174/agent-runs',
    )
  })
})
