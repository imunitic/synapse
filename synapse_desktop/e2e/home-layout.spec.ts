import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { defaultHomeLayout, statusCard, vaultViewCards } from '../shared/calls.ts'
import { expect, test, type Locator, type Page } from './fixtures.ts'
import { openSection, resetWorldSettings, world } from './helpers.ts'

// Home cards are arranged in a full-width section and two columns under it: by dragging a card's
// header, with the arrow keys on its handle, or in the card's form. The arrangement is kept in the
// config. Each test starts with the cards over the shipped views in the right column and an empty
// left one.

// Tall enough for all the cards to be on screen under Setup check, and wide enough for two columns.
test.use({ viewport: { width: 1280, height: 1600 } })

const vault = () => join(world().root, 'layout-vault')

test.beforeEach(() => {
  resetWorldSettings()
  storeConfig({
    homeCards: vaultViewCards,
    homeLayout: { wide: [], left: [], right: vaultViewCards.map((card) => card.id) },
  })
})

test.afterEach(() => {
  rmSync(vault(), { recursive: true, force: true })
  resetWorldSettings()
})

const DISCUSSING = 'Discussing'
const READY = 'Ready, not yet compiled'
const QUESTIONS = 'Open questions'
const IN_PROGRESS = 'In progress'
const REVIEW = 'Awaiting review'

const wide = (page: Page) => page.locator('.home-wide')
const left = (page: Page) => page.locator('.home-column').nth(0)
const right = (page: Page) => page.locator('.home-column').nth(1)

// The accessible names of the cards in each list, top to bottom.
async function namesIn(page: Page) {
  const names = (list: Locator) =>
    list
      .locator('.home-slot > section')
      .evaluateAll((cards) => cards.map((card) => card.getAttribute('aria-label') ?? ''))
  return {
    wide: await names(wide(page)),
    left: await names(left(page)),
    right: await names(right(page)),
  }
}

type Names = Awaited<ReturnType<typeof namesIn>>

async function expectNames(page: Page, names: Names) {
  await expect.poll(() => namesIn(page)).toEqual(names)
}

const AT_FIRST: Names = {
  wide: [],
  left: [],
  right: [DISCUSSING, READY, QUESTIONS, IN_PROGRESS, REVIEW],
}

const configFile = () => join(world().xdg, 'synapse-desktop', 'config.json')

function storedConfig(): Record<string, unknown> {
  return JSON.parse(readFileSync(configFile(), 'utf8')) as Record<string, unknown>
}

// Adds to the stored config, before the page is opened.
function storeConfig(fields: Record<string, unknown>) {
  writeFileSync(configFile(), JSON.stringify({ ...storedConfig(), ...fields }))
}

async function openHome(page: Page) {
  await page.goto('/')
  await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
  // Setup check loads after the cards and pushes them down: wait for it before measuring a card.
  await expect(
    page.getByLabel('Setup check').getByRole('button', { name: 'Choose a vault' }).first(),
  ).toBeVisible()
  await expect(page.getByRole('region', { name: DISCUSSING, exact: true })).toBeVisible()
  await expect(page.getByRole('region', { name: REVIEW, exact: true })).toBeVisible()
  // A view or report card grows when its rows or its error arrive: wait for all of them, or a card
  // is pressed where another one has moved to.
  await expect(page.getByText(/^Reading the (view|report)\.$/)).toHaveCount(0)
}

async function openHomeSettings(page: Page) {
  await openSection(page, 'Settings')
  await page.locator('.settings-item').filter({ hasText: /^Home/ }).click()
  await expect(page.getByRole('region', { name: 'Home cards' })).toBeVisible()
}

async function backToHome(page: Page) {
  await page.getByRole('button', { name: 'Home', exact: true }).click()
  await expect(page.locator('.home-sections')).toBeVisible()
}

// Presses the title of a card and moves the pointer, in steps, into the empty wide section, which
// is measured once the drag has begun: only then is it shown. The pointer is still down when it
// returns.
async function dragTitleIntoWide(page: Page, card: string) {
  const title = page.getByRole('region', { name: card, exact: true }).getByRole('heading').first()
  const from = await title.boundingBox()
  if (from === null) throw new Error(`the ${card} card is not drawn`)
  await expect(wide(page)).toBeHidden()
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2)
  await page.mouse.down()
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2 + 10, { steps: 3 })
  // Every list can be dropped in, the empty ones too.
  for (const list of [wide(page), left(page), right(page)]) await expect(list).toBeVisible()
  const to = await wide(page).boundingBox()
  if (to === null) throw new Error('the wide section is not drawn')
  await page.mouse.move(to.x + to.width / 2, to.y + to.height / 2, { steps: 12 })
  await expect(wide(page)).toHaveAttribute('data-over', '')
}

