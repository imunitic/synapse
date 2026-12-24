/// <reference types="vite/client" />
import { describe, expect, it } from 'vitest'
import { brainMessageSchema } from './brain.ts'
import { topicSchema } from './protocol.ts'

const example = Object.values(
  import.meta.glob<Record<string, string>>('./examples/_brain-event.json', {
    eager: true,
    import: 'default',
  }),
)[0]

describe('the messages of the brain', () => {
  it('are an event with all its members, or the word that the host follows the brain', () => {
    expect(example).toBeDefined()
    expect(brainMessageSchema.parse(example)).toEqual(example)
    expect(brainMessageSchema.parse({ began: true })).toEqual({ began: true })
    expect(brainMessageSchema.safeParse({ ...example, cue: undefined }).success).toBe(false)
    expect(brainMessageSchema.safeParse({ began: false }).success).toBe(false)
  })

  it('keep an event whose word is not known', () => {
    const unknown = { ...example, event: 'dreamt' }
    expect(brainMessageSchema.parse(unknown)).toEqual(unknown)
  })

  it('are published on the topic brain, and nothing under it is a topic', () => {
    expect(topicSchema.safeParse('brain').success).toBe(true)
    expect(topicSchema.safeParse('brain.x').success).toBe(false)
  })
})
