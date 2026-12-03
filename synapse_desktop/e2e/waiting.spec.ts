// How much room the reason of a waiting run takes. The reason can be a question with the whole of
// what a step reported, so a test writes a long one into the record of a run that is going.

import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import type { Locator } from '@playwright/test'
import { expect, test } from './fixtures.ts'
import { openSection, sidePanel, world } from './helpers.ts'

const REASON = [
  'Step Review asks to take the edge Review -> Implement once more: extension 1 of 3.',
  'outcome: Changes_Requested',
  `summary: ${'One more problem is left to fix. '.repeat(120)}`,
  `data: {"problems":["${'x'.repeat(600)}"]}`,
  'Take it? [y/N] ',
].join('\n')

async function boxOf(locator: Locator) {
  const box = await locator.boundingBox()
  if (box === null) throw new Error('the element is not shown')
  return box
}

// The banner keeps the lines of the reason and holds all of it in a bounded height.
async function expectBounded(banner: Locator) {
  await expect(banner).toContainText('Take it? [y/N]')
  expect(await banner.innerText()).toContain('outcome: Changes_Requested\nsummary: One more')
  expect((await boxOf(banner)).height).toBeLessThan(220)
  const sizes = await banner.evaluate((el) => {
    el.scrollTop = el.scrollHeight
    return { scrolled: el.scrollTop, width: el.clientWidth, textWidth: el.scrollWidth }
  })
  expect(sizes.scrolled).toBeGreaterThan(0)
  expect(sizes.textWidth).toBe(sizes.width)
}

test('a long question leaves the terminal in view and is cut short on the home page', async ({
  page,
}) => {
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: 'Run Fixture_Run' }).click()
  const dialog = page.getByRole('dialog')
  await dialog.getByLabel(/Folder its agents work in/).fill(world().root)
  await dialog.getByRole('button', { name: 'Start run' }).click()

  const card = page.getByRole('region', { name: 'Terminal', exact: true })
  const terminal = card.locator('.terminal-host')
  // The harness has started, and the engine writes the record again only when it reports.
  await expect(terminal).toContainText('cwd: ', { timeout: 30_000 })
  const id = (await page.getByRole('heading', { level: 1 }).innerText()).trim()
  const record = join(world().work, 'pipelines', id, 'execution.json')
  writeFileSync(
    record,
    JSON.stringify({
      ...(JSON.parse(readFileSync(record, 'utf8')) as object),
      attention: { state: 'waiting', reason: REASON, since: new Date().toISOString() },
    }),
  )

  // Above the terminal.
  const above = card.locator('.attention-banner')
  await expectBounded(above)
  const banner = await boxOf(above)
  const screen = await boxOf(terminal)
  const around = await boxOf(card)
  expect(screen.y).toBeGreaterThanOrEqual(banner.y + banner.height)
  expect(screen.height).toBeGreaterThanOrEqual(160)
  expect(screen.y + screen.height).toBeLessThanOrEqual(around.y + around.height)

  // On the page of the run, with the terminal hidden.
  await card.getByRole('button', { name: 'Hide terminal' }).click()
  await expectBounded(page.locator('.attention-banner:visible'))

  // The row of the home page shows the start of the reason only.
  await page.getByRole('tab', { name: 'Home' }).click()
  const row = page
    .getByLabel('Needs attention', { exact: true })
    .getByRole('button', { name: /Fixture_Run is waiting for you/ })
  const detail = row.locator('.attention-detail')
  await expect(detail).toContainText('Step Review asks to take the edge')
  expect((await boxOf(detail)).height).toBeLessThan(60)
  expect(await detail.evaluate((el) => el.scrollHeight > el.clientHeight)).toBe(true)

  await row.click()
  page.once('dialog', (d) => void d.accept())
  await page.getByRole('button', { name: 'Stop run' }).click()
  await expect(card).toHaveCount(0)
})
