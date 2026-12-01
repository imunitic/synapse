import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { basename, join } from 'node:path'
import { expect, test, type Page } from './fixtures.ts'
import { launchCard, openCard, openLaunch, openSection, sidePanel, world } from './helpers.ts'

// A repository with one commit, which a terminal is started in.
function repository(): string {
  const dir = mkdtempSync(join(tmpdir(), 'sd-changes-'))
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  git('init', '-q')
  writeFileSync(join(dir, 'a.txt'), 'one\ntwo\nthree\n')
  git('add', '-A')
  git('commit', '-q', '-m', 'first')
  return dir
}

async function startShellIn(page: Page, folder: string) {
  await page.goto('/')
  await openLaunch(page)
  await page.getByLabel('Start in').fill(folder)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
  // The shell has run a command, so the session is up and its folder is known.
  const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
  await terminal.click()
  await page.keyboard.type('echo up-$((40+2))')
  await page.keyboard.press('Enter')
  await expect(terminal).toContainText('up-42')
}

const toggle = (page: Page) => page.getByRole('button', { name: /^Show or hide the changes/ })
const sidebar = (page: Page) => page.getByRole('complementary', { name: 'Changes' })

// Takes the saved changes of the fixture run away, which leaves it as one that goes on or was
// killed; the way to put them back is what this returns.
function takeSavedChanges(): () => void {
  const patch = join(world().work, 'pipelines', 'exec-fixture1', 'patches', 'run.patch')
  renameSync(patch, `${patch}.away`)
  return () => renameSync(`${patch}.away`, patch)
}

// Opens the page of the fixture run and its sidebar; without `load`, from the page as it is.
async function openFixtureChanges(page: Page, load = true) {
  if (load) await page.goto('/')
  await openSection(page, 'Executions')
  await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
  await expect(page.getByRole('heading', { level: 1, name: 'exec-fixture1' })).toBeVisible()
  await toggle(page).click()
}

