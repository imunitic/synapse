// The line a terminal writes when its session ends. A program such as Claude Code may leave the
// cursor above lines it drew, so the notice clears from the line after the cursor to the end of
// the screen first: written over them, it would leave the rest of a longer old line after it.
export function endNotice(text: string, tone: 'dim' | 'error'): string {
  const colour = tone === 'dim' ? '\x1b[2m' : '\x1b[31m'
  return `\x1b[0m\r\n\x1b[J${colour}${text}\x1b[0m\r\n`
}
