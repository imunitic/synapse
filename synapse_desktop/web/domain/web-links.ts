// The addresses that lead out of the app, and the click that opens one in a terminal.

// The address when it is a web address, else ''. It needs the `//` after its scheme: without it
// the browser can resolve the rest against the app's own address.
export function outsideUrl(url: string): string {
  return /^https?:\/\//i.test(url) ? url : ''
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
