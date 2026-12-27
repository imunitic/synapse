import type { Locator, Page } from '@playwright/test'
import { expect, test } from './fixtures.ts'
import { sidePanel } from './helpers.ts'

test('the rail opens the documentation, and a chapter loads in the same tab', async ({ page }) => {
  await page.goto('/')
  const button = page.getByRole('button', { name: 'Documentation', exact: true })
  await button.click()
  await expect(button).toHaveAttribute('aria-pressed', 'true')

  const shown = page.locator('.page-slot:not([hidden])')
  const tabs = page.getByRole('tab', { name: 'Documentation', exact: true })
  await expect(tabs).toHaveCount(1)
  await expect(
    shown.getByRole('heading', { level: 1, name: 'Synapse documentation' }),
  ).toBeVisible()

  // The first page is in no section, so the panel lists them all.
  const panel = sidePanel(page)
  await expect(panel.getByRole('heading', { level: 2 })).toHaveText(['User guide', 'CLI'])

  const chapter = panel.getByRole('navigation', { name: 'User guide' }).getByRole('button').nth(1)
  const title = await chapter.innerText()
  await chapter.click()
  await expect(chapter).toHaveAttribute('aria-current', 'true')
  await expect(shown.getByRole('heading', { level: 1, name: title })).toBeVisible()
  await expect(panel.getByRole('heading', { level: 2 })).toHaveText(['User guide'])
  await expect(tabs).toHaveCount(1)
})

// The documentation opened at a chapter of the user guide, with the page it shows.
const CODE_PAGE = 'Synapse Pipeline'

async function openChapter(page: Page, name: string) {
  await page.goto('/')
  await page.getByRole('button', { name: 'Documentation', exact: true }).click()
  await sidePanel(page)
    .getByRole('navigation', { name: 'User guide' })
    .getByRole('button', { name, exact: true })
    .click()
  return page.locator('.page-slot:not([hidden])')
}

// Scrolls as a person does. The page goes back to the place last gone to when an image loads, until
// it sees input, which a scroll by script alone does not give.
async function scrollByHand(slot: Locator, top: number) {
  await slot.evaluate((el, to) => {
    el.dispatchEvent(new WheelEvent('wheel'))
    el.scrollTop = to
  }, top)
}

// Past the end of any page, which stops at the bottom.
const BOTTOM = 1_000_000

test('a page shows its images, and a link to a heading lands on it', async ({ page }) => {
  const shown = await openChapter(page, 'Brain')
  const image = shown.getByRole('img', { name: 'The list of the brain', exact: false })
  await expect
    .poll(() => image.evaluate((img: HTMLImageElement) => img.naturalWidth))
    .toBeGreaterThan(0)
  await expect(shown.locator('figure').first()).toBeVisible()
  await expect(shown.locator('.docs-crumb')).toHaveText('User guide / The app')

  await shown.getByRole('article').getByRole('link', { name: 'settings', exact: true }).click()
  await expect(shown.getByRole('heading', { level: 1, name: 'Settings' })).toBeAttached()
  await expect(shown.getByRole('heading', { name: 'Brain', exact: true })).toBeInViewport()
  await expect(shown.getByRole('heading', { level: 1 })).not.toBeInViewport()
  await expect(page.getByRole('tab', { name: 'Documentation', exact: true })).toHaveCount(1)

  const onPage = shown.getByRole('navigation', { name: 'On this page' })
  const first = onPage.getByRole('button').first()
  await first.click()
  await expect(first).toHaveAttribute('aria-current', 'location')
  await scrollByHand(page.locator('.page-slot:not([hidden])'), BOTTOM)
  await expect(onPage.getByRole('button').last()).toHaveAttribute('aria-current', 'location')
})

test('previous and next walk the chapters of the section', async ({ page }) => {
  const shown = await openChapter(page, 'Brain')
  const pager = shown.getByRole('navigation', { name: 'Previous and next' })
  const title = shown.getByRole('heading', { level: 1 })
  const started = await title.innerText()

  await pager.getByRole('button', { name: /^Next/ }).click()
  await expect(title).not.toHaveText(started)
  await pager.getByRole('button', { name: /^Previous/ }).click()
  await expect(title).toHaveText(started)
})

