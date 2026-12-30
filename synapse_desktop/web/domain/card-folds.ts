// Which cards of the execution page and of Home are open, kept for each card in the browser. A card a person
// never folded or unfolded, or one whose choice cannot be read, has its default.

const cardKey = (card: string) => `card-open:${card}`

// Whether a card is open: as the person left it, else as is usual for the card.
export function readCardOpen(
  storage: Pick<Storage, 'getItem'>,
  card: string,
  openByDefault: boolean,
): boolean {
  try {
    const held = storage.getItem(cardKey(card))
    if (held === '1') return true
    if (held === '0') return false
    return openByDefault
  } catch {
    return openByDefault
  }
}

// A choice that equals the default is forgotten, so the card behaves as if never touched.
export function writeCardOpen(
  storage: Pick<Storage, 'setItem' | 'removeItem'>,
  card: string,
  open: boolean,
  openByDefault: boolean,
): void {
  try {
    if (open === openByDefault) storage.removeItem(cardKey(card))
    else storage.setItem(cardKey(card), open ? '1' : '0')
  } catch {
    // The choice is only a convenience.
  }
}

// Under which name the choice for a card a person added to Home is kept: a card that is moved or
// renamed keeps its id.
export function homeCardKey(id: string): string {
  return `home:${id}`
}

// The title of a Home card. Folded it also says how many rows the card holds, when it is a list.
export function homeCardTitle(title: string, open: boolean, rows: number | null): string {
  return open || rows === null ? title : `${title} · ${rows}`
}
