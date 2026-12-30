import { appendFileSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test, type Locator, type Page } from './fixtures.ts'
import {
  brain,
  emptyBrain,
  openSection,
  resetWorldSettings,
  sendPrompt,
  showingPage,
  sidePanel,
  world,
} from './helpers.ts'

test.beforeEach(() => {
  resetWorldSettings()
  emptyBrain()
})
test.afterEach(() => {
  resetWorldSettings()
  emptyBrain()
})

const DEPLOY = 'The deploy script needs a clean checkout.'

function learn(text: string, cue: string, topic = 'shop'): string {
  return brain(
    ['learn', '--cue', cue, '--session', 'claude:s1', '--topic', topic, '--new-topic'],
    text,
  )
}

function remember(text: string, matter: string, topic = 'shop'): string {
  return brain(
    ['remember', '--matter', matter, '--session', 'claude:s1', '--topic', topic, '--new-topic'],
    text,
  )
}

const railButton = (page: Page): Locator => page.getByRole('button', { name: 'Brain', exact: true })
const held = (page: Page): Locator =>
  sidePanel(page).getByRole('group', { name: 'What the brain holds' })
const topicButton = (page: Page, topic: string): Locator =>
  held(page).getByRole('button', { name: new RegExp(`^${topic} \\d+$`) })
const line = (page: Page, text: string): Locator => held(page).getByRole('button', { name: text })

async function openTopic(page: Page, topic: string) {
  await page.goto('/')
  await openSection(page, 'Brain')
  await topicButton(page, topic).click()
  await expect(topicButton(page, topic)).toHaveAttribute('aria-expanded', 'true')
}

async function openEntry(page: Page, topic: string, text: string): Promise<Locator> {
  await openTopic(page, topic)
  await line(page, text).click()
  const shown = showingPage(page)
  await expect(shown.getByRole('region', { name: 'Text' })).toBeVisible()
  return shown
}

// Sends the prompt until its glow shows, since the page may not follow the brain yet.
async function promptUntilGlow(glowing: Locator, prompt: string) {
  await expect(async () => {
    sendPrompt(prompt)
    await expect(glowing).toHaveAttribute('data-glow', 'used', { timeout: 2_000 })
  }).toPass({ timeout: 20_000 })
}

async function expectNoGlow(glowing: Locator) {
  await expect(glowing).not.toHaveAttribute('data-glow', /.*/, { timeout: 10_000 })
}

async function tabTo(page: Page, target: Locator) {
  await expect(target).toBeVisible()
  for (let press = 0; press < 60; press++) {
    if (await target.evaluate((element) => element.matches(':focus'))) return
    await page.keyboard.press('Tab')
  }
  await expect(target).toBeFocused()
}

test('the list is by topic, the largest first, and each topic has its order', async ({ page }) => {
  learn('The first lesson.', 'first lesson')
  learn('The second lesson.', 'second lesson')
  brain(['pin', learn('The pinned lesson.', 'pinned lesson')])
  remember('Counted twice.', 'stock count')
  // The times of the brain are in seconds, and the newer experience comes first.
  await page.waitForTimeout(1_100)
  remember('Printed again.', 'price labels')
  brain(['remember', '--stand', '--session', 'claude:s1', '--topic', 'shop'], 'It opens in May.')
  learn('Water in the evening.', 'water plants', 'garden')
  brain(
    ['learn', '--cue', 'zsh star', '--general', '--session', 'claude:s1'],
    'Quote a pattern with a star.',
  )

  await page.goto('/')
  await openSection(page, 'Brain')
  await expect(held(page).getByRole('button')).toHaveText(['shop6', 'everywhere1', 'garden1'])

  await topicButton(page, 'shop').click()
  await expect(held(page).locator('.brain-entry')).toHaveText([
    'Where it stands',
    'The pinned lesson.',
    'The second lesson.',
    'The first lesson.',
    'price labels',
    'stock count',
  ])
  await expect(line(page, 'Pinned fragment The pinned lesson.')).toBeVisible()
  await expect(line(page, 'Experience price labels')).toBeVisible()
})

