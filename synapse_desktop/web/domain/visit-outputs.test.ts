import { describe, expect, it } from 'vitest'
import type { RecordedSession } from './activity.ts'
import { fakeTransport } from './fake-transport.ts'
import type { Visit } from './progress.ts'
import { outputPath, readVisitOutput, startsOpen } from './visit-outputs.ts'

const paths = { definitionDirs: [], recordsDir: '/w/pipelines' }
const visit: Visit = {
  n: 2,
  step: 'Review',
  outcome: 'Approved',
  next: null,
  child: null,
  failure: null,
}
const twoTries: RecordedSession[] = [
  { attempt: 1, succeeded: false, transcript: null },
  { attempt: 2, succeeded: true, transcript: null },
]
const PATH = '/w/pipelines/exec-1/outputs/2-Review-2.json'
const OUTPUT = { outcome: 'Approved', summary: 'looks good', data: { note: 'fine' } }

describe('outputPath', () => {
  it('names the file for the attempt of the last session', () => {
    expect(outputPath('/w/pipelines', 'exec-1', visit, twoTries)).toBe(PATH)
  })

  it('is null for a visit with no session', () => {
    expect(outputPath('/w/pipelines', 'exec-1', visit, [])).toBeNull()
  })
})

describe('readVisitOutput', () => {
  it('reads a valid file', async () => {
    const transport = fakeTransport({ paths, files: { [PATH]: JSON.stringify(OUTPUT) } })
    expect(await readVisitOutput(transport, 'exec-1', visit, twoTries)).toEqual({
      status: 'recorded',
      output: OUTPUT,
    })
  })

  it("reads the file of a card's run from its records folder", async () => {
    const card = '/w/home-records/card/pipelines/exec-1/outputs/2-Review-2.json'
    const transport = fakeTransport({ paths, files: { [card]: JSON.stringify(OUTPUT) } })
    expect(
      await readVisitOutput(transport, 'exec-1', visit, twoTries, '/w/home-records/card'),
    ).toEqual({ status: 'recorded', output: OUTPUT })
    expect(await readVisitOutput(transport, 'exec-1', visit, twoTries)).toEqual({
      status: 'not-recorded',
    })
  })

  it('keeps the order of the keys of the data and of an object in it', async () => {
    const text =
      '{"outcome":"Approved","summary":"x",' +
      '"data":{"zeta":1,"alpha":{"yak":2,"bee":3},"mid":[{"two":4,"one":5}]}}'
    const transport = fakeTransport({ paths, files: { [PATH]: text } })
    const read = await readVisitOutput(transport, 'exec-1', visit, twoTries)
    if (read.status !== 'recorded') throw new Error('the output was not read')
    // As text, which unlike an equality of objects tells one order from another.
    expect(JSON.stringify(read.output)).toBe(text)
  })

  it('gives not-recorded for a missing file', async () => {
    const transport = fakeTransport({ paths, files: {} })
    expect(await readVisitOutput(transport, 'exec-1', visit, twoTries)).toEqual({
      status: 'not-recorded',
    })
  })

  it('gives not-recorded when the read fails', async () => {
    const transport = fakeTransport({ paths, files: { [PATH]: JSON.stringify(OUTPUT) } })
    transport.readText = () => Promise.reject(new Error('too_large'))
    expect(await readVisitOutput(transport, 'exec-1', visit, twoTries)).toEqual({
      status: 'not-recorded',
    })
  })

  it('gives not-recorded for a file that is not a result', async () => {
    for (const text of [
      '{not json',
      '[]',
      '{"outcome":"Approved","summary":"x"}',
      '{"outcome":1,"summary":"x","data":{}}',
    ]) {
      const transport = fakeTransport({ paths, files: { [PATH]: text } })
      expect(await readVisitOutput(transport, 'exec-1', visit, twoTries)).toEqual({
        status: 'not-recorded',
      })
    }
  })

  it('reads nothing for a visit with no session', async () => {
    const transport = fakeTransport({ paths, files: { [PATH]: JSON.stringify(OUTPUT) } })
    const read: string[] = []
    transport.readText = (path) => {
      read.push(path)
      return Promise.resolve(JSON.stringify(OUTPUT))
    }
    expect(await readVisitOutput(transport, 'exec-1', visit, [])).toEqual({
      status: 'not-recorded',
    })
    expect(read).toEqual([])
  })
})

describe('startsOpen', () => {
  it('opens the root', () => {
    expect(startsOpen(0, 3)).toBe(true)
  })

  it('opens a small node at the first level', () => {
    expect(startsOpen(1, 20)).toBe(true)
  })

  it('folds a node deeper than the first level', () => {
    expect(startsOpen(2, 1)).toBe(false)
  })

  it('folds a node with more than 20 entries at any depth', () => {
    expect(startsOpen(0, 21)).toBe(false)
    expect(startsOpen(1, 21)).toBe(false)
  })
})
