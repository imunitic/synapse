import { chmod, mkdir, mkdtemp, readdir, readFile, realpath, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { defaultConfig } from '../shared/calls.ts'
import {
  createRunStarter,
  FolderNotFound,
  NotStartedHere,
  RecordsRefused,
  RunNotStarted,
} from './runs.ts'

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
    await readWhenWritten(join(records, 'pipelines', card.executionId, 'args'))
    expect(await readdir(join(work, 'pipelines'))).toEqual([])
    const plain = await starter.start('P', {}, config())
    await readWhenWritten(join(work, 'pipelines', plain.executionId, 'args'))
    expect(await readdir(join(records, 'pipelines'))).toEqual([card.executionId])
    starter.stop(card.executionId)
    starter.stop(plain.executionId)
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
