import { describe, expect, it, vi } from 'vitest'
import { hiddenReads } from './hidden-reads.ts'

describe('hiddenReads', () => {
  it('calls nothing when the page shows with no change recorded', () => {
    const onShow = vi.fn()
    const reads = hiddenReads(onShow)
    reads.setVisible(false)
    reads.setVisible(true)
    expect(onShow).not.toHaveBeenCalled()
  })

  it('calls once when the page shows after several changes, and not again on the next show', () => {
    const onShow = vi.fn()
    const reads = hiddenReads(onShow)
    reads.setVisible(false)
    reads.change()
    reads.change()
    reads.change()
    expect(onShow).not.toHaveBeenCalled()
    reads.setVisible(true)
    expect(onShow).toHaveBeenCalledTimes(1)
    reads.setVisible(false)
    reads.setVisible(true)
    expect(onShow).toHaveBeenCalledTimes(1)
  })

  it('does not record a change while the page is showing', () => {
    const onShow = vi.fn()
    const reads = hiddenReads(onShow)
    reads.change()
    reads.setVisible(false)
    reads.setVisible(true)
    expect(onShow).not.toHaveBeenCalled()
  })
})
