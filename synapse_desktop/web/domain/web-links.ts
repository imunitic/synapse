// The addresses that lead out of the app.

// The address when it is a web or mail address, else ''. A web address needs the `//` after its
// scheme: without it the browser can resolve the rest against the app's own address.
export function outsideUrl(url: string): string {
  return /^(https?:\/\/|mailto:)/i.test(url) ? url : ''
}
