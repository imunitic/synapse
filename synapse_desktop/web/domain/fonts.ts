// The fonts and sizes of the app and the terminal: the built-in stacks, how a typed font list
// goes in front of one, and the pixel sizes a size and the scale make.

// The same text as --font and --mono in web/app/index.css.
export const BUILT_IN_FONT = "system-ui, -apple-system, 'Segoe UI', sans-serif"
export const BUILT_IN_MONO = "ui-monospace, 'SF Mono', Menlo, Consolas, monospace"

// A typed font list followed by the built-in stack, so a glyph the typed fonts lack still draws.
export function fontStack(value: string | null, builtIn: string): string {
  const typed = value?.trim() ?? ''
  return typed === '' ? builtIn : `${typed}, ${builtIn}`
}

// The root font size of the page: the size in pixels at the scale in percent.
export function appRootPixels(size: number, scale: number): number {
  return (size * scale) / 100
}

// The size of a terminal, in whole pixels as a terminal draws them.
export function terminalPixels(size: number, scale: number): number {
  return Math.round(appRootPixels(size, scale))
}