test('Wide is off at first and survives a reload, on every page', async ({ page }) => {
  // Wider than the reading column, so that Wide has room to take.
  await page.setViewportSize({ width: 1600, height: 900 })
  let shown = await openChapter(page, 'Brain')
  const wide = page.getByRole('switch', { name: 'Wide page' })
  await expect(wide).toHaveAttribute('aria-checked', 'false')
  const width = () => shown.locator('.docs-column').evaluate((el) => el.clientWidth)
  const narrow = await width()
  await wide.click()
  await expect(wide).toHaveAttribute('aria-checked', 'true')
  expect(await width()).toBeGreaterThan(narrow)

  await page.reload()
  shown = await openChapter(page, 'Settings')
  await expect(wide).toHaveAttribute('aria-checked', 'true')
  expect(await width()).toBeGreaterThan(narrow)
})

test('Developer opens the documentation site and leaves the app where it is', async ({
  page,
  context,
}) => {
  await context.route('https://imunitic.github.io/**', (route) =>
    route.fulfill({ contentType: 'text/html', body: '<title>Developer</title>' }),
  )
  const shown = await openChapter(page, 'Brain')
  const address = page.url()
  const opened = page.waitForEvent('popup')
  await shown.getByRole('link', { name: 'Developer', exact: true }).click()
  const popup = await opened
  await expect(popup).toHaveURL('https://imunitic.github.io/synapse/developer/')
  await popup.close()
  expect(page.url()).toBe(address)
  await expect(shown.getByRole('heading', { level: 1 })).toBeVisible()
})

test('code blocks are coloured and copied whole', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write'])
  await page.goto('/')
  await page.getByRole('button', { name: 'Documentation', exact: true }).click()
  await sidePanel(page)
    .getByRole('navigation', { name: 'CLI' })
    .getByRole('button', { name: CODE_PAGE, exact: true })
    .click()
  const block = page.locator('.page-slot:not([hidden]) .code-block:has(.tok-string)').first()
  await expect(block).toBeVisible()
  const code = await block.locator('pre').innerText()
  await block.hover()
  await block.getByRole('button', { name: 'Copy the code' }).click()
  await expect
    .poll(() => page.evaluate(() => navigator.clipboard.readText()))
    .toBe(code.replace(/\n$/, ''))
})

test('back, forward and first page walk the places gone through', async ({ page }) => {
  const shown = await openChapter(page, 'Brain')
  const title = shown.getByRole('heading', { level: 1 })
  const slot = page.locator('.page-slot:not([hidden])')
  const position = () => slot.evaluate((el) => el.scrollTop)
  const button = (name: string) => shown.getByRole('button', { name, exact: true })
  await expect(title).toHaveText('Brain')
  await expect(button('Forward')).toBeDisabled()

  await scrollByHand(slot, 200)
  await shown.getByRole('article').getByRole('link', { name: 'settings', exact: true }).click()
  await expect(title).toHaveText('Settings')
  await expect.poll(position).toBeGreaterThan(0)
  const left = await position()

  await button('Back').click()
  await expect(title).toHaveText('Brain')
  await expect.poll(position).toBe(200)
  await button('Forward').click()
  await expect(title).toHaveText('Settings')
  await expect.poll(position).toBe(left)

  // A jump on the page is a place too.
  await shown.getByRole('navigation', { name: 'On this page' }).getByRole('button').last().click()
  await expect.poll(position).not.toBe(left)
  await button('Back').click()
  await expect.poll(position).toBe(left)

  await button('First page').click()
  await expect(title).toHaveText('Synapse documentation')
  await expect(button('Forward')).toBeDisabled()
})