test('each line has the icon of what it is', async ({ page }) => {
  learn('The plain lesson.', 'plain lesson')
  brain(['pin', learn('The pinned lesson.', 'pinned lesson')])
  brain(
    [
      ...['remember', '--open', '--matter', 'order netting', '--until', '2999-04-30'],
      ...['--session', 'claude:s1', '--topic', 'shop'],
    ],
    'Order bird netting.',
  )
  remember('Counted twice.', 'stock count')
  brain(['remember', '--stand', '--session', 'claude:s1', '--topic', 'shop'], 'It opens in May.')
  brain(
    ['learn', '--cue', 'zsh star', '--general', '--session', 'claude:s1'],
    'Quote a pattern with a star.',
  )
  await openTopic(page, 'shop')

  const marks = held(page).locator('.brain-entry .brain-mark')
  await expect(marks).toHaveCount(5)
  const icons = await marks.evaluateAll((all) => all.map((mark) => mark.getAttribute('data-icon')))
  expect(icons).toEqual(['stand', 'pinned', 'fragment', 'intention', 'experience'])
  await expect(line(page, 'Experience Where it stands')).toBeVisible()

  // The globe is the only one of the two that has a circle.
  const shop = topicButton(page, 'shop')
  const everywhere = topicButton(page, 'everywhere')
  await expect(everywhere.locator('svg circle')).toHaveCount(1)
  await expect(shop.locator('svg circle')).toHaveCount(0)

  const colorOf = (icon: Locator) => icon.evaluate((element) => getComputedStyle(element).color)
  const folder = shop.locator('svg').nth(1)
  const entryIcon = marks.first().locator('svg')
  const folderColor = await colorOf(folder)
  expect(await colorOf(everywhere.locator('svg').nth(1))).toBe(folderColor)
  expect(await colorOf(entryIcon)).not.toBe(folderColor)

  const leftOf = (icon: Locator) => icon.evaluate((element) => element.getBoundingClientRect().left)
  expect(Math.abs((await leftOf(entryIcon)) - (await leftOf(folder)))).toBeLessThanOrEqual(1)
})

test('a search opens the topics that match and leaves the kept choice', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  learn('Water in the evening.', 'dry plants', 'garden')
  await page.goto('/')
  await openSection(page, 'Brain')
  const search = sidePanel(page).getByRole('searchbox', { name: 'Search the brain' })

  await search.fill('CLEAN deploy')
  await expect(line(page, DEPLOY)).toBeVisible()
  await expect(topicButton(page, 'garden')).toHaveCount(0)
  // The words of a cue are searched too.
  await search.fill('dry plants')
  await expect(line(page, 'Water in the evening.')).toBeVisible()
  await expect(topicButton(page, 'shop')).toHaveCount(0)
  await search.fill('nowhere')
  await expect(sidePanel(page).getByText('Nothing matches.')).toBeVisible()

  await search.fill('')
  await expect(topicButton(page, 'shop')).toHaveAttribute('aria-expanded', 'false')
  await expect(topicButton(page, 'garden')).toHaveAttribute('aria-expanded', 'false')
})

test('the open topics are kept over a reload', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  learn('Water in the evening.', 'water plants', 'garden')
  await openTopic(page, 'garden')

  await page.reload()
  await openSection(page, 'Brain')
  await expect(topicButton(page, 'garden')).toHaveAttribute('aria-expanded', 'true')
  await expect(topicButton(page, 'shop')).toHaveAttribute('aria-expanded', 'false')
  await expect(line(page, 'Water in the evening.')).toBeVisible()
})

test('what a prompt wakes glows in the rail and in the list, and the glow ends', async ({
  page,
}) => {
  learn(DEPLOY, 'deploy script')
  await page.goto('/')
  await openSection(page, 'Vault')
  await promptUntilGlow(railButton(page), 'Run the deploy script')
  await expectNoGlow(railButton(page))

  // The Home page shows, with the brain in the panel. A closed topic glows for its entry.
  await openSection(page, 'Brain')
  await promptUntilGlow(topicButton(page, 'shop'), 'Run the deploy script')
  await topicButton(page, 'shop').click()
  await promptUntilGlow(line(page, DEPLOY), 'Run the deploy script')
  await expect(railButton(page)).toHaveAttribute('data-glow', 'used')
  await expectNoGlow(line(page, DEPLOY))
  await expectNoGlow(railButton(page))
})