test('the Changes sidebar is shut until it is opened, and shows what changed in the session folder', async ({
  page,
}) => {
  const dir = repository()
  try {
    await startShellIn(page, dir)
    await expect(sidebar(page)).toHaveCount(0)
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'false')

    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')
    mkdirSync(join(dir, 'src'))
    writeFileSync(join(dir, 'src', 'new.txt'), 'hello\nworld\n')

    await toggle(page).click()
    await expect(sidebar(page)).toBeVisible()
    await expect(sidebar(page)).toContainText('2 files changed')

    // The first file that is not new is shown at once.
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    await expect(files.getByRole('button', { name: /a\.txt/ })).toBeVisible()
    const diff = sidebar(page).getByRole('region', { name: 'Changes in a.txt' })
    await expect(diff).toContainText('TWO')
    await expect(diff.locator('.diff-row[data-kind="remove"]')).toContainText('two')
    await expect(diff.locator('.diff-row[data-kind="add"]')).toContainText('TWO')

    // A new file is a row under its folder, and its content is read when the row is opened.
    await expect(files).toContainText('src/')
    await expect(sidebar(page)).not.toContainText('hello')
    await files.getByRole('button', { name: /new\.txt/ }).click()
    const added = sidebar(page).getByRole('region', { name: 'Changes in src/new.txt' })
    await expect(added.locator('.diff-row[data-kind="add"]')).toHaveCount(2)
    await expect(added).toContainText('hello')

    // The count is on the icon, and the terminal still has every row and column it counts.
    await expect(toggle(page)).toContainText('2')
    // Measured where the terminal settles once it is fitted to its narrower box.
    const edges = () =>
      page.locator('.terminal-view:not([hidden]) .terminal-host').evaluate((host) => {
        const box = host.getBoundingClientRect()
        const text = host.querySelector('.xterm-screen')!.getBoundingClientRect()
        return Math.min(box.bottom - text.bottom, box.right - text.right)
      })
    await expect.poll(edges).toBeGreaterThanOrEqual(0)

    await toggle(page).click()
    await expect(sidebar(page)).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test.describe('with room to widen the sidebar', () => {
  test.use({ viewport: { width: 1600, height: 900 } })

  test("the Changes sidebar's handle widens and narrows it with the arrow keys, and a double click puts it back", async ({
    page,
  }) => {
    const dir = repository()
    try {
      await startShellIn(page, dir)
      await toggle(page).click()
      const handle = sidebar(page).getByRole('separator', { name: 'Resize the Changes sidebar' })
      const width = async () => Math.round((await sidebar(page).boundingBox())!.width)
      await expect.poll(width).toBe(460)
      await expect(handle).toHaveAttribute('aria-valuenow', '460')

      // The sidebar is on the right of the window, so ArrowLeft widens it.
      await handle.focus()
      await page.keyboard.press('ArrowLeft')
      await expect.poll(width).toBe(476)
      await page.keyboard.press('Shift+ArrowLeft')
      await expect.poll(width).toBe(540)
      await page.keyboard.press('ArrowRight')
      await expect.poll(width).toBe(524)
      await expect(handle).toHaveAttribute('aria-valuenow', '524')

      await handle.dblclick()
      await expect.poll(width).toBe(460)
      await expect(handle).toHaveAttribute('aria-valuenow', '460')

      // The width is kept: after a reload the sidebar opens as wide as it was.
      await handle.focus()
      await page.keyboard.press('Shift+ArrowLeft')
      await expect.poll(width).toBe(524)
      await page.reload()
      await page.getByRole('tab', { name: 'Terminals' }).click()
      await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
      await toggle(page).click()
      await expect.poll(width).toBe(524)
      await expect(handle).toHaveAttribute('aria-valuenow', '524')
    } finally {
      rmSync(dir, { recursive: true, force: true })
    }
  })
})

test("a long line's colour reaches its end, and every row is as wide as the longest", async ({
  page,
}) => {
  const dir = repository()
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.txt'), `one\n${'x'.repeat(400)}\nshort\nthree\n`)
    await toggle(page).click()
    const diff = sidebar(page).getByRole('region', { name: 'Changes in a.txt' })
    const added = diff.locator('.diff-row[data-kind="add"]')
    await expect(added).toHaveCount(2)
    const widths = await added.evaluateAll((rows) =>
      rows.map((row) => ({
        row: row.getBoundingClientRect().width,
        text: row.querySelector('.diff-text')!.scrollWidth,
      })),
    )
    const [long, short] = widths
    // The long line fits inside its own coloured row, and the short row is as wide as the long one.
    expect(long!.row).toBeGreaterThanOrEqual(long!.text)
    expect(short!.row).toBe(long!.row)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the sidebar says so when nothing has changed, and reads again when asked', async ({
  page,
}) => {
  const dir = repository()
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await expect(sidebar(page)).toContainText('Everything is committed.')
    writeFileSync(join(dir, 'a.txt'), 'changed\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expect(sidebar(page)).toContainText('1 file changed')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

// Runs a command in the shell that is showing, and waits until it has run.
async function runInShell(page: Page, command: string, marker: string) {
  const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
  await terminal.click()
  await page.keyboard.type(`${command} && echo ${marker}-$((1+1))`)
  await page.keyboard.press('Enter')
  await expect(terminal).toContainText(`${marker}-2`)
}

test('a branch switch in the session is followed by the folder bar, the changes and the Git tab', async ({
  page,
}) => {
  const dir = repositoryWith(['first'])
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  try {
    git('checkout', '-q', '-b', 'other')
    git('commit', '-q', '--allow-empty', '-m', 'on other')
    git('checkout', '-q', '-')
    await startShellIn(page, dir)
    await toggle(page).click()
    await gitTab(page).click()
    await expect(commitList(page)).toContainText('first')
    await expect(commitList(page)).not.toContainText('on other')

    await runInShell(page, 'git checkout -q other', 'switched')
    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    writeFileSync(join(dir, 'new.txt'), 'new on other\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(sidebar(page)).toContainText('other')
    await gitTab(page).click()
    await expect(commitList(page)).toContainText('on other')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

function repositoryWith(messages: string[]): string {
  const dir = mkdtempSync(join(tmpdir(), 'sd-git-'))
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  git('init', '-q', '-b', 'main')
  messages.forEach((message, index) => {
    writeFileSync(join(dir, `f${index}.txt`), `${message}\n`)
    git('add', '-A')
    git('commit', '-q', '-m', message)
  })
  return dir
}

const gitTab = (page: Page) => sidebar(page).getByRole('tab', { name: 'Git' })
const commitList = (page: Page) => sidebar(page).getByRole('group', { name: 'Commits' })

test('the Git tab lists the commits of the session newest first, and shows what one changed', async ({
  page,
}) => {
  const dir = repositoryWith(['first', 'second', 'third'])
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await gitTab(page).click()
    await expect(gitTab(page)).toHaveAttribute('aria-selected', 'true')
    const rows = commitList(page).getByRole('button')
    await expect(rows).toHaveCount(3)
    await expect(rows.nth(0)).toContainText('third')
    // Each commit added one line, which its row says on the right.
    await expect(rows.nth(0).locator('.changes-added')).toHaveText('+1')
    await expect(rows.nth(2)).toContainText('first')

    // A commit: its heading, its file, and its diff.
    await rows.nth(1).click()
    await expect(sidebar(page)).toContainText('second')
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    await files.getByRole('button', { name: /f1\.txt/ }).click()
    const diff = sidebar(page).getByRole('region', { name: 'Changes in f1.txt' })
    await expect(diff.locator('.diff-row[data-kind="add"]')).toContainText('second')

    // Back to the list, and a commit made in the shell is there when the tab is shown again.
    await sidebar(page).getByRole('button', { name: '← Commits' }).click()
    await expect(commitList(page)).toBeVisible()
    await runInShell(
      page,
      'echo four > f3.txt && git add -A && git -c user.name=A -c user.email=a@example.com commit -q -m fourth',
      'committed',
    )
    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    await gitTab(page).click()
    await expect(commitList(page).getByRole('button').nth(0)).toContainText('fourth')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the Git tab shows fifty commits at a time, and the rest when asked', async ({ page }) => {
  const dir = repositoryWith(Array.from({ length: 55 }, (_, i) => `commit ${i + 1}`))
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await gitTab(page).click()
    const rows = commitList(page).locator('.git-commit')
    await expect(rows).toHaveCount(50)
    await commitList(page).getByRole('button', { name: 'Load more' }).click()
    await expect(rows).toHaveCount(55)
    await expect(rows.nth(54)).toContainText('commit 1')
    await expect(commitList(page).getByRole('button', { name: 'Load more' })).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a folder that is not in a repository has no diff to show, and the sidebar says it', async ({
  page,
}) => {
  const dir = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await expect(sidebar(page)).toContainText('not in a git repository')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a page with nothing for the sidebar has none, and each tab keeps its own open or shut', async ({
  page,
}) => {
  const dir = repository()
  try {
    await page.goto('/')
    await expect(page.getByRole('tab', { name: 'Home' })).toBeVisible()
    await expect(toggle(page)).toHaveCount(0)

    await startShellIn(page, dir)
    await toggle(page).click()
    await expect(sidebar(page)).toBeVisible()

    // Another page has neither the sidebar nor its toggle.
    await page.getByRole('tab', { name: 'Home' }).click()
    await expect(toggle(page)).toHaveCount(0)
    await expect(sidebar(page)).toHaveCount(0)

    // The terminals tab has its own as it was left, and shut stays shut.
    await page.getByRole('tab', { name: 'Terminals' }).click()
    await expect(sidebar(page)).toBeVisible()
    await toggle(page).click()
    await page.getByRole('tab', { name: 'Home' }).click()
    await page.getByRole('tab', { name: 'Terminals' }).click()
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'false')
    await expect(sidebar(page)).toHaveCount(0)

    // Every tab carries an icon.
    for (const tab of await page
      .getByRole('tablist', { name: 'Open pages' })
      .getByRole('tab')
      .all())
      await expect(tab.locator('.tab-icon svg')).toBeVisible()
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a run that saved nothing shows its folder as a session does, with the Git tab and no comments', async ({
  page,
}) => {
  const putBack = takeSavedChanges()
  try {
    const other = repository()
    try {
      // Changed before it is added: what is not committed is shown, whenever it was changed.
      writeFileSync(join(other, 'a.txt'), 'one\nchanged before\nthree\n')

      await openFixtureChanges(page)
      await expect(sidebar(page)).toContainText('3 files changed')
      await expect(toggle(page)).toContainText('3')
      // A run has the changes and the commits: there is no Activity tab, and its lines cannot be
      // chosen for a review, since it has no session to send one to.
      await expect(sidebar(page).getByRole('tab')).toHaveText(['Changes', 'Git'])
      await expect(sidebar(page).locator('.diff-pick')).toHaveCount(0)
      await expect(reviewBar(page)).toHaveCount(0)
      // Its folder is shown, and is the one the run works in until another one is typed.
      await expect(
        sidebar(page).getByRole('button', { name: /^Folder: .* Change it$/ }),
      ).toContainText(world().project)

      // A file that existed is shown at once; a new file is a row to open.
      const files = sidebar(page).getByRole('group', { name: 'Changed files' })
      const diff = sidebar(page).getByRole('region', { name: 'Changes in src/render.adb' })
      await expect(diff.locator('.diff-row[data-kind="remove"]')).toContainText('False')
      await expect(diff.locator('.diff-row[data-kind="add"]')).toContainText('True')
      await expect(sidebar(page)).not.toContainText('written by the step')
      await files.getByRole('button', { name: /fresh\.adb/ }).click()
      await expect(
        sidebar(page).getByRole('region', { name: 'Changes in src/fresh.adb' }),
      ).toContainText('written by the step')

      // Another repository is added with the +: each is a group headed by its folder's name.
      await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
      const input = sidebar(page).getByLabel('Repository to add')
      await input.fill(other)
      await input.press('Enter')
      const own = sidebar(page).getByRole('region', { name: 'project', exact: true })
      const added = sidebar(page).getByRole('region', { name: basename(other), exact: true })
      const addedHeading = added.getByRole('button', { name: new RegExp(basename(other)) }).first()
      await expect(own.getByRole('button', { name: /project/ }).first()).toContainText('3 files')
      await expect(addedHeading).toContainText('1 file')
      await expect(added).toContainText('changed before')
      await expect(toggle(page)).toContainText('4')

      // However little room there is, the repositories below the first are reached by scrolling.
      const size = page.viewportSize()
      if (size === null) throw new Error('the page has no viewport size')
      await page.setViewportSize({ width: size.width, height: 360 })
      await expect(addedHeading).not.toBeInViewport()
      const box = await sidebar(page).locator('.changes-repositories').boundingBox()
      if (box === null) throw new Error('the repositories are not shown')
      await page.mouse.move(box.x + box.width / 2, box.y + 20)
      await page.mouse.wheel(0, 300)
      await expect(addedHeading).toBeInViewport()
      await page.setViewportSize(size)

      // The folders are shown as they are now, also after the run.
      writeFileSync(join(other, 'later.txt'), 'after the end\n')
      await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
      await expect(addedHeading).toContainText('2 files')
      await sidebar(page)
        .getByRole('button', { name: `Remove ${other}` })
        .click()
      await expect(toggle(page)).toContainText('3')

      // The Git tab lists the commits of the folder, and shows what one changed.
      await gitTab(page).click()
      await commitList(page).getByRole('button', { name: /first/ }).click()
      await expect(sidebar(page)).toContainText('notes.txt')
      await expect(sidebar(page).locator('.diff-pick')).toHaveCount(0)
      await expect(reviewBar(page)).toHaveCount(0)
    } finally {
      rmSync(other, { recursive: true, force: true })
    }
  } finally {
    putBack()
  }
})

test("a run's folder is changed to a linked worktree, and changed back, writing no ref", async ({
  page,
}) => {
  const putBack = takeSavedChanges()
  try {
    const project = world().project
    const worktree = mkdtempSync(join(tmpdir(), 'sd-worktree-'))
    const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
    const clean = repositoryWith(['first'])
    const git = (folder: string, ...args: string[]) =>
      execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
        cwd: folder,
        encoding: 'utf8',
      })
    const folder = sidebar(page).getByRole('button', { name: /^Folder: .* Change it$/ })
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    try {
      // A linked worktree of the run's repository, with one change committed and one not.
      git(project, 'worktree', 'add', '-q', '--detach', worktree)
      writeFileSync(join(worktree, 'committed.txt'), 'committed in the worktree\n')
      git(worktree, 'add', 'committed.txt')
      git(worktree, 'commit', '-q', '-m', 'in the worktree')
      writeFileSync(join(worktree, 'notes.txt'), 'changed in the worktree\n')

      await openFixtureChanges(page)
      await expect(sidebar(page)).toContainText('3 files changed')

      // A folder that is not in a repository is refused, and the view stays where it was.
      await folder.click()
      const input = sidebar(page).getByLabel('Folder to look at')
      await input.fill(plain)
      await input.press('Enter')
      await expect(sidebar(page).getByRole('alert')).toContainText('not in a git repository')
      await input.press('Escape')
      await expect(folder).toContainText(project)
      await expect(sidebar(page)).toContainText('3 files changed')

      // Moved to the worktree, what is not committed there is shown in place of the run's folder.
      await folder.click()
      await input.fill(worktree)
      await input.press('Enter')
      await expect(folder).toContainText(worktree)
      await expect(sidebar(page)).toContainText('1 file changed')
      await expect(files.getByRole('button', { name: /notes\.txt/ })).toBeVisible()
      await expect(
        sidebar(page).getByRole('region', { name: 'Changes in notes.txt' }),
      ).toContainText('changed in the worktree')
      await expect(sidebar(page)).not.toContainText('committed.txt')
      for (const own of ['render.adb', 'fresh.adb', 'result.txt']) {
        await expect(sidebar(page)).not.toContainText(own)
      }
      // What was committed there is in the Git tab.
      await gitTab(page).click()
      await expect(commitList(page)).toContainText('in the worktree')

      // The choice is kept for the run: a page loaded again reads the same folder.
      await page.reload()
      await openFixtureChanges(page, false)
      await expect(folder).toContainText(worktree)
      await expect(sidebar(page)).toContainText('1 file changed')

      // A folder with everything committed, confirmed with the button.
      await folder.click()
      await input.fill(clean)
      await sidebar(page).getByRole('button', { name: 'Look at this folder' }).click()
      await expect(folder).toContainText(clean)
      await expect(sidebar(page)).toContainText('Everything is committed.')

      // The run's own folder typed again.
      await folder.click()
      await input.fill(project)
      await input.press('Enter')
      await expect(folder).toContainText(project)
      await expect(sidebar(page)).toContainText('3 files changed')
      await expect(sidebar(page)).not.toContainText('notes.txt')
      expect(git(project, 'for-each-ref', 'refs/synapse/')).toBe('')
    } finally {
      // The fixture run's repository is shared: the worktree does not stay in it.
      rmSync(worktree, { recursive: true, force: true })
      git(project, 'worktree', 'prune')
      rmSync(plain, { recursive: true, force: true })
      rmSync(clean, { recursive: true, force: true })
    }
  } finally {
    putBack()
  }
})

test('an ended run shows the changes it saved, whatever its folder holds now', async ({ page }) => {
  const later = join(world().project, 'later.txt')
  try {
    writeFileSync(later, 'after the end\n')
    await openFixtureChanges(page)
    await expect(sidebar(page)).toContainText('as saved when it ended')
    await expect(sidebar(page)).toContainText('3 files changed')
    await expect(toggle(page)).toContainText('3')
    await expect(sidebar(page)).not.toContainText('later.txt')
    // It is read from the record: there is no folder to move, no tab, nothing to read again and no
    // line to comment on.
    await expect(sidebar(page).getByRole('button', { name: /^Folder: / })).toHaveCount(0)
    await expect(sidebar(page).getByRole('tab')).toHaveCount(0)
    await expect(sidebar(page).getByRole('button', { name: /again/ })).toHaveCount(0)
    await expect(sidebar(page).locator('.diff-pick')).toHaveCount(0)
    const diff = sidebar(page).getByRole('region', { name: 'Changes in src/render.adb' })
    await expect(diff.locator('.diff-row[data-kind="add"]')).toContainText('True')
    // A new file's content is in the patch.
    await sidebar(page)
      .getByRole('group', { name: 'Changed files' })
      .getByRole('button', { name: /fresh\.adb/ })
      .click()
    await expect(
      sidebar(page).getByRole('region', { name: 'Changes in src/fresh.adb' }),
    ).toContainText('written by the step')
  } finally {
    rmSync(later, { force: true })
  }
})

test('a file an activity says was changed opens its diff in the sidebar, and a folder can be shut', async ({
  page,
}) => {
  await page.goto('/')
  await openSection(page, 'Executions')
  await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
  await openCard(page, 'Trace')
  await page.getByRole('button', { name: 'Activity' }).click()
  await expect(sidebar(page)).toHaveCount(0)

  // The file in the activity is the file among the changes, though one has its whole path.
  await page
    .getByLabel('Files changed')
    .getByRole('button', { name: /result\.txt/ })
    .click()
  await expect(sidebar(page)).toBeVisible()
  await expect(sidebar(page).getByRole('region', { name: 'Changes in result.txt' })).toContainText(
    'pineapple',
  )

  // A folder of the list is shut and opened again.
  const files = sidebar(page).getByRole('group', { name: 'Changed files' })
  const folder = files.getByRole('button', { name: /^.? ?src\/$/ })
  await expect(files.getByRole('button', { name: /render\.adb/ })).toBeVisible()
  await folder.click()
  await expect(files.getByRole('button', { name: /render\.adb/ })).toHaveCount(0)
  await expect(folder).toHaveAttribute('aria-expanded', 'false')
  await folder.click()
  await expect(files.getByRole('button', { name: /render\.adb/ })).toBeVisible()
})

test('a claude started in the shell, in a repository the shell did not start in, has its changes shown', async ({
  page,
}) => {
  const repo = repository()
  const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  try {
    await startShellIn(page, plain)
    await toggle(page).click()
    await expect(sidebar(page)).toContainText('not in a git repository')

    // The conversation of the claude is where its changes are, whatever folder the shell began in.
    const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
    await terminal.click()
    await page.keyboard.type(`cd '${repo}' && claude fix it`)
    await page.keyboard.press('Enter')
    // The claude's conversation is followed: the Activity tab has it.
    await sidebar(page).getByRole('tab', { name: 'Activity' }).click()
    await expect(sidebar(page).locator('.activity-row').first()).toBeVisible()
    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    await expect(sidebar(page)).toContainText('Everything is committed.')

    writeFileSync(join(repo, 'a.txt'), 'one\nchanged by claude\nthree\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(sidebar(page).getByRole('region', { name: 'Changes in a.txt' })).toContainText(
      'changed by claude',
    )
  } finally {
    rmSync(repo, { recursive: true, force: true })
    rmSync(plain, { recursive: true, force: true })
  }
})

for (const harness of ['claude', 'codex', 'opencode']) {
  test(`a ${harness} started in a shell that was started elsewhere shows the Changes and Git tabs of its own folder`, async ({
    page,
  }) => {
    const repo = repository()
    const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
    try {
      await startShellIn(page, plain)
      await toggle(page).click()
      await expect(sidebar(page)).toContainText('not in a git repository')

      const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
      await terminal.click()
      // OpenCode takes a folder or a command as its first word, so it is started with none.
      const started = harness === 'opencode' ? harness : `${harness} fix it`
      await page.keyboard.type(`cd '${repo}' && ${started}`)
      await page.keyboard.press('Enter')
      await expect(sidebar(page)).toContainText('Everything is committed.')
      await expect(sidebar(page)).not.toContainText('not in a git repository')

      writeFileSync(join(repo, 'a.txt'), `one\nchanged by ${harness}\nthree\n`)
      await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
      await expect(sidebar(page)).toContainText('1 file changed')
      await expect(sidebar(page).getByRole('region', { name: 'Changes in a.txt' })).toContainText(
        `changed by ${harness}`,
      )

      await gitTab(page).click()
      await expect(commitList(page).getByRole('button').nth(0)).toContainText('first')
    } finally {
      rmSync(repo, { recursive: true, force: true })
      rmSync(plain, { recursive: true, force: true })
    }
  })
}

// Chooses lines 2 and 3 of a.txt's diff, from the changed line to the one after it, and comments.
async function commentOnLines(page: Page, text: string) {
  const diff = sidebar(page).getByRole('region', { name: 'Changes in a.txt' })
  await diff
    .locator('.diff-row[data-kind="add"]')
    .getByRole('button', { name: 'Choose line 2' })
    .click()
  await diff.getByRole('button', { name: 'Choose line 3' }).click({ modifiers: ['Shift'] })
  const box = diff.getByRole('group', { name: 'Comment on the chosen lines' })
  await expect(box).toContainText('Lines 2–3 chosen')
  // Directly under the last chosen line, where the person is looking, not at the end of the hunk.
  await expect(
    diff.locator(
      '.diff-row[data-chosen="true"] + [role="group"][aria-label="Comment on the chosen lines"]',
    ),
  ).toHaveCount(1)
  // Typed as typed: macOS does not capitalize or correct in the app's fields.
  await expect(box.getByRole('textbox', { name: 'Comment' })).toHaveAttribute(
    'autocapitalize',
    'off',
  )
  await expect(box.getByRole('textbox', { name: 'Comment' })).toHaveAttribute('autocorrect', 'off')
  await box.getByRole('textbox', { name: 'Comment' }).fill(text)
  await box.getByRole('button', { name: 'Save' }).click()
  await expect(box).toHaveCount(0)
}

const reviewBar = (page: Page) => sidebar(page).getByRole('region', { name: 'Review' })

test('lines of a diff are commented on, and a review where no harness runs can be copied, not sent', async ({
  page,
}) => {
  const dir = repository()
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')
    await toggle(page).click()
    await commentOnLines(page, 'Use lower case.')

    await expect(reviewBar(page)).toContainText('1 comment')
    await expect(reviewBar(page).getByRole('button', { name: 'Copy' })).toBeVisible()
    await expect(reviewBar(page).getByRole('button', { name: 'Send to agent' })).toHaveCount(0)
    await expect(reviewBar(page)).toContainText('No harness runs in this session')
    await expect(sidebar(page).locator('.diff-row[data-commented="true"]')).toHaveCount(2)

    // The list of the review: a comment's place and text, edited, then removed.
    await reviewBar(page).getByRole('button', { name: '1 comment' }).click()
    await expect(reviewBar(page)).toContainText('a.txt:2-3')
    await reviewBar(page).getByRole('button', { name: 'Edit' }).click()
    await reviewBar(page).getByRole('textbox', { name: 'Comment' }).fill('Lower case, please.')
    await reviewBar(page).getByRole('button', { name: 'Save' }).click()
    await expect(reviewBar(page)).toContainText('Lower case, please.')
    await reviewBar(page).getByRole('button', { name: 'Remove' }).click()
    await expect(reviewBar(page)).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a review is pasted into a shell in which a harness was started, for the person to submit', async ({
  page,
}) => {
  const dir = repository()
  const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  try {
    // The shell starts where there is no repository, so that there are changes to read only once
    // the claude's conversation is found and its folder is followed.
    await startShellIn(page, plain)
    await toggle(page).click()
    await expect(sidebar(page)).toContainText('not in a git repository')
    const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
    await terminal.click()
    await page.keyboard.type(`cd '${dir}' && claude fix it`)
    await page.keyboard.press('Enter')
    // The claude's conversation is followed: the Activity tab has it.
    await sidebar(page).getByRole('tab', { name: 'Activity' }).click()
    await expect(sidebar(page).locator('.activity-row').first()).toBeVisible()
    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    await expect(sidebar(page)).toContainText('Everything is committed.')

    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await commentOnLines(page, 'Use lower case.')

    // In a shell the harness started in may have ended, so the review is pasted, not submitted:
    // the person presses Enter.
    await reviewBar(page).getByRole('button', { name: 'Send to agent' }).click()
    await expect(terminal).toContainText('Review of your changes')
    await expect(terminal).toContainText('a.txt:2-3')
    await expect(reviewBar(page)).toContainText('press Enter there to send it')
    await expect(reviewBar(page).getByRole('button', { name: 'Send to agent' })).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(plain, { recursive: true, force: true })
  }
})

test('a file in the Activity tab shows what the conversation did to it, and has no Diff link', async ({
  page,
}) => {
  const dir = repository()
  const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  try {
    await startShellIn(page, plain)
    await toggle(page).click()
    await expect(sidebar(page)).toContainText('not in a git repository')
    const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
    await terminal.click()
    // The claude edits a.txt; what it wrote is put in the file once its folder is followed.
    await page.keyboard.type(`cd '${dir}' && claude edit it`)
    await page.keyboard.press('Enter')
    await expect(sidebar(page)).toContainText('Everything is committed.')
    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')

    // The file's name shows only what was done to it, opened.
    await sidebar(page).getByRole('tab', { name: 'Activity' }).click()
    const files = sidebar(page).getByRole('region', { name: 'Files changed' })
    await files.getByRole('button', { name: /a\.txt/ }).click()
    await expect(
      sidebar(page).getByRole('button', { name: 'Show every file, not only a.txt' }),
    ).toBeVisible()
    const rows = sidebar(page).locator('.activity-row')
    await expect(rows).toHaveCount(1)
    await expect(rows.nth(0)).toContainText('TWO')

    // The file's name is its only action: there is no Diff link, and the name is marked as chosen.
    const file = files.getByRole('button', { name: /a\.txt/ })
    await expect(files.getByRole('button', { name: 'Diff' })).toHaveCount(0)
    await expect(file).toHaveAttribute('aria-pressed', 'true')
    await expect(file).toHaveAttribute('title', /^Show what this conversation did to .*a\.txt$/)

    // Clicking the file again shows everything.
    await file.click()
    await expect(rows).toHaveCount(4)
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(plain, { recursive: true, force: true })
  }
})

test.describe('with a short window', () => {
  test.use({ viewport: { width: 1280, height: 500 } })

  test('the files a conversation changed stay at the top of the Activity tab when it is scrolled down', async ({
    page,
  }) => {
    const dir = repository()
    try {
      await startShellIn(page, dir)
      await toggle(page).click()
      const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
      await terminal.click()
      await page.keyboard.type('claude edit it')
      await page.keyboard.press('Enter')
      await sidebar(page).getByRole('tab', { name: 'Activity' }).click()
      const files = sidebar(page).getByRole('region', { name: 'Files changed' })
      await expect(files).toContainText('a.txt')

      // Every action opened, so the transcript is taller than its box, then scrolled to the bottom.
      await sidebar(page).getByRole('button', { name: 'Expand all' }).click()
      const body = sidebar(page).locator('.activity-tab-body')
      await expect.poll(() => body.evaluate((e) => e.scrollHeight > e.clientHeight)).toBe(true)
      await body.evaluate((e) => {
        e.scrollTop = e.scrollHeight
      })
      await expect.poll(() => body.evaluate((e) => e.scrollTop)).toBeGreaterThan(0)

      // The list of files is still in sight, at the top of the scrolled box.
      await expect(files).toBeInViewport()
      const filesBox = await files.boundingBox()
      const bodyBox = await body.boundingBox()
      expect(Math.abs((filesBox?.y ?? 0) - (bodyBox?.y ?? 0))).toBeLessThanOrEqual(2)
    } finally {
      rmSync(dir, { recursive: true, force: true })
    }
  })
})

test('what is not committed is shown, whatever was changed before the session started, until it is committed', async ({
  page,
}) => {
  const dir = repository()
  // Changed before the session, and not committed.
  writeFileSync(join(dir, 'a.txt'), 'one\nchanged before\nthree\n')
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(sidebar(page).getByRole('region', { name: 'Changes in a.txt' })).toContainText(
      'changed before',
    )

    execFileSync(
      'git',
      ['-c', 'user.name=A', '-c', 'user.email=a@example.com', 'commit', '-qam', 'kept'],
      { cwd: dir },
    )
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expect(sidebar(page)).toContainText('Everything is committed.')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the folder of the Changes sidebar is moved by typing the path of another one', async ({
  page,
}) => {
  const first = repository()
  const second = repository()
  const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    const folder = sidebar(page).getByRole('button', { name: /^Folder: .* Change it$/ })
    await expect(folder).toContainText(first)

    // A folder that is not in a repository is refused, and the sidebar stays where it was.
    await folder.click()
    const input = sidebar(page).getByLabel('Folder to look at')
    await input.fill(plain)
    await input.press('Enter')
    await expect(sidebar(page).getByRole('alert')).toContainText('not in a git repository')
    await input.press('Escape')
    await expect(folder).toContainText(first)

    // The changes of the folder moved to are the ones shown, from the moment it is moved to.
    await folder.click()
    await input.fill(second)
    await input.press('Enter')
    await expect(folder).toContainText(second)
    writeFileSync(join(second, 'moved.txt'), 'here\n')
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(sidebar(page)).toContainText('moved.txt')

    // Going back restores the folder that was left.
    writeFileSync(join(first, 'first-only.txt'), 'there\n')
    await folder.click()
    await input.fill(first)
    await input.press('Enter')
    await expect(folder).toContainText(first)
    await expect(sidebar(page)).toContainText('first-only.txt')
    await expect(sidebar(page)).not.toContainText('moved.txt')
  } finally {
    rmSync(first, { recursive: true, force: true })
    rmSync(second, { recursive: true, force: true })
    rmSync(plain, { recursive: true, force: true })
  }
})