test('the documentation opens where it was left', async ({ page }) => {
  let shown = await openChapter(page, 'Brain')
  const slot = page.locator('.page-slot:not([hidden])')
  const position = () => slot.evaluate((el) => el.scrollTop)
  const chapter = () =>
    sidePanel(page)
      .getByRole('navigation', { name: 'User guide' })
      .getByRole('button', { name: 'Brain', exact: true })
  const button = page.getByRole('button', { name: 'Documentation', exact: true })
  const atBrain = async () => {
    await expect(shown.getByRole('heading', { level: 1, name: 'Brain' })).toBeAttached()
    await expect.poll(position).toBe(300)
    await expect(chapter()).toHaveAttribute('aria-current', 'true')
  }
  await scrollByHand(slot, 300)

  // Another tab over it, and back to it.
  await page.getByRole('button', { name: 'Home', exact: true }).click()
  await page.getByRole('tab', { name: 'Documentation', exact: true }).click()
  await expect.poll(position).toBe(300)

  await page.getByRole('button', { name: 'Close Documentation' }).click()
  await expect(shown.locator('.docs-view')).toHaveCount(0)
  await button.click()
  await atBrain()

  await page.reload()
  await button.click()
  shown = page.locator('.page-slot:not([hidden])')
  await atBrain()
})

test('a position below images that load late is returned to', async ({ page }) => {
  const shown = await openChapter(page, 'Brain')
  const slot = page.locator('.page-slot:not([hidden])')
  const position = () => slot.evaluate((el) => el.scrollTop)
  const images = shown.getByRole('article').locator('img')
  const loaded = () =>
    images.evaluateAll((all) => all.every((img) => (img as HTMLImageElement).naturalWidth > 0))
  await expect.poll(loaded).toBe(true)
  await scrollByHand(slot, BOTTOM)
  const bottom = await position()
  // The position is kept on the scroll event, which comes after the scroll.
  await expect
    .poll(() => page.evaluate(() => localStorage.getItem('synapse-desktop.docs-place')))
    .toContain(`"scroll":${bottom}`)

  await page.route(/\.png/, async (route) => {
    if (route.request().resourceType() === 'image') {
      await new Promise((resolve) => setTimeout(resolve, 500))
    }
    await route.continue()
  })
  await page.reload()
  // Without scroll anchoring, as in a webview that has none.
  await page.addStyleTag({ content: '* { overflow-anchor: none !important }' })
  await page.getByRole('button', { name: 'Documentation', exact: true }).click()
  await expect.poll(loaded).toBe(true)
  await expect.poll(position).toBe(bottom)
})

test('a heading below images that load late is gone to', async ({ page }) => {
  await page.route(/\.png/, async (route) => {
    if (route.request().resourceType() === 'image') {
      await new Promise((resolve) => setTimeout(resolve, 500))
    }
    await route.continue()
  })
  const shown = await openChapter(page, 'Brain')
  // Without scroll anchoring, as in a webview that has none.
  await page.addStyleTag({ content: '* { overflow-anchor: none !important }' })
  await shown.getByRole('searchbox', { name: 'Search the docs' }).fill('Use views and reports')
  await shown.locator('.docs-results').getByRole('button').first().click()
  const heading = shown.getByRole('heading', { name: 'Use views and reports' })
  const images = shown.getByRole('article').locator('img')
  await expect
    .poll(() =>
      images.evaluateAll((all) => all.every((img) => (img as HTMLImageElement).naturalWidth > 0)),
    )
    .toBe(true)
  // How far going to the heading again would still scroll.
  const off = () =>
    heading.evaluate((element) => {
      const slot = element.closest('.page-slot')!
      const before = slot.scrollTop
      element.scrollIntoView()
      const moved = slot.scrollTop - before
      slot.scrollTop = before
      return moved
    })
  await expect.poll(off).toBe(0)
})

