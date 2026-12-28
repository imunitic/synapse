import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test } from './fixtures.ts'
import { launchCard, openLaunch, openSection, resetWorldSettings, world } from './helpers.ts'

// Each test begins from the settings the world began with.
test.beforeEach(() => {
  resetWorldSettings()
})

type Page = import('@playwright/test').Page

async function openSettings(page: Page, category: string) {
  await page.goto('/')
  await openSection(page, 'Settings')
  await openCategory(page, category)
}

async function openCategory(page: Page, category: string) {
  // The item whose label is the category, not one whose line about it names the category.
  const item = page.locator('.settings-item').filter({ hasText: new RegExp(`^${category}`) })
  if (!(await item.isVisible())) await openSection(page, 'Settings')
  await item.click()
  await expect(page.getByRole('heading', { level: 1, name: category })).toBeVisible()
}

test('a setting is written into synapse.conf when it is left, and reset removes it', async ({
  page,
}) => {
  await openSettings(page, 'Vault')
  const row = page.getByLabel('SYNAPSE_VAULT_PUSH_EVERY')
  await expect(row).toHaveValue('7')

  await row.fill('4')
  await row.press('Enter')
  await expect(page.getByText('4 from the file')).toBeVisible()
  expect(readFileSync(world().conf, 'utf8')).toContain('SYNAPSE_VAULT_PUSH_EVERY=4')
  // The comment line of the file is as it was.
  expect(readFileSync(world().conf, 'utf8')).toContain('# the settings of the tests')

  await page.getByRole('button', { name: 'Reset' }).first().click()
  await expect(page.getByText('5, the default')).toBeVisible()
  expect(readFileSync(world().conf, 'utf8')).not.toContain('SYNAPSE_VAULT_PUSH_EVERY')
})

test('a value that does not fit is refused with the reason, and Escape puts back the file', async ({
  page,
}) => {
  await openSettings(page, 'Vault')
  const row = page.getByLabel('SYNAPSE_VAULT_PUSH_EVERY')
  const before = readFileSync(world().conf, 'utf8')

  await row.fill('many')
  await row.press('Tab')
  await expect(page.getByRole('alert').filter({ hasText: 'takes a whole number' })).toBeVisible()
  expect(readFileSync(world().conf, 'utf8')).toBe(before)

  await row.focus()
  await row.press('Escape')
  await expect(page.getByRole('alert').filter({ hasText: 'takes a whole number' })).toHaveCount(0)
  await expect(row).not.toHaveValue('many')
})

test('the vault is switched to a folder that looks like one', async ({ page }) => {
  await openSettings(page, 'Vault')
  const card = page.getByRole('region', { name: 'Vault folder', exact: true })
  await card.getByRole('textbox').fill(world().vault)
  // Three notes: the folders that start with a dot hold none.
  await expect(card).toContainText('A folder with 3 notes, has an Index.md, is a git repository')

  await card.getByRole('button', { name: 'Use this vault' }).click()
  await expect(card.getByRole('button', { name: world().vault })).toBeVisible()
  expect(readFileSync(world().conf, 'utf8')).toContain(`SYNAPSE_VAULT_DIR=${world().vault}`)
})

test('a variable set in the app shows over the file in the settings', async ({ page }) => {
  await openSettings(page, 'Environment')
  const card = page.getByLabel('Environment', { exact: true })
  await card.getByRole('textbox', { name: 'Variable name' }).fill('SYNAPSE_GRAMMAR_LOCK_TRIES')
  await card.getByRole('textbox', { name: 'Variable value' }).fill('12')
  await card.getByRole('button', { name: 'Set' }).click()
  await openCategory(page, 'Code graph')
  await expect(page.getByText('12 from the environment')).toBeVisible()

  await openCategory(page, 'Environment')
  await card.getByRole('button', { name: 'Remove' }).click()
  await openCategory(page, 'Code graph')
  await expect(page.getByText('300, the default')).toBeVisible()

  await openCategory(page, 'Environment')
  await card.getByRole('textbox', { name: 'Variable name' }).fill('BAD NAME')
  await card.getByRole('button', { name: 'Set' }).click()
  await expect(card.getByRole('alert')).toContainText('A variable name has letters')
})

