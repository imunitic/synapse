import { expect, test, type Page } from './fixtures.ts'
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { openSection, resetWorldSettings, sidePanel, world } from './helpers.ts'

let vault = ''

const NOTE = [
  '---',
  'title: Haystack',
  '---',
  '# Haystack',
  '',
  'A needle at the top, and a **nee**dle across a bold part.',
  '',
  ...Array.from({ length: 80 }, (_, i) => `Filler line ${i + 1}.\n`),
  'The last Needle, far down.',
  '',
].join('\n')

test.beforeEach(() => {
  resetWorldSettings()
  vault = join(world().root, 'note-search-vault')
  mkdirSync(vault, { recursive: true })
  writeFileSync(join(vault, 'Index.md'), '# Index\n')
  writeFileSync(join(vault, 'Haystack.md'), NOTE)
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault}\n`)
})

test.afterEach(() => {
  rmSync(vault, { recursive: true, force: true })
  resetWorldSettings()
})

async function openHaystack(page: Page) {
  await page.goto('/')
  await openSection(page, 'Vault')
  await sidePanel(page).getByRole('button', { name: 'Haystack' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Haystack' })).toBeVisible()
}

test('Cmd or Ctrl+F searches the note, from the top down, and Escape closes it', async ({
  page,
}) => {
  await openHaystack(page)
  const mac = await page.evaluate(() => navigator.platform.startsWith('Mac'))
  await page.keyboard.press(mac ? 'Meta+f' : 'Control+f')

  const search = page.getByRole('search', { name: 'Search the note' })
  const box = search.getByLabel('Search for')
  await expect(box).toBeFocused()
  const said = search.getByRole('status')

  // Whatever the case, and across the bold part.
  await box.pressSequentially('needle')
  await expect(said).toHaveText('1 of 3')
  await box.press('Enter')
  await expect(said).toHaveText('2 of 3')
  await box.press('Enter')
  await expect(said).toHaveText('3 of 3')
  await expect(page.getByText('The last Needle, far down.')).toBeInViewport()
  await box.press('Enter')
  await expect(said).toHaveText('1 of 3')
  await box.press('Shift+Enter')
  await expect(said).toHaveText('3 of 3')
  await search.getByRole('button', { name: 'Previous match' }).click()
  await expect(said).toHaveText('2 of 3')
  await search.getByRole('button', { name: 'Next match' }).click()
  await expect(said).toHaveText('3 of 3')

  // Not from one paragraph into the next.
  await box.fill('1.Filler')
  await expect(said).toHaveText('No matches')

  await box.press('Escape')
  await expect(search).toHaveCount(0)
})