test('a card is dragged into the empty wide section and moved with the keys, and stays after a reload', async ({
  page,
}) => {
  await openHome(page)
  await expectNames(page, AT_FIRST)

  await dragTitleIntoWide(page, READY)
  await page.mouse.up()
  await expectNames(page, {
    wide: [READY],
    left: [],
    right: [DISCUSSING, QUESTIONS, IN_PROGRESS, REVIEW],
  })

  // A card in the left column first, so that its top and its end are two places.
  await page.getByRole('button', { name: `Move ${QUESTIONS}` }).focus()
  await page.keyboard.press('ArrowLeft')
  const handle = page.getByRole('button', { name: `Move ${DISCUSSING}` })
  await handle.focus()
  await page.keyboard.press('ArrowLeft')
  const arranged: Names = {
    wide: [READY],
    left: [DISCUSSING, QUESTIONS],
    right: [IN_PROGRESS, REVIEW],
  }
  await expectNames(page, arranged)
  await expect(handle).toBeFocused()
  // Up from the top of a column is the end of the wide section, and down from there the top of the
  // left column. The handle keeps the focus, though each list draws a new one.
  await page.keyboard.press('ArrowUp')
  await expectNames(page, { ...arranged, wide: [READY, DISCUSSING], left: [QUESTIONS] })
  await expect(handle).toBeFocused()
  // The next key gives the layout of before again: wait until this one is saved, or the wait for
  // the last save below could end at that earlier one.
  await expect
    .poll(() => storedConfig().homeLayout)
    .toMatchObject({ wide: ['ready-without-task', 'designs-discussing'] })
  await page.keyboard.press('ArrowDown')
  await expectNames(page, arranged)
  await expect(handle).toBeFocused()

  // The page shows a move before the save answers: reload only once the last one is saved.
  await expect
    .poll(() => storedConfig().homeLayout)
    .toEqual({
      wide: ['ready-without-task'],
      left: ['designs-discussing', 'open-questions'],
      right: ['tasks-open', 'tasks-in-review'],
    })
  await page.reload()
  await expectNames(page, arranged)
})

test('Escape ends a drag with no change', async ({ page }) => {
  await openHome(page)
  await dragTitleIntoWide(page, REVIEW)
  await page.keyboard.press('Escape')
  await expect(wide(page)).toBeHidden()
  await page.mouse.up()

  await expectNames(page, AT_FIRST)
  await page.reload()
  await expectNames(page, AT_FIRST)
  await expect(wide(page)).toBeHidden()
})

test.describe('in a wide window', () => {
  test.use({ viewport: { width: 2200, height: 1000 } })

  test('the columns take the widths chosen in the settings', async ({ page }) => {
    await openHome(page)
    for (const [choice, stored, ratio] of [
      ['Equal', 'equal', 1],
      ['Right wider', 'right-wider', 2 / 3],
    ] as const) {
      await openHomeSettings(page)
      await page.getByRole('combobox', { name: 'Columns' }).selectOption(choice)
      await expect.poll(() => storedConfig().homeColumns).toBe(stored)
      await backToHome(page)
      await expect
        .poll(async () => {
          const [first, second] = [await left(page).boundingBox(), await right(page).boundingBox()]
          return first === null || second === null ? 0 : first.width / second.width
        })
        .toBeCloseTo(ratio, 2)
    }
  })
})

test('a card gets the full width in its form and goes back to the right column', async ({
  page,
}) => {
  await openHome(page)
  const choose = async (was: string, section: string) => {
    await openHomeSettings(page)
    await page.getByRole('button', { name: `Edit ${DISCUSSING}` }).click()
    const select = page.getByRole('combobox', { name: 'Section' })
    await expect(select).toHaveValue(was)
    await select.selectOption(section)
    await page.getByRole('button', { name: 'Save the card' }).click()
    await expect(select).toHaveCount(0)
    await backToHome(page)
  }
  const others = [READY, QUESTIONS, IN_PROGRESS, REVIEW]

  await choose('columns', 'Full width')
  await expectNames(page, { wide: [DISCUSSING], left: [], right: others })
  await choose('wide', 'Two columns')
  await expectNames(page, { wide: [], left: [], right: [...others, DISCUSSING] })
})