test('the general page keeps the work directory, the default harness and extra folders', async ({
  page,
}) => {
  await openSettings(page, 'General')
  await page.getByRole('combobox', { name: 'Default harness' }).selectOption('Codex')
  await expect(page.getByRole('combobox', { name: 'Default harness' })).toHaveValue('Codex')

  const folders = page.getByLabel('Definition folders')
  await folders.getByRole('textbox', { name: 'Folder to add' }).fill('relative/path')
  await folders.getByRole('button', { name: 'Add' }).click()
  await expect(folders.getByRole('alert')).toContainText('must be absolute')

  await folders.getByRole('textbox', { name: 'Folder to add' }).fill(world().root)
  await folders.getByRole('button', { name: 'Add' }).click()
  await expect(folders.getByText(world().root)).toBeVisible()
  await folders.getByRole('button', { name: 'Remove' }).click()
  await expect(folders.getByText('None are added.')).toBeVisible()
})

test('a terminal starts in the folder the settings name', async ({ page }) => {
  await openSettings(page, 'Terminals')
  await page.getByLabel('Start folder path').fill(world().root)
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(page.getByRole('status')).toHaveText('Saved.')
  await openLaunch(page)
  await expect(page.getByLabel('Start in')).toHaveValue(world().root)
})

test('the environment page lists the variables Synapse reads with their defaults', async ({
  page,
}) => {
  await openSettings(page, 'Environment')
  const known = page.getByLabel('Variables Synapse reads')
  const row = known.locator('li').filter({ hasText: 'SYNAPSE_GRAMMAR_LOCK_TRIES' })
  await expect(row).toContainText('Default 300')

  await row.getByRole('button', { name: 'Use' }).click()
  const card = page.getByLabel('Environment', { exact: true })
  await expect(card.getByRole('textbox', { name: 'Variable name' })).toHaveValue(
    'SYNAPSE_GRAMMAR_LOCK_TRIES',
  )
  await expect(card.getByRole('textbox', { name: 'Variable value' })).toHaveValue('300')
  await card.getByRole('textbox', { name: 'Variable value' }).fill('9')
  await card.getByRole('button', { name: 'Set' }).click()
  await expect(row).toContainText('now from the environment: 9')
})

// What the app has kept as the default effort of each harness, from its configuration file.
const keptEfforts = (): Record<string, string> =>
  (
    JSON.parse(readFileSync(join(world().xdg, 'synapse-desktop', 'config.json'), 'utf8')) as {
      defaultEfforts?: Record<string, string>
    }
  ).defaultEfforts ?? {}

test('a default effort is kept in defaultEfforts of the config file', async ({ page }) => {
  await openSettings(page, 'General')
  const codex = page.getByLabel('Default effort of Codex')
  await expect(codex).toHaveValue('')
  await codex.selectOption('xhigh')
  await expect.poll(() => keptEfforts()).toEqual({ Codex: 'xhigh' })

  await codex.selectOption('')
  await expect.poll(() => keptEfforts()).toEqual({})
})

test('the Default efforts card says it applies to runs started from the app', async ({ page }) => {
  await openSettings(page, 'General')
  const card = page.getByRole('region', { name: 'Default efforts' })
  await expect(card.getByRole('heading', { name: 'Default efforts' })).toBeVisible()
  await expect(card).toContainText(
    'Applies to agent runs started from the app. A pipeline step takes its effort from the pipeline.',
  )
  await expect(card.getByLabel('Default effort of OpenCode')).toBeDisabled()
  await expect(card).toContainText('Choose a model first')
})

const BUILT_IN_APP_FONT =
  readFileSync(join(import.meta.dirname, '..', 'web', 'app', 'index.css'), 'utf8')
    .match(/--font:\s*([^;]+);/)?.[1]
    ?.trim() ?? ''

// What the page draws with: the `--font` property and the font size of the document.
async function appLook(page: Page) {
  return page.evaluate(() => ({
    font: document.documentElement.style.getPropertyValue('--font'),
    size: parseFloat(getComputedStyle(document.documentElement).fontSize),
  }))
}