test('a repository and a folder that are shut stay shut after another page was shown', async ({
  page,
}) => {
  const first = repository()
  const second = repository()
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
    const input = sidebar(page).getByLabel('Repository to add')
    await input.fill(second)
    await sidebar(page).getByRole('button', { name: 'Add this repository' }).click()
    await expect(sidebar(page).getByRole('list', { name: 'Repositories added' })).toContainText(
      basename(second),
    )
    writeFileSync(join(first, 'b.txt'), 'new in the first\n')
    mkdirSync(join(second, 'docs'))
    writeFileSync(join(second, 'docs', 'c.txt'), 'new in a folder\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()

    const heading = (folder: string) =>
      sidebar(page)
        .getByRole('region', { name: basename(folder), exact: true })
        .getByRole('button', { name: new RegExp(basename(folder)) })
        .first()
    const docs = sidebar(page).getByRole('button', { name: 'docs/' })
    await expect(docs).toHaveAttribute('aria-expanded', 'true')
    await docs.click()
    await heading(first).click()
    await expect(heading(first)).toHaveAttribute('aria-expanded', 'false')

    // The home page has no changes, so the lists leave the screen.
    await page.getByRole('tab', { name: 'Home' }).click()
    await expect(sidebar(page).getByRole('region')).toHaveCount(0)
    await page.getByRole('tab', { name: 'Terminals' }).click()

    await expect(heading(first)).toHaveAttribute('aria-expanded', 'false')
    await expect(heading(second)).toHaveAttribute('aria-expanded', 'true')
    await expect(docs).toHaveAttribute('aria-expanded', 'false')
    await expect(sidebar(page)).not.toContainText('c.txt')
  } finally {
    rmSync(first, { recursive: true, force: true })
    rmSync(second, { recursive: true, force: true })
  }
})