test('with the setting off the icon does not glow, and the line does', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await openTopic(page, 'shop')
  await sidePanel(page).getByRole('button', { name: 'Settings of the brain' }).click()
  const glow = page.getByRole('checkbox', { name: 'Let the icon glow when the brain is used' })
  await expect(glow).toBeChecked()
  await glow.click()
  await expect(glow).not.toBeChecked()
  await expect(glow).toBeEnabled()

  await openSection(page, 'Brain')
  await promptUntilGlow(line(page, DEPLOY), 'Run the deploy script')
  await expect(railButton(page)).not.toHaveAttribute('data-glow', /.*/)
})

test('an entry shows its text, its cue and how often it came up', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  sendPrompt('Run the deploy script')
  sendPrompt('Run the deploy script again')
  const shown = await openEntry(page, 'shop', DEPLOY)

  await expect(shown.getByRole('region', { name: 'Text' })).toHaveText(DEPLOY)
  const about = shown.getByRole('region', { name: 'About' })
  await expect(about).toContainText('Check first (learned once)')
  await expect(about).toContainText('A session of claude')
  await expect(shown.getByRole('row').nth(1).getByRole('cell')).toHaveText([
    'deploy script',
    '2',
    '0',
  ])
  await expect(shown.getByRole('region', { name: 'What wakes it' })).toContainText(
    '“deploy script”',
  )
})

test('an entry is pinned, unpinned and forgotten after the question', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  learn('Another lesson.', 'another lesson')
  const shown = await openEntry(page, 'shop', DEPLOY)
  const forget = shown.getByRole('button', { name: 'Forget…' })

  await shown.getByRole('button', { name: 'Pin', exact: true }).click()
  await expect(line(page, `Pinned fragment ${DEPLOY}`)).toBeVisible()
  await expect(forget).toBeDisabled()
  await expect(shown.getByText('It is pinned. Unpin it to forget it.')).toBeVisible()

  await shown.getByRole('button', { name: 'Unpin' }).click()
  await expect(shown.getByRole('button', { name: 'Pin', exact: true })).toBeVisible()
  await expect(forget).toBeEnabled()

  await forget.click()
  const dialog = page.getByRole('dialog', { name: 'Forget this fragment?' })
  await expect(dialog).toContainText('This cannot be taken back.')
  await expect(dialog.getByRole('button', { name: 'Cancel' })).toBeFocused()
  await dialog.getByRole('button', { name: 'Cancel' }).click()
  await expect(dialog).toBeHidden()
  expect(brain(['list'])).toContain(DEPLOY)

  await forget.click()
  await dialog.getByRole('button', { name: 'Forget', exact: true }).click()
  await expect(shown.getByRole('status')).toHaveText('The brain no longer holds this entry.')
  await expect(line(page, DEPLOY)).toHaveCount(0)
  await expect(line(page, 'Another lesson.')).toBeVisible()
  expect(brain(['list'])).not.toContain(DEPLOY)
})

test('the tab of where a topic stands always shows what was written last', async ({ page }) => {
  const stand = ['remember', '--stand', '--session', 'claude:s1', '--topic', 'shop']
  const first = brain([...stand, '--new-topic'], 'It opens in May.')
  const shown = await openEntry(page, 'shop', 'Where it stands')
  await expect(shown.getByRole('heading', { name: 'Where shop stands' })).toBeVisible()
  await expect(shown.getByRole('region', { name: 'Text' })).toHaveText('It opens in May.')

  const second = brain([...stand, '--replaces', first], 'It opens in June.')
  expect(second).not.toBe(first)
  await expect(shown.getByRole('region', { name: 'Text' })).toHaveText('It opens in June.')
  await line(page, 'Where it stands').click()
  await expect(page.getByRole('tab', { name: 'Where shop stands' })).toHaveCount(1)
})

test('the tab of a forgotten entry shows it again once it is learned again', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  learn('Another lesson.', 'another lesson')
  const shown = await openEntry(page, 'shop', DEPLOY)
  await shown.getByRole('button', { name: 'Forget…' }).click()
  const dialog = page.getByRole('dialog', { name: 'Forget this fragment?' })
  await dialog.getByRole('button', { name: 'Forget', exact: true }).click()
  await expect(shown.getByRole('status')).toHaveText('The brain no longer holds this entry.')
  await expect(line(page, DEPLOY)).toHaveCount(0)

  learn(DEPLOY, 'deploy script')
  await line(page, DEPLOY).click()
  await expect(shown.getByRole('region', { name: 'Text' })).toHaveText(DEPLOY)
  await expect(dialog).toBeHidden()
})

