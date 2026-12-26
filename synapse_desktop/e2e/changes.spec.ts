import { execFileSync } from 'node:child_process'
import {
  mkdirSync,
  mkdtempSync,
  realpathSync,
  renameSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { basename, join } from 'node:path'
import { crc32, deflateSync } from 'node:zlib'
import { overrideBus } from './bus.ts'
import { expect, test, type Locator, type Page } from './fixtures.ts'
import { launchCard, openLaunch, openSection, sidePanel, world } from './helpers.ts'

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

test('a new file that cannot be read says why, and Try again reads it once more', async ({
  page,
}) => {
  const dir = repository()
  let answer: 'fails' | 'gone' | 'real' = 'fails'
  let lastRead = 0
  await overrideBus(page, {
    'changes.diff': (real, params) => {
      const one = (params as { path?: string }).path !== undefined
      lastRead = Date.now()
      if (one && answer === 'fails') {
        return { error: { code: 'unavailable', message: 'git took too long' } }
      }
      return { result: one && answer === 'gone' ? { ...(real as object), patch: '' } : real }
    },
  })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'new.txt'), 'hello\n')
    await toggle(page).click()
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    await files.getByRole('button', { name: /new\.txt/ }).click()
    const file = sidebar(page).getByRole('region', { name: 'Changes in new.txt' })
    await expect(file.getByRole('alert')).toContainText(
      'The file could not be read: git took too long',
    )
    await expect(file).not.toContainText('Reading the file…')

    // The changes are read again by themselves only while the window is seen. Without this, such a
    // read can take the new answer, and the button with it, before the click. One that is under way
    // ends first.
    await page.evaluate(() => {
      Object.defineProperty(document, 'visibilityState', { value: 'hidden', configurable: true })
    })
    await expect.poll(() => Date.now() - lastRead).toBeGreaterThan(1500)
    answer = 'gone'
    await file.getByRole('button', { name: 'Try again' }).click()
    await expect(file).toContainText('This file has no changes any more.')
    await expect(file.getByRole('alert')).toHaveCount(0)

    answer = 'real'
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expect(file.locator('.diff-row[data-kind="add"]')).toContainText('hello')
    await expect(file).not.toContainText('This file has no changes any more.')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a new file is read in a session that works in a folder below the root', async ({ page }) => {
  const dir = repository()
  mkdirSync(join(dir, 'src'))
  try {
    await startShellIn(page, join(dir, 'src'))
    writeFileSync(join(dir, 'src', 'new.txt'), 'hello\n')
    await toggle(page).click()
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    await files.getByRole('button', { name: /new\.txt/ }).click()
    const file = sidebar(page).getByRole('region', { name: 'Changes in src/new.txt' })
    await expect(file.locator('.diff-row[data-kind="add"]')).toContainText('hello')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the file chosen in the Changes tab stays chosen after another tab or page', async ({
  page,
}) => {
  const dir = repository()
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')
    mkdirSync(join(dir, 'src'))
    writeFileSync(join(dir, 'src', 'new.txt'), 'hello\nworld\n')
    await toggle(page).click()
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    await files.getByRole('button', { name: /new\.txt/ }).click()
    const chosen = sidebar(page).getByRole('region', { name: 'Changes in src/new.txt' })
    await expect(chosen).toContainText('hello')

    // Another tab of the sidebar and back.
    await sidebar(page).getByRole('tab', { name: 'Git' }).click()
    await expect(chosen).toHaveCount(0)
    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    await expect(chosen).toContainText('hello')

    // Another page and back.
    await page.getByRole('tab', { name: 'Home' }).click()
    await page.getByRole('tab', { name: 'Terminals' }).click()
    await expect(chosen).toContainText('hello')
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

test('the name of the file and its button stay in view while its diff is scrolled', async ({
  page,
}) => {
  const dir = repository()
  try {
    const lines = Array.from({ length: 200 }, (_, n) => `line ${n} ${'wide '.repeat(60)}`)
    writeFileSync(join(dir, 'a.txt'), `${lines.join('\n')}\n`)
    await startShellIn(page, dir)
    await toggle(page).click()
    const diff = sidebar(page).getByRole('region', { name: 'Changes in a.txt' })
    await expect(diff).toContainText('line 199')
    const title = diff.getByRole('heading', { name: 'a.txt' })
    const button = diff.getByRole('button', { name: 'Open side by side' })
    const before = (await title.boundingBox())!

    await diff.evaluate((box) => box.scrollTo(600, 1500))
    await expect.poll(() => diff.evaluate((box) => box.scrollLeft)).toBe(600)
    expect(await diff.evaluate((box) => box.scrollTop)).toBeGreaterThan(1000)
    await expect(title).toBeInViewport({ ratio: 1 })
    expect((await title.boundingBox())!.x).toBeCloseTo(before.x, 0)
    // The button takes the click, so no line lies over it.
    await button.click({ trial: true })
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

test('a session in a folder that is not in a repository shows the changes of an added one', async ({
  page,
}) => {
  const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  const added = repository()
  try {
    writeFileSync(join(added, 'b.txt'), 'new\n')
    await startShellIn(page, plain)
    await toggle(page).click()
    await addRepository(page, added)
    await expect(sidebar(page)).toContainText('b.txt')
    await expect(sidebar(page)).toContainText(`${basename(plain)} is not in a git repository.`)
  } finally {
    rmSync(plain, { recursive: true, force: true })
    rmSync(added, { recursive: true, force: true })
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
      // A run has the changes, the commits and its steps' activity, and its lines cannot be chosen
      // for a review, since it has no session to send one to.
      await expect(sidebar(page).getByRole('tab')).toHaveText(['Changes', 'Git', 'Activity'])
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
    // It is read from the record: there is no folder to move, no Git tab, nothing to read again
    // and no line to comment on.
    await expect(sidebar(page).getByRole('button', { name: /^Folder: / })).toHaveCount(0)
    await expect(sidebar(page).getByRole('tab')).toHaveText(['Changes', 'Activity'])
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
  await expect(sidebar(page)).toHaveCount(0)
  await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
  await sidebar(page).getByRole('tab', { name: 'Activity' }).click()
  await sidebar(page).getByRole('region', { name: 'Work 1' }).locator('.run-visit-fold').click()

  // The file in the activity is the file among the changes, though one has its whole path.
  await sidebar(page)
    .getByLabel('Files changed')
    .getByRole('button', { name: /result\.txt/ })
    .click()
  await expect(sidebar(page).getByRole('tab', { name: 'Changes' })).toHaveAttribute(
    'aria-selected',
    'true',
  )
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

// Chooses lines 2 and 3 of a.txt's diff, from the changed line to the one after it, and writes a
// comment on them, which is neither saved nor sent yet.
async function writeOnLines(page: Page, text: string) {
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
  return box
}

async function commentOnLines(page: Page, text: string) {
  const box = await writeOnLines(page, text)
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
    const box = await writeOnLines(page, 'Use lower case.')
    await expect(box.getByRole('button', { name: 'Send now' })).toHaveCount(0)
    await box.getByRole('button', { name: 'Save' }).click()
    await expect(box).toHaveCount(0)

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

    // A comment sent on its own goes to the terminal at once, without the request to address it, and
    // the one saved before stays in the review.
    const box = await writeOnLines(page, 'Why upper case?')
    await box.getByRole('button', { name: 'Send now' }).click()
    await expect(box).toHaveCount(0)
    await expect(terminal).toContainText('Why upper case?')
    await expect(terminal).not.toContainText('Review of your changes')
    await expect(reviewBar(page)).toContainText('press Enter there to send it')
    await expect(reviewBar(page)).toContainText('1 comment')

    // The keys do the same.
    await writeOnLines(page, 'And why now?')
    await page.keyboard.press('ControlOrMeta+Shift+Enter')
    await expect(box).toHaveCount(0)
    await expect(terminal).toContainText('And why now?')
    await expect(reviewBar(page)).toContainText('1 comment')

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

test('the folder of the Changes sidebar goes back to the one the session works in with a button', async ({
  page,
}) => {
  const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  const other = repository()
  try {
    writeFileSync(join(other, 'other.txt'), 'here\n')
    await startShellIn(page, plain)
    await toggle(page).click()
    const folder = sidebar(page).getByRole('button', { name: /^Folder: .* Change it$/ })
    const back = sidebar(page).getByRole('button', { name: 'Back to the folder of the session' })
    await expect(folder).toContainText(plain)
    await expect(back).toHaveCount(0)

    await folder.click()
    const input = sidebar(page).getByLabel('Folder to look at')
    await input.fill(other)
    await input.press('Enter')
    await expect(folder).toContainText(other)
    await expect(sidebar(page)).toContainText('other.txt')

    await back.click()
    await expect(folder).toContainText(plain)
    await expect(back).toHaveCount(0)
    await expect(sidebar(page)).toContainText('not in a git repository')
    await expect(sidebar(page)).not.toContainText('other.txt')
  } finally {
    rmSync(plain, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
  }
})

// Adds a repository to the folder bar with the +.
async function addRepository(page: Page, folder: string) {
  await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
  const input = sidebar(page).getByLabel('Repository to add')
  await input.fill(folder)
  await input.press('Enter')
  await expect(input).toHaveCount(0)
}

const addedRows = (page: Page) =>
  sidebar(page).getByRole('list', { name: 'Repositories added' }).getByRole('listitem')
// The paths of the added rows, without the branch each shows beside its path.
const addedPaths = (page: Page) => addedRows(page).locator('.folder-path')
// The branch checked out in a folder.
const branchOf = (folder: string) =>
  execFileSync('git', ['branch', '--show-current'], { cwd: folder }).toString().trim()
const sessionFolder = (page: Page) =>
  sidebar(page).getByRole('button', { name: /^Folder: .* Change it$/ })
const addedFolder = (page: Page, folder: string) =>
  sidebar(page).getByRole('button', { name: `Added folder: ${folder}. Change it` })

test('a folder is typed in the row it concerns, and the other rows stay in sight', async ({
  page,
}) => {
  const [first, second, third, fourth] = [repository(), repository(), repository(), repository()]
  try {
    await startShellIn(page, first)
    await toggle(page).click()

    // With one repository, the box for another folder has the bar to itself.
    await sessionFolder(page).click()
    await expect(sidebar(page).getByLabel('Folder to look at')).toHaveValue(first)
    await expect(sidebar(page).getByRole('button', { name: 'Add a repository' })).toHaveCount(0)
    await expect(sidebar(page).getByRole('list', { name: 'Repositories added' })).toHaveCount(0)
    await sidebar(page).getByLabel('Folder to look at').press('Escape')

    execFileSync('git', ['checkout', '-q', '-b', 'fix/other'], { cwd: third })
    await addRepository(page, second)
    await addRepository(page, third)
    await expect(addedPaths(page)).toHaveText([second, third])
    // Each added row shows the branch its repository is on, as the session's folder does.
    await expect(addedRows(page).locator('.folder-head')).toHaveText([
      branchOf(second),
      'fix/other',
    ])

    // Adding puts the box on a new row below the last, and Escape takes the row away.
    await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
    await expect(addedRows(page)).toHaveCount(3)
    await expect(addedRows(page).last().getByLabel('Repository to add')).toBeFocused()
    await expect(sessionFolder(page)).toContainText(first)
    await expect(addedFolder(page, second)).toBeVisible()
    await expect(addedFolder(page, third)).toBeVisible()
    await sidebar(page).getByLabel('Repository to add').press('Escape')
    await expect(addedPaths(page)).toHaveText([second, third])

    // The session's folder is changed in the first row.
    await sessionFolder(page).click()
    await expect(sidebar(page).getByLabel('Folder to look at')).toHaveValue(first)
    await expect(sessionFolder(page)).toHaveCount(0)
    await expect(addedPaths(page)).toHaveText([second, third])
    await sidebar(page).getByLabel('Folder to look at').press('Escape')
    await expect(sessionFolder(page)).toContainText(first)

    // An added folder is changed in its own row, and keeps its place.
    await addedFolder(page, second).click()
    const input = addedRows(page).first().getByLabel('Folder to look at')
    await expect(input).toHaveValue(second)
    await expect(sessionFolder(page)).toContainText(first)
    await expect(addedFolder(page, third)).toBeVisible()
    await input.press('Escape')
    await expect(addedPaths(page)).toHaveText([second, third])

    await addedFolder(page, second).click()
    await input.fill(third)
    await input.press('Enter')
    await expect(sidebar(page).getByRole('alert')).toContainText('shown already')
    await input.fill(fourth)
    await sidebar(page).getByRole('button', { name: 'Look at this folder' }).click()
    await expect(addedPaths(page)).toHaveText([fourth, third])
    await expect(sessionFolder(page)).toContainText(first)
  } finally {
    for (const dir of [first, second, third, fourth]) rmSync(dir, { recursive: true, force: true })
  }
})

test('added folders that end alike show their whole paths, and the Git tab selects one', async ({
  page,
}) => {
  const first = repository()
  const parents = [repositoryWith(['one']), repositoryWith(['two'])]
  const mains = parents.map((parent) => join(realpathSync(parent), 'main'))
  try {
    for (const main of mains) {
      mkdirSync(main)
      execFileSync('git', ['init', '-q'], { cwd: main })
    }
    await startShellIn(page, first)
    await toggle(page).click()
    const selects = sidebar(page).getByRole('button', { name: /^Show the commits of / })

    // With one repository there is nothing to select.
    await gitTab(page).click()
    await expect(sessionFolder(page)).toBeVisible()
    await expect(selects).toHaveCount(0)

    for (const main of mains) await addRepository(page, main)
    await expect(addedPaths(page)).toHaveText(mains)

    // Each row has its select button; the session's folder is chosen until another is.
    const select = (folder: string) =>
      sidebar(page).getByRole('button', { name: `Show the commits of ${folder}` })
    await expect(selects).toHaveCount(3)
    await expect(selects.first()).toHaveAttribute('aria-pressed', 'true')
    await select(mains[1]!).click()
    await expect(select(mains[1]!)).toHaveAttribute('aria-pressed', 'true')
    await expect(selects.first()).toHaveAttribute('aria-pressed', 'false')
    await expect(select(mains[0]!)).toHaveAttribute('aria-pressed', 'false')

    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    await expect(addedRows(page)).toHaveCount(2)
    await expect(selects).toHaveCount(0)
  } finally {
    for (const dir of [first, ...parents]) rmSync(dir, { recursive: true, force: true })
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

test('with two repositories the diff of a file stays in sight below a long list of files', async ({
  page,
}) => {
  const dir = repository()
  const other = repository()
  try {
    for (let n = 10; n < 70; n += 1) writeFileSync(join(other, `new-${n}.txt`), `text ${n}\n`)
    writeFileSync(join(other, 'a.txt'), 'one\nTWO\nthree\n')
    await startShellIn(page, dir)
    await toggle(page).click()
    await addRepository(page, other)
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    await files.getByRole('button', { name: /a\.txt/ }).click()
    const diff = sidebar(page).getByRole('region', { name: 'Changes in a.txt' })
    await expect(diff.locator('.diff-row[data-kind="add"]')).toBeInViewport()

    // The list scrolls by itself: its last file is reached with the diff still in sight.
    await files.evaluate((list) => list.scrollTo(0, list.scrollHeight))
    await files.getByRole('button', { name: /new-69\.txt/ }).click()
    const last = sidebar(page).getByRole('region', { name: 'Changes in new-69.txt' })
    await expect(last.locator('.diff-row[data-kind="add"]')).toBeInViewport()
    await expect(files.getByRole('button', { name: /new-69\.txt/ })).toBeInViewport()
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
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

test('repositories that end alike are named apart, and a comment stays with its own as others come and go', async ({
  page,
}) => {
  const first = repository()
  const parents = [repository(), repository(), repository()]
  const mains = parents.map((parent) => join(realpathSync(parent), 'main'))
  const [one, two, three] = mains as [string, string, string]
  // A folder's name with its parent's, which is what tells these apart.
  const named = (folder: string) => `${basename(join(folder, '..'))}/main`
  try {
    for (const main of mains) {
      mkdirSync(main)
      const git = (...args: string[]) =>
        execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
          cwd: main,
        })
      git('init', '-q')
      writeFileSync(join(main, 'a.txt'), 'one\ntwo\nthree\n')
      git('add', '-A')
      git('commit', '-q', '-m', 'first')
    }
    await startShellIn(page, first)
    await toggle(page).click()
    await addRepository(page, one)
    writeFileSync(join(one, 'a.txt'), 'one\nTWO\nthree\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    const group = (name: string) => sidebar(page).getByRole('region', { name, exact: true })
    const marked = (name: string) => group(name).locator('.diff-row[data-commented="true"]')
    // With no other folder of its name, its own name is enough.
    await commentOnLines(page, 'Use lower case.')
    await reviewBar(page).getByRole('button', { name: '1 comment' }).click()
    await expect(reviewBar(page)).toContainText('main/a.txt:2-3')
    await expect(reviewBar(page)).not.toContainText(named(one))
    await expect(marked('main')).toHaveCount(2)

    await addRepository(page, two)
    writeFileSync(join(two, 'a.txt'), 'one\nTWO\nthree\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expect(group(named(one))).toBeVisible()
    await expect(group(named(two))).toBeVisible()
    await expect(group(basename(first))).toBeVisible()
    await expect(reviewBar(page)).toContainText(`${named(one)}/a.txt:2-3`)
    await expect(marked(named(one))).toHaveCount(2)
    await expect(marked(named(two))).toHaveCount(0)

    await addRepository(page, three)
    writeFileSync(join(three, 'a.txt'), 'one\nTWO\nthree\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expect(group(named(three))).toBeVisible()
    await expect(reviewBar(page)).toContainText(`${named(one)}/a.txt:2-3`)
    await expect(marked(named(one))).toHaveCount(2)
    await expect(marked(named(three))).toHaveCount(0)

    // With the others gone the name is short again, and the lines are still marked.
    for (const other of [two, three])
      await sidebar(page)
        .getByRole('button', { name: `Remove ${other}` })
        .click()
    await expect(marked('main')).toHaveCount(2)
    await expect(reviewBar(page)).toContainText('main/a.txt:2-3')
    await expect(reviewBar(page)).not.toContainText(named(one))
  } finally {
    for (const dir of [first, ...parents]) rmSync(dir, { recursive: true, force: true })
  }
})

// A repository whose second commit makes line 2 of a.txt the message it is committed under.
function repositoryChanging(message: string): string {
  const dir = repository()
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  writeFileSync(join(dir, 'a.txt'), `one\n${message}\nthree\n`)
  git('commit', '-q', '-a', '-m', message)
  return dir
}

const selectRepository = (page: Page, folder: string) =>
  sidebar(page).getByRole('button', { name: `Show the commits of ${folder}` })

test('the Git tab follows the repository chosen, and returns to the first when it is removed', async ({
  page,
}) => {
  const first = repositoryChanging('in the first')
  const second = repositoryOfImages()
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: second,
    })
  writeFileSync(join(second, 'big.png'), largePng())
  writeFileSync(join(second, 'new.txt'), 'written in the second\n')
  git('add', 'big.png', 'new.txt')
  git('commit', '-q', '-m', 'more files')
  const asked: unknown[] = []
  await overrideBus(
    page,
    {},
    {
      answers: {
        'changes.open': (params) => {
          asked.push(params)
          return { error: { code: 'unavailable', message: 'not opened here' } }
        },
      },
    },
  )
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await addRepository(page, second)
    await gitTab(page).click()
    const rows = commitList(page).locator('.git-commit')
    await expect(rows).toHaveCount(2)
    await expect(rows.first()).toContainText('in the first')

    // The other repository's log, and what one of its commits changed: images, a new file, and a
    // large image opened from it.
    await selectRepository(page, second).click()
    await expect(rows).toHaveCount(4)
    await expect(commitList(page)).not.toContainText('in the first')
    await openCommit(page, 'changed images')
    await fileRow(page, 'a.png').click()
    await expectPicture(changesIn(page, 'a.png'), 'Old', 2, 3, png(2, 3).length)
    await expectPicture(changesIn(page, 'a.png'), 'New', 5, 4, png(5, 4).length)
    await sidebar(page).getByRole('button', { name: '← Commits' }).click()
    await openCommit(page, 'more files')
    await fileRow(page, 'new.txt').click()
    await expect(changesIn(page, 'new.txt')).toContainText('written in the second')
    await fileRow(page, 'big.png').click()
    await openButton(version(changesIn(page, 'big.png'), 'New')).click()
    await expect(version(changesIn(page, 'big.png'), 'New').getByRole('alert')).toHaveText(
      'not opened here',
    )
    expect(asked).toHaveLength(1)
    expect(realpathSync((asked[0] as { folder: string }).folder)).toBe(realpathSync(second))

    // Choosing the repository that is chosen leaves the commit open; another one closes it.
    await selectRepository(page, second).click()
    await expect(sidebar(page).getByRole('button', { name: '← Commits' })).toBeVisible()
    await selectRepository(page, first).click()
    await expect(rows).toHaveCount(2)
    await expect(sidebar(page).getByRole('button', { name: '← Commits' })).toHaveCount(0)

    // Reading again reads the chosen one.
    await selectRepository(page, second).click()
    await expect(rows).toHaveCount(4)
    git('commit', '-q', '--allow-empty', '-m', 'made meanwhile')
    await sidebar(page).getByRole('button', { name: 'Read the commits again' }).click()
    await expect(rows).toHaveCount(5)
    await expect(rows.first()).toContainText('made meanwhile')

    // Removing the chosen one closes its commit and returns to the session's folder.
    await openCommit(page, 'changed images')
    await sidebar(page)
      .getByRole('button', { name: `Remove ${second}` })
      .click()
    await expect(sidebar(page).getByRole('button', { name: '← Commits' })).toHaveCount(0)
    await expect(rows).toHaveCount(2)
    await expect(rows.first()).toContainText('in the first')
  } finally {
    rmSync(first, { recursive: true, force: true })
    rmSync(second, { recursive: true, force: true })
  }
})

test('changing the chosen repository closes its commit, and the Git tab shows the new one', async ({
  page,
}) => {
  const [first, second, third] = ['in the first', 'in the second', 'in the third'].map(
    repositoryChanging,
  ) as [string, string, string]
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await addRepository(page, second)
    await gitTab(page).click()
    await selectRepository(page, second).click()
    await openCommit(page, 'in the second')

    await addedFolder(page, second).click()
    const input = sidebar(page).getByLabel('Folder to look at')
    await input.fill(third)
    await input.press('Enter')
    await expect(sidebar(page).getByRole('button', { name: '← Commits' })).toHaveCount(0)
    await expect(commitList(page)).toContainText('in the third')
    await expect(selectRepository(page, third)).toHaveAttribute('aria-pressed', 'true')
  } finally {
    for (const dir of [first, second, third]) rmSync(dir, { recursive: true, force: true })
  }
})

test('a comment on a commit of an added repository names it, and choosing it chooses its repository', async ({
  page,
}) => {
  const first = repositoryChanging('in the first')
  const second = repositoryChanging('in the second')
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await addRepository(page, second)
    const marked = sidebar(page).locator('.diff-row[data-commented="true"]')
    await gitTab(page).click()
    await selectRepository(page, second).click()
    await openCommit(page, 'in the second')
    await commentOnLines(page, 'On the second.')
    await expect(marked).toHaveCount(2)
    await reviewBar(page).getByRole('button', { name: '1 comment' }).click()
    const place = reviewBar(page).getByRole('button', {
      name: new RegExp(`${basename(second)}/a\\.txt:2-3`),
    })
    await expect(place).toBeVisible()

    // A comment on the session folder's commit names no repository, and each commit marks its own.
    await selectRepository(page, first).click()
    await openCommit(page, 'in the first')
    await expect(sidebar(page).getByRole('region', { name: 'Changes in a.txt' })).toBeVisible()
    await expect(marked).toHaveCount(0)
    await commentOnLines(page, 'On the first.')
    await expect(marked).toHaveCount(2)
    await expect(reviewBar(page)).toContainText('2 comments')
    await expect(reviewBar(page)).not.toContainText(`${basename(first)}/a.txt`)

    // Choosing a comment chooses its repository and opens its commit.
    await place.click()
    await expect(selectRepository(page, second)).toHaveAttribute('aria-pressed', 'true')
    await expect(sidebar(page).locator('.git-title')).toContainText('in the second')
    await expect(marked).toHaveCount(2)
    await reviewBar(page)
      .getByRole('button', { name: /· a\.txt:2-3/ })
      .click()
    await expect(selectRepository(page, first)).toHaveAttribute('aria-pressed', 'true')
    await expect(sidebar(page).locator('.git-title')).toContainText('in the first')
    await expect(marked).toHaveCount(2)

    // With its repository gone, its commit cannot be shown: choosing it changes nothing.
    await sidebar(page)
      .getByRole('button', { name: `Remove ${second}` })
      .click()
    await place.click()
    await expect(sidebar(page).locator('.git-title')).toContainText('in the first')
    await expect(place).toBeVisible()
  } finally {
    rmSync(first, { recursive: true, force: true })
    rmSync(second, { recursive: true, force: true })
  }
})

test("a run's page chooses which repository its Git tab shows", async ({ page }) => {
  const putBack = takeSavedChanges()
  const other = repositoryChanging('in the other')
  try {
    await openFixtureChanges(page)
    await addRepository(page, other)
    await gitTab(page).click()
    await expect(commitList(page)).toBeVisible()
    await expect(commitList(page)).not.toContainText('in the other')
    await selectRepository(page, other).click()
    await openCommit(page, 'in the other')
    await expect(sidebar(page).getByRole('region', { name: 'Changes in a.txt' })).toContainText(
      'in the other',
    )
  } finally {
    rmSync(other, { recursive: true, force: true })
    putBack()
  }
})

const searchBox = (page: Page) =>
  sidebar(page).getByRole('searchbox', { name: 'Search the commits' })

async function searchCommits(page: Page, text: string) {
  await searchBox(page).fill(text)
  await searchBox(page).press('Enter')
}

// A repository of three commits, with a branch `side` of one more commit that the current branch
// does not have; one of the three says `side` too.
function repositoryWithSide(): string {
  const dir = repositoryWith(['alpha', 'beta beside', 'gamma'])
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  git('checkout', '-q', '-b', 'side')
  writeFileSync(join(dir, 'off.txt'), 'off\n')
  git('add', '-A')
  git('commit', '-q', '-m', 'off the branch')
  git('checkout', '-q', 'main')
  // A name of that commit which is not a branch's, and which a message of the current one says too.
  git('tag', 'beside', 'side')
  return dir
}

test('the Git tab offers the local branches and lists the commits of the one chosen', async ({
  page,
}) => {
  const dir = repositoryWithSide()
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await gitTab(page).click()
    const rows = commitList(page).locator('.git-commit')
    await expect(rows).toHaveCount(3)
    const branches = sidebar(page).getByRole('list', { name: 'Branches' })

    await searchBox(page).click()
    await expect(branches.getByRole('button')).toHaveCount(2)
    await expect(branches.getByRole('button', { name: /^main/ })).toContainText('checked out')
    await searchBox(page).fill('si')
    await expect(branches.getByRole('button')).toHaveCount(1)

    await branches.getByRole('button', { name: /^side/ }).click()
    await expect(branches).toHaveCount(0)
    await expect(searchBox(page)).toHaveValue('side')
    await expect(rows).toHaveCount(4)
    await expect(rows.first()).toContainText('off the branch')
    await expect(commitList(page)).not.toContainText('Named commit')
    await rows.first().click()
    await expect(sidebar(page).getByRole('group', { name: 'Changed files' })).toBeVisible()
    await sidebar(page).getByRole('button', { name: '← Commits' }).click()

    // Nothing was checked out, and emptying the box brings the current branch back.
    const head = execFileSync('git', ['branch', '--show-current'], { cwd: dir }).toString()
    expect(head.trim()).toBe('main')
    await searchBox(page).fill('')
    await expect(rows).toHaveCount(3)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a search of the Git tab shows the commit it names before the matches, and each opens with its heading', async ({
  page,
}) => {
  const dir = repositoryWithSide()
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await gitTab(page).click()
    const rows = commitList(page).locator('.git-commit')
    await expect(rows).toHaveCount(3)

    await searchCommits(page, 'beside')
    await expect(rows).toHaveCount(2)
    await expect(rows.nth(0)).toContainText('off the branch')
    await expect(rows.nth(0)).toContainText('Named commit')
    await expect(rows.nth(1)).toContainText('beta beside')
    await expect(rows.nth(1)).not.toContainText('Named commit')

    // The named commit, which is not on the branch, and a match: each with subject and time, and the
    // search is there on the way back.
    const heading = sidebar(page).locator('.git-title')
    for (const [row, subject] of [
      [0, 'off the branch'],
      [1, 'beta beside'],
    ] as const) {
      await rows.nth(row).click()
      await expect(heading).toContainText(subject)
      await expect(heading.locator('.muted')).toHaveText(/ago|now/)
      await expect(sidebar(page).getByRole('group', { name: 'Changed files' })).toBeVisible()
      await sidebar(page).getByRole('button', { name: '← Commits' }).click()
      await expect(searchBox(page)).toHaveValue('beside')
      await expect(rows).toHaveCount(2)
    }

    // Emptying the box brings the list back, with nothing to press.
    await searchBox(page).fill('')
    await expect(rows).toHaveCount(3)
    await expect(rows.nth(0)).toContainText('gamma')
    await expect(commitList(page)).not.toContainText('Named commit')

    await searchCommits(page, 'nowhere to be found')
    await expect(sidebar(page)).toContainText('No commit matches.')
    await expect(commitList(page)).toHaveCount(0)

    // A commit named whose text nothing has is the whole result.
    await searchCommits(page, 'side~0')
    await expect(rows).toHaveCount(1)
    await expect(rows.first()).toContainText('Named commit')
    await expect(sidebar(page)).not.toContainText('No commit matches.')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the matches of a search come fifty at a time, after the commit it names', async ({
  page,
}) => {
  const dir = repositoryWith(Array.from({ length: 55 }, (_, i) => `change ${i + 1}`))
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  try {
    git('checkout', '-q', '--detach')
    git('commit', '-q', '--allow-empty', '-m', 'elsewhere')
    // A tag, since the name of a branch lists the branch instead.
    git('tag', 'change')
    git('checkout', '-q', 'main')
    await startShellIn(page, dir)
    await toggle(page).click()
    await gitTab(page).click()
    const rows = commitList(page).locator('.git-commit')
    await expect(rows).toHaveCount(50)
    // A tag is named `change`, and the messages hold the word too.
    await searchCommits(page, 'change')
    await expect(rows.first()).toContainText('elsewhere')
    await expect(rows).toHaveCount(51)
    await commitList(page).getByRole('button', { name: 'Load more' }).click()
    await expect(rows).toHaveCount(56)
    await expect(rows.first()).toContainText('elsewhere')
    await expect(rows.last()).toContainText('change 1')
    await expect(commitList(page).getByRole('button', { name: 'Load more' })).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the answer to an earlier search is let go', async ({ page }) => {
  const dir = repositoryWith(['alpha', 'beta'])
  let release = () => {}
  const held = new Promise<void>((resolve) => (release = resolve))
  let answered = false
  await overrideBus(page, {
    'changes.log': async (real, params) => {
      if ((params as { query?: string }).query === 'alpha') {
        await held
        answered = true
      }
      return { result: real }
    },
  })
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await gitTab(page).click()
    const rows = commitList(page).locator('.git-commit')
    await expect(rows).toHaveCount(2)
    await searchCommits(page, 'alpha')
    await expect(sidebar(page)).toContainText('Searching the commits…')
    await searchCommits(page, 'beta')
    await expect(rows).toHaveCount(1)
    await expect(rows.first()).toContainText('beta')
    release()
    await expect.poll(() => answered).toBe(true)
    // Time for the page to take the late reply, were it to.
    await page.waitForTimeout(500)
    await expect(rows).toHaveCount(1)
    await expect(rows.first()).toContainText('beta')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('choosing another repository clears the search of the Git tab', async ({ page }) => {
  const [first, second, third] = ['in the first', 'in the second', 'in the third'].map(
    repositoryChanging,
  ) as [string, string, string]
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await addRepository(page, second)
    await gitTab(page).click()
    const rows = commitList(page).locator('.git-commit')
    await searchCommits(page, 'in the')
    await expect(rows).toHaveCount(1)

    // The chosen one chosen again, and a look at the other tab, keep the search.
    await selectRepository(page, first).click()
    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    await gitTab(page).click()
    await expect(searchBox(page)).toHaveValue('in the')
    await expect(rows).toHaveCount(1)

    await selectRepository(page, second).click()
    await expect(searchBox(page)).toHaveValue('')
    await expect(rows).toHaveCount(2)

    // What is typed and not yet searched for goes too.
    await searchBox(page).fill('half typed')
    await selectRepository(page, first).click()
    await expect(searchBox(page)).toHaveValue('')

    // Another folder in the chosen row, and removing it, are other repositories too.
    await selectRepository(page, second).click()
    await searchCommits(page, 'in the')
    await addedFolder(page, second).click()
    const input = sidebar(page).getByLabel('Folder to look at')
    await input.fill(third)
    await input.press('Enter')
    await expect(searchBox(page)).toHaveValue('')
    await expect(rows).toHaveCount(2)
    await searchCommits(page, 'third')
    await expect(rows).toHaveCount(1)
    await sidebar(page)
      .getByRole('button', { name: `Remove ${third}` })
      .click()
    await expect(searchBox(page)).toHaveValue('')
    await expect(rows).toHaveCount(2)
    await expect(rows.first()).toContainText('in the first')
  } finally {
    for (const dir of [first, second, third]) rmSync(dir, { recursive: true, force: true })
  }
})

test("typing another folder in the first row closes the commit and clears the search only while the session's folder is chosen", async ({
  page,
}) => {
  const [first, second, third, fourth] = [
    'in the first',
    'in the second',
    'in the third',
    'in the fourth',
  ].map(repositoryChanging) as [string, string, string, string]
  const back = sidebar(page).getByRole('button', { name: '← Commits' })
  const moveSessionFolder = async (folder: string) => {
    await sessionFolder(page).click()
    const input = sidebar(page).getByLabel('Folder to look at')
    await input.fill(folder)
    await input.press('Enter')
    await expect(input).toHaveCount(0)
  }
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await gitTab(page).click()
    const rows = commitList(page).locator('.git-commit')
    await searchCommits(page, 'in the')
    await expect(rows).toHaveCount(1)
    await openCommit(page, 'in the first')
    await moveSessionFolder(second)
    await expect(back).toHaveCount(0)
    await expect(searchBox(page)).toHaveValue('')
    await expect(rows).toHaveCount(2)
    await expect(rows.first()).toContainText('in the second')

    // With an added repository chosen, the tab stays where it is.
    await addRepository(page, third)
    await selectRepository(page, third).click()
    await searchCommits(page, 'in the')
    await openCommit(page, 'in the third')
    await moveSessionFolder(fourth)
    await expect(sidebar(page).locator('.git-title')).toContainText('in the third')
    await back.click()
    await expect(searchBox(page)).toHaveValue('in the')
    await expect(rows).toHaveCount(1)
  } finally {
    for (const dir of [first, second, third, fourth]) rmSync(dir, { recursive: true, force: true })
  }
})

test('a harness that drops the chosen repository closes its commit and clears the search', async ({
  page,
}) => {
  const [first, second] = ['in the first', 'in the second'].map(repositoryChanging) as [
    string,
    string,
  ]
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await addRepository(page, second)
    await gitTab(page).click()
    await selectRepository(page, second).click()
    await searchCommits(page, 'in the')
    await openCommit(page, 'in the second')

    const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
    await terminal.click()
    await page.keyboard.type('claude fix it')
    await page.keyboard.press('Enter')
    await expect(addedRows(page)).toHaveCount(0)
    await expect(sidebar(page).getByRole('button', { name: '← Commits' })).toHaveCount(0)
    await expect(searchBox(page)).toHaveValue('')
    const rows = commitList(page).locator('.git-commit')
    await expect(rows).toHaveCount(2)
    await expect(rows.first()).toContainText('in the first')
  } finally {
    for (const dir of [first, second]) rmSync(dir, { recursive: true, force: true })
  }
})

// A grey PNG of the size asked for.
function png(width: number, height: number): Buffer {
  const chunk = (type: string, data: Buffer) => {
    const body = Buffer.concat([Buffer.from(type, 'latin1'), data])
    const out = Buffer.alloc(body.length + 8)
    out.writeUInt32BE(data.length, 0)
    body.copy(out, 4)
    out.writeUInt32BE(crc32(body), body.length + 4)
    return out
  }
  const header = Buffer.alloc(13)
  header.writeUInt32BE(width, 0)
  header.writeUInt32BE(height, 4)
  // Eight bits of grey; each row starts with its filter byte.
  header[8] = 8
  const rows = Buffer.alloc((width + 1) * height, 0x80)
  for (let row = 0; row < height; row += 1) rows[row * (width + 1)] = 0
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', header),
    chunk('IDAT', deflateSync(rows)),
    chunk('IEND', Buffer.alloc(0)),
  ])
}

const svg = (width: number) =>
  [
    `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="10">`,
    `  <rect id="svg-marker" width="${width}" height="10"/>`,
    '  <script id="svg-script">window.top.svgRan = true</script>',
    '</svg>',
    '',
  ].join('\n')

// A repository whose last commit holds the files.
function repositoryHolding(files: Record<string, string | Buffer>): string {
  const dir = repository()
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  for (const [name, content] of Object.entries(files)) writeFileSync(join(dir, name), content)
  git('add', '-A')
  git('commit', '-q', '-m', 'files')
  return dir
}

// The requests the page sends from now on that read a version of a changed file.
function fileReads(page: Page): string[] {
  const sent: string[] = []
  page.on('websocket', (socket) =>
    socket.on('framesent', ({ payload }) => {
      if (String(payload).includes('changes.file')) sent.push(String(payload))
    }),
  )
  return sent
}

const fileRow = (page: Page, name: string) =>
  sidebar(page).getByRole('group', { name: 'Changed files' }).getByRole('button', { name })
const changesIn = (page: Page, path: string) =>
  sidebar(page).getByRole('region', { name: `Changes in ${path}` })
const version = (diff: Locator, side: 'Old' | 'New') =>
  diff.getByRole('figure', { name: `${side} version` })

// The version shows a picture the browser has drawn, of this size, and says its dimensions and the
// size of its file.
async function expectPicture(
  diff: Locator,
  side: 'Old' | 'New',
  width: number,
  height: number,
  bytes: number,
) {
  const shown = version(diff, side)
  await expect(shown).toContainText(`${width} × ${height}`)
  await expect(shown).toContainText(`${bytes} bytes`)
  await expect(shown.getByRole('img')).toHaveJSProperty('naturalWidth', width)
  await expect(shown.getByRole('img')).toHaveAttribute('src', /^data:image\//)
}

test('in a terminal session a changed image shows its old and new pictures', async ({ page }) => {
  const dir = repositoryHolding({
    'a.png': png(2, 3),
    'gone.png': png(4, 4),
    'icon.svg': svg(20),
    'data.bin': Buffer.from([0, 1, 2]),
  })
  const sent = fileReads(page)
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.png'), png(5, 4))
    writeFileSync(join(dir, 'new.png'), png(6, 2))
    rmSync(join(dir, 'gone.png'))
    writeFileSync(join(dir, 'icon.svg'), svg(30))
    writeFileSync(join(dir, 'data.bin'), Buffer.from([0, 3, 4]))
    await toggle(page).click()

    await fileRow(page, 'a.png').click()
    const modified = changesIn(page, 'a.png')
    await expectPicture(modified, 'Old', 2, 3, png(2, 3).length)
    await expectPicture(modified, 'New', 5, 4, png(5, 4).length)
    await expect(modified).not.toContainText('A binary file')
    expect(sent).not.toHaveLength(0)

    await fileRow(page, 'new.png').click()
    const added = changesIn(page, 'new.png')
    await expectPicture(added, 'New', 6, 2, png(6, 2).length)
    await expect(added.getByRole('figure')).toHaveCount(1)
    await expect(added).not.toContainText('A binary file')

    await fileRow(page, 'gone.png').click()
    const deleted = changesIn(page, 'gone.png')
    await expectPicture(deleted, 'Old', 4, 4, png(4, 4).length)
    await expect(deleted.getByRole('figure')).toHaveCount(1)

    // An SVG is a picture and keeps its text diff; nothing of the file is part of the page.
    await fileRow(page, 'icon.svg').click()
    const vector = changesIn(page, 'icon.svg')
    await expectPicture(vector, 'Old', 20, 10, svg(20).length)
    await expectPicture(vector, 'New', 30, 10, svg(30).length)
    await expect(vector.locator('.diff-row[data-kind="add"]').first()).toContainText('width="30"')
    await expect(page.locator('#svg-marker, #svg-script')).toHaveCount(0)
    expect(await page.evaluate(() => 'svgRan' in window)).toBe(false)

    await fileRow(page, 'data.bin').click()
    const binary = changesIn(page, 'data.bin')
    await expect(binary).toContainText('A binary file: there are no lines to show.')
    await expect(binary.getByRole('figure')).toHaveCount(0)

    // The pictures are read again when the changes are.
    await fileRow(page, 'a.png').click()
    await expectPicture(modified, 'New', 5, 4, png(5, 4).length)
    writeFileSync(join(dir, 'a.png'), png(7, 9))
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expectPicture(modified, 'New', 7, 9, png(7, 9).length)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a version of a changed image that cannot be shown says so', async ({ page }) => {
  // Making a symbolic link needs a privilege on Windows.
  test.skip(process.platform === 'win32')
  const dir = repositoryHolding({ 'broken.png': png(2, 3) })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'broken.png'), 'no picture')
    symlinkSync('a.txt', join(dir, 'link.png'))
    await toggle(page).click()

    // Bytes that are read and are no picture.
    await fileRow(page, 'broken.png').click()
    const broken = changesIn(page, 'broken.png')
    await expectPicture(broken, 'Old', 2, 3, png(2, 3).length)
    await expect(version(broken, 'New')).toContainText('This picture cannot be shown.')
    await expect(version(broken, 'Old')).not.toContainText('This picture cannot be shown.')

    // A version the host refuses to read.
    await fileRow(page, 'link.png').click()
    const linked = version(changesIn(page, 'link.png'), 'New')
    await expect(linked.getByRole('alert')).toHaveText(
      'The picture could not be read: link.png is a symbolic link',
    )
    await expect(linked.getByRole('img')).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a changed image of an added repository shows its pictures', async ({ page }) => {
  const first = repository()
  const second = repositoryHolding({ 'b.png': png(3, 3) })
  try {
    await startShellIn(page, first)
    await toggle(page).click()
    await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
    const input = sidebar(page).getByLabel('Repository to add')
    await input.fill(second)
    await input.press('Enter')
    writeFileSync(join(first, 'a.txt'), 'changed\n')
    writeFileSync(join(second, 'b.png'), png(8, 5))
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()

    const added = sidebar(page).getByRole('region', { name: basename(second), exact: true })
    const diff = added.getByRole('region', { name: 'Changes in b.png' })
    await expectPicture(diff, 'Old', 3, 3, png(3, 3).length)
    await expectPicture(diff, 'New', 8, 5, png(8, 5).length)
  } finally {
    rmSync(first, { recursive: true, force: true })
    rmSync(second, { recursive: true, force: true })
  }
})

test("a run's sidebar says a changed image is binary, and reads none of it", async ({ page }) => {
  const putBack = takeSavedChanges()
  const other = repositoryHolding({ 'b.png': png(3, 3) })
  const sent = fileReads(page)
  try {
    writeFileSync(join(other, 'b.png'), png(8, 5))
    await openFixtureChanges(page)
    await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
    const input = sidebar(page).getByLabel('Repository to add')
    await input.fill(other)
    await input.press('Enter')
    const added = sidebar(page).getByRole('region', { name: basename(other), exact: true })
    const diff = added.getByRole('region', { name: 'Changes in b.png' })
    await expect(diff).toContainText('A binary file: there are no lines to show.')
    await expect(diff.getByRole('img')).toHaveCount(0)
    // Its text files are read, for the views of whole files; a picture never is.
    expect(sent.filter((request) => request.includes('.png'))).toHaveLength(0)
  } finally {
    rmSync(other, { recursive: true, force: true })
    putBack()
  }
})

// Shows the files of the commit with this message, from the list of the Git tab.
async function openCommit(page: Page, message: string) {
  await gitTab(page).click()
  await commitList(page)
    .getByRole('button', { name: new RegExp(message) })
    .click()
}

// A repository of two commits of images: the first adds one, the second changes it and adds another.
// The file on disk then differs from both.
function repositoryOfImages(): string {
  const dir = repositoryHolding({ 'a.png': png(2, 3) })
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  writeFileSync(join(dir, 'a.png'), png(5, 4))
  writeFileSync(join(dir, 'new.png'), png(6, 2))
  git('add', '-A')
  git('commit', '-q', '-m', 'changed images')
  writeFileSync(join(dir, 'a.png'), png(7, 9))
  return dir
}

test("a commit's changed image shows its committed old and new pictures", async ({ page }) => {
  const dir = repositoryOfImages()
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await openCommit(page, 'changed images')

    await fileRow(page, 'a.png').click()
    const modified = changesIn(page, 'a.png')
    await expectPicture(modified, 'Old', 2, 3, png(2, 3).length)
    await expectPicture(modified, 'New', 5, 4, png(5, 4).length)
    await expect(modified).not.toContainText('A binary file')

    await fileRow(page, 'new.png').click()
    const added = changesIn(page, 'new.png')
    await expectPicture(added, 'New', 6, 2, png(6, 2).length)
    await expect(added.getByRole('figure')).toHaveCount(1)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('an image added by the first commit of a repository shows its picture', async ({ page }) => {
  const dir = mkdtempSync(join(tmpdir(), 'sd-git-'))
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  try {
    git('init', '-q')
    writeFileSync(join(dir, 'a.png'), png(4, 6))
    git('add', '-A')
    git('commit', '-q', '-m', 'only')
    await startShellIn(page, dir)
    await toggle(page).click()
    await openCommit(page, 'only')

    await fileRow(page, 'a.png').click()
    const diff = changesIn(page, 'a.png')
    await expectPicture(diff, 'New', 4, 6, png(4, 6).length)
    await expect(diff.getByRole('figure')).toHaveCount(1)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test("the Git tab of a run says a commit's changed image is binary, and reads none of it", async ({
  page,
}) => {
  const putBack = takeSavedChanges()
  const other = repositoryOfImages()
  const sent = fileReads(page)
  try {
    await openFixtureChanges(page)
    await sidebar(page)
      .getByRole('button', { name: /^Folder: .* Change it$/ })
      .click()
    const input = sidebar(page).getByLabel('Folder to look at')
    await input.fill(other)
    await input.press('Enter')
    await openCommit(page, 'changed images')

    await fileRow(page, 'a.png').click()
    const diff = changesIn(page, 'a.png')
    await expect(diff).toContainText('A binary file: there are no lines to show.')
    await expect(diff.getByRole('img')).toHaveCount(0)
    // Its text files are read, for the views of whole files; a picture never is.
    expect(sent.filter((request) => request.includes('.png'))).toHaveLength(0)
  } finally {
    rmSync(other, { recursive: true, force: true })
    putBack()
  }
})

// A PNG too large to be shown: a picture with more after its end.
const largePng = () => Buffer.concat([png(2, 2), Buffer.alloc(5 * 1024 * 1024)])

// An SVG too large to be shown, most of it a comment of long lines.
const largeSvg = (width: number) =>
  `${svg(width)}<!--\n${`${'x'.repeat(4095)}\n`.repeat(1300)}-->\n`

// The version says its size and shows no picture.
async function expectTooLarge(diff: Locator, side: 'Old' | 'New') {
  const shown = version(diff, side)
  await expect(shown).toContainText(/5(\.\d)? MB/)
  await expect(shown).toContainText('Too large to show.')
  await expect(shown.getByRole('img')).toHaveCount(0)
}

const openButton = (within: Locator) => within.getByRole('button', { name: 'Open', exact: true })

test('a PNG over 5 MB shows its size and an Open button, in both tabs', async ({ page }) => {
  const dir = repositoryHolding({ 'a.png': png(2, 3) })
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  try {
    writeFileSync(join(dir, 'a.png'), largePng())
    git('commit', '-q', '-a', '-m', 'grown image')
    writeFileSync(join(dir, 'a.png'), png(3, 3))
    await startShellIn(page, dir)
    await toggle(page).click()

    await fileRow(page, 'a.png').click()
    const diff = changesIn(page, 'a.png')
    await expectTooLarge(diff, 'Old')
    await expect(openButton(version(diff, 'Old'))).toBeVisible()
    await expectPicture(diff, 'New', 3, 3, png(3, 3).length)
    await expect(openButton(version(diff, 'New'))).toHaveCount(0)

    await openCommit(page, 'grown image')
    await fileRow(page, 'a.png').click()
    await expectTooLarge(diff, 'New')
    await expect(openButton(version(diff, 'New'))).toBeVisible()
    await expectPicture(diff, 'Old', 2, 3, png(2, 3).length)
    await expect(openButton(version(diff, 'Old'))).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

// The request to open is answered in the page and never reaches the host, which would start an
// application.
test('Open asks for its own version, in both tabs, and says beside it why that failed', async ({
  page,
}) => {
  const dir = repositoryHolding({ 'a.png': largePng() })
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
      encoding: 'utf8',
    }).trim()
  const asked: unknown[] = []
  const failure = 'the file could not be opened: no application'
  await overrideBus(
    page,
    {},
    {
      answers: {
        'changes.open': (params) => {
          asked.push(params)
          return { error: { code: 'unavailable', message: failure } }
        },
      },
    },
  )
  try {
    writeFileSync(join(dir, 'a.png'), Buffer.concat([largePng(), Buffer.from('2')]))
    git('commit', '-q', '-a', '-m', 'grown image')
    writeFileSync(join(dir, 'a.png'), Buffer.concat([largePng(), Buffer.from('33')]))
    await startShellIn(page, dir)
    await toggle(page).click()
    const folder = git('rev-parse', '--show-toplevel')
    const commit = git('rev-parse', 'HEAD')
    const tree = git('rev-parse', 'HEAD^{tree}')

    await fileRow(page, 'a.png').click()
    const diff = changesIn(page, 'a.png')
    const press = async (side: 'Old' | 'New') => {
      const shown = version(diff, side)
      await openButton(shown).click()
      await expect(shown.getByRole('alert')).toHaveText(failure)
    }
    await press('Old')
    await expect(version(diff, 'New').getByRole('alert')).toHaveCount(0)
    await press('New')
    expect(asked).toEqual([
      { folder: expect.any(String), path: 'a.png', at: tree },
      { folder: expect.any(String), path: 'a.png' },
    ])

    asked.length = 0
    await openCommit(page, 'grown image')
    await fileRow(page, 'a.png').click()
    await press('Old')
    await press('New')
    expect(asked).toEqual([
      { folder: expect.any(String), path: 'a.png', at: commit, parent: true },
      { folder: expect.any(String), path: 'a.png', at: commit, parent: false },
    ])
    for (const params of asked) {
      expect(realpathSync((params as { folder: string }).folder)).toBe(realpathSync(folder))
    }
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('an SVG over 5 MB shows its size and no Open button, and keeps its text diff', async ({
  page,
}) => {
  const dir = repositoryHolding({ 'big.svg': largeSvg(20) })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'big.svg'), largeSvg(30))
    await toggle(page).click()

    await fileRow(page, 'big.svg').click()
    const diff = changesIn(page, 'big.svg')
    await expectTooLarge(diff, 'Old')
    await expectTooLarge(diff, 'New')
    await expect(openButton(diff)).toHaveCount(0)
    await expect(diff.locator('.diff-row[data-kind="add"]').first()).toContainText('width="30"')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a picture of a diff opens in a viewer, which switches between old and new', async ({
  page,
}) => {
  const dir = repositoryHolding({ 'a.png': png(40, 30) })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.png'), png(3000, 2000))
    await toggle(page).click()
    await fileRow(page, 'a.png').click()
    const diff = changesIn(page, 'a.png')

    await version(diff, 'New').getByRole('img').click()
    const viewer = page.getByRole('dialog', { name: /version of a\.png/ })
    const picture = viewer.getByRole('img')
    const width = () => picture.evaluate((image: HTMLImageElement) => image.clientWidth)
    const window = page.viewportSize()!

    // Too large for the window: fitted into it with its proportions, then at its own size.
    await expect(viewer.getByRole('button', { name: 'Full size' })).toBeVisible()
    const fitted = (await picture.boundingBox())!
    expect(fitted.width).toBeLessThan(window.width)
    expect(fitted.height).toBeLessThan(window.height)
    expect(fitted.width / fitted.height).toBeCloseTo(1.5, 1)
    await picture.click()
    await expect.poll(width).toBe(3000)
    await viewer.getByRole('button', { name: 'Fit' }).click()
    await expect.poll(width).toBeLessThan(window.width)

    // The other version, in the same place and never enlarged.
    await page.keyboard.press('ArrowLeft')
    await expect(picture).toHaveAccessibleName('Old version of a.png')
    await expect.poll(width).toBe(40)
    await expect(viewer.getByRole('button', { name: 'Full size' })).toHaveCount(0)
    await viewer.getByRole('button', { name: 'New', exact: true }).click()
    await expect(picture).toHaveAccessibleName('New version of a.png')

    // A click beside the picture closes it, and the sidebar is as it was.
    await viewer.locator('.image-viewer-stage').click({ position: { x: 3, y: 3 } })
    await expect(viewer).toHaveCount(0)
    await expect(diff.getByRole('img')).toHaveCount(2)

    // So do Escape and a click beside the viewer.
    await version(diff, 'New').getByRole('img').click()
    await expect(picture).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(viewer).toHaveCount(0)
    await version(diff, 'New').getByRole('img').click()
    await expect(picture).toBeVisible()
    await page.mouse.click(2, 2)
    await expect(viewer).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

// A text of numbered lines, with some of them replaced.
const numbered = (count: number, changed: Record<number, string> = {}) =>
  Array.from(
    { length: count },
    (_, i) => `${changed[i + 1] ?? `const n${i + 1} = ${i + 1}`}\n`,
  ).join('')

const bothVersions = (page: Page, path: string) =>
  page.getByRole('dialog', { name: `Both versions of ${path}`, exact: true })
const pane = (view: Locator, side: 'a' | 'b') => view.locator(`.cm-merge-${side}`)
const markedIn = (within: Locator) => within.locator('.cm-marked-line')
const textOfRow = (diff: Locator, kind: 'add' | 'remove' | 'context') =>
  diff.locator(`.diff-row[data-kind="${kind}"] .diff-text`)
const opensView = (diff: Locator) =>
  diff.getByRole('button', { name: /^Open (side by side|file)$/ })

test('side by side: a clicked line opens both versions at it, read-only', async ({ page }) => {
  const dir = repositoryHolding({ 'long.ts': numbered(200) })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'long.ts'), numbered(200, { 150: 'const changed = 0' }))
    await toggle(page).click()
    const diff = changesIn(page, 'long.ts')
    await expect(opensView(diff)).toHaveText('Open side by side')

    await textOfRow(diff, 'add').click()
    const view = bothVersions(page, 'long.ts')
    await expect(view).toContainText(basename(dir))
    await expect(markedIn(pane(view, 'b'))).toHaveText('const changed = 0')
    await expect(markedIn(pane(view, 'b'))).toBeInViewport()
    await expect(markedIn(pane(view, 'a'))).toHaveCount(0)
    for (const side of ['Old', 'New']) {
      await expect(
        view.getByRole('textbox', { name: `${side} version of long.ts` }),
      ).toHaveAttribute('aria-readonly', 'true')
    }

    // What did not change is folded, and a click unfolds it.
    const folds = pane(view, 'b').locator('.cm-collapsedLines')
    await expect(folds).toHaveCount(2)
    await folds.last().click()
    await expect(folds).toHaveCount(1)

    await page.keyboard.press('Escape')
    await expect(view).toHaveCount(0)

    // A line that did not change is in both versions.
    await textOfRow(diff, 'context').first().click()
    await expect(markedIn(pane(view, 'a'))).toHaveText('const n147 = 147')
    await expect(markedIn(pane(view, 'b'))).toHaveText('const n147 = 147')
    await expect(markedIn(pane(view, 'b'))).toBeInViewport()
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('side by side: the button opens the first change', async ({ page }) => {
  const dir = repositoryHolding({ 'long.ts': numbered(400) })
  try {
    await startShellIn(page, dir)
    // Further apart than the window is high, so that only one of them can be in sight.
    const changed: Record<number, string> = { 350: 'const second = 0' }
    for (let line = 100; line < 200; line += 1) changed[line] = `const first${line} = 0`
    writeFileSync(join(dir, 'long.ts'), numbered(400, changed))
    await toggle(page).click()
    await opensView(changesIn(page, 'long.ts')).click()
    const view = bothVersions(page, 'long.ts')
    await expect(pane(view, 'b').getByText('const first100 = 0')).toBeInViewport()
    await expect(pane(view, 'b').getByText('const second = 0')).not.toBeInViewport()
    await expect(markedIn(view)).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('side by side: an added and a deleted file open alone', async ({ page }) => {
  // Nothing like the new file, or git would call it renamed.
  const goneText = numbered(100).replaceAll('const n', 'let gone')
  const dir = repositoryHolding({ 'gone.ts': goneText })
  try {
    await startShellIn(page, dir)
    rmSync(join(dir, 'gone.ts'))
    writeFileSync(join(dir, 'new.ts'), numbered(100))
    await toggle(page).click()

    await fileRow(page, 'new.ts').click()
    const added = changesIn(page, 'new.ts')
    await expect(opensView(added)).toHaveText('Open file')
    await textOfRow(added, 'add').nth(79).click()
    const newView = page.getByRole('dialog', { name: 'Added file: new.ts', exact: true })
    await expect(newView.getByRole('textbox', { name: 'Text of new.ts' })).toBeVisible()
    await expect(newView.locator('.cm-editor')).toHaveCount(1)
    await expect(markedIn(newView)).toHaveText('const n80 = 80')
    await expect(markedIn(newView)).toBeInViewport()

    // Escape closes an open search first, and then the view.
    const search = newView.getByRole('textbox', { name: 'Find' })
    await page.keyboard.press('ControlOrMeta+F')
    await expect(search).toBeFocused()
    await page.keyboard.press('Escape')
    await expect(search).toHaveCount(0)
    await expect(newView).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(newView).toHaveCount(0)

    await fileRow(page, 'gone.ts').click()
    const deleted = changesIn(page, 'gone.ts')
    await expect(opensView(deleted)).toHaveText('Open file')
    await textOfRow(deleted, 'remove').nth(59).click()
    const oldView = page.getByRole('dialog', { name: 'Deleted file: gone.ts', exact: true })
    await expect(oldView.locator('.cm-editor')).toHaveCount(1)
    await expect(markedIn(oldView)).toHaveText('let gone60 = 60')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test("side by side: a commit's file shows the commit's versions", async ({ page }) => {
  const dir = repositoryHolding({ 'a.ts': 'const a = 1\n' })
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  try {
    writeFileSync(join(dir, 'a.ts'), 'const a = 2\n')
    git('commit', '-q', '-a', '-m', 'second value')
    writeFileSync(join(dir, 'a.ts'), 'const a = 3\n')
    await startShellIn(page, dir)
    await toggle(page).click()
    await openCommit(page, 'second value')
    await opensView(changesIn(page, 'a.ts')).click()
    const view = bothVersions(page, 'a.ts')
    await expect(view).toContainText(basename(dir))
    await expect(pane(view, 'a').locator('.cm-content')).toContainText('const a = 1')
    await expect(pane(view, 'b').locator('.cm-content')).toContainText('const a = 2')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('side by side: a binary file, a file over 5 MB and an ended run offer none', async ({
  page,
}) => {
  const large = (first: string) => `${first}\n${`${'x'.repeat(1023)}\n`.repeat(5 * 1024)}`
  const dir = repositoryHolding({ 'data.bin': Buffer.from([0, 1, 2]), 'large.txt': large('old') })
  const sent = fileReads(page)
  // Every version asked for so far has been answered.
  let answered = 0
  page.on('websocket', (socket) =>
    socket.on('framereceived', ({ payload }) => {
      if (String(payload).includes('"base64"')) answered += 1
    }),
  )
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'data.bin'), Buffer.from([0, 3, 4]))
    writeFileSync(join(dir, 'large.txt'), large('new'))
    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')
    await toggle(page).click()
    // A file that does offer it, so that the others are not looked at before they could.
    await fileRow(page, 'a.txt').click()
    await expect(opensView(changesIn(page, 'a.txt'))).toBeVisible()

    await fileRow(page, 'data.bin').click()
    const binary = changesIn(page, 'data.bin')
    await expect(binary).toContainText('A binary file')
    await expect(opensView(binary)).toHaveCount(0)

    await fileRow(page, 'large.txt').click()
    const largeDiff = changesIn(page, 'large.txt')
    await expect(textOfRow(largeDiff, 'add')).toHaveText('new')
    await expect
      .poll(() => sent.filter((request) => request.includes('large.txt')).length)
      .toBeGreaterThanOrEqual(2)
    await expect.poll(() => answered).toBe(sent.length)
    await expect(opensView(largeDiff)).toHaveCount(0)
    await expect(largeDiff.locator('[data-opens]')).toHaveCount(0)

    await openFixtureChanges(page)
    await expect(sidebar(page)).toContainText('as saved when it ended')
    const saved = changesIn(page, 'src/render.adb')
    await textOfRow(saved, 'add').first().click()
    await expect(opensView(saved)).toHaveCount(0)
    await expect(page.getByRole('dialog')).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

const switchOf = (view: Locator) => view.getByRole('radiogroup', { name: 'How the versions show' })
const unifiedPane = (view: Locator, path: string) =>
  view.getByRole('textbox', { name: `Unified versions of ${path}` })

test('side by side: the switch shows the versions unified, and the next file opens that way', async ({
  page,
}) => {
  const dir = repositoryHolding({ 'a.ts': 'const a = 1\n', 'b.ts': 'const b = 1\n' })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.ts'), 'const a = 2\n')
    writeFileSync(join(dir, 'b.ts'), 'const b = 2\n')
    await toggle(page).click()
    await fileRow(page, 'a.ts').click()
    await opensView(changesIn(page, 'a.ts')).click()
    const view = bothVersions(page, 'a.ts')
    await expect(view.locator('.cm-editor')).toHaveCount(2)
    await expect(switchOf(view).getByRole('radio', { name: 'Side by side' })).toBeChecked()

    await switchOf(view).getByRole('radio', { name: 'Unified' }).click()
    await expect(view.locator('.cm-editor')).toHaveCount(1)
    await expect(unifiedPane(view, 'a.ts')).toHaveAttribute('aria-readonly', 'true')
    const removed = view.locator('.cm-deletedLine')
    const added = view.locator('.cm-changedLine')
    await expect(removed).toHaveText('const a = 1')
    await expect(added).toHaveText('const a = 2')
    // Both lines have the colours of the language, and the removed one is above.
    await expect(removed.locator('.tok-keyword')).toHaveText('const')
    await expect(added.locator('.tok-keyword')).toHaveText('const')
    expect((await removed.boundingBox())!.y).toBeLessThan((await added.boundingBox())!.y)
    const colour = (of: Locator) => of.evaluate((e) => getComputedStyle(e).backgroundColor)
    expect(await colour(view.locator('.cm-deletedChunk'))).toBe('rgba(239, 68, 68, 0.16)')
    expect(await colour(added)).toBe('rgba(34, 197, 94, 0.14)')
    await expect(view.getByRole('button', { name: /Accept|Reject/ })).toHaveCount(0)

    await switchOf(view).getByRole('radio', { name: 'Side by side' }).click()
    await expect(pane(view, 'a').locator('.cm-content')).toContainText('const a = 1')
    await expect(pane(view, 'b').locator('.cm-content')).toContainText('const a = 2')
    await switchOf(view).getByRole('radio', { name: 'Unified' }).click()
    await page.keyboard.press('Escape')
    await expect(view).toHaveCount(0)

    await fileRow(page, 'b.ts').click()
    await opensView(changesIn(page, 'b.ts')).click()
    const next = bothVersions(page, 'b.ts')
    await expect(switchOf(next).getByRole('radio', { name: 'Unified' })).toBeChecked()
    await expect(next.locator('.cm-editor')).toHaveCount(1)
    await expect(next.locator('.cm-deletedLine')).toHaveText('const b = 1')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

// The line of the new version nearest to the middle of what scrolls.
const middleLine = (view: Locator) =>
  view.evaluate((dialog) => {
    const scroller = dialog.querySelector('.cm-mergeView') ?? dialog.querySelector('.cm-scroller')!
    const { top, height } = scroller.getBoundingClientRect()
    const away = (line: Element) => {
      const box = line.getBoundingClientRect()
      return Math.abs(box.top + box.height / 2 - top - height / 2)
    }
    const lines = [...dialog.querySelectorAll('.cm-merge-b .cm-line')]
    return lines.reduce((a, b) => (away(b) < away(a) ? b : a)).textContent
  })

test('side by side: the switch keeps the place and the folds', async ({ page }) => {
  const dir = repositoryHolding({ 'long.ts': numbered(900) })
  try {
    await startShellIn(page, dir)
    // Lines above the place that only one version has, so that it is at another height in each view.
    const changed: Record<number, string> = { 850: 'const last = 0' }
    for (let line = 100; line < 160; line += 1) changed[line] = `const first${line} = 0`
    for (let line = 400; line < 500; line += 1) changed[line] = `const second${line} = 0`
    writeFileSync(
      join(dir, 'long.ts'),
      numbered(900, changed).replace(/(const n2\d\d = .*\n){40}/, ''),
    )
    await toggle(page).click()
    const diff = changesIn(page, 'long.ts')
    await expect(opensView(diff)).toBeVisible()
    await textOfRow(diff, 'add').filter({ hasText: 'const second450 = 0' }).click()
    const view = bothVersions(page, 'long.ts')
    const folds = view.locator('.cm-merge-b .cm-collapsedLines')
    await expect.poll(() => middleLine(view)).toBe('const second450 = 0')

    // Another place than the one it was opened at.
    await pane(view, 'b').locator('.cm-content').hover()
    await page.mouse.wheel(0, 300)
    await expect.poll(() => middleLine(view)).not.toBe('const second450 = 0')
    const place = await middleLine(view)
    for (const mode of ['Unified', 'Side by side', 'Unified']) {
      await switchOf(view).getByRole('radio', { name: mode }).click()
      await expect(view.locator('.cm-editor')).toHaveCount(mode === 'Unified' ? 1 : 2)
      await expect.poll(() => middleLine(view)).toBe(place)
    }

    // A stretch that was folded still is, and one that was unfolded is not folded again.
    await unifiedPane(view, 'long.ts').hover()
    await page.mouse.wheel(0, -10_000)
    await expect(folds.first()).toHaveText('96 unchanged lines')
    await expect(folds.first()).toBeInViewport()
    await folds.first().click()
    await expect(view.getByText('96 unchanged lines')).toHaveCount(0)
    await switchOf(view).getByRole('radio', { name: 'Side by side' }).click()
    await expect(view.locator('.cm-editor')).toHaveCount(2)
    await pane(view, 'b').locator('.cm-content').hover()
    await page.mouse.wheel(0, -10_000)
    await expect(pane(view, 'b').getByText('const n1 = 1', { exact: true })).toBeVisible()
    await page.mouse.wheel(0, 100_000)
    await expect(folds.last()).toHaveText('48 unchanged lines')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('side by side: a removed line opens the unified view at what follows it', async ({ page }) => {
  const dir = repositoryHolding({ 'long.ts': numbered(400) })
  try {
    await page.addInitScript(() => localStorage.setItem('synapse-desktop.versions-view', 'unified'))
    await startShellIn(page, dir)
    const changed: Record<number, string> = {}
    for (let line = 50; line < 150; line += 1) changed[line] = `const first${line} = 0`
    for (let line = 310; line < 360; line += 1) changed[line] = `const second${line} = 0`
    writeFileSync(join(dir, 'long.ts'), numbered(400, changed).replace('const n300 = 300\n', ''))
    await toggle(page).click()
    const diff = changesIn(page, 'long.ts')
    await expect(opensView(diff)).toBeVisible()
    await textOfRow(diff, 'remove').filter({ hasText: 'const n300 = 300' }).click()
    const view = bothVersions(page, 'long.ts')
    await expect(
      view.locator('.cm-deletedLine').filter({ hasText: 'const n300 = 300' }),
    ).toBeInViewport()
    await expect.poll(() => middleLine(view)).toBe('const n301 = 301')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('side by side: the view stays open when an earlier file changes', async ({ page }) => {
  const dir = repositoryHolding({ 'b.ts': 'const b = 1\n' })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'b.ts'), 'const b = 2\n')
    await toggle(page).click()
    // No row is chosen: it is the file shown by default.
    await opensView(changesIn(page, 'b.ts')).click()
    const view = bothVersions(page, 'b.ts')
    await expect(pane(view, 'b').locator('.cm-content')).toContainText('const b = 2')

    // The list behind it then shows the earlier file, and its diff instead.
    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')
    await expect(sidebar(page)).toContainText('2 files changed', { timeout: 15_000 })
    await expect(sidebar(page).locator('.changes-diff-title')).toContainText('a.txt')
    await expect(view).toBeVisible()
    await expect(view).toContainText(basename(dir))
    await expect(pane(view, 'a').locator('.cm-content')).toContainText('const b = 1')
    await expect(pane(view, 'b').locator('.cm-content')).toContainText('const b = 2')

    await page.keyboard.press('Escape')
    await expect(view).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('side by side: the view stays open when its file is committed', async ({ page }) => {
  const dir = repositoryHolding({ 'b.ts': 'const b = 1\n' })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'b.ts'), 'const b = 2\n')
    await toggle(page).click()
    await opensView(changesIn(page, 'b.ts')).click()
    const view = bothVersions(page, 'b.ts')
    await expect(pane(view, 'b').locator('.cm-content')).toContainText('const b = 2')

    execFileSync(
      'git',
      ['-c', 'user.name=A', '-c', 'user.email=a@example.com', 'commit', '-q', '-a', '-m', 'done'],
      { cwd: dir },
    )
    await expect(sidebar(page)).toContainText('Everything is committed.', { timeout: 15_000 })
    await expect(view).toBeVisible()
    await expect(pane(view, 'a').locator('.cm-content')).toContainText('const b = 1')
    await expect(pane(view, 'b').locator('.cm-content')).toContainText('const b = 2')

    await view.getByRole('button', { name: 'Close' }).click()
    await expect(view).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('side by side: the line numbers still choose lines for a comment', async ({ page }) => {
  const dir = repository()
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')
    await toggle(page).click()
    const diff = changesIn(page, 'a.txt')
    await expect(opensView(diff)).toBeVisible()
    await diff
      .locator('.diff-row[data-kind="add"]')
      .getByRole('button', { name: 'Choose line 2' })
      .click()
    const box = diff.getByRole('group', { name: 'Comment on the chosen lines' })
    await box.getByRole('textbox', { name: 'Comment' }).fill('Use lower case.')
    await expect(page.getByRole('dialog')).toHaveCount(0)

    // The view leaves the chosen line and the comment being written as they were.
    await textOfRow(diff, 'add').click()
    await expect(bothVersions(page, 'a.txt')).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(bothVersions(page, 'a.txt')).toHaveCount(0)
    await expect(box.getByRole('textbox', { name: 'Comment' })).toHaveValue('Use lower case.')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

const coloured = (within: Locator) => within.locator('[class*="tok-"]')
const backgroundOf = (diff: Locator, kind: 'add' | 'remove') =>
  diff
    .locator(`.diff-row[data-kind="${kind}"]`)
    .evaluate((row) => getComputedStyle(row).backgroundColor)

test('diff colours: a hunk inside a block comment is coloured as a comment', async ({ page }) => {
  const commented = (changed: string) =>
    [
      '/*',
      ...Array.from({ length: 30 }, (_, i) => (i === 20 ? changed : `about line ${i}`)),
      '*/',
      'export const a = 1',
      '',
    ].join('\n')
  const dir = repositoryHolding({ 'a.ts': commented('the const before') })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.ts'), commented('the const after'))
    await toggle(page).click()
    const diff = changesIn(page, 'a.ts')
    await expect(textOfRow(diff, 'remove').locator('.tok-comment')).toHaveText('the const before')
    await expect(textOfRow(diff, 'add').locator('.tok-comment')).toHaveText('the const after')
    await expect(diff.locator('.tok-keyword')).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('diff colours: removed and added lines keep their text and background', async ({ page }) => {
  const dir = repositoryHolding({ 'a.ts': 'const a = 1\n', 'b.txt': 'one\n' })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.ts'), "  const a = 'two' // now a text\n")
    writeFileSync(join(dir, 'b.txt'), 'two\n')
    await toggle(page).click()
    const code = changesIn(page, 'a.ts')
    await expect(textOfRow(code, 'remove').locator('.tok-keyword')).toHaveText('const')
    await expect(textOfRow(code, 'add').locator('.tok-keyword')).toHaveText('const')
    // The exact text, as `toHaveText` would let the spaces differ.
    expect(await textOfRow(code, 'remove').textContent()).toBe('const a = 1')
    expect(await textOfRow(code, 'add').textContent()).toBe("  const a = 'two' // now a text")
    const colours = [await backgroundOf(code, 'remove'), await backgroundOf(code, 'add')]

    await fileRow(page, 'b.txt').click()
    const text = changesIn(page, 'b.txt')
    await expect(textOfRow(text, 'add')).toHaveText('two')
    expect([await backgroundOf(text, 'remove'), await backgroundOf(text, 'add')]).toEqual(colours)
    expect(colours[0]).not.toBe(colours[1])
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('diff colours: a file of an unknown language stays plain', async ({ page }) => {
  const dir = repositoryHolding({ 'a.unknown': 'A : constant := 1;\n', 'b.ts': 'const b = 1\n' })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'a.unknown'), 'A : constant := 2;\n')
    writeFileSync(join(dir, 'b.ts'), 'const b = 2\n')
    await toggle(page).click()
    // Colours do show for the file beside it, so that their absence below means something.
    await fileRow(page, 'b.ts').click()
    await expect(coloured(changesIn(page, 'b.ts'))).not.toHaveCount(0)

    await fileRow(page, 'a.unknown').click()
    const diff = changesIn(page, 'a.unknown')
    // Its versions have been read by the time it can be opened.
    await expect(opensView(diff)).toBeVisible()
    await expect(textOfRow(diff, 'add')).toHaveText('A : constant := 2;')
    await expect(coloured(diff)).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test("diff colours: a commit's file is coloured in the Git tab", async ({ page }) => {
  const dir = repositoryHolding({ 'a.ts': 'const a = 1\n' })
  try {
    writeFileSync(join(dir, 'a.ts'), 'const a = 2\n')
    execFileSync(
      'git',
      [
        ...['-c', 'user.name=A', '-c', 'user.email=a@example.com'],
        ...['commit', '-q', '-a', '-m', 'second value'],
      ],
      { cwd: dir },
    )
    await startShellIn(page, dir)
    await toggle(page).click()
    await openCommit(page, 'second value')
    const diff = changesIn(page, 'a.ts')
    await expect(textOfRow(diff, 'remove').locator('.tok-number')).toHaveText('1')
    await expect(textOfRow(diff, 'add').locator('.tok-number')).toHaveText('2')
    await expect(textOfRow(diff, 'add').locator('.tok-keyword')).toHaveText('const')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('diff colours: a long diff shows and colours its first 3000 lines', async ({ page }) => {
  const dir = repositoryHolding({ 'long.ts': 'const first = 1\n' })
  try {
    await startShellIn(page, dir)
    writeFileSync(join(dir, 'long.ts'), `const first = 1\n${numbered(3009)}`)
    await toggle(page).click()
    const diff = changesIn(page, 'long.ts')
    await expect(diff.locator('.diff-row')).toHaveCount(3000)
    await expect(diff).toContainText('10 more lines are not shown.')
    await expect(textOfRow(diff, 'add').last().locator('.tok-keyword')).toHaveText('const')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
