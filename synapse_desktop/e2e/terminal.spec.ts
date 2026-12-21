import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { basename, join } from 'node:path'
import { expect, test, type Page } from './fixtures.ts'
import { launchCard, openLaunch, openSection, world } from './helpers.ts'

const injected = () => join(world().data, 'synapse-desktop', 'injected')

// The terminal of the tab that is showing.
const screen = (page: Page) => page.locator('.terminal-view:not([hidden]) .terminal-host')

async function openTerminals(page: Page, folder = '') {
  await page.goto('/')
  await openLaunch(page)
  await page.getByLabel('Start in').fill(folder)
}

// A harness started in a folder it has not worked in, typed into its card.
async function startHarness(page: Page, name: 'Claude Code', folder: string) {
  await page.goto('/')
  await openLaunch(page)
  const card = launchCard(page, name)
  await card.getByLabel('Another folder').fill(folder)
  await card.getByRole('button', { name: 'Start' }).click()
}

const sidebar = (page: Page) => page.getByRole('complementary', { name: 'Changes' })

// The Activity tab of the Changes sidebar, where a session's followed conversation is shown.
async function showConversation(page: Page) {
  const toggle = page.getByRole('button', { name: /^Show or hide the changes/ })
  if ((await toggle.getAttribute('aria-pressed')) !== 'true') await toggle.click()
  await sidebar(page).getByRole('tab', { name: 'Activity' }).click()
  return sidebar(page)
}

async function type(page: Page, text: string) {
  await screen(page).click()
  await page.keyboard.type(text)
  await page.keyboard.press('Enter')
}

test('a new shell starts in the home folder and runs what is typed', async ({ page }) => {
  await openTerminals(page)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()

  // The sum is done by the shell: its result is not in the line that was typed.
  await type(page, 'echo sum-$((40+2)) home=$HOME')
  await expect(screen(page)).toContainText(`sum-42 home=${world().home}`)
  await type(page, 'pwd')
  await expect(screen(page)).toContainText(world().home)
})

test('a terminal is searched from the newest match back, and the search closes to the terminal', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  // The word is put together by the shell, so the typed line is no match of it.
  await type(page, String.raw`clear; w=need; printf '%sle one\n%sle two\n' "$w" "$w"`)
  await expect(screen(page)).toContainText('needle two')

  const mac = await page.evaluate(() => navigator.platform.startsWith('Mac'))
  await page.keyboard.press(mac ? 'Meta+f' : 'Control+Shift+F')
  const search = page.getByRole('search', { name: 'Search the terminal' })
  const box = search.getByLabel('Search for')
  await expect(box).toBeFocused()
  const said = search.getByRole('status')

  await box.pressSequentially('needle')
  await expect(said).toHaveText('2 of 2')
  await box.press('Enter')
  await expect(said).toHaveText('1 of 2')
  await box.press('Shift+Enter')
  await expect(said).toHaveText('2 of 2')
  await search.getByRole('button', { name: 'Previous match' }).click()
  await expect(said).toHaveText('1 of 2')
  await search.getByRole('button', { name: 'Next match' }).click()
  await expect(said).toHaveText('2 of 2')

  await box.fill('nothing like it')
  await expect(said).toHaveText('No matches')

  await box.press('Escape')
  await expect(search).toHaveCount(0)
  await page.keyboard.type('echo back-$((1+1))')
  await page.keyboard.press('Enter')
  await expect(screen(page)).toContainText('back-2')
})

test('an emoji takes two cells of a terminal', async ({ page }) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  // The rocket, then a letter written into the second cell of the line, which erases a character
  // two cells wide and leaves one cell wide beside the letter.
  await type(page, String.raw`clear; printf '\360\237\232\200\033[2GZ|\n'`)
  await expect(
    screen(page)
      .locator('.xterm-rows > div')
      .filter({ hasText: /^\sZ\|/ }),
  ).toHaveCount(1)
})

