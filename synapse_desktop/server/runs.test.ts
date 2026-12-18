import { spawn, type ChildProcess } from 'node:child_process'
import { chmod, mkdir, mkdtemp, readdir, readFile, realpath, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { createServer, type Server } from 'node:net'
import { dirname, join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { defaultConfig } from '../shared/calls.ts'
import {
  answerRun,
  CommandRefused,
  createRunStarter,
  FolderNotFound,
  NotStartedHere,
  pauseRun,
  RecordsRefused,
  resumeRun,
  RunNotStarted,
  runsFolders,
  stopChildRun,
} from './runs.ts'
import { socketPath } from './run-socket.ts'

// A stand-in for the synapse-pipeline of an npm install: a shim that runs the
// real thing as its child. It does what `run --id` does: makes the record
// directory named by the id, or refuses an id that is taken, and then goes on
// and waits. A Unix shell script, so not on Windows.
const STUB = `#!/bin/sh
input=$(cat)
all="$*"
pipeline="$2"
id=""
while [ $# -gt 0 ]; do
  if [ "$1" = "--id" ]; then id="$2"; fi
  shift
done
dir="\${SYNAPSE_PIPELINE_WORK_DIR:-$SYNAPSE_WORK_DIR}/pipelines/$id"
if [ -d "$dir" ]; then
  echo "error: execution $id already exists" >&2
  exit 1
fi
mkdir -p "$dir"
echo "$pipeline $input" > "$dir/started-with"
echo "$all" > "$dir/args"
pwd -P > "$dir/pwd"
echo $$ > "$dir/pid"
sleep 30 &
echo $! > "$dir/child.pid"
wait
`

const FAILING_STUB = `#!/bin/sh
cat > /dev/null
echo "error: step Develop has no harness" >&2
exit 1
`

describe.skipIf(process.platform === 'win32')('createRunStarter', () => {
  let dir: string
  let work: string

  beforeEach(async () => {
    dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-runs-'))
    work = join(dir, 'work')
    await mkdir(join(work, 'pipelines'), { recursive: true })
  })

  afterEach(async () => {
    await rm(dir, { recursive: true, force: true })
  })

  async function script(name: string, text: string): Promise<string> {
    const path = join(dir, name)
    await writeFile(path, text)
    await chmod(path, 0o755)
    return path
  }

  function alive(pid: number): boolean {
    try {
      process.kill(pid, 0)
      return true
    } catch {
      return false
    }
  }

  const config = () => ({ ...defaultConfig, workDir: work })

  // `start` returns when the record directory exists, as the real program makes it
  // first; the stub writes what else it keeps a moment after.
  async function readWhenWritten(path: string): Promise<string> {
    for (let i = 0; i < 200; i++) {
      try {
        const text = await readFile(path, 'utf8')
        if (text.endsWith('\n')) return text
      } catch {
        // Not written yet.
      }
      await new Promise((resolve) => setTimeout(resolve, 20))
    }
    throw new Error(`${path} was never written`)
  }

  async function pidsOf(id: string): Promise<{ pid: number; childPid: number }> {
    const record = join(work, 'pipelines', id)
    return {
      pid: Number(await readWhenWritten(join(record, 'pid'))),
      childPid: Number(await readWhenWritten(join(record, 'child.pid'))),
    }
  }

  it('gives the program the id it returns, in the form the program draws its own', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const { executionId } = await starter.start('P', { task: 'x' }, config())
    expect(executionId).toMatch(/^exec-[0-9a-f]{8}$/)
    const started = await readWhenWritten(join(work, 'pipelines', executionId, 'started-with'))
    expect(started.trim()).toBe('P {"task":"x"}')
    starter.stop(executionId)
  })

  it('stops the run and what it started', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const { executionId } = await starter.start('P', {}, config())
    const { pid, childPid } = await pidsOf(executionId)
    expect(alive(pid) && alive(childPid)).toBe(true)

    starter.stop(executionId)
    for (let i = 0; i < 40 && (alive(pid) || alive(childPid)); i++) {
      await new Promise((r) => setTimeout(r, 50))
    }
    expect(alive(pid)).toBe(false)
    // The process the first one started goes with it.
    expect(alive(childPid)).toBe(false)
  })

  it('stops every run it started', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const first = await starter.start('P', { task: 'a' }, config())
    const second = await starter.start('P', { task: 'b' }, config())
    const runs = [await pidsOf(first.executionId), await pidsOf(second.executionId)]
    const pids = runs.flatMap(({ pid, childPid }) => [pid, childPid])
    expect(pids.every(alive)).toBe(true)

    starter.stopAll()
    for (let i = 0; i < 40 && pids.some(alive); i++) {
      await new Promise((r) => setTimeout(r, 50))
    }
    // Neither run, nor the process each started, is left.
    expect(pids.filter(alive)).toEqual([])
  })

  it('gives two runs of the same pipeline and input an id each, so neither is mistaken for the other', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const [first, second] = await Promise.all([
      starter.start('P', { task: 'same' }, config()),
      starter.start('P', { task: 'same' }, config()),
    ])
    expect(first.executionId).not.toBe(second.executionId)
    // Stopping one leaves the other going.
    const a = await pidsOf(first.executionId)
    const b = await pidsOf(second.executionId)
    starter.stop(first.executionId)
    for (let i = 0; i < 40 && alive(a.pid); i++) await new Promise((r) => setTimeout(r, 50))
    expect(alive(a.pid)).toBe(false)
    expect(alive(b.pid)).toBe(true)
    starter.stop(second.executionId)
  })

  it('cannot stop a run it did not start', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    expect(() => starter.stop('exec-unknown')).toThrow(NotStartedHere)
  })

  describe('a run that is continued', () => {
    // A stand-in for `synapse-pipeline run --continue <id>`: it refuses the run exec-done, and for
    // any other does what the real one does: ends the cut last line of the events, adds
    // `run.continued` and goes on, as a shim that waits for what it started.
    const CONTINUE_STUB = `#!/bin/sh
dir="$SYNAPSE_PIPELINE_WORK_DIR/pipelines/$3"
if [ "$3" = "exec-done" ]; then
  echo "error: exec-done has completed" >&2
  exit 1
fi
echo "$*" > "$dir/args"
echo "$TOKEN" > "$dir/token"
sleep 30 &
echo $! > "$dir/child.pid"
echo $$ > "$dir/pid"
sleep 0.3
printf '\\n{"sequence":8,"kind":"run.continued","step":"Build","detail":{}}\\n' >> "$dir/events.jsonl"
wait
`

    // A run that was continued once before and whose program was then killed as it wrote an event.
    async function interruptedRun(id: string): Promise<string> {
      const record = join(work, 'pipelines', id)
      await mkdir(record)
      const before = JSON.stringify({ sequence: 6, kind: 'run.continued', step: 'Build' })
      await writeFile(join(record, 'events.jsonl'), `${before}\n{"sequence":7,"ki`)
      return record
    }

    it('is answered when its events say so, and can then be stopped', async () => {
      const starter = createRunStarter(await script('stub', CONTINUE_STUB), process.env, dir, () =>
        Promise.resolve({
          TOKEN: 'from-login',
          SYNAPSE_PIPELINE_WORK_DIR: join(dir, 'elsewhere'),
        }),
      )
      const record = await interruptedRun('exec-1')
      await starter.continueRun('exec-1', config())
      // The `run.continued` of the time before is not taken for this one.
      const events = await readFile(join(record, 'events.jsonl'), 'utf8')
      expect(events.split('run.continued')).toHaveLength(3)
      expect(await readWhenWritten(join(record, 'args'))).toBe('run --continue exec-1\n')
      expect(await readWhenWritten(join(record, 'token'))).toBe('from-login\n')

      const { pid, childPid } = await pidsOf('exec-1')
      expect(alive(pid) && alive(childPid)).toBe(true)
      starter.stop('exec-1')
      for (let i = 0; i < 40 && (alive(pid) || alive(childPid)); i++) {
        await new Promise((r) => setTimeout(r, 50))
      }
      expect(alive(pid) || alive(childPid)).toBe(false)
    })

    it('is not one to stop when it has ended at once', async () => {
      const stub = CONTINUE_STUB.replace('sleep 30 &\n', 'true &\n').replace('sleep 0.3\n', '')
      const starter = createRunStarter(await script('stub', stub), process.env, dir)
      await interruptedRun('exec-1')
      await starter.continueRun('exec-1', config())
      const stopped = () => {
        try {
          starter.stop('exec-1')
          return true
        } catch {
          return false
        }
      }
      for (let i = 0; i < 40 && stopped(); i++) await new Promise((r) => setTimeout(r, 50))
      expect(() => starter.stop('exec-1')).toThrow(NotStartedHere)
    })

    it('is an error with what the program said when it cannot be continued', async () => {
      const starter = createRunStarter(await script('stub', CONTINUE_STUB), process.env, dir)
      await interruptedRun('exec-done')
      const refused = starter.continueRun('exec-done', config())
      await expect(refused).rejects.toBeInstanceOf(CommandRefused)
      await expect(refused).rejects.toThrow('error: exec-done has completed')
      expect(() => starter.stop('exec-done')).toThrow(NotStartedHere)
    })

    it('is an error without a work directory, or when the binary cannot be run', async () => {
      const starter = createRunStarter(await script('stub', CONTINUE_STUB), process.env, dir)
      await expect(starter.continueRun('exec-1', defaultConfig)).rejects.toThrow(RunNotStarted)
      const missing = createRunStarter(join(dir, 'missing'), process.env, dir)
      await expect(missing.continueRun('exec-1', config())).rejects.toThrow(RunNotStarted)
    })
  })

  describe('a child run it did not start', () => {
    const parent = { execution: 'exec-parent', step: 'Build', visit: 1 }
    const servers: Server[] = []

    afterEach(async () => {
      await Promise.all(servers.map((s) => new Promise((resolve) => s.close(resolve))))
      servers.length = 0
    })

    // A process of the test's own standing in for a child run, with a process of its own below
    // it standing in for the child's agent; answers both ids.
    async function spawnRun(): Promise<{ run: ChildProcess; pid: number; agent: number }> {
      const run = spawn('sh', ['-c', 'sleep 30 & echo $!; wait'], {
        stdio: ['ignore', 'pipe', 'ignore'],
      })
      const agent = await new Promise<number>((resolve) =>
        run.stdout?.once('data', (chunk: Buffer) => resolve(Number(chunk.toString().trim()))),
      )
      return { run, pid: run.pid as number, agent }
    }

    async function record(folder: string, id: string, json: object): Promise<void> {
      await mkdir(join(folder, id), { recursive: true })
      await writeFile(join(folder, id, 'execution.json'), JSON.stringify(json))
    }

    // Answers on the run's socket as a run that is going does, with `reply`; counts the requests.
    async function answering(folder: string, id: string, reply = { ok: true, result: {} }) {
      const path = socketPath(folder, id, process.platform)
      await mkdir(dirname(path), { recursive: true, mode: 0o700 })
      const asked = { count: 0 }
      const server = createServer((connection) => {
        connection.once('data', () => {
          asked.count++
          connection.end(JSON.stringify(reply))
        })
      })
      servers.push(server)
      await new Promise<void>((resolve) => server.listen(path, resolve))
      return asked
    }

    async function gone(...pids: number[]): Promise<boolean> {
      for (let i = 0; i < 40 && pids.some(alive); i++) await new Promise((r) => setTimeout(r, 50))
      return !pids.some(alive)
    }

    it('is stopped with the processes below it when its record says it is running and it answers', async () => {
      const { run, pid, agent } = await spawnRun()
      try {
        const pipelines = join(work, 'pipelines')
        await record(pipelines, 'exec-child', { status: 'running', pid, parent })
        await answering(pipelines, 'exec-child')
        await stopChildRun('exec-child', [pipelines])
        // The agent goes with it, although the run leads no process group of its own.
        expect(await gone(pid, agent)).toBe(true)
      } finally {
        run.kill('SIGKILL')
        if (alive(agent)) process.kill(agent, 'SIGKILL')
      }
    })

    it('is found in the records folder of a Home card', async () => {
      const { run, pid, agent } = await spawnRun()
      try {
        const card = join(work, 'home-records', 'card-1', 'pipelines')
        await mkdir(join(work, 'home-records', 'not a card'), { recursive: true })
        await record(card, 'exec-child', { status: 'running', pid, parent })
        expect(await runsFolders(work)).toEqual([join(work, 'pipelines'), card])
        await answering(card, 'exec-child')
        await stopChildRun('exec-child', await runsFolders(work))
        expect(await gone(pid, agent)).toBe(true)
      } finally {
        run.kill('SIGKILL')
        if (alive(agent)) process.kill(agent, 'SIGKILL')
      }
    })

    it('is not stopped when nothing answers on its socket, as for a record a killed run left', async () => {
      const { run, pid, agent } = await spawnRun()
      try {
        const pipelines = join(work, 'pipelines')
        await record(pipelines, 'exec-stale', { status: 'running', pid, parent })
        await record(pipelines, 'exec-refused', { status: 'running', pid, parent })
        await answering(pipelines, 'exec-refused', { ok: false, result: {} })
        await expect(stopChildRun('exec-stale', [pipelines])).rejects.toThrow(NotStartedHere)
        await expect(stopChildRun('exec-refused', [pipelines])).rejects.toThrow(NotStartedHere)
        expect(alive(pid) && alive(agent)).toBe(true)
      } finally {
        run.kill('SIGKILL')
        process.kill(agent, 'SIGKILL')
      }
    })

    it('is not stopped without a parent object, a process id above 1 or the status running', async () => {
      const { run, pid, agent } = await spawnRun()
      try {
        const pipelines = join(work, 'pipelines')
        const records: Record<string, object> = {
          'exec-top': { status: 'running', pid, parent: null },
          'exec-array': { status: 'running', pid, parent: ['exec-parent'] },
          'exec-ended': { status: 'completed', pid, parent },
          'exec-zero': { status: 'running', pid: 0, parent },
          'exec-one': { status: 'running', pid: 1, parent },
          'exec-negative': { status: 'running', pid: -pid, parent },
        }
        // Each answers, though refusing, so that a record let through would be seen asking.
        const asked = []
        for (const [id, json] of Object.entries(records)) {
          await record(pipelines, id, json)
          asked.push(await answering(pipelines, id, { ok: false, result: {} }))
        }
        for (const id of [...Object.keys(records), 'exec-missing']) {
          await expect(stopChildRun(id, [pipelines])).rejects.toThrow(NotStartedHere)
        }
        await expect(stopChildRun('exec-top', [])).rejects.toThrow(NotStartedHere)
        expect(asked.map((a) => a.count)).toEqual([0, 0, 0, 0, 0, 0])
        expect(alive(pid) && alive(agent)).toBe(true)
      } finally {
        run.kill('SIGKILL')
        process.kill(agent, 'SIGKILL')
      }
    })
  })

  it('reports what the binary printed when the run is refused and leaves no record', async () => {
    const starter = createRunStarter(await script('failing', FAILING_STUB), process.env)
    await expect(starter.start('P', {}, config())).rejects.toThrow(/step Develop has no harness/)
  })

  it('refuses to start without a work directory', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    await expect(starter.start('P', {}, defaultConfig)).rejects.toBeInstanceOf(RunNotStarted)
  })

  it('runs in the folder it is given', async () => {
    const folder = join(dir, 'repo')
    await mkdir(folder)
    const starter = createRunStarter(await script('stub', STUB), process.env, join(dir, 'home'))
    const { executionId } = await starter.start('P', {}, config(), folder)
    const ran = await readWhenWritten(join(work, 'pipelines', executionId, 'pwd'))
    expect(ran.trim()).toBe(await realpath(folder))
    starter.stop(executionId)
  })

  it('runs in the home folder when it is given no folder or a blank one', async () => {
    const home = join(dir, 'home')
    await mkdir(home)
    const starter = createRunStarter(await script('stub', STUB), process.env, home)
    for (const folder of [undefined, '  ']) {
      const { executionId } = await starter.start('P', {}, config(), folder)
      const ran = await readWhenWritten(join(work, 'pipelines', executionId, 'pwd'))
      expect(ran.trim()).toBe(await realpath(home))
      starter.stop(executionId)
    }
  })

  it('refuses a folder that does not exist, naming it, and leaves no record', async () => {
    const missing = join(dir, 'missing-folder')
    const starter = createRunStarter(await script('stub', STUB), process.env, dir)
    const started = starter.start('P', {}, config(), missing)
    await expect(started).rejects.toBeInstanceOf(FolderNotFound)
    await expect(started).rejects.toThrow(`the folder ${missing} does not exist`)
    expect(await readdir(join(work, 'pipelines'))).toEqual([])
  })

  it('refuses a relative folder, naming it, and leaves no record', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env, dir)
    for (const folder of ['project', '.']) {
      const started = starter.start('P', {}, config(), folder)
      await expect(started).rejects.toBeInstanceOf(FolderNotFound)
      await expect(started).rejects.toThrow(`the folder ${folder} is not an absolute path`)
    }
    expect(await readdir(join(work, 'pipelines'))).toEqual([])
  })

  it('a run given a name is started with --name', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const { executionId } = await starter.start('P', {}, config(), undefined, 'Fix login')
    const args = await readWhenWritten(join(work, 'pipelines', executionId, 'args'))
    expect(args.trim()).toBe(`run P --input - --id ${executionId} --name Fix login`)
    starter.stop(executionId)
  })

  it('a run given a card records folder is recorded there, and one without is recorded as before', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const records = join(work, 'home-records', 'card-1')
    await mkdir(records, { recursive: true })
    const card = await starter.start('P', {}, config(), undefined, undefined, undefined, records)
    const cardArgs = await readWhenWritten(join(records, 'pipelines', card.executionId, 'args'))
    expect(cardArgs).toContain('--unattended')
    expect(await readdir(join(work, 'pipelines'))).toEqual([])
    const plain = await starter.start('P', {}, config())
    const plainArgs = await readWhenWritten(join(work, 'pipelines', plain.executionId, 'args'))
    expect(plainArgs).not.toContain('--unattended')
    expect(await readdir(join(records, 'pipelines'))).toEqual([card.executionId])
    starter.stop(card.executionId)
    starter.stop(plain.executionId)
  })

  it('gives each run what the login shell exports, and records it where the app looks', async () => {
    let token = 'first'
    const own = { PATH: process.env.PATH, ONLY_OWN: 'own' }
    const starter = createRunStarter(
      await script('stub', STUB.replace('echo $$ >', 'echo "$TOKEN" > "$dir/token"\necho $$ >')),
      own,
      dir,
      () => Promise.resolve({ TOKEN: token, SYNAPSE_PIPELINE_WORK_DIR: join(dir, 'elsewhere') }),
    )
    const tokenOf = (id: string) => readWhenWritten(join(work, 'pipelines', id, 'token'))
    const first = await starter.start('P', {}, config())
    expect(await tokenOf(first.executionId)).toBe('first\n')
    token = 'second'
    const second = await starter.start('P', {}, config())
    expect(await tokenOf(second.executionId)).toBe('second\n')
    starter.stopAll()
  })

  describe('a card keeps its last completed run', () => {
    // The stub ends with this status as soon as it has made the record.
    const ending = (status: number) =>
      STUB.replace('sleep 30 &\necho $! > "$dir/child.pid"\nwait\n', `exit ${status}\n`)

    async function oldRun(records: string): Promise<void> {
      await recordOf(records, 'old-run', 'completed')
    }

    async function recordOf(records: string, id: string, status: string): Promise<void> {
      await mkdir(join(records, 'pipelines', id), { recursive: true })
      await writeFile(join(records, 'pipelines', id, 'execution.json'), JSON.stringify({ status }))
    }

    async function settled(folder: string, names: string[]): Promise<string[]> {
      const deadline = Date.now() + 5000
      for (;;) {
        const now = (await readdir(folder)).sort()
        if (now.join() === names.join() || Date.now() > deadline) return now
        await new Promise((r) => setTimeout(r, 20))
      }
    }

    it('removes the other runs of the card when the run completes, and nothing outside it', async () => {
      const starter = createRunStarter(await script('stub', ending(0)), process.env)
      const records = join(work, 'home-records', 'card-1')
      const other = join(work, 'home-records', 'card-2')
      await oldRun(records)
      await mkdir(other, { recursive: true })
      await writeFile(join(other, 'keep'), 'x')
      await mkdir(join(work, 'pipelines', 'default-run'), { recursive: true })
      const card = await starter.start('P', {}, config(), undefined, undefined, undefined, records)
      expect(await settled(join(records, 'pipelines'), [card.executionId])).toEqual([
        card.executionId,
      ])
      expect(await readdir(other)).toEqual(['keep'])
      expect(await readdir(join(work, 'pipelines'))).toEqual(['default-run'])
    })

    it('keeps the child runs below the completed run and removes those of the other runs', async () => {
      // Before it ends, the run records a child and the child a grandchild, as a run with a
      // pipeline step does in the card's folder.
      const childOf = (id: string, parent: string) =>
        `mkdir -p "$dir/../${id}"\n` +
        `echo "{\\"status\\":\\"completed\\",\\"parent\\":{\\"execution\\":\\"${parent}\\",\\"step\\":\\"Build\\",\\"visit\\":1}}" > "$dir/../${id}/execution.json"\n`
      const stub = ending(0).replace(
        'exit 0\n',
        childOf('exec-child', '$id') + childOf('exec-grandchild', 'exec-child') + 'exit 0\n',
      )
      const starter = createRunStarter(await script('stub', stub), process.env)
      const records = join(work, 'home-records', 'card-1')
      await oldRun(records)
      await mkdir(join(records, 'pipelines', 'old-child'), { recursive: true })
      await writeFile(
        join(records, 'pipelines', 'old-child', 'execution.json'),
        JSON.stringify({
          status: 'completed',
          parent: { execution: 'old-run', step: 'B', visit: 1 },
        }),
      )
      const card = await starter.start('P', {}, config(), undefined, undefined, undefined, records)
      const expected = [card.executionId, 'exec-child', 'exec-grandchild'].sort()
      expect(await settled(join(records, 'pipelines'), expected)).toEqual(expected)
    })

    it('leaves a run of the card that is still going when another run completes', async () => {
      const starter = createRunStarter(await script('stub', ending(0)), process.env)
      const records = join(work, 'home-records', 'card-1')
      await oldRun(records)
      await recordOf(records, 'going-run', 'running')
      const card = await starter.start('P', {}, config(), undefined, undefined, undefined, records)
      expect(
        await settled(join(records, 'pipelines'), ['going-run', card.executionId].sort()),
      ).toEqual(['going-run', card.executionId].sort())
    })

    it('keeps the last completed run while the new run goes and when it fails', async () => {
      const records = join(work, 'home-records', 'card-1')
      await oldRun(records)
      const going = createRunStarter(await script('going', STUB), process.env)
      const run = await going.start('P', {}, config(), undefined, undefined, undefined, records)
      await readWhenWritten(join(records, 'pipelines', run.executionId, 'args'))
      expect((await readdir(join(records, 'pipelines'))).sort()).toEqual(
        ['old-run', run.executionId].sort(),
      )
      going.stop(run.executionId)
      const failing = createRunStarter(await script('failing', ending(1)), process.env)
      const failed = await failing.start(
        'P',
        {},
        config(),
        undefined,
        undefined,
        undefined,
        records,
      )
      await new Promise((r) => setTimeout(r, 300))
      expect(await readdir(join(records, 'pipelines'))).toContain('old-run')
      expect(await readdir(join(records, 'pipelines'))).toContain(failed.executionId)
    })
  })

  it('refuses a records folder that is not a card of the work directory, and leaves no record', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    for (const records of [
      join(dir, 'elsewhere'),
      join(work, 'home-records', '..', 'x'),
      join(work, 'home-records', 'a', 'b'),
      join(work, 'pipelines'),
      'home-records/card-1',
    ]) {
      const started = starter.start('P', {}, config(), undefined, undefined, undefined, records)
      await expect(started, records).rejects.toBeInstanceOf(RecordsRefused)
    }
    expect(await readdir(join(work, 'pipelines'))).toEqual([])
  })

  it('a run without a name has no --name', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const { executionId } = await starter.start('P', {}, config())
    const args = await readWhenWritten(join(work, 'pipelines', executionId, 'args'))
    expect(args.trim()).toBe(`run P --input - --id ${executionId}`)
    starter.stop(executionId)
  })

  it('a run given a selection is started with its harness, model and effort', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const { executionId } = await starter.start('P', {}, config(), undefined, undefined, {
      harness: 'Opencode',
      model: 'm/x',
      effort: 'high',
    })
    const args = await readWhenWritten(join(work, 'pipelines', executionId, 'args'))
    expect(args.trim()).toBe(
      `run P --input - --id ${executionId} --harness opencode --model m/x --effort high`,
    )
    starter.stop(executionId)
  })

  it('a selection of a harness alone gives only --harness', async () => {
    const starter = createRunStarter(await script('stub', STUB), process.env)
    const { executionId } = await starter.start('P', {}, config(), undefined, undefined, {
      harness: 'Claude',
    })
    const args = await readWhenWritten(join(work, 'pipelines', executionId, 'args'))
    expect(args.trim()).toBe(`run P --input - --id ${executionId} --harness claude`)
    starter.stop(executionId)
  })

  it('reports a binary that cannot be run', async () => {
    const starter = createRunStarter(join(dir, 'missing'), process.env)
    await expect(starter.start('P', {}, config())).rejects.toBeInstanceOf(RunNotStarted)
  })
})

