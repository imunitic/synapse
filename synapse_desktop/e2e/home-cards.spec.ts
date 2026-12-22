import { readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test, type Page } from './fixtures.ts'
import { openSection, resetWorldSettings, sidePanel, world } from './helpers.ts'
import { OLD_PRS_CARD, failFetchPrs } from './world.ts'

// Home cards: a card is added on the Home settings page, runs its pipeline when it is refreshed, and
// shows the result of the last completed run in the view it names.

// The runs the world had before a test: those a test starts are removed after it, or the failed one
// would be listed under Needs attention in the tests that come later.
let runsBefore = new Set<string>()

function runs(): string[] {
  return readdirSync(join(world().work, 'pipelines'))
}

test.beforeEach(() => {
  resetWorldSettings()
  runsBefore = new Set(runs())
})

test.afterEach(() => {
  failFetchPrs(world(), false)
  resetWorldSettings()
  for (const run of runs()) {
    if (!runsBefore.has(run)) {
      rmSync(join(world().work, 'pipelines', run), { recursive: true, force: true })
    }
  }
})

// Adds a List card of the Open_Prs pipeline on the Home settings page: a row per pull request,
// titled by its title, with its repository under it, its link, its build state as a badge coloured
// by the build's tone, a second link to the build, its last comment folded, and grouped by its kind.
async function addPrCard(page: Page, title: string) {
  await page.goto('/')
  await openSection(page, 'Settings')
  await page.locator('.settings-item').filter({ hasText: /^Home/ }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
  await page.getByRole('button', { name: 'Add a card' }).click()
  const form = page.getByRole('form', { name: 'New card' })
  await form.getByLabel('Pipeline').selectOption('Open_Prs')
  await form.getByLabel('Title', { exact: true }).fill(title)
  await form.getByLabel('Show the result as').selectOption('list')
  await form.getByLabel('The list').selectOption('prs')
  await form.getByLabel('Title of a row').selectOption('title')
  await form.getByLabel('Line under the title').selectOption('repo')
  await form.getByLabel('Link of a row').selectOption('url')
  await form.getByLabel('Second link').selectOption('build_url')
  await form.getByLabel('Label of the second link').fill('Build')
  await form.getByLabel('Details, folded').selectOption('last_comment')
  await form.getByLabel('Label of the details').fill('Last comment')
  await form.getByLabel('Badge', { exact: true }).selectOption('build_state')
  await form.getByLabel('Badge colour from').selectOption('build_tone')
  await form.getByLabel('Group rows by').selectOption('kind')
  await form.getByRole('button', { name: 'Save the card' }).click()
  await expect(form).toHaveCount(0)
  await expect(page.getByLabel('Home cards')).toContainText(title)
  await page.getByRole('button', { name: 'Home', exact: true }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
  return page.getByRole('region', { name: title })
}

test('a List card shows its rows under their group headings, and keeps them when a refresh fails', async ({
  page,
}) => {
  const card = await addPrCard(page, 'My PRs')
  await expect(card).toContainText('It has not run yet.')

  await card.getByRole('button', { name: 'Refresh' }).click()
  const groups = card.locator('.attention-group')
  await expect(groups).toHaveCount(2, { timeout: 30_000 })
  // The groups come in the order their first row came.
  await expect(groups.nth(0).getByRole('heading')).toHaveText('Review')
  await expect(groups.nth(0)).toContainText('Fix the parser')
  await expect(groups.nth(0)).toContainText('synapse')
  await expect(groups.nth(1).getByRole('heading')).toHaveText('Mine')
  await expect(groups.nth(1)).toContainText('Add the cards')
  await expect(groups.nth(1)).toContainText('desktop')
  await expect(card.getByRole('link', { name: 'Fix the parser' })).toBeVisible()
  // The badge takes the tone the pipeline gave, and the row has a second link with its label.
  const parserRow = card.locator('.home-result-row').filter({ hasText: 'Fix the parser' })
  const badge = parserRow.locator('.home-result-badge')
  await expect(badge).toHaveText('FAILED')
  await expect(badge).toHaveAttribute('data-tone', 'bad')
  await expect(parserRow.getByRole('link', { name: 'Build' })).toHaveAttribute(
    'href',
    'https://example.com/build/1',
  )
  // The last comment is folded under its label until the label is clicked. A row without one has
  // no label.
  const comment = parserRow.getByText('Please add a test.')
  await expect(comment).toBeHidden()
  await parserRow.getByText('Last comment').click()
  await expect(comment).toBeVisible()
  const cardsRow = card.locator('.home-result-row').filter({ hasText: 'Add the cards' })
  await expect(cardsRow.getByText('Last comment')).toHaveCount(0)
  // A result that has just come is not stale.
  await expect(card.getByText('Stale', { exact: true })).toHaveCount(0)

  // The next run fails: the rows of the last completed run stay, with a line that says so.
  failFetchPrs(world(), true)
  await card.getByRole('button', { name: 'Refresh' }).click()
  await expect(card.getByText('The last refresh failed.')).toBeVisible({ timeout: 30_000 })
  await expect(card).toContainText('Fix the parser')
  await expect(card).toContainText('Add the cards')

  await card.getByRole('button', { name: 'Open the run' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Home: My PRs' })).toBeVisible()
  await expect(page.getByText('the pull requests could not be read').first()).toBeVisible()
  // The CLI's rename and delete look in the work directory, so a card's run offers neither.
  await expect(page.getByRole('button', { name: 'Rename this run' })).toHaveCount(0)
  await expect(page.getByRole('button', { name: 'Delete', exact: true })).toHaveCount(0)
  // What the record keeps beside its events is read from the card's folder too.
  await expect(page.getByRole('region', { name: 'Definitions it ran' })).toContainText(
    'pipeline Open_Prs',
  )
  await expect(page.getByRole('region', { name: 'Outcomes' })).toBeVisible()
})

test('a card whose last result is older than the refresh interval is marked stale', async ({
  page,
}) => {
  // The world has a run of this card, recorded under the card's own records folder, that ended three
  // hours ago, and the default interval is two. The card is saved in the settings with its id.
  const settings = join(world().xdg, 'synapse-desktop', 'config.json')
  writeFileSync(
    settings,
    JSON.stringify({
      ...JSON.parse(readFileSync(settings, 'utf8')),
      homeCards: [
        {
          id: OLD_PRS_CARD,
          pipeline: 'Open_Prs',
          title: 'Old PRs',
          input: null,
          view: {
            layout: 'list',
            items: 'prs',
            title: 'title',
            subtitle: 'repo',
            link: 'url',
            badge: 'build_state',
            tone: 'build_tone',
            group: 'kind',
          },
        },
      ],
    }),
  )
  await page.goto('/')
  const card = page.getByRole('region', { name: 'Old PRs' })
  await expect(card.getByText('Stale', { exact: true })).toBeVisible({ timeout: 30_000 })
  await expect(card).toContainText('3 hours ago')
  await expect(card).toContainText('Fix the parser')
  await expect(card).toContainText('Add the cards')
})

test('a running card shows one line of what its run does, and the run is not among the others', async ({
  page,
}) => {
  await page.goto('/')
  await openSection(page, 'Settings')
  await page.locator('.settings-item').filter({ hasText: /^Home/ }).click()
  await page.getByRole('button', { name: 'Add a card' }).click()
  const form = page.getByRole('form', { name: 'New card' })
  await form.getByLabel('Pipeline').selectOption('Held_Run')
  await form.getByLabel('Title', { exact: true }).fill('Held card')
  await form.getByLabel('Show the result as').selectOption('text')
  await form.getByRole('button', { name: 'Save the card' }).click()
  await expect(form).toHaveCount(0)
  await page.getByRole('button', { name: 'Home', exact: true }).click()
  const card = page.getByRole('region', { name: 'Held card' })

  await card.getByRole('button', { name: 'Refresh' }).click()
  // The line names who works, for how long, and the step the run is on.
  const line = card.getByRole('status')
  await expect(line).toContainText('refreshing', { timeout: 30_000 })
  await expect(line).toContainText('Hold')

  // The run is recorded under the card, so the Pipelines card does not count it and Running now
  // does not list it.
  await expect(page.getByRole('region', { name: 'Running now' })).toHaveCount(0)
  await openSection(page, 'Executions')
  await expect(sidePanel(page).getByText('Home: Held card')).toHaveCount(0)
  await page.getByRole('button', { name: 'Home', exact: true }).click()

  await card.getByRole('button', { name: 'Stop' }).click()
  await expect(card.getByRole('status')).toHaveCount(0, { timeout: 30_000 })
})

test('a card written into the settings file shows without a reload, and a broken file changes nothing', async ({
  page,
}) => {
  const settings = join(world().xdg, 'synapse-desktop', 'config.json')
  const before = JSON.parse(readFileSync(settings, 'utf8'))
  const withCard = (id: string, title: string) =>
    JSON.stringify({
      ...before,
      homeCards: [{ id, pipeline: 'Open_Prs', title, input: null, view: { layout: 'text' } }],
    })
  await page.goto('/')
  await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
  // The watch is made after the page asks for it.
  await page.waitForTimeout(1000)

  writeFileSync(settings, withCard('from-agent', 'From an agent'))
  const card = page.getByRole('region', { name: 'From an agent' })
  await expect(card).toContainText('It has not run yet.')

  writeFileSync(settings, '{ broken')
  const alert = page.locator('.statusbar').getByRole('alert')
  await expect(alert).toContainText('The settings file could not be read')
  await expect(card).toBeVisible()

  writeFileSync(settings, withCard('from-agent', 'Repaired card'))
  await expect(page.getByRole('region', { name: 'Repaired card' })).toBeVisible()
  await expect(alert).toHaveCount(0)
})