test('a link in a terminal opens one new page on a click with Cmd or Ctrl only', async ({
  page,
}) => {
  await page
    .context()
    .route('https://example.com/**', (route) =>
      route.fulfill({ contentType: 'text/html', body: '<title>Answered</title>' }),
    )
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  // A plain address, and two links that hide their address behind other text (OSC 8).
  await type(
    page,
    String.raw`clear; printf 'https://example.com/plain\n\033]8;;https://example.com/hidden\007hidden docs\033]8;;\007\n\033]8;;file:///etc/hosts\007hidden file\033]8;;\007\n'`,
  )
  // A printed line, not the typed one that holds the same words. The terminal can draw a space as
  // a no-break space.
  const line = (text: string) =>
    screen(page)
      .locator('.xterm-rows > div')
      .filter({ hasText: new RegExp(`^${text.replaceAll(' ', '\\s')}\\s*$`) })
  // The terminal finds a link under the pointer, so the pointer is moved there first. The
  // terminal's screen lies over its rows and takes the pointer, so the mouse is moved to the place.
  const pointAt = async (text: string) => {
    await expect(line(text)).toBeVisible()
    const box = await line(text).boundingBox()
    if (box === null) throw new Error(`the line ${text} has no place on the page`)
    await page.mouse.move(box.x + 20, box.y + box.height / 2)
  }
  const isLink = screen(page).locator('.xterm-cursor-pointer')
  const clickHeld = async (modifier: 'Meta' | 'Control') => {
    await page.keyboard.down(modifier)
    await page.mouse.down()
    await page.mouse.up()
    await page.keyboard.up(modifier)
  }
  const mac = await page.evaluate(() => navigator.platform.startsWith('Mac'))
  const modifier = mac ? 'Meta' : 'Control'
  const before = page.url()

  for (const [text, address] of [
    ['https://example\\.com/plain', 'https://example.com/plain'],
    ['hidden docs', 'https://example.com/hidden'],
  ] as const) {
    await pointAt(text)
    await expect(isLink).toHaveCount(1)
    // A page that the plain click opened would be there along with the one opened next.
    await page.mouse.down()
    await page.mouse.up()
    const opened = page.waitForEvent('popup')
    await clickHeld(modifier)
    const popup = await opened
    await expect(popup).toHaveURL(address)
    await expect(popup).toHaveTitle('Answered')
    expect(page.context().pages()).toEqual([page, popup])
    expect(page.url()).toBe(before)
    await popup.close()
  }

  await pointAt('hidden file')
  await expect(isLink).toHaveCount(0)
  await clickHeld(modifier)
  // A page that this click opened would be there along with the one opened next.
  await pointAt('hidden docs')
  await expect(isLink).toHaveCount(1)
  const opened = page.waitForEvent('popup')
  await clickHeld(modifier)
  const popup = await opened
  await expect(popup).toHaveURL('https://example.com/hidden')
  expect(page.context().pages()).toEqual([page, popup])
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
  await popup.close()
})

test('an app link in a terminal opens in the app on a click with Cmd or Ctrl', async ({ page }) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  // A printed app link. An OSC 8 link with an app address is not one: the terminal takes OSC 8
  // links of web addresses only, so that a `file://` one is not taken for a link either.
  await type(page, String.raw`clear; printf 'see synapse://pipeline/Develop_Feature.\n'`)
  const line = (text: string) =>
    screen(page)
      .locator('.xterm-rows > div')
      .filter({ hasText: new RegExp(`^${text.replaceAll(' ', '\\s')}\\s*$`) })
  const mac = await page.evaluate(() => navigator.platform.startsWith('Mac'))
  const modifier = mac ? 'Meta' : 'Control'
  const clickOn = async (text: string, x: number) => {
    await expect(line(text)).toBeVisible()
    const box = await line(text).boundingBox()
    if (box === null) throw new Error(`the line ${text} has no place on the page`)
    await page.mouse.move(box.x + x, box.y + box.height / 2)
    await expect(screen(page).locator('.xterm-cursor-pointer')).toHaveCount(1)
    await page.keyboard.down(modifier)
    await page.mouse.down()
    await page.mouse.up()
    await page.keyboard.up(modifier)
  }

  // Past "see ", on the link; the full stop after it is not part of it.
  await clickOn('see synapse://pipeline/Develop_Feature\\.', 60)
  await expect(page.getByRole('tab', { name: 'Develop_Feature' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
  // No page of the browser was opened for it.
  expect(page.context().pages()).toEqual([page])
})

test('claude typed in the shell starts with Synapse loaded for that run only', async ({ page }) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.locator('.terminal-note')).toHaveCount(0)

  // The wrapper is the claude of this shell; nothing runs until it is.
  const wrapper = join(injected(), 'shims', 'claude')
  await type(page, 'echo which=$(command -v claude)')
  await expect(screen(page)).toContainText(`which=${wrapper}`)

  await type(page, 'claude one two')
  await expect(screen(page)).toContainText('STUB claude args: --add-dir')
  await expect(screen(page)).toContainText('one two')
  await expect(screen(page)).toContainText(join(injected(), 'claude', 'overlay'))
  // Nothing was installed in the home: no skills and no commands of Synapse.
  expect(existsSync(join(world().home, '.claude', 'skills'))).toBe(false)
  expect(existsSync(join(world().home, '.claude', 'commands'))).toBe(false)
  expect(
    existsSync(
      join(injected(), 'claude', 'overlay', '.claude', 'skills', 'synapse-vault', 'SKILL.md'),
    ),
  ).toBe(true)
})

