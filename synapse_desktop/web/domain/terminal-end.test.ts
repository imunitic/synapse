import headlessPackage from '@xterm/headless'
import { describe, expect, it } from 'vitest'
import { endNotice } from './terminal-end.ts'

type Headless = {
  write(data: string, done: () => void): void
  buffer: {
    active: { length: number; getLine(y: number): { translateToString(trim: boolean): string } }
  }
}
const { Terminal } = headlessPackage as unknown as {
  Terminal: new (options: { cols: number; rows: number; allowProposedApi: boolean }) => Headless
}

async function screenAfter(...writes: string[]): Promise<string[]> {
  const terminal = new Terminal({ cols: 40, rows: 6, allowProposedApi: true })
  for (const data of writes) await new Promise<void>((done) => terminal.write(data, done))
  const lines: string[] = []
  for (let y = 0; y < terminal.buffer.active.length; y++) {
    lines.push(terminal.buffer.active.getLine(y).translateToString(true))
  }
  return lines.filter((line) => line !== '')
}

describe('the notice of an ended session', () => {
  it('leaves nothing of the lines a program drew below the cursor', async () => {
    // A program drew three lines and left the cursor at the end of the first one.
    const drawn = '> prompt\r\n  Esc to manage\r\n  tokens 12000\x1b[2;1H\x1b[1A\x1b[9C'
    const lines = await screenAfter(drawn, endNotice('[the program ended with code 0]', 'dim'))
    expect(lines).toEqual(['> prompt', '[the program ended with code 0]'])
  })

  it('is coloured by its tone and resets the colour after it', () => {
    expect(endNotice('gone', 'error')).toBe('\x1b[0m\r\n\x1b[J\x1b[31mgone\x1b[0m\r\n')
    expect(endNotice('done', 'dim')).toContain('\x1b[2mdone\x1b[0m')
  })
})
