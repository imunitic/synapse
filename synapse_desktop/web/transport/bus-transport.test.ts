import { describe, expect, it } from 'vitest'
import { Bus } from '../../shared/bus.ts'
import { HostError, serve, type Handlers } from '../../shared/dispatch.ts'
import { linkPair } from '../../shared/link.ts'
import { examples } from '../../shared/examples.ts'
import { BusTransport, TERMINAL_GONE } from './bus-transport.ts'

// A host that answers every message with its example, and records what it was asked.
function host() {
  const asked: { name: string; params: unknown }[] = []
  const handlers: Record<string, (p: unknown) => unknown> = {}
  for (const example of examples) {
    handlers[example.name] = (params) => {
      asked.push({ name: example.name, params })
      return example.result
    }
  }
  const { client, host: end } = linkPair()
  serve(end, {
    handlers: handlers as unknown as Handlers,
    capabilities: { host: 'fake', shell: true, installActions: false },
  })
  return { transport: new BusTransport(new Bus(client)), asked }
}

const settled = () => new Promise((resolve) => setTimeout(resolve, 10))

describe('the Transport over a bus', () => {
  it('sends the folder of a run only when it is given', async () => {
    const { transport, asked } = host()
    await transport.startRun('P', null, '/repo')
    await transport.startRun('P', null)
    expect(asked.map((a) => a.params)).toEqual([
      { pipeline: 'P', input: null, folder: '/repo' },
      { pipeline: 'P', input: null },
    ])
    expect(Object.keys(asked[1]?.params as object)).not.toContain('folder')
  })

  it('sends the selection of a run only when it is given', async () => {
    const { transport, asked } = host()
    const selection = { harness: 'Codex', model: 'm', effort: 'high' } as const
    await transport.startRun('P', null, undefined, undefined, selection)
    await transport.startRun('P', null)
    expect(asked.map((a) => a.params)).toEqual([
      { pipeline: 'P', input: null, selection },
      { pipeline: 'P', input: null },
    ])
  })

  it('reads and lists files through fs.read and fs.list', async () => {
    const { transport, asked } = host()
    expect(await transport.readText('/w/a.json')).toBe('{}')
    expect((await transport.readDir('/w'))[0]?.name).toBe('pipelines')
    expect(asked.map((a) => a.name)).toEqual(['fs.read', 'fs.list'])
  })

  it('tells a create from a replace of a definition by the mode it sends', async () => {
    const { transport, asked } = host()
    await transport.writeDefinition({ kind: 'definition', name: 'Develop', text: 'x' })
    await transport.saveDefinition('/defs/Develop.synapse', 'a', 'b')
    expect(asked.map((a) => (a.params as { mode: string }).mode)).toEqual(['create', 'replace'])
  })

  it('asks one agent.run with the kind that says what to write, and unwraps what it answers', async () => {
    const { transport, asked } = host()
    // The example answers a note-edit, so the other two are refused as another message's answer.
    await expect(
      transport.generateDefinition({ kind: 'pipeline', prompt: 'p', definitions: [] }),
    ).rejects.toThrow('another message')
    await expect(transport.createNote({ kind: 'note', prompt: 'p' })).rejects.toThrow(
      'another message',
    )
    const edit = await transport.editNote({ path: 'a.md', prompt: 'p' })
    expect(edit).toEqual({ before: 'a', after: 'b', touched: [] })
    expect(asked.map((a) => (a.params as { kind: string }).kind)).toEqual([
      'definition',
      'note',
      'note-edit',
    ])
  })

  it('passes the run id of an agent call on to the message', async () => {
    const { transport, asked } = host()
    await expect(
      transport.generateDefinition({
        kind: 'pipeline',
        prompt: 'p',
        definitions: [],
        run: 'r1',
      }),
    ).rejects.toThrow('another message')
    await expect(transport.createNote({ kind: 'note', prompt: 'p', run: 'r2' })).rejects.toThrow(
      'another message',
    )
    await transport.editNote({ path: 'a.md', prompt: 'p', run: 'r3' })
    expect(asked.map((a) => (a.params as { run?: string }).run)).toEqual(['r1', 'r2', 'r3'])
  })

  it('fillRunInput sends a run-input agent.run and returns the text', async () => {
    const { client, host: end } = linkPair()
    const asked: unknown[] = []
    serve(end, {
      handlers: {
        'agent.run': (params: unknown) => {
          asked.push(params)
          return { kind: 'run-input', text: '{\n  "task_id": "synapse-1"\n}' }
        },
      } as unknown as Handlers,
      capabilities: { host: 'fake', shell: true, installActions: false },
    })
    const transport = new BusTransport(new Bus(client))
    const filled = await transport.fillRunInput({
      pipeline: 'Implement',
      prompt: 'the task about cloning',
      current: '{}',
      run: 'r4',
    })
    expect(filled).toEqual({ text: '{\n  "task_id": "synapse-1"\n}' })
    expect(asked).toEqual([
      {
        kind: 'run-input',
        pipeline: 'Implement',
        prompt: 'the task about cloning',
        current: '{}',
        run: 'r4',
      },
    ])
  })

  it('stops an agent run with agent.stop and its id', async () => {
    const { transport, asked } = host()
    await transport.stopAgentRun('run_1')
    expect(asked).toEqual([{ name: 'agent.stop', params: { run: 'run_1' } }])
  })

  it('watches a note run as the topic of its id, hands over its lines and stops', async () => {
    const { client, host: end } = linkPair()
    const topics: string[] = []
    let unsubscribed = 0
    serve(end, {
      handlers: {},
      capabilities: { host: 'fake', shell: true, installActions: false },
      subscribe: (topic, _after, push) => {
        topics.push(topic)
        push({ line: 'one' }, 0)
        push({ line: 'two' }, 1)
        return () => {
          unsubscribed++
        }
      },
    })
    const transport = new BusTransport(new Bus(client))
    const lines: string[] = []
    const stop = transport.watchNoteRun('abc_1', (line) => lines.push(line))
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(topics).toEqual(['note-run.abc_1'])
    expect(lines).toEqual(['one', 'two'])
    stop()
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(unsubscribed).toBe(1)
  })

  it('reads the settings and the paths from one message', async () => {
    const { transport, asked } = host()
    expect((await transport.getConfig()).workDir).toBe('/w')
    expect((await transport.getPaths()).recordsDir).toBe('/w/pipelines')
    expect((await transport.setConfig({ workDir: '/w2' })).workDir).toBe('/w')
    expect(asked.map((a) => a.name)).toEqual(['config.get', 'config.get', 'config.set'])
  })

  it('asks models.get to refresh only when told to', async () => {
    const { transport, asked } = host()
    await transport.listModels('Claude')
    await transport.refreshModels('Claude')
    expect(asked.map((a) => (a.params as { refresh?: boolean }).refresh)).toEqual([undefined, true])
  })

  it('watches a place as the topic of its files', async () => {
    const { client, host: end } = linkPair()
    const topics: string[] = []
    serve(end, {
      handlers: {},
      capabilities: { host: 'fake', shell: true, installActions: false },
      subscribe: (topic, _after, push) => {
        topics.push(topic)
        push({})
        return () => undefined
      },
    })
    const transport = new BusTransport(new Bus(client))
    let changes = 0
    const stop = transport.watch('vault', () => changes++)
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(topics).toEqual(['files.vault'])
    expect(changes).toBe(1)
    stop()
  })

  it('watches usage on its topic and drops an event that does not parse', async () => {
    const { client, host: end } = linkPair()
    const topics: string[] = []
    const event = {
      readings: [
        {
          harness: 'Opencode',
          kind: 'spend',
          windows: [],
          spend: { amount: 1.42, period: 'today' },
          observedAt: '2026-11-25T10:00:00.000Z',
          state: 'ok',
          reason: null,
        },
      ],
    }
    serve(end, {
      handlers: {},
      capabilities: { host: 'fake', shell: true, installActions: false },
      subscribe: (topic, _after, push) => {
        topics.push(topic)
        push({ readings: [{ harness: 'Opencode' }] }, 0)
        push(event, 1)
        return () => undefined
      },
    })
    const transport = new BusTransport(new Bus(client))
    const received: unknown[] = []
    const stop = transport.watchUsage((e) => received.push(e))
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(topics).toEqual(['usage'])
    expect(received).toEqual([event])
    stop()
  })

  it('watches the brain on its topic and drops a message that does not parse', async () => {
    const { client, host: end } = linkPair()
    const topics: string[] = []
    const event = {
      at: '2026-01-31T15:00:00Z',
      topic: 'garden',
      harness: 'claude',
      session: 'session-1',
      event: 'used',
      id: 'f-1a2b3c4d',
      other: '',
      cue: 'water roses',
      query: '',
    }
    serve(end, {
      handlers: {},
      capabilities: { host: 'fake', shell: true, installActions: false },
      subscribe: (topic, _after, push) => {
        topics.push(topic)
        push({ began: true })
        push({ event: 'used' })
        push(event)
        return () => undefined
      },
    })
    const transport = new BusTransport(new Bus(client))
    const received: unknown[] = []
    const stop = transport.watchBrain((message) => received.push(message))
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(topics).toEqual(['brain'])
    expect(received).toEqual([{ began: true }, event])
    stop()
  })

  describe('the sessions the host starts by itself', () => {
    const session = (id: string, kind: 'Pipeline' | 'Shell') => ({
      session: id,
      title: 'P',
      kind,
      cwd: '/repo',
      loaded: false,
      note: '',
      exited: null,
    })

    it('are told as they are announced, and after a lost connection from the list', async () => {
      const held = [session('a', 'Pipeline'), session('s', 'Shell')]
      let announce: (data: unknown) => void = () => undefined
      const connect = () => {
        const { client, host: end } = linkPair()
        serve(end, {
          handlers: { 'terminal.list': () => ({ sessions: held }) } as unknown as Handlers,
          capabilities: { host: 'fake', shell: true, installActions: false },
          subscribe: (_topic, _after, push) => {
            announce = push
            return () => undefined
          },
        })
        return client
      }
      const bus = new Bus(connect())
      const told: string[] = []
      new BusTransport(bus).watchTerminals((s) => told.push(s.session))
      await settled()
      expect(told).toEqual([])

      announce(session('a', 'Pipeline'))
      announce({ session: 'not a session' })
      await settled()
      expect(told).toEqual(['a'])

      held.push(session('b', 'Pipeline'))
      bus.attach(connect())
      await settled()
      expect(told).toEqual(['a', 'a', 'b'])
    })
  })

  describe('a terminal', () => {
    const info = {
      session: 't1',
      title: 'Shell 1',
      kind: 'Shell' as const,
      cwd: '/p',
      loaded: false,
      note: '',
      exited: null,
    }

    function terminalHost(options: { pages?: boolean; attach?: () => void } = {}) {
      const asked: { name: string; params: unknown }[] = []
      const connect = (bus?: Bus) => {
        const { client, host: end } = linkPair()
        const connection = serve(end, {
          handlers: {
            'terminal.start': (params) => {
              asked.push({ name: 'terminal.start', params })
              return info
            },
            'terminal.attach': (params) => {
              asked.push({ name: 'terminal.attach', params })
              options.attach?.()
              return info
            },
            'terminal.close': (params) => {
              asked.push({ name: 'terminal.close', params })
              return null
            },
          },
          capabilities: {
            host: 'fake',
            shell: true,
            installActions: false,
            ...(options.pages === true ? { transcriptPages: true } : {}),
          },
          onStream: (session, data) => asked.push({ name: `stream ${session}`, params: data }),
        })
        if (bus === undefined) return { bus: new Bus(client), connection, client }
        bus.attach(client)
        return { bus, connection, client }
      }
      return { asked, connect }
    }

    const listener = () => {
      const seen: string[] = []
      return {
        seen,
        listener: {
          onStarted: () => seen.push('started'),
          onOutput: (data: string) => seen.push(`output ${data}`),
          onSnapshot: (data: string) => seen.push(`snapshot ${data}`),
          onRun: () => undefined,
          onExit: (code: number) => seen.push(`exit ${code}`),
          onError: (message: string) => seen.push(`error ${message}`),
          onTranscript: () => undefined,
        },
      }
    }

    const tick = () => new Promise((resolve) => setTimeout(resolve, 10))

    it('is started by the page, gets what the host streams, and sends what is typed', async () => {
      const { asked, connect } = terminalHost()
      const { bus, connection } = connect()
      const { seen, listener: l } = listener()
      const handle = new BusTransport(bus).openTerminal(
        { session: 't1', title: 'Shell 1', kind: 'Shell', cols: 80, rows: 24 },
        l,
      )
      // What is typed before the program has started waits for it.
      handle.write('ls\r')
      await tick()
      connection.stream('t1', { type: 'output', data: 'hi' })
      connection.stream('t1', { type: 'exit', code: 0 })
      await tick()
      expect(seen).toEqual(['started', 'output hi', 'exit 0'])
      expect(asked.map((a) => a.name)).toEqual(['terminal.start', 'stream t1'])
      expect(asked[1]?.params).toEqual({ type: 'input', data: 'ls\r' })
    })

    it('attaches again, at the size it has, when the connection comes back, and shows the screen it is given', async () => {
      const { asked, connect } = terminalHost()
      const first = connect()
      const { seen, listener: l } = listener()
      const handle = new BusTransport(first.bus).openTerminal(
        { session: 't1', title: 'Shell 1', kind: 'Shell', cols: 80, rows: 24 },
        l,
      )
      await tick()
      handle.resize(100, 30)
      first.client.close()
      await tick()
      const second = connect(first.bus)
      await tick()
      await tick()
      expect(asked.filter((a) => a.name.startsWith('terminal'))).toEqual([
        { name: 'terminal.start', params: expect.objectContaining({ session: 't1' }) },
        { name: 'terminal.attach', params: { session: 't1', cols: 100, rows: 30 } },
      ])
      second.connection.stream('t1', { type: 'snapshot', data: 'screen' })
      await tick()
      expect(seen).toContain('snapshot screen')
    })

    // A connection that drops and comes back, for the terminals opened on `bus`.
    async function reconnect(
      first: ReturnType<ReturnType<typeof terminalHost>['connect']>,
      host: ReturnType<typeof terminalHost>,
    ) {
      first.client.close()
      await tick()
      const second = host.connect(first.bus)
      await tick()
      await tick()
      return second
    }

    it('attaches a terminal that is not shown again only once it is shown', async () => {
      const host = terminalHost()
      const first = host.connect()
      const { listener: l } = listener()
      const handle = new BusTransport(first.bus).openTerminal(
        { session: 't1', title: 'Shell 1', kind: 'Shell', cols: 80, rows: 24 },
        l,
      )
      await tick()
      handle.setActive(false)
      await reconnect(first, host)
      const attaches = () => host.asked.filter((a) => a.name === 'terminal.attach').length
      expect(attaches()).toBe(0)
      handle.setActive(true)
      await tick()
      expect(attaches()).toBe(1)
      // Shown again with nothing missed, it does not attach a second time.
      handle.setActive(false)
      handle.setActive(true)
      await tick()
      expect(attaches()).toBe(1)
    })

    it('keeps a terminal that cannot attach again to be reconnected, and ends one that is gone', async () => {
      let refusal: HostError | null = new HostError('internal', 'the host is busy')
      const host = terminalHost({
        attach: () => {
          if (refusal !== null) throw refusal
        },
      })
      const first = host.connect()
      const { seen, listener: l } = listener()
      const detached: string[] = []
      const handle = new BusTransport(first.bus).openTerminal(
        { session: 't1', title: 'Shell 1', kind: 'Shell', cols: 80, rows: 24 },
        { ...l, onDetached: (message) => detached.push(message) },
      )
      await tick()
      const second = await reconnect(first, host)
      expect(detached).toEqual(['the host is busy'])
      expect(seen.some((s) => s.startsWith('error'))).toBe(false)

      refusal = null
      handle.reconnect()
      await tick()
      expect(seen.filter((s) => s === 'started')).toHaveLength(2)

      refusal = new HostError('not_found', 'there is no session t1')
      await reconnect(second, host)
      // Said plainly, without the host's own words or the session id.
      expect(seen.at(-1)).toBe(`error ${TERMINAL_GONE}`)
      expect(TERMINAL_GONE).not.toContain('t1')
    })

    it('pages a conversation with a host that announces it', async () => {
      const host = terminalHost({ pages: true })
      const first = host.connect()
      const transcripts: unknown[] = []
      const { listener: l } = listener()
      const handle = new BusTransport(first.bus).openTerminal(
        { session: 't1', title: 'Shell 1', kind: 'Shell', cols: 80, rows: 24 },
        { ...l, onTranscript: (event) => transcripts.push(event) },
      )
      await tick()
      const source = { type: 'transcript-source', id: 'c', harness: 'Claude', cwd: '/p' } as const
      first.connection.stream('t1', { ...source, first: 0, next: 3 })
      await tick()
      const pageAsks = () => host.asked.filter((a) => a.name === 'stream t1').map((a) => a.params)
      expect(pageAsks()).toEqual([{ type: 'transcript-page', id: 'c' }])
      first.connection.stream('t1', {
        type: 'transcript-page',
        id: 'c',
        lines: ['a', 'b', 'c'],
        from: 0,
        first: 0,
        next: 3,
      })
      first.connection.stream('t1', { type: 'transcript', id: 'c', lines: ['d'], from: 3 })
      await tick()
      expect(transcripts.slice(1)).toEqual([
        { kind: 'page', id: 'c', lines: ['a', 'b', 'c'], place: 'replace', earlier: false },
        { kind: 'lines', id: 'c', lines: ['d'] },
      ])

      // After a reconnect it asks for what follows what it has.
      const second = await reconnect(first, host)
      second.connection.stream('t1', { ...source, first: 0, next: 6 })
      await tick()
      expect(pageAsks().at(-1)).toEqual({ type: 'transcript-page', id: 'c', after: 4 })
      handle.detach()
    })

    it('takes conversations whole from a host that does not page', async () => {
      const host = terminalHost()
      const first = host.connect()
      const transcripts: unknown[] = []
      const { listener: l } = listener()
      new BusTransport(first.bus).openTerminal(
        { session: 't1', title: 'Shell 1', kind: 'Shell', cols: 80, rows: 24 },
        { ...l, onTranscript: (event) => transcripts.push(event) },
      )
      await tick()
      first.connection.stream('t1', { type: 'transcript', id: 'c', lines: ['a'] })
      await tick()
      expect(transcripts).toEqual([{ kind: 'lines', id: 'c', lines: ['a'] }])
      expect(host.asked.filter((a) => a.name === 'stream t1')).toEqual([])
    })

    it('starts an interactive run with its pipeline, input and name', async () => {
      const { asked, connect } = terminalHost()
      const { bus } = connect()
      const { listener: l } = listener()
      new BusTransport(bus).openTerminal(
        {
          session: 'r1',
          title: 'Develop',
          kind: 'Pipeline',
          pipeline: 'Develop',
          input: 'go',
          runName: 'Fix the login',
          cols: 80,
          rows: 24,
        },
        l,
      )
      await tick()
      expect(asked[0]).toEqual({
        name: 'terminal.start',
        params: expect.objectContaining({
          pipeline: 'Develop',
          input: 'go',
          runName: 'Fix the login',
        }),
      })
    })

    it('starts an interactive run with its selection', async () => {
      const { asked, connect } = terminalHost()
      const { bus } = connect()
      const { listener: l } = listener()
      const selection = { harness: 'Opencode', model: 'm', effort: 'high' } as const
      new BusTransport(bus).openTerminal(
        {
          session: 'r2',
          title: 'Develop',
          kind: 'Pipeline',
          pipeline: 'Develop',
          selection,
          cols: 80,
          rows: 24,
        },
        l,
      )
      await tick()
      expect(asked[0]).toEqual({
        name: 'terminal.start',
        params: expect.objectContaining({ selection }),
      })
    })

    it('opens the waiting session of a run without a terminal', async () => {
      const { asked, connect } = terminalHost()
      const { bus } = connect()
      const { listener: l } = listener()
      new BusTransport(bus).openTerminal(
        {
          session: 'a1',
          title: 'Develop',
          kind: 'Attach',
          executionId: 'exec-1',
          cols: 80,
          rows: 24,
        },
        l,
      )
      await tick()
      expect(asked[0]).toEqual({
        name: 'terminal.start',
        params: expect.objectContaining({ kind: 'Attach', executionId: 'exec-1' }),
      })
    })

    it('attaches when asked to, and starts nothing', async () => {
      const { asked, connect } = terminalHost()
      const { bus } = connect()
      const { listener: l } = listener()
      new BusTransport(bus).openTerminal(
        { session: 't1', title: 'Shell 1', attach: true, kind: 'Shell', cols: 80, rows: 24 },
        l,
      )
      await tick()
      expect(asked.map((a) => a.name)).toEqual(['terminal.attach'])
    })

    it('tells a paging host on attach that it asks for conversation lines itself', async () => {
      for (const pages of [true, false]) {
        const { asked, connect } = terminalHost({ pages })
        const { bus } = connect()
        await tick()
        const { listener: l } = listener()
        new BusTransport(bus).openTerminal(
          { session: 't1', title: 'Shell 1', attach: true, kind: 'Shell', cols: 80, rows: 24 },
          l,
        )
        await tick()
        expect(asked[0]?.params).toEqual({
          session: 't1',
          cols: 80,
          rows: 24,
          ...(pages ? { pages: true } : {}),
        })
      }
    })

    it('ends the session of the host when it is closed, and not when the connection is lost or the view detaches', async () => {
      const { asked, connect } = terminalHost()
      const { bus, client } = connect()
      const { listener: l } = listener()
      const transport = new BusTransport(bus)
      const handle = transport.openTerminal(
        { session: 't1', title: 'Shell 1', kind: 'Shell', cols: 80, rows: 24 },
        l,
      )
      await tick()
      client.close()
      await tick()
      connect(bus)
      await tick()
      handle.detach()
      await tick()
      expect(asked.map((a) => a.name)).not.toContain('terminal.close')
      await transport.closeTerminal('t1')
      expect(asked.at(-1)).toEqual({ name: 'terminal.close', params: { session: 't1' } })
    })

    it('says so when the session is not there to attach to', async () => {
      const { client, host: end } = linkPair()
      serve(end, {
        handlers: {
          'terminal.attach': () => {
            throw new HostError('not_found', 'there is no session t1')
          },
        },
        capabilities: { host: 'fake', shell: true, installActions: false },
      })
      const { seen, listener: l } = listener()
      new BusTransport(new Bus(client)).openTerminal(
        { session: 't1', title: 'Shell 1', attach: true, kind: 'Shell', cols: 80, rows: 24 },
        l,
      )
      await tick()
      expect(seen).toEqual(['error there is no session t1'])
    })
  })

  it('has a message behind every other method', async () => {
    const { transport, asked } = host()
    await transport.cli('synapse-pipeline', ['list'])
    await transport.previewDraft({ kind: 'pipeline', name: 'Develop', text: 'x' })
    await transport.writeView({ mode: 'delete', kind: 'view', id: 'Mine' })
    expect(asked.at(-1)?.params).toEqual({ mode: 'delete', kind: 'view', id: 'Mine' })
    await transport.writeSchema({ mode: 'delete', id: 'meeting-note/v1' })
    expect(asked.at(-1)?.params).toEqual({ mode: 'delete', id: 'meeting-note/v1' })
    await transport.restoreNote('a.md', 'a', 'b')
    await transport.getDiagnosis()
    await transport.getIntegrations()
    await transport.seedVault('/v')
    await transport.inspectVault('/v')
    await transport.readVaultImage('assets/a.png')
    await transport.startRun('Develop', {})
    await transport.startRun('Develop', {}, undefined, undefined, undefined, '/w/home-records/c')
    expect(asked.at(-1)?.params).toEqual({
      pipeline: 'Develop',
      input: {},
      records: '/w/home-records/c',
    })
    await transport.stopRun('exec-1')
    await transport.answerRun('exec-1', { text: 'a.txt' })
    await transport.answerRun('exec-1', { take: true })
    expect(asked.slice(-2).map((a) => a.params)).toEqual([
      { id: 'exec-1', text: 'a.txt' },
      { id: 'exec-1', take: true },
    ])
    await transport.pauseRun('exec-1')
    await transport.resumeRun('exec-1')
    await transport.continueRun('exec-1')
    expect(asked.slice(-3).map((a) => a.params)).toEqual([
      { id: 'exec-1' },
      { id: 'exec-1' },
      { id: 'exec-1' },
    ])
    await transport.runRequest('exec-1', { command: 'info' })
    await transport.runRequest('exec-1', { command: 'info' }, '/w/home-records/c')
    expect(asked.at(-1)?.params).toEqual({
      executionId: 'exec-1',
      request: { command: 'info' },
      records: '/w/home-records/c',
    })
    await transport.homeCardFolder('card-1')
    await transport.readChangedFile('/w', 'a.png')
    await transport.readChangedFile('/w', 'a.png', { at: 'abcdef0', parent: true })
    expect(asked.slice(-2).map((a) => a.params)).toEqual([
      { folder: '/w', path: 'a.png' },
      { folder: '/w', path: 'a.png', at: 'abcdef0', parent: true },
    ])
    await transport.openChangedFile('/w', 'a.png')
    await transport.openChangedFile('/w', 'a.png', { at: 'abcdef0', parent: true })
    expect(asked.slice(-2).map((a) => a.params)).toEqual([
      { folder: '/w', path: 'a.png' },
      { folder: '/w', path: 'a.png', at: 'abcdef0', parent: true },
    ])
    await transport.listCommits('/w')
    await transport.listCommits('/w', 'abcdef0', 'socket')
    expect(asked.slice(-2).map((a) => a.params)).toEqual([
      { folder: '/w', limit: 50 },
      { folder: '/w', limit: 50, before: 'abcdef0', query: 'socket' },
    ])
    expect(asked.map((a) => a.name)).toEqual([
      'cli',
      'definition.preview',
      'view.write',
      'schema.write',
      'note.restore',
      'diagnose',
      'integrations',
      'vault.seed',
      'vault.inspect',
      'vault.image',
      'run.start',
      'run.start',
      'run.stop',
      'run.answer',
      'run.answer',
      'run.pause',
      'run.resume',
      'run.continue',
      'run.ask',
      'run.ask',
      'home.folder',
      'changes.file',
      'changes.file',
      'changes.open',
      'changes.open',
      'changes.log',
      'changes.log',
    ])
  })
})
