import { expect, test, type Locator, type Page } from './fixtures.ts'
import { openSection, sidePanel } from './helpers.ts'

// The finished run of two steps, each with a transcript of what its agent did.
async function openTwoVisits(page: Page) {
  await page.goto('/')
  await openSection(page, 'Executions')
  await sidePanel(page).locator('.list-row[data-execution="exec-twovisit1"] .list-item').click()
  await expect(page.getByRole('heading', { level: 1, name: 'exec-twovisit1' })).toBeVisible()
  await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
  const sidebar = page.getByRole('complementary', { name: 'Changes' })
  await sidebar.getByRole('tab', { name: 'Activity' }).click()
  return sidebar
}

test("a run's visits fold in the Activity tab and show what the agent did when opened", async ({
  page,
}) => {
  const sidebar = await openTwoVisits(page)

  // Each visit is a heading with its step and outcome, both folded, and nothing is read yet.
  const work = sidebar.getByRole('region', { name: 'Work 1' })
  const check = sidebar.getByRole('region', { name: 'Check 2' })
  const fold = (visit: Locator) => visit.locator('.run-visit-fold')
  await expect(fold(work)).toContainText('Work')
  await expect(fold(work)).toContainText('Done → Check')
  await expect(fold(check)).toContainText('Done → the run completes')
  await expect(fold(work)).toHaveAttribute('aria-expanded', 'false')
  await expect(fold(check)).toHaveAttribute('aria-expanded', 'false')
  await expect(sidebar.locator('.activity-row')).toHaveCount(0)

  // Opening one shows its activity; the other stays folded.
  await fold(work).click()
  await expect(work.locator('.activity-row')).toHaveCount(4)
  await expect(work.getByLabel('Files changed')).toContainText('+ result.txt')
  await expect(check.locator('.activity-row')).toHaveCount(0)
  await fold(check).click()
  await expect(check).toContainText('Checked the word.')

  // Folding it again hides its rows.
  await fold(work).click()
  await expect(work.locator('.activity-row')).toHaveCount(0)

  // A file named in an activity is passed on: it is shown among the run's changes.
  await check.getByRole('button', { name: /result\.txt/ }).click()
  await expect(sidebar.getByRole('tab', { name: 'Changes' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
})

test('the Activity tab is there on a run whose changes are saved, and is kept while the run is open', async ({
  page,
}) => {
  await page.goto('/')
  await openSection(page, 'Executions')
  await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
  await expect(page.getByRole('heading', { level: 1, name: 'exec-fixture1' })).toBeVisible()
  await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
  const sidebar = page.getByRole('complementary', { name: 'Changes' })
  await expect(sidebar).toContainText('as saved when it ended')
  await expect(sidebar.getByRole('tab')).toHaveText(['Changes', 'Activity'])

  // The tab chosen stays chosen when another page is shown and this one comes back.
  await sidebar.getByRole('tab', { name: 'Activity' }).click()
  await expect(sidebar.getByRole('region', { name: 'Work 1' })).toBeVisible()
  await page.getByRole('button', { name: 'Home' }).first().click()
  await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
  await expect(sidebar.getByRole('tab', { name: 'Activity' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
})