test('in a terminal session a second repository is added with the +, and a comment in it names it', async ({
  page,
}) => {
  const first = repository()
  const second = repository()
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
    const input = sidebar(page).getByLabel('Repository to add')
    await input.fill(second)
    await input.press('Enter')
    await expect(sidebar(page).getByRole('list', { name: 'Repositories added' })).toContainText(
      basename(second),
    )

    // What changes in each from now on is a group of its own, headed by its folder's name.
    writeFileSync(join(first, 'b.txt'), 'new in the first\n')
    writeFileSync(join(second, 'a.txt'), 'one\nTWO\nthree\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    const own = sidebar(page).getByRole('region', { name: basename(first), exact: true })
    const added = sidebar(page).getByRole('region', { name: basename(second), exact: true })
    await expect(own).toContainText('b.txt')
    await expect(
      added.getByRole('button', { name: new RegExp(basename(second)) }).first(),
    ).toContainText('1 file')

    // A comment on the added repository's file says which repository it is in.
    await commentOnLines(page, 'Use lower case.')
    await reviewBar(page).getByRole('button', { name: '1 comment' }).click()
    await expect(reviewBar(page)).toContainText(`${basename(second)}/a.txt:2-3`)
  } finally {
    rmSync(first, { recursive: true, force: true })
    rmSync(second, { recursive: true, force: true })
  }
})
