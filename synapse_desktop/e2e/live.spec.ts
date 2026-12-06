import { expect, test } from './fixtures.ts'
import { showingPage, startRunWithoutTerminal } from './helpers.ts'

// A headless run of Live_Run: its step says something, edits a.txt and then takes about twelve
// seconds before it answers. The test looks at the page while the step runs.
test('a running step is followed in the Activity tab and in the Changes sidebar', async ({
  page,
}) => {
  test.setTimeout(120_000)
  await startRunWithoutTerminal(page, 'Live_Run')

  // The section of the running step is open and shows what the agent has done so far.
  await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
  const sidebar = page.getByRole('complementary', { name: 'Changes' })
  await sidebar.getByRole('tab', { name: 'Activity' }).click()
  const visit = sidebar.getByRole('region', { name: 'Work 1' })
  await expect(visit.locator('.run-visit-fold')).toHaveAttribute('aria-expanded', 'true', {
    timeout: 30_000,
  })
  await expect(visit).toContainText('Looking at a.txt.', { timeout: 30_000 })
  await expect(visit.locator('.activity-row').first()).toBeVisible()

  // The Changes tab shows the file the step has changed, while it still runs.
  await sidebar.getByRole('tab', { name: 'Changes' }).click()
  await expect(sidebar).toContainText('a.txt', { timeout: 30_000 })

  // Reading the changes again keeps the file there.
  await sidebar.getByRole('button', { name: 'Read the changes again' }).click()
  await expect(sidebar).toContainText('a.txt')

  // When the step ends the file is still among the changes, and the tab still shows the activity.
  await expect(showingPage(page).getByText('completed', { exact: true }).first()).toBeVisible({
    timeout: 60_000,
  })
  await expect(sidebar).toContainText('a.txt')
  await sidebar.getByRole('tab', { name: 'Activity' }).click()
  const ended = sidebar.getByRole('region', { name: 'Work 1' })
  await ended.locator('.run-visit-fold').click()
  await expect(ended).toContainText('Looking at a.txt.')
})