test('an entry learned while the panel shows appears by itself', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await openTopic(page, 'shop')
  await expect(line(page, DEPLOY)).toBeVisible()
  learn('The label printer jams on thin paper.', 'label printer')
  await expect(line(page, 'The label printer jams on thin paper.')).toBeVisible()
  await expect(topicButton(page, 'shop')).toHaveText('shop2')
})

test('an empty brain says that it is empty', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Brain')
  await expect(
    sidePanel(page).getByText('The brain is empty. It fills as agents work and learn.'),
  ).toBeVisible()
})

test('a brain that is switched off says so and opens the settings', async ({ page }) => {
  appendFileSync(world().conf, 'SYNAPSE_BRAIN=off\n')
  await page.goto('/')
  await openSection(page, 'Brain')
  await expect(sidePanel(page).getByText(/switched off by the setting SYNAPSE_BRAIN/)).toBeVisible()
  await sidePanel(page).getByRole('button', { name: 'Open the settings' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Brain' })).toBeVisible()
})

test('looking at an entry writes nothing to the brain', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  const record = join(world().work, 'brain', 'record.jsonl')
  const before = readFileSync(record, 'utf8')
  const shown = await openEntry(page, 'shop', DEPLOY)
  await expect(shown.getByRole('table', { name: 'Cues' })).toBeVisible()
  expect(readFileSync(record, 'utf8')).toBe(before)
})

test('an intention is listed, found, shown with its conditions and forgotten', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  remember('Counted twice.', 'stock count')
  brain(
    [
      ...['remember', '--open', '--matter', 'order netting', '--until', '2999-04-30'],
      ...['--before', 'git merge', '--session', 'claude:s1', '--topic', 'shop'],
    ],
    'Order bird netting.',
  )
  await openTopic(page, 'shop')
  await expect(topicButton(page, 'shop')).toHaveText('shop3')
  await expect(held(page).locator('.brain-entry')).toHaveText([
    DEPLOY,
    'order netting',
    'stock count',
  ])
  await expect(line(page, 'Intention order netting')).toBeVisible()

  const search = sidePanel(page).getByRole('searchbox', { name: 'Search the brain' })
  await search.fill('bird netting')
  await expect(held(page).locator('.brain-entry')).toHaveText(['order netting'])

  await line(page, 'order netting').click()
  const shown = showingPage(page)
  await expect(page.getByRole('tab', { name: 'order netting' })).toBeVisible()
  await expect(shown.getByRole('heading', { level: 1, name: 'order netting' })).toBeVisible()
  await expect(shown.getByRole('region', { name: 'Text' })).toHaveText('Order bird netting.')
  await expect(shown.getByRole('region', { name: 'About' })).toContainText(
    'until 2999-04-30, before git merge',
  )
  await expect(shown.getByRole('button', { name: 'Pin', exact: true })).toHaveCount(0)

  await shown.getByRole('button', { name: 'Forget…' }).click()
  const dialog = page.getByRole('dialog', { name: 'Forget this intention?' })
  await dialog.getByRole('button', { name: 'Forget', exact: true }).click()
  await expect(shown.getByRole('status')).toHaveText('The brain no longer holds this entry.')
  expect(brain(['list'])).not.toContain('Order bird netting.')
})

test('the list and an entry work with the keyboard alone', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await page.goto('/')
  await tabTo(page, railButton(page))
  await page.keyboard.press('Enter')
  await tabTo(page, topicButton(page, 'shop'))
  await page.keyboard.press('Enter')
  await tabTo(page, line(page, DEPLOY))
  await page.keyboard.press('Enter')

  const shown = showingPage(page)
  await tabTo(page, shown.getByRole('button', { name: 'Pin', exact: true }))
  await page.keyboard.press('Space')
  const unpin = shown.getByRole('button', { name: 'Unpin' })
  await expect(unpin).toBeFocused()
  await page.keyboard.press('Space')
  await tabTo(page, shown.getByRole('button', { name: 'Forget…' }))
  await page.keyboard.press('Enter')
  const dialog = page.getByRole('dialog', { name: 'Forget this fragment?' })
  await expect(dialog.getByRole('button', { name: 'Cancel' })).toBeFocused()
  await page.keyboard.press('Escape')
  await expect(dialog).toBeHidden()
  await expect(shown.getByRole('region', { name: 'Text' })).toHaveText(DEPLOY)
})