test('codex and opencode typed in the shell get their homes of their own', async ({ page }) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await type(page, 'codex')
  await expect(screen(page)).toContainText(`CODEX_HOME=${join(injected(), 'codex')}`)
  await type(page, 'quit')
  await type(page, 'opencode')
  await expect(screen(page)).toContainText(`OPENCODE_CONFIG_DIR=${join(injected(), 'opencode')}`)
})

test('a harness that has Synapse installed gets nothing loaded, and is still followed', async ({
  page,
}) => {
  mkdirSync(join(world().home, '.claude'), { recursive: true })
  writeFileSync(
    join(world().home, '.claude', 'settings.json'),
    '{"hooks":{"SessionStart":[{"hooks":[{"command":"/x/synapse-hook start"}]}]}}',
  )
  try {
    await openTerminals(page, world().root)
    await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
    await expect(page.locator('.terminal-note')).toHaveCount(0)
    await type(page, 'claude hello')
    await expect(screen(page)).toContainText('STUB claude args: --session-id')
    await expect(screen(page)).not.toContainText('--add-dir')
    await expect(await showConversation(page)).toContainText('Fix the bug in a.txt')
  } finally {
    rmSync(join(world().home, '.claude'), { recursive: true, force: true })
  }
})

test('the conversation of a claude started in the shell shows in the Activity tab, in full', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  const activity = await showConversation(page)
  await expect(activity).toContainText('No harness conversation is followed in this session.')
  await type(page, 'claude fix it')

  const rows = activity.locator('.activity-row')
  await expect(rows).toHaveCount(3)
  await expect(rows.nth(0)).toContainText('you')
  await expect(rows.nth(0)).toContainText('Fix the bug in a.txt')
  await expect(rows.nth(1)).toContainText('I will look at the folder.')
  await expect(rows.nth(2).locator('.activity-target')).toHaveText('ls -la')
  // The output of a tool call is there to open, or all at once.
  await expect(activity.getByText('total 8 a.txt')).toBeHidden()
  await activity.getByRole('button', { name: 'Expand all' }).click()
  await expect(activity.getByText('total 8 a.txt')).toBeVisible()
  await activity.getByRole('button', { name: 'Collapse all' }).click()
  await expect(activity.getByText('total 8 a.txt')).toBeHidden()
  // It is not under the terminal any more.
  await expect(page.getByLabel('Conversation')).toHaveCount(0)
})

