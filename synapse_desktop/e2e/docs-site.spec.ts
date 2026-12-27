// The documentation site as `docs/generate-site.sh` builds it: the Wide and theme switches kept
// from page to page, "On this page", the narrower layouts and the search. It takes the site in
// DOCS_SITE_DIR, or else builds it, and is skipped where neither can be had.

import { spawnSync } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs'
import { createServer, type Server } from 'node:http'
import type { AddressInfo } from 'node:net'
import { tmpdir } from 'node:os'
import { extname, join, resolve, sep } from 'node:path'
import { expect, test, type Page } from '@playwright/test'

const given = process.env.DOCS_SITE_DIR
const canBuild = ['mdbook', 'gnatdoc', 'alr', 'cargo'].every(
  (tool) => spawnSync(tool, ['--version']).status === 0,
)

test.skip(!given && !canBuild, 'the tools that build the site are not installed')

const TYPES: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css',
  '.js': 'text/javascript',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
}

let built: string | undefined
let server: Server | undefined
let origin = ''

test.beforeAll(async () => {
  test.setTimeout(600_000)
  let site = given === undefined ? '' : resolve(given)
  if (given === undefined) {
    built = mkdtempSync(join(tmpdir(), 'docs-site-'))
    site = built
    const script = resolve(import.meta.dirname, '..', '..', 'docs', 'generate-site.sh')
    const run = spawnSync('bash', [script, site], { encoding: 'utf8' })
    expect(run.status, run.stderr).toBe(0)
  }
  server = createServer((request, response) => {
    const path = decodeURIComponent(new URL(request.url ?? '/', 'http://site').pathname)
    let file = join(site, path)
    if (file !== site && !file.startsWith(site + sep)) file = site
    if (existsSync(file) && statSync(file).isDirectory()) file = join(file, 'index.html')
    if (!existsSync(file)) {
      response.writeHead(404).end()
      return
    }
    response.writeHead(200, { 'content-type': TYPES[extname(file)] ?? 'application/octet-stream' })
    response.end(readFileSync(file))
  })
  await new Promise<void>((done) => server!.listen(0, '127.0.0.1', done))
  origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`
})

test.afterAll(() => {
  server?.closeAllConnections()
  server?.close()
  if (built !== undefined) rmSync(built, { recursive: true, force: true })
})

test.use({ viewport: { width: 1600, height: 800 }, colorScheme: 'light' })

const open = (page: Page, path: string) => page.goto(`${origin}/${path}`)
const wide = (page: Page) => page.getByRole('switch', { name: 'Wide' })
const column = (page: Page) =>
  page.locator('#mdbook-content').evaluate((element) => element.getBoundingClientRect().width)
const background = (page: Page) =>
  page.locator('body').evaluate((element) => getComputedStyle(element).backgroundColor)
const onThisPage = (page: Page) => page.getByRole('navigation', { name: 'On this page' })

test('Wide is off at first, and one choice for every page', async ({ page }) => {
  await open(page, 'user/vault.html')
  await expect(wide(page)).toHaveAttribute('aria-checked', 'false')
  expect(await column(page)).toBe(760)
  await wide(page).click()
  await expect(wide(page)).toHaveAttribute('aria-checked', 'true')
  expect(await column(page)).toBeGreaterThan(1000)

  // Another book of the site, and then the top page.
  await page
    .getByRole('navigation', { name: 'Sections' })
    .getByRole('link', { name: 'CLI' })
    .click()
  await expect(wide(page)).toHaveAttribute('aria-checked', 'true')
  expect(await column(page)).toBeGreaterThan(1000)
  await open(page, 'index.html')
  await expect(wide(page)).toHaveAttribute('aria-checked', 'true')

  await wide(page).click()
  await open(page, 'user/vault.html')
  await expect(wide(page)).toHaveAttribute('aria-checked', 'false')
  expect(await column(page)).toBe(760)
})

test('the theme follows the system, and the button keeps its choice', async ({ page }) => {
  await open(page, 'user/vault.html')
  const light = await background(page)
  await page.getByRole('button', { name: 'Dark' }).click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
  expect(await background(page)).not.toBe(light)
  await open(page, 'developer/index.html')
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
  await page.getByRole('button', { name: 'Light' }).click()
  expect(await background(page)).toBe(light)

  await page.evaluate(() => localStorage.clear())
  await page.emulateMedia({ colorScheme: 'dark' })
  await page.reload()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
})

test('"On this page" lists the headings and marks the one being read', async ({ page }) => {
  await open(page, 'user/vault.html')
  const links = onThisPage(page).getByRole('link')
  const headings = await page.locator('main h2, main h3').allTextContents()
  expect(headings.length).toBeGreaterThan(3)
  await expect(links).toHaveText(headings)
  const current = onThisPage(page).locator('[aria-current]')
  await expect(current).toHaveText(headings[0]!)

  await links.nth(2).click()
  await expect(current).toHaveText(headings[2]!)
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight))
  await expect(current).toHaveText(headings.at(-1)!)
  await page.evaluate(() => window.scrollTo(0, 0))
  await expect(current).toHaveText(headings[0]!)
})

test('a page names its section and chapter group, and leads to its neighbours', async ({
  page,
}) => {
  await open(page, 'user/vault.html')
  await expect(page.locator('.crumb')).toHaveText('User guide / The app')
  const sections = page.getByRole('navigation', { name: 'Sections' })
  await expect(sections.locator('[aria-current]')).toHaveText('User guide')
  await expect(page.locator('.chapters a.active')).toHaveText('Vault and notes')
  const pager = page.getByRole('navigation', { name: 'Previous and next' })
  await expect(pager.getByRole('link', { name: /Previous/ })).toContainText('Links into the app')
  await pager.getByRole('link', { name: /Next/ }).click()
  await expect(page.locator('.chapters a.active')).toHaveText('Brain')
})

test('the search finds a page and opens it', async ({ page }) => {
  await open(page, 'user/index.html')
  await page.getByRole('button', { name: 'Search the docs' }).click()
  await page.getByRole('searchbox', { name: 'Search this section' }).pressSequentially('Outline')
  await page
    .locator('#mdbook-searchresults')
    .getByRole('link', { name: /Vault and notes/ })
    .first()
    .click()
  await expect(page).toHaveURL(/\/user\/vault\.html/)
})

test('the top page searches every section', async ({ page }) => {
  for (const [words, section] of [
    ['Outline', 'user'],
    ['vault-backlinks', 'cli'],
  ] as const) {
    await open(page, 'index.html')
    await page.getByRole('button', { name: 'Search the docs' }).click()
    await page.getByRole('searchbox', { name: 'Search the documentation' }).pressSequentially(words)
    await page.locator(`#mdbook-searchresults a[href^="${section}/"]`).first().click()
    await expect(page).toHaveURL(new RegExp(`/${section}/`))
    await expect(page.locator('main h1')).toBeVisible()
  }
})

