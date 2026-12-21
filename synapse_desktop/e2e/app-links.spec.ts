import { readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test, type Page } from './fixtures.ts'
import {
  executions,
  launchCard,
  openLaunch,
  openSection,
  resetWorldSettings,
  setEditorText,
  showingPage,
  sidePanel,
  world,
} from './helpers.ts'

const linked = () => join(world().vault, 'designs', 'linked.md')

test.beforeEach(() => {
  resetWorldSettings()
  writeFileSync(
    world().conf,
    `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${world().vault}\n`,
  )
  writeFileSync(linked(), '---\ntitle: linked\nnote_id: "e2e-901"\n---\n# linked\n')
})

test.afterEach(() => {
  rmSync(linked(), { force: true })
  resetWorldSettings()
})

// Opens a link on the page that is already there.
async function openLink(page: Page, link: string) {
  await page.evaluate(`location.hash = ${JSON.stringify(`#open=${link}`)}`)
}

const tabs = (page: Page) => page.getByRole('tablist', { name: 'Open pages' }).getByRole('tab')
const message = (page: Page) => page.getByRole('dialog', { name: 'Link' })
const fragment = (page: Page) => page.evaluate('location.hash')

const PAGES = [
  { shows: 'a pipeline', link: 'synapse://pipeline/Develop_Feature', tab: 'Develop_Feature' },
  { shows: 'a run', link: 'synapse://execution/exec-fixture1', tab: 'exec-fixture1' },
  { shows: 'a note by its path', link: 'synapse://note/designs/a.md', tab: 'a' },
  { shows: 'a note by its id', link: 'synapse://note/e2e-901', tab: 'linked' },
  { shows: 'a view', link: 'synapse://view/Ready_Without_Task', tab: 'Ready_Without_Task' },
  { shows: 'a report', link: 'synapse://report/Vault_Health', tab: 'Vault_Health' },
  { shows: 'a schema', link: 'synapse://schema/vault-task-note/v1', tab: 'vault-task-note/v1' },
]

test('a link to a section of a note scrolls the note to it, and says when there is none', async ({
  page,
}) => {
  const long = join(world().vault, 'designs', 'long.md')
  const filler = Array.from({ length: 80 }, (_, i) => `Paragraph ${i} of the note.`).join('\n\n')
  writeFileSync(long, `# long\n\n## Near\n\n${filler}\n\n## Far\n\nThe end.\n`)
  try {
    await page.goto('/#open=synapse://note/designs/long.md#Far')
    const far = showingPage(page).getByRole('heading', { level: 2, name: 'Far' })
    await expect(far).toBeInViewport()
    await expect(message(page)).toHaveCount(0)

    await openLink(page, 'synapse://note/designs/long.md#Nowhere')
    await expect(message(page)).toContainText(
      'The note has no heading "Nowhere", or more than one.',
    )
    await expect(page.getByRole('tab', { name: 'long', exact: true })).toHaveAttribute(
      'aria-selected',
      'true',
    )
  } finally {
    rmSync(long, { force: true })
  }
})

for (const { shows, link, tab } of PAGES) {
  test(`a link shows ${shows}, when the app starts with it and when it is open`, async ({
    page,
  }) => {
    const shown = page.getByRole('tab', { name: tab, exact: true })
    await page.goto(`/#open=${link}`)
    await expect(shown).toHaveAttribute('aria-selected', 'true')
    await expect(showingPage(page).getByRole('heading', { level: 1 })).toHaveText(tab)
    expect(await fragment(page)).toBe('')

    // A reload does not open it again.
    await page.reload()
    await expect(page.getByRole('tab', { name: 'Home', exact: true })).toBeVisible()
    await expect(shown).toHaveCount(0)

    await openLink(page, link)
    await expect(shown).toHaveAttribute('aria-selected', 'true')
    expect(await fragment(page)).toBe('')
    await expect(message(page)).toHaveCount(0)
  })
}

test('a link to what is not there, or that the app does not know, says so and opens nothing', async ({
  page,
}) => {
  await page.goto('/')
  await expect(tabs(page)).toHaveCount(1)
  for (const [link, says] of [
    ['synapse://note/designs/none.md', 'There is no note designs/none.md.'],
    ['synapse://execution/exec-none', 'There is no run exec-none.'],
    ['synapse://pipeline/No_Such', 'There is no pipeline No_Such.'],
    ['synapse://later/x', 'The app does not understand this link: it asks for "later"'],
  ] as const) {
    await openLink(page, link)
    await expect(message(page)).toContainText(says)
    await expect(message(page).getByRole('button')).toHaveText(['Close'])
    await expect(tabs(page)).toHaveCount(1)
    await message(page).getByRole('button', { name: 'Close' }).click()
    await expect(message(page)).toHaveCount(0)
  }
})

test('a newer link takes the place of the message, and long text of a link is cut', async ({
  page,
}) => {
  await page.goto(`/#open=synapse://note/${'<b>x</b>'.repeat(100)}`)
  const text = message(page).locator('p')
  await expect(text).toContainText('There is no note <b>x</b>')
  expect([...(await text.innerText())]).toHaveLength(300)

  await openLink(page, 'synapse://execution/exec-none')
  await expect(text).toHaveText('There is no run exec-none.')
  await openLink(page, 'synapse://note/e2e-901')
  await expect(page.getByRole('tab', { name: 'linked' })).toHaveAttribute('aria-selected', 'true')
  await expect(message(page)).toHaveCount(0)
})

test('a link leaves an open dialog as it is until the person asks to see it', async ({ page }) => {
  await page.goto('/#open=synapse://pipeline/Develop_Feature')
  await showingPage(page).getByRole('button', { name: 'Run', exact: true }).click()
  const run = page.getByRole('dialog', { name: /^Run/ })
  const typed = run.getByLabel('What should this pipeline work on?')
  await typed.fill('Typed by hand')

  // A problem is shown over the dialog, which stays.
  await openLink(page, 'synapse://execution/exec-none')
  await expect(message(page)).toContainText('There is no run exec-none.')
  await message(page).getByRole('button', { name: 'Close' }).click()
  await expect(run).toBeVisible()

  await openLink(page, 'synapse://note/e2e-901')
  await expect(message(page)).toContainText(
    'A link wants to open the note linked. A dialog is open, and it stays as it is. Showing the link closes that dialog.',
  )
  await message(page).getByRole('button', { name: 'Keep what is open' }).click()
  await expect(message(page)).toHaveCount(0)
  await expect(typed).toHaveValue('Typed by hand')
  await expect(tabs(page)).toHaveCount(2)

  // Escape keeps it too.
  await openLink(page, 'synapse://note/e2e-901')
  await expect(message(page)).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(message(page)).toHaveCount(0)
  await expect(typed).toHaveValue('Typed by hand')

  await openLink(page, 'synapse://note/e2e-901')
  await message(page).getByRole('button', { name: 'Show it' }).click()
  await expect(page.getByRole('dialog')).toHaveCount(0)
  await expect(page.getByRole('tab', { name: 'linked' })).toHaveAttribute('aria-selected', 'true')
})

// A link that fills in the run dialog.
function runLink(
  pipeline: string,
  values: { input?: unknown; name?: string; folder?: string; terminal?: 'yes' | 'no' },
) {
  const { input, ...rest } = values
  const parameters = Object.entries({ input: JSON.stringify(input), ...rest }).flatMap(
    ([key, value]) => (value === undefined ? [] : [`${key}=${encodeURIComponent(value)}`]),
  )
  return `synapse://run/${pipeline}?${parameters.join('&')}`
}

const runDialog = (page: Page) => page.getByRole('dialog', { name: /^Run/ })
const startRun = (page: Page) => runDialog(page).getByRole('button', { name: 'Start run' })
const problems = (page: Page) =>
  runDialog(page).getByRole('status', { name: 'Problems with the input' })
const filledIn = 'A link filled this in. Check it before you start the run.'

test("a link a terminal's program sends to the host opens over the page without a reload", async ({
  page,
}) => {
  await page.goto('/')
  await openLaunch(page)
  await page.getByLabel('Start in').fill(world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Terminals' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
  // A mark on the page that a reload would take away.
  await page.evaluate('window.notReloaded = true')
  // What synapse-open does in a terminal of the host: it posts the link with the links token.
  const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
  await terminal.click()
  await page.keyboard.type(
    `curl -s -X POST -H "Authorization: Bearer $SYNAPSE_DESKTOP_LINKS_TOKEN" --data 'synapse://run/Structured_Input?name=Sent' "$SYNAPSE_DESKTOP_LINKS"; echo`,
  )
  await page.keyboard.press('Enter')
  await expect(terminal).toContainText('{"shown":true}')
  const dialog = runDialog(page)
  await expect(dialog.getByLabel('Name (optional)')).toHaveValue('Sent')
  await expect(page.getByRole('tab', { name: 'Terminals' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
  expect(await page.evaluate('window.notReloaded')).toBe(true)
  // The page's own token is not in the terminal.
  await dialog.getByRole('button', { name: 'Cancel' }).click()
  await terminal.click()
  await page.keyboard.type('echo "token:[${SYNAPSE_DESKTOP_TOKEN:-none}]"')
  await page.keyboard.press('Enter')
  await expect(terminal).toContainText('token:[none]')
})

test('a link for a run leaves the Terminals page where it is, with the folder the link gives', async ({
  page,
}) => {
  await page.goto('/')
  await openLaunch(page)
  await page.getByLabel('Start in').fill(world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Terminals' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
  const folder = join(world().root, 'elsewhere')
  await openLink(page, runLink('Structured_Input', { name: 'From a link', folder }))
  const dialog = runDialog(page)
  await expect(dialog.getByLabel(/Folder its agents work in/)).toHaveValue(folder)
  await dialog.getByRole('button', { name: 'Cancel' }).click()
  await expect(dialog).toHaveCount(0)
  await expect(page.getByRole('tab', { name: 'Terminals' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
})

test('a link for a run fills in the run dialog over the page that shows and starts nothing', async ({
  page,
}) => {
  const before = executions()
  const input = { task_id: 'synapse-1', attempts: 3 }
  await page.goto(
    `/#open=${runLink('Structured_Input', { input, name: 'Fix login', folder: world().root })}`,
  )
  const dialog = runDialog(page)
  await expect(dialog.getByRole('note')).toHaveText(filledIn)
  // The dialog opens over the page that shows, as the Run button of the pipeline list does.
  await expect(page.getByRole('tab', { name: 'Home' })).toHaveAttribute('aria-selected', 'true')
  await expect(
    page.getByRole('tab', { name: 'Structured_Input', exact: true, includeHidden: true }),
  ).toHaveCount(0)
  // The fields show once the declaration is read, which leaves the input as the link gave it.
  await expect(dialog.getByLabel('Fields of the input')).toContainText('attempts')
  await expect(dialog.getByLabel('Input as JSON')).toContainText('"task_id": "synapse-1"')
  await expect(dialog.getByLabel('Input as JSON')).toContainText('"attempts": 3')
  await expect(dialog.getByLabel('Name (optional)')).toHaveValue('Fix login')
  await expect(dialog.getByLabel(/Folder its agents work in/)).toHaveValue(world().root)
  await expect(dialog.getByRole('radio', { name: 'In a terminal' })).toBeChecked()
  await expect(startRun(page)).toBeEnabled()
  await expect(problems(page)).toHaveText('')
  expect(executions()).toEqual(before)
})

test('a link chooses a run without a terminal, and the person can choose again', async ({
  page,
}) => {
  await page.goto(`/#open=${runLink('Held_Run', { terminal: 'no' })}`)
  const dialog = runDialog(page)
  await expect(dialog.getByRole('note')).toHaveText(filledIn)
  const without = dialog.getByRole('radio', { name: /^Without a terminal/ })
  await expect(startRun(page)).toBeEnabled()
  await expect(without).toBeChecked()
  await dialog.getByRole('radio', { name: 'In a terminal' }).check()
  await expect(without).not.toBeChecked()
  await dialog.getByRole('button', { name: 'Cancel' }).click()

  // The next opening, from the Run button of the pipeline list, starts with a terminal again.
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: 'Run Held_Run' }).click()
  await expect(dialog.getByRole('radio', { name: 'In a terminal' })).toBeChecked()
})

test('a link for a run gives a sentence on the Text tab, and one without values says nothing', async ({
  page,
}) => {
  await page.goto(`/#open=${runLink('Text_Input', { input: 'fix issue 7' })}`)
  const dialog = runDialog(page)
  await expect(dialog.getByRole('tab', { name: 'Text' })).toHaveAttribute('aria-selected', 'true')
  await expect(dialog.getByLabel('What should this pipeline work on?')).toHaveValue('fix issue 7')
  await expect(startRun(page)).toBeEnabled()
  await dialog.getByRole('button', { name: 'Cancel' }).click()

  await openLink(page, 'synapse://run/Text_Input')
  await expect(dialog.getByLabel('What should this pipeline work on?')).toHaveValue('')
  await expect(dialog.getByRole('note')).toHaveCount(0)
})

test('an input of a link is checked as if it had been typed', async ({ page }) => {
  await page.goto(`/#open=${runLink('Structured_Input', { input: { task_id: 'synapse-1' } })}`)
  await expect(problems(page)).toContainText('input.attempts: required field is missing')
  await expect(startRun(page)).toBeDisabled()
  await runDialog(page).getByRole('button', { name: 'Cancel' }).click()

  // A sentence for a pipeline that takes none is shown, and refused.
  await openLink(page, runLink('Structured_Input', { input: 'fix issue 7' }))
  await expect(runDialog(page).getByLabel('Input as JSON')).toHaveText('"fix issue 7"')
  await expect(problems(page)).not.toHaveText('')
  await expect(startRun(page)).toBeDisabled()
})

test('a link for a run that sets something else is refused', async ({ page }) => {
  await page.goto('/#open=synapse://run/Structured_Input?harness=claude')
  await expect(message(page)).toContainText('it gives "harness", which a link to a run cannot set.')
  await expect(runDialog(page)).toHaveCount(0)
  await expect(tabs(page)).toHaveCount(1)
})

test('a second link for a run leaves the open run dialog as it is until the person asks', async ({
  page,
}) => {
  const link = (task: string) =>
    runLink('Structured_Input', { input: { task_id: task, attempts: 1 } })
  await page.goto(`/#open=${link('synapse-1')}`)
  const input = runDialog(page).getByLabel('Input as JSON')
  await expect(runDialog(page).getByLabel('Fields of the input')).toBeVisible()
  const edited = '{"task_id": "by-hand", "attempts": 2}'
  await setEditorText(page, edited, runDialog(page).locator('.cm-content'))

  await openLink(page, link('synapse-2'))
  await expect(message(page)).toContainText(
    'A link wants to open the run dialog of Structured_Input.',
  )
  await message(page).getByRole('button', { name: 'Keep what is open' }).click()
  await expect(message(page)).toHaveCount(0)
  await expect(input).toHaveText(edited)

  await openLink(page, link('synapse-2'))
  await message(page).getByRole('button', { name: 'Show it' }).click()
  await expect(message(page)).toHaveCount(0)
  await expect(input).toContainText('"task_id": "synapse-2"')
})

test('a run that a link filled in starts in a terminal when the person starts it', async ({
  page,
}) => {
  const earlier = executions()
  try {
    await page.goto(`/#open=${runLink('Held_Run', { name: 'From a link', folder: world().root })}`)
    await startRun(page).click()
    await expect(showingPage(page).locator('h1.page-title')).toHaveText('From a link', {
      timeout: 30_000,
    })
    await expect(page.getByRole('region', { name: 'Terminal', exact: true })).toBeVisible()

    page.once('dialog', (d) => void d.accept())
    await page.getByRole('button', { name: 'Stop run' }).click()
    await expect(page.getByRole('region', { name: 'Terminal', exact: true })).toHaveCount(0)
  } finally {
    // A stopped run needs attention on the home page, which other tests expect to be empty.
    for (const id of executions().filter((id) => !earlier.includes(id))) {
      rmSync(join(world().work, 'pipelines', id), { recursive: true, force: true })
    }
  }
})