test('an app font is set on the page after the saved value and cleared back to the default', async ({
  page,
}) => {
  expect(BUILT_IN_APP_FONT).not.toBe('')
  await openSettings(page, 'General')
  const card = page.getByRole('form', { name: 'Fonts' })
  expect((await appLook(page)).font).toBe('')

  await card.getByLabel('App font', { exact: true }).fill('"Fira Code", Menlo')
  await card.getByRole('button', { name: 'Save' }).click()
  await expect(card.getByRole('status')).toHaveText('Saved.')
  await expect
    .poll(async () => (await appLook(page)).font)
    .toBe(`"Fira Code", Menlo, ${BUILT_IN_APP_FONT}`)

  await card.getByRole('button', { name: 'Clear app font' }).click()
  await card.getByRole('button', { name: 'Save' }).click()
  await expect(card.getByRole('status')).toHaveText('Saved.')
  await expect.poll(async () => (await appLook(page)).font).toBe('')
})

test('the app size and the scale set the font size of the document', async ({ page }) => {
  await openSettings(page, 'General')
  const card = page.getByRole('form', { name: 'Fonts' })
  await expect.poll(async () => (await appLook(page)).size).toBe(18)

  await card.getByLabel('App font size').fill('20')
  await card.getByRole('button', { name: 'Save' }).click()
  await expect(card.getByRole('status')).toHaveText('Saved.')
  await expect.poll(async () => (await appLook(page)).size).toBe(20)

  await card.getByLabel('Font scale').fill('150')
  await card.getByRole('button', { name: 'Save' }).click()
  await expect(card.getByRole('status')).toHaveText('Saved.')
  await expect.poll(async () => (await appLook(page)).size).toBe(30)
})

test('a font with a semicolon is refused with the host message and nothing changes', async ({
  page,
}) => {
  await openSettings(page, 'General')
  const card = page.getByRole('form', { name: 'Fonts' })
  await card.getByLabel('App font', { exact: true }).fill('Menlo; color: red')
  await card.getByRole('button', { name: 'Save' }).click()
  await expect(card.getByRole('status')).toContainText(
    'a font is a CSS font list of 1 to 200 characters',
  )
  expect(await appLook(page)).toEqual({ font: '', size: 18 })
  await page.reload()
  await expect.poll(async () => (await appLook(page)).font).toBe('')
})

test('an open terminal follows the terminal font, size and scale', async ({ page }) => {
  await page.goto('/')
  await openLaunch(page)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
  // The browser's own functions are named in strings, since the tests are not typed for a page.
  const rows = (property: string): Promise<string | null> =>
    page.evaluate(
      `(document.querySelector('.terminal-view:not([hidden]) .xterm-rows') && getComputedStyle(document.querySelector('.terminal-view:not([hidden]) .xterm-rows')).${property})`,
    )
  await expect.poll(() => rows('fontSize')).toBe('15px')

  await openSection(page, 'Settings')
  await openCategory(page, 'General')
  const card = page.getByRole('form', { name: 'Fonts' })
  await card.getByLabel('Terminal font', { exact: true }).fill('Courier New')
  await card.getByLabel('Terminal font size').fill('20')
  await card.getByLabel('Font scale').fill('150')
  await card.getByRole('button', { name: 'Save' }).click()
  await expect(card.getByRole('status')).toHaveText('Saved.')

  // The terminals are kept while another page shows; the page is reopened to see them.
  await page.getByRole('tab', { name: 'Terminals' }).click()
  await expect.poll(() => rows('fontSize')).toBe('30px')
  await expect.poll(async () => (await rows('fontFamily')) ?? '').toMatch(/^"?Courier New"?,/)
})

test('a dropdown of the brain says what its default is', async ({ page }) => {
  await openSettings(page, 'Brain')
  const sleep = page.getByRole('combobox', { name: 'SYNAPSE_BRAIN_SLEEP', exact: true })
  await expect(sleep.getByRole('option')).toHaveText(['default (light)', 'off', 'light', 'deep'])
  await expect(sleep.locator('option:checked')).toHaveText('default (light)')
})