test('the Activity tab shows the kinds of action chosen, and keeps them for the session', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await type(page, 'claude fix it')
  const activity = await showConversation(page)
  const rows = activity.locator('.activity-row')
  await expect(rows).toHaveCount(3)
  const kinds = activity.getByRole('group', { name: 'Kinds of action shown' })
  await expect(kinds.getByRole('button')).toHaveText(['Prompts 1', 'Messages 1', 'Commands 1'])
  // Above the list, not in it: a long conversation scrolls, and the chips stay in view.
  await expect(
    activity.getByLabel('Activity').getByRole('group', { name: 'Kinds of action shown' }),
  ).toHaveCount(0)

  await kinds.getByRole('button', { name: 'Commands 1' }).click()
  await expect(rows).toHaveCount(1)
  await expect(rows.nth(0).locator('.activity-target')).toHaveText('ls -la')
  await kinds.getByRole('button', { name: 'Prompts 1' }).click()
  await expect(rows).toHaveCount(2)

  // Kept while another tab is shown.
  await activity.getByRole('tab', { name: 'Changes' }).click()
  await activity.getByRole('tab', { name: 'Activity' }).click()
  await expect(rows).toHaveCount(2)
  await expect(kinds.getByRole('button', { name: 'Commands 1' })).toHaveAttribute(
    'aria-pressed',
    'true',
  )

  // None chosen is all of them.
  await kinds.getByRole('button', { name: 'Commands 1' }).click()
  await kinds.getByRole('button', { name: 'Prompts 1' }).click()
  await expect(rows).toHaveCount(3)
})

test('the Activity tab is searched from the newest match back, opening a folded action', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await type(page, 'claude fix it')
  const activity = await showConversation(page)
  const rows = activity.locator('.activity-row')
  await expect(rows).toHaveCount(3)
  const mac = await page.evaluate(() => navigator.platform.startsWith('Mac'))
  const chord = mac ? 'Meta+f' : 'Control+f'
  const search = page.getByRole('search', { name: 'Search the activity' })
  const box = search.getByLabel('Search for')
  const said = search.getByRole('status')

  // In the terminal the keys do not search the activity.
  await screen(page).click()
  await page.keyboard.press(mac ? 'Meta+f' : 'Control+Shift+F')
  await expect(page.getByRole('search', { name: 'Search the terminal' })).toBeVisible()
  await expect(search).toHaveCount(0)
  await page.keyboard.press('Escape')

  await activity.getByRole('tab', { name: 'Activity' }).click()
  await page.keyboard.press(chord)
  await expect(box).toBeFocused()
  await expect(page.getByRole('search', { name: 'Search the terminal' })).toHaveCount(0)

  // In the prompt, in the command and in its output, which is folded.
  await box.fill('A')
  await expect(said).toHaveText(/^(\d+) of \1$/)
  await box.fill('total 8')
  await expect(said).toHaveText('1 of 1')
  await expect(activity.getByText('total 8')).toBeVisible()
  await expect(activity.locator('mark[data-search-active]')).toHaveText('total 8')

  await box.fill('a.txt')
  await expect(said).toHaveText('2 of 2')
  await box.press('Enter')
  await expect(said).toHaveText('1 of 2')
  await expect(rows.nth(0).locator('mark[data-search-active]')).toHaveText('a.txt')
  await box.press('Enter')
  await expect(said).toHaveText('2 of 2')
  await search.getByRole('button', { name: 'Previous match' }).click()
  await expect(said).toHaveText('1 of 2')
  await box.press('Shift+Enter')
  await expect(said).toHaveText('2 of 2')

  // Only what shows is searched.
  await activity.getByRole('button', { name: 'Prompts 1' }).click()
  await expect(said).toHaveText('1 of 1')
  await box.fill('nothing like it')
  await expect(said).toHaveText('No matches')

  await box.press('Escape')
  await expect(search).toHaveCount(0)
  await expect(activity.locator('mark')).toHaveCount(0)
})

test('a claude started in a tab of its own has its conversation followed', async ({ page }) => {
  await startHarness(page, 'Claude Code', world().root)
  const conversation = await showConversation(page)
  await expect(conversation).toContainText('Fix the bug in a.txt')
  await expect(conversation.locator('.activity-row')).toHaveCount(3)
})

test('a codex started in the shell has its conversation followed', async ({ page }) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await type(page, 'codex')
  const conversation = await showConversation(page)
  await expect(conversation).toContainText('Add a test')
  await expect(conversation).toContainText('echo hello-codex')
  await expect(conversation).toContainText('Added it.')
  await expect(conversation.locator('.activity-row')).toHaveCount(3)
})

