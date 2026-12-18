import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test, type Page } from './fixtures.ts'
import { resetWorldSettings, world } from './helpers.ts'

// Home cards are arranged by dragging a card's header, or with the arrow keys on its handle, and the
// arrangement is kept in the config. A config without one shows the default layout.

// Tall enough for the whole grid to be on screen under Setup check, and wide enough for two columns.
test.use({ viewport: { width: 1280, height: 1600 } })

test.beforeEach(async ({ page }) => {
  resetWorldSettings()
  // A note opened lately, so that the Continue card is drawn in this world.
  await page.addInitScript(() =>
    localStorage.setItem('synapse-desktop.recent-notes', JSON.stringify(['designs/a.md'])),
  )
})

test.afterEach(() => {
  resetWorldSettings()
})

// The cards over the shipped views that a new config has, by title, after the Ready one that is
// dragged around below.
const READY = 'Ready, not yet compiled'
const DISCUSSING = 'Discussing'
const OTHER_VIEW_CARDS = ['Open questions', 'In progress', 'Awaiting review']

// The accessible names of the cards in a column of the Home grid, top to bottom.
function column(page: Page, n: 0 | 1) {
  return page.locator('.home-column').nth(n).locator('.home-slot > section')
}

async function namesIn(page: Page, n: 0 | 1): Promise<string[]> {
  return column(page, n).evaluateAll((cards) =>
    cards.map((card) => card.getAttribute('aria-label') ?? ''),
  )
}

// The ids of the right column of the layout the app has saved, or none while it has saved none.
function savedRight(): string[] {
  const config = JSON.parse(
    readFileSync(join(world().xdg, 'synapse-desktop', 'config.json'), 'utf8'),
  ) as { homeLayout?: { right: string[] } }
  return config.homeLayout?.right ?? []
}

async function openHome(page: Page) {
  await page.goto('/')
  await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
  // Setup check loads after the grid and pushes it down: wait for it before measuring a card.
  await expect(
    page.getByLabel('Setup check').getByRole('button', { name: 'Choose a vault' }).first(),
  ).toBeVisible()
  await expect(page.getByRole('region', { name: 'Continue' })).toBeVisible()
  await expect(page.getByRole('region', { name: 'Pipelines' })).toBeVisible()
  // A view or report card grows when its rows or its error arrive: wait for all of them, or a card
  // is pressed where another one has moved to.
  await expect(page.getByText(/^Reading the (view|report)\.$/)).toHaveCount(0)
}

// Presses the title of a card and moves the pointer, in steps, to just inside the top of another
// card, measured once the drag has begun. The pointer is still down when it returns.
async function dragTitleOnto(page: Page, card: string, onto: string) {
  const title = page.getByRole('region', { name: card }).getByRole('heading', { name: card })
  const from = await title.boundingBox()
  if (from === null) throw new Error(`the ${card} card is not drawn`)
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2)
  await page.mouse.down()
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2 + 10, { steps: 3 })
  const to = await page.getByRole('region', { name: onto }).boundingBox()
  if (to === null) throw new Error(`the ${onto} card is not drawn`)
  await page.mouse.move(to.x + to.width / 2, to.y + 10, { steps: 12 })
}

test('a card is dragged to the other column, another is moved with the keyboard, and both stay after a reload', async ({
  page,
}) => {
  await openHome(page)
  await expect.poll(() => namesIn(page, 0)).toEqual(['Needs attention', 'Continue'])
  await expect
    .poll(() => namesIn(page, 1))
    .toEqual([DISCUSSING, READY, ...OTHER_VIEW_CARDS, 'Pipelines'])

  // Drag the first view card by its title to just inside the top of Needs attention.
  await dragTitleOnto(page, READY, 'Needs attention')
  await page.mouse.up()
  await expect.poll(() => namesIn(page, 0)).toEqual([READY, 'Needs attention', 'Continue'])

  // Move Continue up with the arrow keys on its handle: two keys pressed at once both count.
  const handle = page.getByRole('button', { name: 'Move Continue where you left off' })
  await handle.focus()
  await page.keyboard.press('ArrowUp')
  await page.keyboard.press('ArrowUp')
  await expect.poll(() => namesIn(page, 0)).toEqual(['Continue', READY, 'Needs attention'])
  // Then to the other column. The handle keeps focus after the move.
  await page.keyboard.press('ArrowRight')
  await expect.poll(() => namesIn(page, 0)).toEqual([READY, 'Needs attention'])
  await expect
    .poll(() => namesIn(page, 1))
    .toEqual(['Continue', DISCUSSING, ...OTHER_VIEW_CARDS, 'Pipelines'])
  await expect(handle).toBeFocused()
  const right = await namesIn(page, 1)
  // The page shows a move before the save answers: reload only once the last one is saved.
  await expect
    .poll(() => savedRight())
    .toEqual([
      'continue',
      'designs-discussing',
      'open-questions',
      'tasks-open',
      'tasks-in-review',
      'pipelines',
    ])

  await page.reload()
  await expect(page.getByRole('region', { name: 'Continue' })).toBeVisible()
  await expect.poll(() => namesIn(page, 0)).toEqual([READY, 'Needs attention'])
  await expect.poll(() => namesIn(page, 1)).toEqual(right)
})

test('Escape ends a drag with no change', async ({ page }) => {
  await openHome(page)
  await dragTitleOnto(page, 'Pipelines', 'Needs attention')
  await expect(page.locator('.home-slot[data-drop]')).toHaveCount(1)
  await page.keyboard.press('Escape')
  await page.mouse.up()

  await expect.poll(() => namesIn(page, 0)).toEqual(['Needs attention', 'Continue'])
  await expect
    .poll(() => namesIn(page, 1))
    .toEqual([DISCUSSING, READY, ...OTHER_VIEW_CARDS, 'Pipelines'])
  await page.reload()
  await expect(page.getByRole('region', { name: 'Pipelines' })).toBeVisible()
  await expect
    .poll(() => namesIn(page, 1))
    .toEqual([DISCUSSING, READY, ...OTHER_VIEW_CARDS, 'Pipelines'])
})
