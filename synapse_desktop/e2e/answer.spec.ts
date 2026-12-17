import { expect, test, type Page } from './fixtures.ts'
import { showingPage, sidePanel, startRunWithoutTerminal } from './helpers.ts'

// The Activity tab of the run whose page is showing, where the answer box is.
async function openActivity(page: Page) {
  await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
  const sidebar = page.getByRole('complementary', { name: 'Changes' })
  await sidebar.getByRole('tab', { name: 'Activity' }).click()
  return sidebar
}

test('a question of a run without a terminal is answered under its activity', async ({ page }) => {
  const id = await startRunWithoutTerminal(page, 'Asking_Run')

  // The run needs you in the Executions panel, and its page says where to answer.
  const row = sidePanel(page).locator(`.list-row[data-execution="${id}"]`)
  await expect(row).toContainText('needs you', { timeout: 30_000 })
  await expect(page.locator('.attention-banner:visible')).toContainText(
    "Answer it under the run's Activity.",
  )

  const sidebar = await openActivity(page)
  const box = sidebar.getByRole('region', { name: 'Answer the question' })
  await expect(box).toContainText('Which file should I change?')
  await expect(box.getByRole('button', { name: 'Take the edge' })).toHaveCount(0)
  const send = box.getByRole('button', { name: 'Send' })
  await expect(send).toBeDisabled()

  // The step's session opens in a terminal on the run's page.
  await box.getByRole('button', { name: 'Open in terminal' }).click()
  await expect(page.getByRole('region', { name: 'Terminal' })).toBeVisible()

  await box.getByLabel('Your answer').fill('a.txt')
  await send.click()
  await expect(box).toHaveCount(0, { timeout: 30_000 })
  // The page shows the answer, with no name: the person gave it.
  const questions = showingPage(page).getByRole('region', { name: 'Questions' })
  await expect(questions).toContainText('a.txt')
  await expect(questions).not.toContainText('answered by')
  await expect(page.getByRole('heading', { level: 1, name: id })).toBeVisible()
  await expect(row).not.toContainText('needs you')
  await expect(showingPage(page).locator('.badge[data-status="completed"]')).toBeVisible({
    timeout: 30_000,
  })
})

test('a run without a terminal that waits at an edge takes it from the answer box', async ({
  page,
}) => {
  await startRunWithoutTerminal(page, 'Edge_Run')

  const sidebar = await openActivity(page)
  const box = sidebar.getByRole('region', { name: 'Answer the edge' })
  await expect(box).toContainText('the tests cannot run here', { timeout: 30_000 })
  await expect(box.getByLabel('Instructions for the step')).toBeVisible()

  await box.getByRole('button', { name: 'Take the edge' }).click()
  await expect(box).toHaveCount(0, { timeout: 30_000 })
  await expect(showingPage(page).locator('.badge[data-status="completed"]')).toBeVisible({
    timeout: 30_000,
  })
})
