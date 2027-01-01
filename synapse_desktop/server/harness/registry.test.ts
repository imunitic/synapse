import { describe, expect, it } from 'vitest'
import { listAnswer } from './list-answer.ts'
import { HarnessesUnlisted, listHarnesses, systemSynapse } from './registry.ts'

describe('the list of harnesses', () => {
  it('is asked of synapse, and leaves out a harness the app has no name for', async () => {
    const asked: string[][] = []
    const answer = listAnswer({ harness: 'Codex', installed: true, hook: '/b/synapse-hook' })
    const list = JSON.parse(answer.stdout) as { harnesses: object[] }
    list.harnesses.push({ name: 'Widget', installed: true, hook: null })
    const result = await listHarnesses((args) => {
      asked.push([...args])
      return Promise.resolve({ ...answer, stdout: JSON.stringify(list) })
    })
    expect(asked).toEqual([['harness', 'list', '--json']])
    expect(result).toEqual([
      { harness: 'Claude', installed: false, hook: null },
      { harness: 'Codex', installed: true, hook: '/b/synapse-hook' },
      { harness: 'Opencode', installed: false, hook: null },
    ])
  })

  it('is refused when synapse fails, answers something else or cannot be run', async () => {
    const failing = [
      () => Promise.resolve({ code: 1, stdout: '', stderr: 'no home' }),
      () => Promise.resolve({ code: 0, stdout: 'ok', stderr: '' }),
      () => Promise.resolve({ code: 0, stdout: '{"harnesses":[]}', stderr: '' }),
      () => Promise.reject(new Error('not found')),
    ]
    for (const synapse of failing) {
      await expect(listHarnesses(synapse)).rejects.toThrow(HarnessesUnlisted)
    }
  })

  it('runs no synapse when there is none on the PATH', async () => {
    const synapse = systemSynapse({ PATH: import.meta.dirname }, import.meta.dirname)
    await expect(synapse(['harness', 'list'])).rejects.toThrow('synapse could not be run')
  })
})