// A stand-in for `synapse-pipeline answer`: it notes its arguments, and refuses a run named
// exec-taken as the real command refuses one that already has an answer.
const ANSWER_STUB = `#!/bin/sh
echo "$*" > "$ANSWER_ARGS"
if [ "$2" = "exec-taken" ]; then
  echo "error: exec-taken already has an answer or is attached" >&2
  exit 1
fi
`

describe.skipIf(process.platform === 'win32')('answerRun, pauseRun and resumeRun', () => {
  let dir: string

  beforeEach(async () => {
    dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-answer-'))
  })

  afterEach(async () => {
    await rm(dir, { recursive: true, force: true })
  })

  async function stub(): Promise<string> {
    const path = join(dir, 'stub')
    await writeFile(path, ANSWER_STUB)
    await chmod(path, 0o755)
    return path
  }

  const env = () => ({ ...process.env, ANSWER_ARGS: join(dir, 'args') })

  it('runs answer with the text, and waits for it', async () => {
    await answerRun(await stub(), env(), 'exec-1', { text: 'hello' })
    expect((await readFile(join(dir, 'args'), 'utf8')).trim()).toBe('answer exec-1 -- hello')
  })

  it('runs answer with a text that is --take as a text', async () => {
    await answerRun(await stub(), env(), 'exec-1', { text: '--take' })
    expect((await readFile(join(dir, 'args'), 'utf8')).trim()).toBe('answer exec-1 -- --take')
  })

  it('runs answer with --take to take the edge', async () => {
    await answerRun(await stub(), env(), 'exec-1', { take: true })
    expect((await readFile(join(dir, 'args'), 'utf8')).trim()).toBe('answer exec-1 --take')
  })

  it('is an error with what the command said when it refuses', async () => {
    const answered = answerRun(await stub(), env(), 'exec-taken', { text: 'hello' })
    await expect(answered).rejects.toBeInstanceOf(CommandRefused)
    await expect(answered).rejects.toThrow('error: exec-taken already has an answer or is attached')
  })

  it('is an error when the binary cannot be run', async () => {
    await expect(
      answerRun(join(dir, 'missing'), env(), 'exec-1', { text: 'hello' }),
    ).rejects.toBeInstanceOf(RunNotStarted)
  })

  it('runs pause and resume with the id of the run', async () => {
    await pauseRun(await stub(), env(), 'exec-1')
    expect((await readFile(join(dir, 'args'), 'utf8')).trim()).toBe('pause exec-1')
    await resumeRun(await stub(), env(), 'exec-1')
    expect((await readFile(join(dir, 'args'), 'utf8')).trim()).toBe('resume exec-1')
  })

  it('is an error with what pause or resume said when it refuses', async () => {
    for (const tell of [pauseRun, resumeRun]) {
      const told = tell(await stub(), env(), 'exec-taken')
      await expect(told).rejects.toBeInstanceOf(CommandRefused)
      await expect(told).rejects.toThrow('error: exec-taken already has an answer')
    }
  })
})
