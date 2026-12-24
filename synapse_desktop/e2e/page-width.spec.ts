// How wide the pages are: the cards of a full page reach its edge, prose in them keeps a reading
// width, and a note keeps its width unless its Wide switch is on.

import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test, type Locator, type Page } from './fixtures.ts'
import {
  openLaunch,
  openSection,
  resetWorldSettings,
  showingPage,
  sidePanel,
  world,
} from './helpers.ts'

// The pixels of one rem at the default text size.
const REM = 18
const WORDS = 'word '.repeat(120).trim()
const PIPELINE = 'E2e_Wide_Pipeline'
const PROMPT = 'E2e_Wide_Prompt'

let vault = ''
const files = () =>
  [PIPELINE, PROMPT].map((name) => join(world().definitions, `${name}.synapse`)) as [string, string]

test.beforeEach(() => {
  resetWorldSettings()
  vault = join(world().root, 'width-vault')
  mkdirSync(join(vault, 'designs', 'p'), { recursive: true })
  writeFileSync(join(vault, 'Index.md'), '# Index\n')
  writeFileSync(
    join(vault, 'designs', 'p', 'Talk.md'),
    `---\ntitle: Talk\nnote_id: p-1\nupdated: ${new Date().toISOString()}\n---\n# Talk\n\n## Status\nDiscussing\n\n${WORDS}\n`,
  )
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault}\n`)
  const [pipeline, prompt] = files()
  writeFileSync(
    pipeline,
    `Pipeline ${PIPELINE} {\n   Work [Harness => Claude, Prompt => "${WORDS}"];\n}\n`,
  )
  writeFileSync(prompt, `Prompt ${PROMPT} [Description => "${WORDS}", Prompt => "${WORDS}"];\n`)
})

test.afterEach(() => {
  rmSync(vault, { recursive: true, force: true })
  for (const file of files()) rmSync(file, { force: true })
  resetWorldSettings()
})

async function openDefinition(page: Page, kind: string, name: string) {
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page)
    .getByRole('group', { name: 'Kind of definition' })
    .getByRole('button', { name: kind })
    .click()
  // A description is part of the name of its row.
  await sidePanel(page)
    .getByRole('button', { name: new RegExp(`^${name}`) })
    .first()
    .click()
  await expect(page.getByRole('heading', { level: 1, name })).toBeVisible()
  await expect(page.getByRole('region', { name: 'Source' })).toBeVisible()
}

// The pages whose cards take the width of the page, and how each is opened. Each waits for a card.
const FULL: Record<string, (page: Page) => Promise<void>> = {
  'a pipeline': async (page) => {
    await openDefinition(page, 'Pipelines', PIPELINE)
    await expect(page.getByRole('region', { name: 'Step Work' })).toBeVisible()
  },
  'the definition editor': async (page) => {
    await openDefinition(page, 'Pipelines', PIPELINE)
    await page.getByRole('button', { name: 'Edit', exact: true }).click()
    await page.getByRole('button', { name: 'Revise with an agent' }).click()
    await expect(page.getByRole('region', { name: 'Diagram' })).toBeVisible()
    await expect(page.getByRole('region', { name: 'Build with an agent' })).toBeVisible()
  },
  'an execution': async (page) => {
    await page.goto('/')
    await openSection(page, 'Executions')
    await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
    await expect(page.getByRole('region', { name: 'Run graph' })).toBeVisible()
  },
  'a system': (page) => openDefinition(page, 'Systems', 'Strict_Reviewer'),
  'an agent': (page) => openDefinition(page, 'Agents', 'Reviewer'),
  'a prompt': async (page) => {
    await openDefinition(page, 'Prompts', PROMPT)
    await expect(page.getByRole('region', { name: 'Attributes' })).toBeVisible()
  },
  'the vault': async (page) => {
    await page.goto('/')
    await openSection(page, 'Vault')
    await expect(showingPage(page).locator('.card').first()).toBeVisible()
  },
  'the start page of the terminals': async (page) => {
    await page.goto('/')
    await openLaunch(page)
    await expect(showingPage(page).locator('.card')).toHaveCount(4)
  },
  Home: async (page) => {
    await page.goto('/')
    await expect(page.getByRole('region', { name: 'Discussing' })).toBeVisible()
  },
  'a settings page': (page) => openSettings(page),
  'the new note page': async (page) => {
    await page.goto('/')
    await openSection(page, 'Vault')
    await sidePanel(page).getByRole('button', { name: 'New note' }).click()
    await expect(showingPage(page).locator('.card').first()).toBeVisible()
  },
}

async function openSettings(page: Page) {
  await page.goto('/')
  await openSection(page, 'Settings')
  await page
    .locator('.settings-item')
    .filter({ hasText: /^General/ })
    .click()
  await expect(page.getByRole('heading', { level: 1, name: 'General' })).toBeVisible()
}

async function openTalk(page: Page) {
  await page.goto('/')
  await openSection(page, 'Vault')
  const tree = sidePanel(page).getByLabel('Notes', { exact: true })
  await tree.getByRole('button', { name: /designs/ }).click()
  await tree.getByRole('button', { name: 'p', exact: true }).click()
  await tree.getByRole('button', { name: 'Talk' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Talk' })).toBeVisible()
}

const widthOf = (locator: Locator) =>
  locator.evaluate((element) => element.getBoundingClientRect().width)

// How many pixels of the showing page are empty beside its cards, for each card: to the right of
// it, and for a card in Home's left column, to the left.
const gaps = (page: Page) =>
  showingPage(page).evaluate((slot) => {
    const style = getComputedStyle(slot)
    const left = slot.getBoundingClientRect().left + parseFloat(style.paddingLeft)
    const right =
      left + slot.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight)
    return [...slot.querySelectorAll('.card, .convention')].map((card) => {
      const box = card.getBoundingClientRect()
      const first = card.closest('.home-column:first-child') !== null
      return {
        card: card.getAttribute('aria-label') ?? card.className,
        gap: Math.round(first ? box.left - left : right - box.right),
      }
    })
  })

// The width of 90 digits in the element's own font, which is the reading width.
const reading = (locator: Locator) =>
  locator.evaluate((element) => {
    const probe = document.createElement('div')
    probe.style.cssText = 'position:absolute;width:90ch'
    element.append(probe)
    const width = probe.getBoundingClientRect().width
    probe.remove()
    return width
  })

async function expectReadingWidth(text: Locator) {
  const limit = await reading(text)
  expect(Math.abs((await widthOf(text)) - limit)).toBeLessThanOrEqual(1)
}

test.describe('in a wide window', () => {
  test.use({ viewport: { width: 2200, height: 1000 } })

  for (const [name, open] of Object.entries(FULL)) {
    test(`the cards of ${name} reach the edge of the page`, async ({ page }) => {
      await open(page)
      const found = await gaps(page)
      expect(found.length).toBeGreaterThan(0)
      expect(found.filter((card) => Math.abs(card.gap) > 1)).toEqual([])
    })
  }

  test("a step's assignment and prompt keep a reading width, and the source does not", async ({
    page,
  }) => {
    await FULL['a pipeline']!(page)
    const step = page.getByRole('region', { name: 'Step Work' })
    await expectReadingWidth(step.locator('.prompt').last())
    await step.locator('.prompt-view > summary').click()
    await expectReadingWidth(step.locator('.prompt-text'))
    await step.locator('.prompt-added > summary').click()
    await expectReadingWidth(step.locator('.prompt-added-text'))
    const editor = page.getByRole('region', { name: 'Source' }).locator('.cm-editor')
    expect(await widthOf(editor)).toBeGreaterThan((await reading(editor)) + 200)
  })

  test('the box to describe a change in keeps its width', async ({ page }) => {
    await FULL['the definition editor']!(page)
    const box = page.getByRole('region', { name: 'Build with an agent' }).locator('textarea')
    expect(await widthOf(box)).toBe(60 * REM)
  })

  test("a prompt's description and its attributes keep a reading width", async ({ page }) => {
    await FULL['a prompt']!(page)
    await expectReadingWidth(showingPage(page).locator('.page-head p.muted'))
    await expectReadingWidth(
      page.getByRole('region', { name: 'Attributes' }).locator('.prompt').last(),
    )
  })

  test('a folder box of the terminals keeps its width, with its button beside it', async ({
    page,
  }) => {
    await FULL['the start page of the terminals']!(page)
    const form = showingPage(page).locator('.launch-form').first()
    const box = (await form.locator('.field').boundingBox())!
    expect(box.width).toBe(32.5 * REM)
    const button = (await form.locator('.primary').boundingBox())!
    expect(button.x - (box.x + box.width)).toBeLessThanOrEqual(16)
  })

  test('Home keeps its two columns in the same proportion', async ({ page }) => {
    await FULL.Home!(page)
    const columns = showingPage(page).locator('.home-column')
    const ratio = (await widthOf(columns.nth(0))) / (await widthOf(columns.nth(1)))
    expect(ratio).toBeCloseTo(1.5, 1)
  })

  test('a note is narrow with its Wide switch off and takes the page with it on', async ({
    page,
  }) => {
    await openTalk(page)
    const note = showingPage(page).locator('.page.note')
    expect(await widthOf(note)).toBe(47.5 * REM)
    await page.getByRole('switch', { name: 'Wide note' }).click()
    const slot = await showingPage(page).evaluate((el) => el.clientWidth - 48)
    expect(await widthOf(note)).toBeCloseTo(slot, 0)
  })
})

test.describe('in a narrow window', () => {
  test.use({ viewport: { width: 1280, height: 800 } })
  const pages = { ...FULL, 'a note': openTalk }
  for (const [name, open] of Object.entries(pages)) {
    test(`${name} does not scroll sideways`, async ({ page }) => {
      await open(page)
      await page.setViewportSize({ width: 760, height: 800 })
      await expect(sidePanel(page)).toHaveCount(0)
      const over = await showingPage(page).evaluate((slot) => slot.scrollWidth - slot.clientWidth)
      expect(over).toBeLessThanOrEqual(0)
    })
  }
})
