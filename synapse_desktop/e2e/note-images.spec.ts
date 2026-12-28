import { expect, test } from './fixtures.ts'
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { openSection, resetWorldSettings, sidePanel, world, showingPage } from './helpers.ts'

let vault = ''

// A red PNG of one pixel.
const PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
  'base64',
)

const SHOTS = [
  '---',
  'title: Shots',
  'updated: 2026-01-01T00:00:00+00:00',
  '---',
  '# Shots',
  '',
  '![First shot](../assets/one.png)',
  '',
  '![Gone shot](../assets/gone.png)',
  '',
  '![Out shot](../../out.png)',
  '',
].join('\n')

test.beforeEach(() => {
  resetWorldSettings()
  vault = join(world().root, 'note-images-vault')
  mkdirSync(join(vault, 'work'), { recursive: true })
  mkdirSync(join(vault, 'assets'), { recursive: true })
  writeFileSync(join(vault, 'Index.md'), '# Index\n')
  writeFileSync(join(vault, 'work', 'Shots.md'), SHOTS)
  writeFileSync(join(vault, 'assets', 'one.png'), PNG)
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault}\n`)
})

test.afterEach(() => {
  rmSync(vault, { recursive: true, force: true })
  resetWorldSettings()
})

test('a note shows an image it links into the vault, and a missing one as its alt text', async ({
  page,
}) => {
  const outRequests: string[] = []
  page.on('request', (request) => {
    if (request.url().endsWith('out.png')) outRequests.push(request.url())
  })
  await page.goto('/')
  await openSection(page, 'Vault')
  const panel = sidePanel(page)
  await panel.getByRole('button', { name: 'work' }).click()
  await panel.getByRole('button', { name: 'Shots' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Shots' })).toBeVisible()

  const first = page.getByRole('img', { name: 'First shot' })
  await expect(first).toBeVisible()
  await expect(first).toHaveAttribute('src', /^data:image\/png;base64,/)
  await expect
    .poll(() => first.evaluate((image: HTMLImageElement) => image.naturalWidth))
    .toBeGreaterThan(0)

  await expect(showingPage(page).locator('.note-body')).toContainText('Gone shot image not found')
  await expect(page.getByRole('img', { name: 'Gone shot' })).toHaveCount(0)

  const out = page.getByRole('img', { name: 'Out shot' })
  await expect(out).toHaveCount(1)
  await expect(out).not.toHaveAttribute('src', /.*/)
  expect(outRequests).toEqual([])
})

test('an image of a note opens in a viewer, which Escape closes', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Vault')
  const panel = sidePanel(page)
  await panel.getByRole('button', { name: 'work' }).click()
  await panel.getByRole('button', { name: 'Shots' }).click()

  const first = showingPage(page).locator('.note-body').getByRole('img', { name: 'First shot' })
  const viewer = page.getByRole('dialog', { name: 'First shot' })
  await first.click()
  await expect(viewer.getByRole('img', { name: 'First shot' })).toBeVisible()
  // A picture that fits has no other size to switch to, and a single one nothing to switch between.
  await expect(viewer.getByRole('button')).toHaveText(['Close'])
  await page.keyboard.press('Escape')
  // Gone from the page, not only closed: a closed dialog has no role before it is removed.
  await expect(page.locator('dialog')).toHaveCount(0)
  await expect(first).toBeFocused()

  await page.keyboard.press('Enter')
  await viewer.getByRole('button', { name: 'Close' }).click()
  await expect(viewer).toHaveCount(0)
})

test('a note read again shows its image files as they are then', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Vault')
  const panel = sidePanel(page)
  await panel.getByRole('button', { name: 'work' }).click()
  await panel.getByRole('button', { name: 'Shots' }).click()

  const body = showingPage(page).locator('.note-body')
  const first = body.getByRole('img', { name: 'First shot' })
  await expect(first).toHaveAttribute('src', /^data:image\/png;base64,/)
  await expect(body).toContainText('Gone shot image not found')

  // Bytes after the end of a PNG leave the picture readable.
  const changed = Buffer.concat([PNG, Buffer.from('changed')])
  writeFileSync(join(vault, 'assets', 'one.png'), changed)
  writeFileSync(join(vault, 'assets', 'gone.png'), PNG)
  await showingPage(page).getByRole('button', { name: 'Read the note again' }).click()

  await expect(first).toHaveAttribute('src', `data:image/png;base64,${changed.toString('base64')}`)
  await expect(body.getByRole('img', { name: 'Gone shot' })).toBeVisible()
})
