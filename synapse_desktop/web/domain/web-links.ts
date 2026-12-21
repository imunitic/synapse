// The addresses that lead out of the app, and the click that opens one in a terminal.

// The address when it is a web address, else ''. It needs the `//` after its scheme: without it
// the browser can resolve the rest against the app's own address.
export function outsideUrl(url: string): string {
  return /^https?:\/\//i.test(url) ? url : ''
}

// A link without the punctuation of the sentence around it: a `.`, `,` or `:` at its end, and a `)`
// or `]` at its end that closes nothing inside it, as in "(see synapse://note/p-1)".
function withoutTrailing(text: string): string {
  let link = text
  for (;;) {
    const last = link.at(-1)
    const closes = (open: string, close: string) =>
      last === close && link.split(open).length <= link.split(close).length - 1
    if (last !== undefined && '.,;:!?'.includes(last)) link = link.slice(0, -1)
    else if (closes('(', ')') || closes('[', ']')) link = link.slice(0, -1)
    else return link
  }
}

// The app's own links in a line of a terminal, each with where it starts and ends (`end` is past
// its last character). A link ends at a space or a quote, without the punctuation after it.
export function appLinksIn(line: string): { start: number; end: number; link: string }[] {
  const found: { start: number; end: number; link: string }[] = []
  for (const match of line.matchAll(/synapse:\/\/[^\s"'<>`]+/gi)) {
    const link = withoutTrailing(match[0])
    if (link.length > 'synapse://'.length) {
      found.push({ start: match.index, end: match.index + link.length, link })
    }
  }
  return found
}

// Whether a click on a link in a terminal opens it: the main button, with Cmd on macOS and Ctrl
// elsewhere. `platform` is the browser's `navigator.platform`.
export function opensTerminalLink(
  click: { button: number; metaKey: boolean; ctrlKey: boolean },
  platform: string,
): boolean {
  if (click.button !== 0) return false
  return platform.startsWith('Mac') ? click.metaKey : click.ctrlKey
}