test('a run that resumes a session by its id follows that session, and its arguments are untouched', async ({
  page,
}) => {
  const id = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0'
  const project = join(world().home, '.claude', 'projects', '-elsewhere')
  mkdirSync(project, { recursive: true })
  writeFileSync(
    join(project, `${id}.jsonl`),
    '{"type":"user","message":{"role":"user","content":"Earlier work"}}\n',
  )
  try {
    await openTerminals(page, world().root)
    await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
    await type(page, `claude --resume ${id}`)
    await expect(screen(page)).toContainText(`--resume ${id}`)
    await expect(screen(page)).not.toContainText('--session-id')
    const conversation = await showConversation(page)
    await expect(conversation).toContainText('Earlier work')
    await expect(conversation).toContainText('Carry on')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
})

test('a harness can be started directly in a tab of its own', async ({ page }) => {
  await startHarness(page, 'Claude Code', world().root)
  await expect(page.getByRole('tab', { name: 'Claude Code 1' })).toBeVisible()
  await expect(page.locator('.terminal-note')).toHaveCount(0)
  await expect(screen(page)).toContainText('STUB claude args: --add-dir')
  await expect(screen(page)).toContainText(`cwd: ${world().root}`)

  await type(page, 'hello')
  await expect(screen(page)).toContainText('typed: hello')
  await type(page, 'quit')
  await expect(screen(page)).toContainText('the program ended with code 7')
  await expect(page.getByText('The session ended.')).toBeVisible()
  await page.getByRole('button', { name: 'Close the tab' }).click()
  await expect(page.getByRole('tab', { name: 'Claude Code 1' })).toHaveCount(0)
})

test('an ended claude resumes its conversation in the same tab', async ({ page }) => {
  await startHarness(page, 'Claude Code', world().root)
  await expect(await showConversation(page)).toContainText('Fix the bug in a.txt')
  const started = (await screen(page).innerText()).match(/--session-id (\S+)/)?.[1]
  expect(started).toBeDefined()

  await type(page, 'quit')
  await expect(page.getByText('The session ended.')).toBeVisible()
  await page.getByRole('button', { name: 'Resume', exact: true }).click()

  await expect(screen(page)).toContainText(`--resume ${started}`)
  await expect(page.getByText('The session ended.')).toHaveCount(0)
  await expect(page.getByRole('tab', { name: 'Claude Code 1' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
  await expect(page.getByRole('tab', { name: /^Claude Code/ })).toHaveCount(1)
  await type(page, 'hello')
  await expect(screen(page)).toContainText('typed: hello')
})

test('a shell that ended offers no resume', async ({ page }) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await type(page, 'exit')
  await expect(page.getByText('The session ended.')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Resume', exact: true })).toHaveCount(0)
})

test('shells have tabs: each goes on while the others show, and closing one leaves the rest', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await type(page, 'MARK=first; echo tab-$MARK')
  await expect(screen(page)).toContainText('tab-first')

  await page.getByRole('button', { name: 'New shell', exact: true }).first().click()
  await expect(page.getByRole('tab', { name: 'Shell 2' })).toBeVisible()
  // A shell of its own: the variable of the first one is not in it.
  await type(page, 'echo second-${MARK:-none}')
  await expect(screen(page)).toContainText('second-none')

  await page.getByRole('tab', { name: 'Shell 1' }).click()
  await type(page, 'echo again-$MARK')
  await expect(screen(page)).toContainText('again-first')

  await page.getByRole('button', { name: 'Close Shell 1' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toHaveCount(0)
  await expect(page.getByRole('tab', { name: 'Shell 2' })).toHaveAttribute('aria-selected', 'true')
})

test('shell tabs are put in another order by dragging, or with Alt and the arrow keys', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await page.getByRole('button', { name: 'New shell', exact: true }).first().click()
  await page.getByRole('button', { name: 'New shell', exact: true }).first().click()
  const names = () =>
    page
      .getByRole('tablist', { name: 'Terminal tabs' })
      .getByRole('tab')
      .allInnerTexts()
      .then((texts) => texts.map((t) => t.trim()))
  await expect.poll(names).toEqual(['Shell 1', 'Shell 2', 'Shell 3'])

  await page
    .getByRole('tab', { name: 'Shell 3' })
    .dragTo(page.getByRole('tab', { name: 'Shell 1' }), { targetPosition: { x: 2, y: 10 } })
  await expect.poll(names).toEqual(['Shell 3', 'Shell 1', 'Shell 2'])
  // The tab that was selected is still the one showing.
  await expect(page.getByRole('tab', { name: 'Shell 3' })).toHaveAttribute('aria-selected', 'true')

  await page.getByRole('tab', { name: 'Shell 3' }).focus()
  await page.keyboard.press('Alt+ArrowRight')
  await expect.poll(names).toEqual(['Shell 1', 'Shell 3', 'Shell 2'])
})

test('sessions go on while another page of the app shows', async ({ page }) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await type(page, 'MARK=kept')

  await openSection(page, 'Settings')
  await page.locator('.settings-item').filter({ hasText: 'General' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'General' })).toBeVisible()
  await expect(page.locator('.terminal-host')).toBeHidden()

  await page.getByRole('tab', { name: 'Terminals' }).click()
  await type(page, 'echo back-$MARK')
  await expect(screen(page)).toContainText('back-kept')
})

test('a folder that is not one is said in the tab', async ({ page }) => {
  await openTerminals(page, join(world().root, 'nowhere'))
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(screen(page)).toContainText('is not a folder')
  await expect(page.getByText('The session ended.')).toBeVisible()
})

test('the bar under a terminal shows its repository, and follows a cd the shell reports', async ({
  page,
}) => {
  test.skip(process.platform === 'win32')
  const repository = mkdtempSync(join(tmpdir(), 'sd-bar-repo-'))
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: repository,
    })
  git('init', '-q', '-b', 'main')
  writeFileSync(join(repository, 'a.txt'), 'one\n')
  git('add', '-A')
  git('commit', '-q', '-m', 'first')
  writeFileSync(join(repository, 'a.txt'), 'one\ntwo\n')
  const outside = mkdtempSync(join(tmpdir(), 'sd-bar-out-'))

  await openTerminals(page, repository)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  const bar = page.locator('.terminal-view:not([hidden]) .terminal-bar')
  await expect(bar.locator('.terminal-bar-name')).toHaveText(basename(repository))
  await expect(bar).toContainText('⎇ main')
  await expect(bar).toContainText('+1 −0')

  // The shell of the tests is sh, which reports no folder of its own: the line prints the OSC 7
  // that the app's zshrc prints at each prompt.
  await type(page, `cd '${outside}' && printf '\\033]7;file://host%s\\033\\\\' "$PWD"`)
  await expect(bar.locator('.terminal-bar-name')).toHaveText(basename(outside))
  await expect(bar).not.toContainText('⎇')
})

