import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { basename, join } from 'node:path'
import type { Locator } from '@playwright/test'
import { expect, test, type Page } from './fixtures.ts'
import {
  clonedRepository,
  launchCard,
  openCard,
  openLaunch,
  openSection,
  sidePanel,
  world,
} from './helpers.ts'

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
  // The shell has run a command, so the session is up: the starting point of its changes is taken
  // before the program starts, and anything written from here on is a change.
  const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
  await terminal.click()
  await page.keyboard.type('echo up-$((40+2))')
  await page.keyboard.press('Enter')
  await expect(terminal).toContainText('up-42')
}

const toggle = (page: Page) => page.getByRole('button', { name: /^Show or hide the changes/ })
const sidebar = (page: Page) => page.getByRole('complementary', { name: 'Changes' })

// Compares the session's folder with how it was when the session started, in place of its last
// commit.
async function sinceStart(page: Page) {
  const compared = sidebar(page).getByRole('group', { name: 'Compared with' })
  await compared.getByRole('button', { name: /^Since / }).click()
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
    await sinceStart(page)
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')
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

test('a branch switch in the session starts a new comparison, and switching back restores the old one', async ({
  page,
}) => {
  // main has a.txt; other also has b.txt, committed, which a checkout writes and takes away.
  const dir = mkdtempSync(join(tmpdir(), 'sd-branches-'))
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  try {
    git('init', '-q', '-b', 'main')
    writeFileSync(join(dir, 'a.txt'), 'one\n')
    git('add', '-A')
    git('commit', '-q', '-m', 'first')
    git('checkout', '-q', '-b', 'other')
    writeFileSync(join(dir, 'b.txt'), 'on other\n')
    git('add', '-A')
    git('commit', '-q', '-m', 'second')
    git('checkout', '-q', 'main')

    await startShellIn(page, dir)
    await toggle(page).click()
    await sinceStart(page)
    const again = sidebar(page).getByRole('button', { name: 'Read the changes again' })

    // A change on main.
    writeFileSync(join(dir, 'a.txt'), 'ONE\n')
    await again.click()
    await expect(sidebar(page)).toContainText('1 file changed')

    // On other the comparison starts again: b.txt, which the checkout wrote, is not a change.
    await runInShell(page, 'git checkout -q other', 'switched')
    await again.click()
    await expect(sidebar(page)).toContainText('Nothing has changed since switching to other.')
    writeFileSync(join(dir, 'c.txt'), 'new on other\n')
    await again.click()
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(
      sidebar(page).getByRole('button', { name: 'Since switching to other' }),
    ).toBeVisible()

    // Back on main, the snapshot it had: a.txt, and c.txt, which the checkout left in the folder.
    await runInShell(page, 'git checkout -q main', 'back')
    await again.click()
    await expect(
      sidebar(page).getByRole('button', { name: 'Since the session started on main' }),
    ).toBeVisible()
    await expect(sidebar(page)).toContainText('2 files changed')
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    await expect(files.getByRole('button', { name: /a\.txt/ })).toBeVisible()
    await expect(files.getByRole('button', { name: /c\.txt/ })).toBeVisible()
    await expect(files.getByRole('button', { name: /b\.txt/ })).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('commits that come in from the default branch during a session are not its changes, on a branch switched back to as well', async ({
  page,
}) => {
  const { dir, git, comeIn } = clonedRepository()
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await sinceStart(page)
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')
    const again = sidebar(page).getByRole('button', { name: 'Read the changes again' })
    const compared = sidebar(page).getByRole('group', { name: 'Compared with' })
    const files = sidebar(page).getByRole('group', { name: 'Changed files' })
    const file = (name: string) => files.getByRole('button', { name: new RegExp(name) })

    // A fast-forward to the default branch, then edits of the session's own: to a file the incoming
    // commit changed too, and a new file.
    comeIn('upstream')
    git('merge', '-q', '--ff-only', 'upstream')
    writeFileSync(join(dir, 'a.txt'), 'ONE incoming\ntwo\nTHREE own\n')
    writeFileSync(join(dir, 'own.txt'), 'written here\n')
    await again.click()
    await expect(sidebar(page)).toContainText('2 files changed')
    await expect(toggle(page)).toContainText('2')
    await expect(file('incoming\\.txt')).toHaveCount(0)
    const added = sidebar(page)
      .getByRole('region', { name: 'Changes in a.txt' })
      .locator('.diff-row[data-kind="add"]')
    await expect(added).toHaveCount(1)
    await expect(added).toContainText('THREE own')
    await file('own\\.txt').click()
    await expect(sidebar(page).getByRole('region', { name: 'Changes in own.txt' })).toContainText(
      'written here',
    )

    // What is not committed is against the last commit, whatever came in.
    git('add', 'own.txt')
    git('commit', '-q', '-m', 'own')
    await compared.getByRole('button', { name: 'Not committed' }).click()
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(file('a\\.txt')).toBeVisible()
    await compared.getByRole('button', { name: 'Since the session started' }).click()
    await expect(sidebar(page)).toContainText('2 files changed')

    // Another branch has its own comparison, which leaves out what comes in while on it.
    git('checkout', '-q', '-b', 'other')
    await again.click()
    await expect(sidebar(page)).toContainText('Nothing has changed since switching to other.')
    comeIn('upstream-later')
    git('merge', '-q', '--no-edit', 'upstream-later')
    writeFileSync(join(dir, 'other.txt'), 'written on other\n')
    await again.click()
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(file('other\\.txt')).toBeVisible()
    await expect(file('later\\.txt')).toHaveCount(0)

    // Back on main, where the same commit is merged: the snapshot main had is moved past both.
    git('checkout', '-q', 'main')
    git('merge', '-q', '--no-edit', 'upstream-later')
    await again.click()
    await expect(
      sidebar(page).getByRole('button', { name: 'Since the session started on main' }),
    ).toBeVisible()
    await expect(sidebar(page)).toContainText('3 files changed')
    await expect(toggle(page)).toContainText('3')
    for (const own of ['a\\.txt', 'own\\.txt', 'other\\.txt']) await expect(file(own)).toBeVisible()
    await expect(file('incoming\\.txt')).toHaveCount(0)
    await expect(file('later\\.txt')).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

// The line that says what a repository leaves out, and the list it shows and hides.
const leftOut = (within: Locator) => within.getByRole('button', { name: /Leaving out / })
const leftOutCommits = (within: Locator) =>
  within.getByRole('list', { name: 'Commits left out' }).getByRole('listitem')

test('the sidebar says how many commits it leaves out, and shows them, with files left to list and without', async ({
  page,
}) => {
  const { dir, git, comeIn } = clonedRepository()
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    await sinceStart(page)
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')
    await expect(leftOut(sidebar(page))).toHaveCount(0)
    const again = sidebar(page).getByRole('button', { name: 'Read the changes again' })
    const line = leftOut(sidebar(page))
    const commits = leftOutCommits(sidebar(page))

    // A fast-forward and nothing else: no file is left to list, and the line says why.
    comeIn('upstream')
    git('merge', '-q', '--ff-only', 'upstream')
    await again.click()
    await expect(line).toContainText('Leaving out 1 commit from origin/main')
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')
    await expect(line).toHaveAttribute('aria-expanded', 'false')
    await expect(commits).toHaveCount(0)

    await line.click()
    await expect(line).toHaveAttribute('aria-expanded', 'true')
    await expect(commits).toHaveCount(1)
    await expect(commits).toContainText(git('rev-parse', 'upstream').slice(0, 7))
    await expect(commits).toContainText('came in')
    await expect(commits).toContainText(/A · (just now|\d+ minutes? ago)/)
    await line.click()
    await expect(line).toHaveAttribute('aria-expanded', 'false')
    await expect(commits).toHaveCount(0)

    // With a file of the session's own, and a second commit: the open list stays open when the
    // changes are read again, newest first.
    await line.click()
    writeFileSync(join(dir, 'own.txt'), 'written here\n')
    comeIn('upstream-later')
    git('merge', '-q', '--ff-only', 'upstream-later')
    await again.click()
    await expect(line).toContainText('Leaving out 2 commits from origin/main')
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(commits).toHaveText([/came in later/, /came in/])

    // What is not committed leaves nothing out.
    const compared = sidebar(page).getByRole('group', { name: 'Compared with' })
    await compared.getByRole('button', { name: 'Not committed' }).click()
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(line).toHaveCount(0)
    await compared.getByRole('button', { name: 'Since the session started' }).click()
    await expect(line).toContainText('Leaving out 2 commits from origin/main')

    // The list holds the newest 200, and says how many more there are.
    let tip = git('rev-parse', 'upstream-later')
    for (let n = 1; n <= 199; n++) {
      tip = git('commit-tree', `${tip}^{tree}`, '-p', tip, '-m', `many ${n}`)
    }
    comeIn(tip)
    git('merge', '-q', '--ff-only', tip)
    await again.click()
    await expect(line).toContainText('Leaving out 201 commits from origin/main')
    await line.click()
    await expect(line).toHaveAttribute('aria-expanded', 'true')
    await expect(commits).toHaveCount(201)
    await expect(commits.first()).toContainText('many 199')
    await expect(commits.last()).toHaveText('and 1 more')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('with several repositories each says what it leaves out, and one without origin/HEAD leaves nothing out', async ({
  page,
}) => {
  const first = clonedRepository()
  const second = clonedRepository()
  const unset = clonedRepository()
  unset.git('symbolic-ref', '--delete', 'refs/remotes/origin/HEAD')
  try {
    await startShellIn(page, first.dir)
    await toggle(page).click()
    for (const { dir } of [second, unset]) {
      await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
      const input = sidebar(page).getByLabel('Repository to add')
      await input.fill(dir)
      await input.press('Enter')
      await expect(sidebar(page).getByRole('list', { name: 'Repositories added' })).toContainText(
        basename(dir),
      )
    }
    await sinceStart(page)
    const again = sidebar(page).getByRole('button', { name: 'Read the changes again' })
    const group = (dir: string) =>
      sidebar(page).getByRole('region', { name: basename(dir), exact: true })

    // No file is left in either repository that has a default branch: each has its own line.
    first.comeIn('upstream')
    first.git('merge', '-q', '--ff-only', 'upstream')
    second.comeIn('upstream-later')
    second.git('merge', '-q', '--ff-only', 'upstream-later')
    await again.click()
    await expect(leftOut(group(first.dir))).toContainText('Leaving out 1 commit from origin/main')
    await expect(leftOut(group(second.dir))).toContainText('Leaving out 2 commits from origin/main')
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')
    await leftOut(group(second.dir)).click()
    await expect(leftOutCommits(group(second.dir))).toHaveCount(2)
    await expect(leftOutCommits(group(first.dir))).toHaveCount(0)

    // Without origin/HEAD what a fast-forward brings is a change, and there is no line.
    unset.comeIn('upstream')
    unset.git('merge', '-q', '--ff-only', 'upstream')
    await again.click()
    await expect(group(unset.dir)).toContainText('incoming.txt')
    await expect(leftOut(group(unset.dir))).toHaveCount(0)
    await expect(leftOut(sidebar(page))).toHaveCount(2)
  } finally {
    for (const { dir } of [first, second, unset]) rmSync(dir, { recursive: true, force: true })
  }
})

// A repository with the commits it is given, each a file written with its message as content.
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

test('on a page that is not a terminal the sidebar says changes are shown for a session', async ({
  page,
}) => {
  await page.goto('/')
  await toggle(page).click()
  await expect(sidebar(page)).toContainText('Changes are shown for a terminal session')
})

test("a run's changes are everything it changed in its folder, and a repository can be added to them", async ({
  page,
}) => {
  const other = repository()
  try {
    // Changed before it is added: the run's start in it is its last commit.
    writeFileSync(join(other, 'a.txt'), 'one\nchanged before\nthree\n')

    await page.goto('/')
    await openSection(page, 'Executions')
    await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
    await expect(page.getByRole('heading', { level: 1, name: 'exec-fixture1' })).toBeVisible()
    await expect(sidebar(page)).toHaveCount(0)

    // The toggle opens the changes of the whole run, from its start to its end.
    await toggle(page).click()
    await expect(sidebar(page)).toContainText('3 files changed')
    await expect(toggle(page)).toContainText('3')
    // A run has its changes only: there is no Git tab, no step to choose, and its lines cannot be
    // chosen for a review, since it has no terminal to send one to.
    await expect(sidebar(page).getByRole('tab')).toHaveCount(0)
    await expect(sidebar(page).getByRole('group', { name: 'Compared with' })).toHaveCount(0)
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
    await expect(own.getByRole('button', { name: /project/ }).first()).toContainText('3 files')
    await expect(
      added.getByRole('button', { name: new RegExp(basename(other)) }).first(),
    ).toContainText('1 file')
    await expect(added).toContainText('changed before')
    await expect(toggle(page)).toContainText('4')

    // The run is over, so what is changed in the added repository from now on is not its change.
    writeFileSync(join(other, 'later.txt'), 'after the end\n')
    await sidebar(page).getByRole('button', { name: 'Read the changes again' }).click()
    await expect(
      added.getByRole('button', { name: new RegExp(basename(other)) }).first(),
    ).toContainText('1 file')
    await expect(added).not.toContainText('later.txt')
  } finally {
    rmSync(other, { recursive: true, force: true })
  }
})

test("a run's folder is changed to a linked worktree, and changed back, leaving the run's own record as it was", async ({
  page,
}) => {
  const project = world().project
  const worktree = mkdtempSync(join(tmpdir(), 'sd-worktree-'))
  const plain = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  const clean = repositoryWith(['first'])
  const git = (folder: string, ...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: folder,
      encoding: 'utf8',
    })
  const refsUnder = (prefix: string) =>
    git(project, 'for-each-ref', '--format=%(refname) %(objectname)', prefix)
      .split('\n')
      .filter((line) => line !== '')
  const appRefs = () => refsUnder('refs/synapse/desktop/exec-fixture1/')
  // What the run itself keeps: the engine's refs, and what the command line says it changed.
  const runKeeps = () => ({
    refs: refsUnder('refs/synapse/runs/exec-fixture1/'),
    changes: execFileSync('synapse-pipeline', ['changes', 'exec-fixture1', '--format', 'json'], {
      encoding: 'utf8',
    }),
  })
  const openChanges = async () => {
    await openSection(page, 'Executions')
    await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
    await expect(page.getByRole('heading', { level: 1, name: 'exec-fixture1' })).toBeVisible()
    await toggle(page).click()
  }
  const folder = sidebar(page).getByRole('button', { name: /^Folder: .* Change it$/ })
  const files = sidebar(page).getByRole('group', { name: 'Changed files' })
  const again = sidebar(page).getByRole('button', { name: 'Read the changes again' })
  try {
    // A linked worktree of the run's repository, with one change committed and one not.
    git(project, 'worktree', 'add', '-q', '--detach', worktree)
    writeFileSync(join(worktree, 'committed.txt'), 'committed before the move\n')
    git(worktree, 'add', 'committed.txt')
    git(worktree, 'commit', '-q', '-m', 'in the worktree')
    writeFileSync(join(worktree, 'notes.txt'), 'changed in the worktree\n')
    const before = runKeeps()
    expect(before.refs).toHaveLength(2)

    await page.goto('/')
    await openChanges()
    await expect(sidebar(page)).toContainText('3 files changed')

    // Added with the +, it has refs of the app's own, and removing it leaves none.
    await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
    const toAdd = sidebar(page).getByLabel('Repository to add')
    await toAdd.fill(worktree)
    await toAdd.press('Enter')
    await expect(
      sidebar(page).getByRole('region', { name: basename(worktree), exact: true }),
    ).toContainText('notes.txt')
    await expect.poll(() => appRefs().length).toBe(2)
    await sidebar(page)
      .getByRole('button', { name: `Remove ${worktree}` })
      .click()
    await expect.poll(appRefs).toEqual([])
    await expect(sidebar(page)).toContainText('3 files changed')
    expect(runKeeps()).toEqual(before)

    // A folder that is not in a repository is refused, and the view stays where it was.
    await folder.click()
    const input = sidebar(page).getByLabel('Folder to look at')
    await input.fill(plain)
    await input.press('Enter')
    await expect(sidebar(page).getByRole('alert')).toContainText('not in a git repository')
    await input.press('Escape')
    await expect(folder).toContainText(project)
    await expect(sidebar(page)).toContainText('3 files changed')

    // Moved to the worktree, its changes are shown in place of the run's own: what was not
    // committed there, and not what was.
    await folder.click()
    await input.fill(worktree)
    await input.press('Enter')
    await expect(folder).toContainText(worktree)
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(files.getByRole('button', { name: /notes\.txt/ })).toBeVisible()
    await expect(sidebar(page).getByRole('region', { name: 'Changes in notes.txt' })).toContainText(
      'changed in the worktree',
    )
    await expect(sidebar(page)).not.toContainText('committed.txt')
    for (const own of ['render.adb', 'fresh.adb', 'result.txt']) {
      await expect(sidebar(page)).not.toContainText(own)
    }
    expect(runKeeps()).toEqual(before)

    // The run is over, so what is written there from now on is not its change.
    writeFileSync(join(worktree, 'later.txt'), 'after the end\n')
    await again.click()
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(sidebar(page)).not.toContainText('later.txt')

    // The choice is kept for the run: a page loaded again reads the same folder.
    await page.reload()
    await openChanges()
    await expect(folder).toContainText(worktree)
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(files.getByRole('button', { name: /notes\.txt/ })).toBeVisible()
    await expect(sidebar(page)).not.toContainText('later.txt')

    // A folder with nothing changed since the move: that is said of what is shown, not of the run.
    await folder.click()
    await input.fill(clean)
    await input.press('Enter')
    await expect(folder).toContainText(clean)
    await expect(sidebar(page)).toContainText('Nothing has changed in the folders shown.')
    await expect(sidebar(page)).not.toContainText('This run has changed nothing.')

    // The run's own folder typed again shows what the run recorded.
    await folder.click()
    await input.fill(project)
    await input.press('Enter')
    await expect(folder).toContainText(project)
    await expect(sidebar(page)).toContainText('3 files changed')
    await expect(
      sidebar(page)
        .getByRole('region', { name: 'Changes in src/render.adb' })
        .locator('.diff-row[data-kind="add"]'),
    ).toContainText('True')
    await expect(sidebar(page)).not.toContainText('notes.txt')
    expect(runKeeps()).toEqual(before)
  } finally {
    // The fixture run's repository is shared: neither the app's refs nor the worktree stay in it.
    for (const line of appRefs()) git(project, 'update-ref', '-d', line.split(' ')[0]!)
    rmSync(worktree, { recursive: true, force: true })
    git(project, 'worktree', 'prune')
    rmSync(plain, { recursive: true, force: true })
    rmSync(clean, { recursive: true, force: true })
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

  // The file in the activity is the file of the patch, though one has its whole path.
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
    await sinceStart(page)
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')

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
      await sinceStart(page)
      await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')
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
    // The shell starts where there is no repository, so that the session's starting point is
    // there only once the claude's conversation is found and its folder is snapshotted.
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
    await sinceStart(page)
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')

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
    // The claude edits a.txt; what it wrote is put in the file once its folder is the starting point.
    await page.keyboard.type(`cd '${dir}' && claude edit it`)
    await page.keyboard.press('Enter')
    await sinceStart(page)
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')
    writeFileSync(join(dir, 'a.txt'), 'one\nTWO\nthree\n')
    // Compared with the last commit, as a person may have left it.
    await sidebar(page).getByRole('button', { name: 'Not committed' }).click()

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

test('what is not committed is shown first, whatever was changed before the session started', async ({
  page,
}) => {
  const dir = repository()
  // Changed before the session, and not committed.
  writeFileSync(join(dir, 'a.txt'), 'one\nchanged before\nthree\n')
  try {
    await startShellIn(page, dir)
    await toggle(page).click()
    const compared = sidebar(page).getByRole('group', { name: 'Compared with' })
    await expect(compared.getByRole('button')).toHaveText([
      'Not committed',
      'Since the session started',
    ])
    await expect(compared.getByRole('button', { name: 'Not committed' })).toHaveAttribute(
      'aria-pressed',
      'true',
    )
    await expect(sidebar(page)).toContainText('1 file changed')
    await expect(sidebar(page).getByRole('region', { name: 'Changes in a.txt' })).toContainText(
      'changed before',
    )

    await compared.getByRole('button', { name: 'Since the session started' }).click()
    await expect(sidebar(page)).toContainText('Nothing has changed since this session started.')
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
    await input.press('Enter')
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
