import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test } from './fixtures.ts'
import { openSection, resetWorldSettings, showingPage, sidePanel, world } from './helpers.ts'

let vault = ''

const LONG = `echo ${'word '.repeat(120)}end`
const LINES = 'const q = async sql => {\n  return sql\n}'
const NOTE = [
  '---',
  'title: Blocks',
  '---',
  '# Blocks',
  '',
  'Run `oc whoami` first.',
  '',
  '```sh',
  LONG,
  '```',
  '',
  '```js',
  LINES,
  '```',
  '',
].join('\n')

test.beforeEach(() => {
  resetWorldSettings()
  vault = join(world().root, 'copy-code-vault')
  mkdirSync(join(vault, 'work'), { recursive: true })
  writeFileSync(join(vault, 'Index.md'), '# Index\n')
  writeFileSync(join(vault, 'work', 'Blocks.md'), NOTE)
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault}\n`)
})

test.afterEach(() => {
  rmSync(vault, { recursive: true, force: true })
  resetWorldSettings()
})

test('a code block has a button that copies all of it, which stays put when a long line is scrolled', async ({
  page,
  context,
}) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write'])
  await page.goto('/')
  await openSection(page, 'Vault')
  await sidePanel(page).getByRole('button', { name: 'work' }).click()
  await sidePanel(page).getByRole('button', { name: 'Blocks' }).click()
  const blocks = showingPage(page).locator('.code-block')
  await expect(blocks).toHaveCount(2)

  const button = blocks.first().getByRole('button')
  await page.mouse.move(0, 0)
  await expect(button).toHaveCSS('opacity', '0')
  await blocks.first().hover()
  await expect(button).toHaveCSS('opacity', '1')

  const before = await button.boundingBox()
  const scrolled = await blocks
    .first()
    .locator('pre')
    .evaluate((pre) => (pre.scrollLeft = pre.scrollWidth) && pre.scrollLeft)
  expect(scrolled).toBeGreaterThan(0)
  expect(await button.boundingBox()).toEqual(before)

  await button.click()
  await expect(button).toHaveAccessibleName('Copied')
  expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(LONG)
  await expect(button).toHaveAccessibleName('Copy the code')

  await blocks.nth(1).hover()
  await blocks.nth(1).getByRole('button').click()
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(LINES)
})