test('search finds a phrase and opens its page at the heading, in the same tab', async ({
  page,
}) => {
  const shown = await openChapter(page, 'Brain')
  const title = shown.getByRole('heading', { level: 1 })
  const box = shown.getByRole('searchbox', { name: 'Search the docs' })
  const results = shown.locator('.docs-results')

  await box.fill('no such words anywhere')
  await expect(results.getByRole('status')).toHaveText('No matches')
  await box.press('Escape')
  await expect(results).toHaveCount(0)

  // The heading "Other readers" of the user guide's first page, well under its top.
  await box.fill('want to change the app itself')
  const match = results.getByRole('button', { name: /Other readers/ })
  await expect(match.locator('mark')).toHaveText('want to change the app itself')
  await match.click()
  await expect(results).toHaveCount(0)
  await expect(title).toHaveText('Synapse Desktop')
  await expect(shown.getByRole('heading', { name: 'Other readers' })).toBeInViewport()
  await expect(page.getByRole('tab', { name: 'Documentation', exact: true })).toHaveCount(1)

  // Enter opens the first match, and back returns from it.
  await box.fill('Settings')
  await expect(results.getByRole('button').first()).toContainText('Settings')
  await box.press('Enter')
  await expect(title).toHaveText('Settings')
  await shown.getByRole('button', { name: 'Back', exact: true }).click()
  await expect(title).toHaveText('Synapse Desktop')

  // Leaving the box puts the matches away.
  await box.click()
  await expect(results).toBeVisible()
  // Outside them: on the tab, which they do not cover.
  await page.getByRole('tab', { name: 'Documentation', exact: true }).click()
  await expect(results).toHaveCount(0)
})

test('every section stays in the top bar of a narrow window', async ({ page }) => {
  await page.setViewportSize({ width: 800, height: 600 })
  const shown = await openChapter(page, 'Brain')
  const sections = shown.getByRole('navigation', { name: 'Documentation sections' })
  const inView = async () => {
    const bar = (await shown.locator('.docs-bar').boundingBox())!
    const row = (await sections.boundingBox())!
    expect(row.y + row.height).toBeLessThanOrEqual(bar.y + bar.height)
    for (const name of ['User guide', 'CLI', 'Developer']) {
      const section = sections.getByText(name, { exact: true })
      await expect(section).toBeInViewport({ ratio: 1 })
    }
    await expect(shown.getByRole('searchbox', { name: 'Search the docs' })).toBeInViewport({
      ratio: 1,
    })
    await expect(shown.getByRole('switch', { name: 'Wide page' })).toBeInViewport({ ratio: 1 })
  }
  // The app shuts the side panel when the window turns narrow, and opening the documentation
  // opens it again. Open, it leaves the page less.
  await expect(sidePanel(page)).toBeVisible()
  await inView()
  await page.setViewportSize({ width: 900, height: 600 })
  await inView()
  // As wide as it goes, at the narrowest window, it leaves the page least.
  await page.setViewportSize({ width: 800, height: 600 })
  const handle = page.getByRole('separator', { name: 'Resize the side panel' })
  for (let press = 0; press < 4; press++) await handle.press('Shift+ArrowRight')
  await inView()
  await page.setViewportSize({ width: 1001, height: 600 })
  await expect(sidePanel(page)).toBeVisible()
  await inView()
})

test('the words of a table stay whole', async ({ page }) => {
  await page.setViewportSize({ width: 1440, height: 900 })
  const shown = await openChapter(page, 'The Vault')
  await expect(shown.getByRole('table').first()).toBeVisible()
  // The words of the tables that are set over more than one line. A line may end at a hyphen or a
  // slash.
  const broken = () =>
    shown.getByRole('table').evaluateAll((tables) => {
      const split: string[] = []
      for (const cell of tables.flatMap((table) => [...table.querySelectorAll('th, td')])) {
        const texts = document.createTreeWalker(cell, NodeFilter.SHOW_TEXT)
        for (let text = texts.nextNode(); text; text = texts.nextNode()) {
          for (const word of text.textContent!.matchAll(/[^\s/-]+/g)) {
            const range = document.createRange()
            range.setStart(text, word.index)
            range.setEnd(text, word.index + word[0].length)
            if (range.getClientRects().length > 1) split.push(word[0])
          }
        }
      }
      return split
    })
  for (const width of [1440, 800]) {
    await page.setViewportSize({ width, height: 900 })
    expect(await broken()).toEqual([])
  }
})