test('a narrow window drops "On this page", then stacks the chapter list', async ({ page }) => {
  await page.setViewportSize({ width: 1000, height: 800 })
  await open(page, 'user/vault.html')
  await expect(onThisPage(page)).toBeHidden()
  const chapters = page.getByRole('navigation', { name: 'Chapters' })
  const content = page.locator('#mdbook-content')
  expect((await content.boundingBox())!.x).toBeGreaterThanOrEqual(240)

  await page.setViewportSize({ width: 600, height: 800 })
  await page.reload()
  const list = (await chapters.boundingBox())!
  expect((await content.boundingBox())!.y).toBeGreaterThanOrEqual(list.y + list.height - 1)
  expect(await page.evaluate(() => window.scrollY)).toBe(0)
  const over = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  )
  expect(over).toBeLessThanOrEqual(0)
})

test('a code block is coloured, and its button copies it', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write'])
  await open(page, 'cli/synapse-vault.html')
  const block = page.locator('main pre').first()
  await expect(block.locator('code')).toHaveClass(/hljs/)
  const text = await block.locator('code').textContent()
  await block.hover()
  await block.getByRole('button', { name: 'Copy' }).click()
  await expect(block.getByRole('button')).toHaveText('Copied')
  expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(text!.replace(/\n$/, ''))
})

test('the Ada API reference takes the top bar, and both switches reach its pages', async ({
  page,
}) => {
  await open(page, 'developer/api.html')
  await page.locator('main').getByRole('link', { name: 'Ada' }).click()
  const sections = page.getByRole('navigation', { name: 'Sections' })
  await expect(sections.locator('[aria-current]')).toHaveText('Developer')

  const units = page.getByRole('navigation', { name: 'Units' })
  await units.getByRole('link', { name: 'Synapse.Core.Arith', exact: true }).click()
  const unit = page.frameLocator('iframe')
  await expect(unit.getByRole('heading', { level: 1 })).toHaveText('Synapse.Core.Arith')

  const root = unit.locator('html')
  await expect(root).toHaveAttribute('data-theme', 'light')
  await page.getByRole('button', { name: 'Dark' }).click()
  await expect(root).toHaveAttribute('data-theme', 'dark')
  await expect(root).not.toHaveAttribute('data-wide')
  await wide(page).click()
  await expect(root).toHaveAttribute('data-wide', '')

  // The choices are the site's: a page of a book shows them.
  await sections.getByRole('link', { name: 'CLI' }).click()
  await expect(wide(page)).toHaveAttribute('aria-checked', 'true')
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
})

// The page each generator is opened on, and a comment of the sources it has to show.
for (const [language, path, comment] of [
  ['Rust', 'synapse_desktop_host/wrap/struct.WrapPlan.html', 'The plan file next to a wrapper.'],
  ['TypeScript', 'modules/shared_bus.html', 'What the frontend does with a Link'],
] as const) {
  test(`the ${language} API reference takes the top bar and both switches`, async ({ page }) => {
    await open(page, 'developer/api.html')
    await page.locator('main').getByRole('link', { name: language, exact: true }).click()
    await expect(page).toHaveURL(new RegExp(`/developer/api/${language.toLowerCase()}/`))
    await open(page, `developer/api/${language.toLowerCase()}/${path}`)
    await expect(page.getByText(comment).first()).toBeVisible()
    const sections = page.getByRole('navigation', { name: 'Sections' })
    await expect(sections.locator('[aria-current]')).toHaveText('Developer')

    const root = page.locator('html')
    await expect(root).toHaveAttribute('data-theme', 'light')
    const light = await background(page)
    await page.getByRole('button', { name: 'Dark' }).click()
    await expect(root).toHaveAttribute('data-theme', 'dark')
    expect(await background(page)).not.toBe(light)
    await wide(page).click()
    await expect(root).toHaveAttribute('data-wide', '')

    // Both stay when the page is loaded again, over the generator's own theme.
    await page.reload()
    await expect(root).toHaveAttribute('data-theme', 'dark')
    await expect(wide(page)).toHaveAttribute('aria-checked', 'true')
    await sections.getByRole('link', { name: 'CLI' }).click()
    await expect(wide(page)).toHaveAttribute('aria-checked', 'true')
  })
}
