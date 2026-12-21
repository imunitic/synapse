import { describe, expect, it } from 'vitest'
import { capabilitiesSchema } from '../shared/protocol.ts'
import { hostRelease } from './release.ts'

describe('hostRelease', () => {
  it('reports the release commit and the Synapse version', () => {
    expect(hostRelease({ SYNAPSE_RELEASE: '5a98b104b90f' }, () => 'synapse 0.40.0\n')).toEqual({
      commit: '5a98b104b90f',
      synapse: '0.40.0',
    })
  })

  it('leaves out what it does not know', () => {
    const missing = () => {
      throw new Error('not installed')
    }
    expect(hostRelease({ SYNAPSE_RELEASE: 'dev' }, () => 'synapse 0.40.0')).toEqual({
      synapse: '0.40.0',
    })
    expect(hostRelease({ SYNAPSE_RELEASE: 'abcdef012345' }, missing)).toEqual({
      commit: 'abcdef012345',
    })
    expect(hostRelease({}, missing)).toBeUndefined()
    expect(hostRelease({}, () => 'no version here')).toBeUndefined()
  })

  it('is optional in the hello capabilities', () => {
    const base = { host: 'node', shell: true, installActions: true }
    expect(capabilitiesSchema.parse(base)).toEqual(base)
    const withRelease = { ...base, release: { commit: 'abcdef012345', synapse: '0.40.0' } }
    expect(capabilitiesSchema.parse(withRelease)).toEqual(withRelease)
  })
})