test('the bar under a terminal names the model a claude was started with before it answers', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  // The stub's conversation names no model, as a new one does before its first answer.
  await type(page, 'claude --model claude-opus-5-5 --effort high fix it')
  const bar = page.locator('.terminal-view:not([hidden]) .terminal-bar')
  await expect(bar.locator('.terminal-bar-harness')).toContainText('Opus 5.5')
  await expect(bar.locator('.terminal-bar-harness')).toContainText('high')
  await expect(bar).not.toContainText('claude-opus-5-5')
})

test('a reload attaches to the same session and shows its screen, and closing the tab ends it', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await type(page, 'MARK=held; echo before-$MARK')
  await expect(screen(page)).toContainText('before-held')

  await page.reload()
  // The page has none of its state: the host still has the session, and the page attaches to it.
  await page.getByRole('tab', { name: 'Terminals' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
  // What was on the screen comes back, and so does the shell that drew it, with its variable.
  await expect(screen(page)).toContainText('before-held')
  await type(page, 'echo after-$MARK')
  await expect(screen(page)).toContainText('after-held')

  // Closing the tab ends the session: after another reload there is none to attach to.
  await page.getByRole('button', { name: 'Close Shell 1' }).click()
  await page.reload()
  await page.waitForTimeout(500)
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toHaveCount(0)
})

test('a terminal tab is named by double-clicking it, and keeps the name after a reload', async ({
  page,
}) => {
  await openTerminals(page, world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()

  // Escape keeps the name it had.
  await page.getByRole('tab', { name: 'Shell 1' }).dblclick()
  await page.getByLabel('New name for Shell 1').fill('ignored')
  await page.keyboard.press('Escape')
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()

  await page.getByRole('tab', { name: 'Shell 1' }).dblclick()
  await page.getByLabel('New name for Shell 1').fill('build')
  await page.keyboard.press('Enter')
  await expect(page.getByRole('tab', { name: 'build' })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Close build' })).toBeVisible()

  await page.reload()
  await page.getByRole('tab', { name: 'Terminals' }).click()
  await expect(page.getByRole('tab', { name: 'build' })).toBeVisible()

  // A blank name gives it back its title.
  await page.getByRole('tab', { name: 'build' }).dblclick()
  await page.getByLabel('New name for build').fill('')
  await page.keyboard.press('Enter')
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
  await page.getByRole('button', { name: 'Close Shell 1' }).click()
})

test.describe('in a wide window', () => {
  test.use({ viewport: { width: 1900, height: 900 } })

  test('the terminal takes the width of the page', async ({ page }) => {
    await openTerminals(page)
    await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
    await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
    const width = (selector: string) =>
      page.locator(selector).evaluate((element) => element.getBoundingClientRect().width)
    const content = await page
      .locator('.terminals-page')
      .evaluate((element) => element.getBoundingClientRect().width)
    // Wider than 62.5rem, which is 1125px at the default text size.
    expect(content).toBeGreaterThan(1125)
    expect(await width('.terminal-view:not([hidden])')).toBe(content)
  })
})

test('the terminal shows every row and column it has: none is cut off by its box', async ({
  page,
}) => {
  await openTerminals(page)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
  await expect(screen(page).locator('.xterm-screen')).toBeVisible()

  // The rows and columns are counted from the box, and what they take must fit inside it. The
  // terminal is fitted to its box once the box has a size, after it first draws its default 24
  // rows: what is measured is where it settles.
  const edges = () =>
    screen(page).evaluate((host) => {
      const box = host.getBoundingClientRect()
      const text = host.querySelector('.xterm-screen')!.getBoundingClientRect()
      return Math.min(box.bottom - text.bottom, box.right - text.right)
    })
  await expect.poll(edges).toBeGreaterThanOrEqual(0)
})

test('the terminal draws no scrollbar of the browser at its edge, only its own', async ({
  page,
}) => {
  await openTerminals(page)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(screen(page).locator('.xterm-screen')).toBeVisible()
  // xterm.css makes its viewport scroll, which xterm 6 does not use, and a webview with classic
  // scrollbars draws an empty track down the right edge. Headless Chromium hides scrollbars, so
  // the style is what is looked at.
  const viewport = screen(page).locator('.xterm-viewport')
  await expect(viewport).toHaveCSS('overflow-y', 'hidden')
  // Scrolling still works, through xterm's own scrollbar.
  await expect(screen(page).locator('.xterm-scrollable-element')).toHaveCount(1)
})

test('an interactive run has no tab on the Terminals page, and brings no Terminals page', async ({
  page,
}) => {
  await page.goto('/')
  await openSection(page, 'Definitions')
  await page
    .getByLabel('Side panel')
    .getByRole('button', { name: 'Fixture_Run', exact: true })
    .click()
  await page.getByRole('button', { name: 'Run', exact: true }).click()
  const dialog = page.getByRole('dialog')
  // The dialog starts an interactive run, without the box touched.
  await dialog.getByLabel(/Folder its agents work in/).fill(world().root)
  await dialog.getByRole('button', { name: 'Start run' }).click()
  // The run is shown on its own page; no page of terminals opens for it, and it has no tab there.
  await expect(page.getByRole('tab', { name: 'Terminals' })).toHaveCount(0)
  await expect(page.getByRole('tablist', { name: 'Terminal tabs' })).toHaveCount(0)
  // Opening the Terminals page lists a new shell only.
  await openLaunch(page)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  // The run counted as one opened, so the shell is not "Shell 1".
  await expect(page.getByRole('tab', { name: /^Shell \d/ })).toBeVisible()
  await expect(page.getByRole('tablist', { name: 'Terminal tabs' }).getByRole('tab')).toHaveCount(1)
})