test('a new config shows the report Status in the wide section, its sections side by side', async ({
  page,
}) => {
  mkdirSync(join(vault(), 'designs', 'p'), { recursive: true })
  mkdirSync(join(vault(), 'tasks', 'p'), { recursive: true })
  writeFileSync(join(vault(), 'Index.md'), '# Index\n')
  const updated = new Date().toISOString()
  writeFileSync(
    join(vault(), 'designs', 'p', 'Plan.md'),
    `---\nschema: vault-design-note/v1\ntitle: Plan\nnote_id: p-1\nupdated: ${updated}\n---\n# Plan\n\n## Status\nReady\n`,
  )
  writeFileSync(
    join(vault(), 'tasks', 'p', 'Work.md'),
    `---\nschema: vault-task-note/v1\ntitle: Work\ntask_id: p-2\nstatus: IN-PROGRESS\nupdated: ${updated}\n---\n# Work\n\n- [ ] one\n`,
  )
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault()}\n`)
  storeConfig({ homeCards: [statusCard], homeLayout: defaultHomeLayout })

  await page.setViewportSize({ width: 1280, height: 1000 })
  await page.goto('/')
  await expectNames(page, { wide: ['Status'], left: [], right: [] })
  const card = page.getByRole('region', { name: 'Status', exact: true })
  await expect(card.getByRole('button', { name: /^Plan/ })).toBeVisible()
  await expect(card.getByRole('button', { name: /^Work/ })).toBeVisible()

  // How far the second section is below the first, and to the right of it. Both are measured at one
  // moment, because Setup check can still load and push the card down.
  await expect(card.getByRole('heading', { level: 3 })).toHaveText([/^Ready, not/, /^In progress/])
  const between = () =>
    card.evaluate((section) => {
      const [first, second] = [...section.querySelectorAll('h3')].map((heading) =>
        heading.getBoundingClientRect(),
      )
      if (first === undefined || second === undefined) throw new Error('a section is not drawn')
      return {
        down: Math.round(second.top - first.top),
        across: Math.round(second.left - first.left),
      }
    })
  const beside = await between()
  expect(beside.down).toBe(0)
  expect(beside.across).toBeGreaterThan(0)
  await page.setViewportSize({ width: 900, height: 1000 })
  await expect.poll(async () => (await between()).across).toBe(0)
  expect((await between()).down).toBeGreaterThan(0)
})

test('without a vault the card says that none is chosen', async ({ page }) => {
  storeConfig({ homeCards: [statusCard], homeLayout: defaultHomeLayout })
  await page.goto('/')
  const card = page.getByRole('region', { name: 'Status', exact: true })
  await expect(card.getByText('No vault is chosen.')).toBeVisible()
  // It is something to set up and not an error.
  await expect(card.getByRole('alert')).toHaveCount(0)
})

test('with no cards Home says where to add them, and the link opens the settings of Home', async ({
  page,
}) => {
  storeConfig({ homeCards: [], homeLayout: { wide: [], left: [], right: [] } })
  await page.goto('/')
  await expect(page.getByText('Home has no cards. Add them in the settings of Home.')).toBeVisible()
  await expect(page.locator('.home-sections')).toHaveCount(0)
  await page.getByRole('button', { name: 'settings of Home' }).click()
  await expect(page.getByRole('region', { name: 'Home cards' })).toBeVisible()
})

test('a stored layout that names the cards that are gone shows the others in place', async ({
  page,
}) => {
  // As an app before the wide section wrote it.
  storeConfig({
    homeCards: vaultViewCards,
    homeLayout: {
      left: ['needs-attention', 'tasks-open', 'continue'],
      right: [
        'pipelines',
        'tasks-in-review',
        'ready-without-task',
        'designs-discussing',
        'open-questions',
      ],
    },
  })
  await openHome(page)
  await expectNames(page, {
    wide: [],
    left: [IN_PROGRESS],
    right: [REVIEW, READY, DISCUSSING, QUESTIONS],
  })
})

test('a card folds with a click on its title, and stays folded after a reload and a move', async ({
  page,
}) => {
  mkdirSync(join(vault(), 'tasks', 'p'), { recursive: true })
  writeFileSync(join(vault(), 'Index.md'), '# Index\n')
  writeFileSync(
    join(vault(), 'tasks', 'p', 'Work.md'),
    `---\nschema: vault-task-note/v1\ntitle: Work\ntask_id: p-2\nstatus: REVIEW\n---\n# Work\n\n- [ ] one\n`,
  )
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault()}\n`)
  await page.goto('/')
  const card = page.getByRole('region', { name: REVIEW, exact: true })
  const title = card.getByRole('button', { name: /^Awaiting review/ })
  await expect(title).toHaveAttribute('aria-expanded', 'true')
  await expect(card.getByRole('button', { name: /^Work/ })).toBeVisible()

  await title.click()
  await expect(title).toHaveAttribute('aria-expanded', 'false')
  await expect(title).toHaveText(`${REVIEW} · 1`)
  await expect(card.getByRole('button', { name: /^Work/ })).toHaveCount(0)
  await expect(card.getByRole('button', { name: 'Refresh' })).toBeVisible()

  // Dragged by its title, the card moves and does not unfold.
  await dragTitleIntoWide(page, REVIEW)
  await page.mouse.up()
  await expect(wide(page).getByRole('region', { name: REVIEW, exact: true })).toBeVisible()
  await expect(title).toHaveAttribute('aria-expanded', 'false')

  // A drag given up with Escape does not fold the card it began on.
  const ready = page.getByRole('region', { name: READY, exact: true })
  const from = await ready.getByRole('button', { name: /^Ready, not yet compiled/ }).boundingBox()
  if (from === null) throw new Error('the card is not drawn')
  await page.mouse.move(from.x + 40, from.y + from.height / 2)
  await page.mouse.down()
  await page.mouse.move(from.x + 40, from.y + from.height / 2 + 6, { steps: 3 })
  await page.keyboard.press('Escape')
  await page.mouse.up()
  await expect(ready.getByRole('button', { name: /^Ready, not yet compiled/ })).toHaveAttribute(
    'aria-expanded',
    'true',
  )

  await page.goto('/')
  await expect(title).toHaveAttribute('aria-expanded', 'false')
  await title.press('Enter')
  await expect(title).toHaveAttribute('aria-expanded', 'true')
  await expect(card.getByRole('button', { name: /^Work/ })).toBeVisible()
})
