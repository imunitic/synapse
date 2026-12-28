import { expect, test, type Page } from './fixtures.ts'
import { launchCard, openLaunch, world } from './helpers.ts'

// The terminal of the shell tab.
const shell = (page: Page) => page.getByLabel('Terminal Shell 1')

async function type(page: Page, screen: ReturnType<Page['locator']>, text: string) {
  await screen.click()
  await page.keyboard.type(text)
  await page.keyboard.press('Enter')
}

async function openShell(page: Page) {
  await page.goto('/')
  await openLaunch(page)
  await page.getByLabel('Start in').fill(world().project)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
}

const tabs = (page: Page) => page.locator('.tabbar [role="tab"]')

test("an agent's interactive run has its terminal on the page of the run", async ({ page }) => {
  await openShell(page)
  await type(page, shell(page), 'claude')
  await expect(shell(page)).toContainText('STUB claude')
  const before = await tabs(page).count()
  await type(page, shell(page), 'agent Fixture_Run')

  // The run gets a tab, and the terminal the person looks at stays.
  await expect(tabs(page)).toHaveCount(before + 1, { timeout: 30_000 })
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
  await expect(tabs(page).last()).toHaveAttribute('aria-selected', 'false')

  await tabs(page).last().click()
  const card = page.getByRole('region', { name: 'Terminal', exact: true })
  const run = card.locator('.terminal-host')
  await expect(run).toContainText('cwd: ', { timeout: 30_000 })
  await type(page, run, 'finish')
  const status = page.locator('.execution-page:visible .row > .badge').first()
  await expect(status).toHaveText('completed', { timeout: 30_000 })

  await page.getByRole('tab', { name: 'Terminals' }).click()
  await expect(shell(page)).toContainText(/agent got 0 .*"summary": ?"answered"/, {
    timeout: 30_000,
  })
})

test('the same run typed by a person runs in the shell tab', async ({ page }) => {
  await openShell(page)
  const before = await tabs(page).count()
  await type(page, shell(page), 'synapse-pipeline run Fixture_Run --interactive')
  await expect(shell(page)).toContainText('cwd: ', { timeout: 30_000 })
  await type(page, shell(page), 'finish')
  await expect(shell(page)).toContainText('"answered"', { timeout: 30_000 })
  await expect(tabs(page)).toHaveCount(before)
})
