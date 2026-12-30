import { appendFileSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { layoutOf, MAP } from '../web/domain/brain-layout.ts'
import { fakeEntry } from '../web/domain/fake-brain.ts'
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
const LABELS = 'The label printer jams on thin paper.'
const STAND = 'It opens in May.'
const GONE = 'The brain no longer holds this entry.'

// Where a stand of the topic "shop" and the session it comes from are, when the brain holds nothing
// else.
const ALONE = layoutOf(
  [
    fakeEntry('e-1', {
      type: 'experience',
      kind: 'stand',
      topic: 'shop',
      source: 'episode claude:s1',
    }),
  ],
  { 'topic:shop': 0 },
)
const STAND_PLACE = ALONE.points[0]!
const SESSION_PLACE = ALONE.roots[0]!

function learn(text: string, cue: string, topic = 'shop'): string {
  return brain(
    ['learn', '--cue', cue, '--session', 'claude:s1', '--topic', topic, '--new-topic'],
    text,
  )
}

function writeStand(text: string, topic = 'shop'): string {
  return brain(
    ['remember', '--stand', '--session', 'claude:s1', '--topic', topic, '--new-topic'],
    text,
  )
}

// Lets all that happened so far have happened on 14 January.
function moveToEarlierDay() {
  const record = join(world().work, 'brain', 'record.jsonl')
  writeFileSync(
    record,
    readFileSync(record, 'utf8').replace(/"at":"[^"]*"/g, '"at":"2026-01-14T12:00:00+00:00"'),
  )
}

const canvas = (page: Page): Locator =>
  showingPage(page).getByRole('img', { name: /^Map of the brain\./ })
const card = (page: Page, title: 'Lit last' | 'Marked'): Locator =>
  showingPage(page).getByRole('region', { name: title, exact: true })
const events = (page: Page): Locator =>
  showingPage(page).getByRole('region', { name: 'What happened' }).getByRole('listitem')
const day = (page: Page): Locator => showingPage(page).getByRole('region', { name: 'The day' })
const slider = (page: Page): Locator => day(page).getByRole('slider', { name: 'Time of the day' })
const held = (page: Page): Locator =>
  sidePanel(page).getByRole('group', { name: 'What the brain holds' })
const topicButton = (page: Page, topic: string): Locator =>
  held(page).getByRole('button', { name: new RegExp(`^${topic} \\d+$`) })
const line = (page: Page, text: string): Locator => held(page).getByRole('button', { name: text })

async function openMap(page: Page) {
  await page.goto('/')
  await openSection(page, 'Brain')
  await sidePanel(page).getByRole('button', { name: 'Open the map' }).click()
  await expect(
    showingPage(page).getByRole('heading', { level: 1, name: 'Brain', exact: true }),
  ).toBeVisible()
}

async function clickMap(page: Page, point: { x: number; y: number }) {
  const target = canvas(page)
  await target.scrollIntoViewIfNeeded()
  const box = await target.boundingBox()
  if (box === null) throw new Error('the map is not shown')
  const scale = Math.min(box.width / MAP.width, box.height / MAP.height)
  await target.click({
    position: {
      x: (box.width - MAP.width * scale) / 2 + point.x * scale,
      y: (box.height - MAP.height * scale) / 2 + point.y * scale,
    },
  })
}

// Sends the prompt until the map shows it, since the page may not follow the brain yet.
async function promptUntilLit(page: Page, prompt: string, text: string) {
  await expect(async () => {
    sendPrompt(prompt)
    await expect(card(page, 'Lit last')).toContainText(text, { timeout: 2_000 })
  }).toPass({ timeout: 20_000 })
}

test('the button in the panel opens one tab with the map', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  writeStand(STAND)
  learn('Book the train early.', 'train ticket', 'travel')
  await openMap(page)
  await expect(showingPage(page)).toContainText('2 fragments, 1 experience, 2 topics')
  await expect(canvas(page)).toHaveAccessibleName(
    /Topics: shop with 2, travel with 1\. Layers: Lessons with 2, Experiences with 1, Sessions with 1\./,
  )

  await sidePanel(page).getByRole('button', { name: 'Open the map' }).click()
  await expect(page.getByRole('tab', { name: 'Brain', exact: true })).toHaveCount(1)
})

test('the legend shows the icons of the list next to the shapes', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await openMap(page)
  const legend = showingPage(page).getByRole('region', { name: 'What the light means' })
  const lines = legend.getByRole('listitem')
  await expect(lines).toHaveText([
    'Came up',
    'Used',
    'Stopped a command',
    'Pinned',
    'Lesson',
    'Intention',
    'Experience',
    'Session or note',
  ])

  const icons = {
    Pinned: 'pinned',
    Lesson: 'fragment',
    Intention: 'intention',
    Experience: 'experience',
  }
  for (const [word, icon] of Object.entries(icons)) {
    const row = lines.filter({ hasText: word })
    await expect(row.locator('.brain-legend-mark')).toHaveCount(1)
    await expect(row.locator('.brain-mark')).toHaveAttribute('data-icon', icon)
  }
  await expect(legend.locator('[data-icon]')).toHaveCount(4)
})

test('a click on a line of the list marks the entry and opens no tab', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await openMap(page)
  const tabs = await page.getByRole('tab').count()
  await topicButton(page, 'shop').click()
  await line(page, DEPLOY).click()

  await expect(line(page, DEPLOY)).toHaveAttribute('aria-current', 'true')
  await expect(card(page, 'Marked')).toContainText(DEPLOY)
  await expect(card(page, 'Marked')).toContainText('A session of claude')
  await expect(page.getByRole('tab')).toHaveCount(tabs)
})

test('a click on a point marks its line, in a closed topic too', async ({ page }) => {
  writeStand(STAND)
  await openMap(page)
  await expect(topicButton(page, 'shop')).toHaveAttribute('aria-expanded', 'false')

  await clickMap(page, STAND_PLACE)
  await expect(topicButton(page, 'shop')).toHaveAttribute('aria-expanded', 'true')
  await expect(line(page, 'Where it stands')).toHaveAttribute('aria-current', 'true')
  await expect(card(page, 'Marked')).toContainText(STAND)

  // Beside every point the mark is taken away.
  await clickMap(page, { x: 5, y: 5 })
  await expect(card(page, 'Lit last')).toBeVisible()
  await expect(line(page, 'Where it stands')).not.toHaveAttribute('aria-current', /.*/)
})

test('a marked entry lists what it is linked to, and leads there', async ({ page }) => {
  const deploy = learn(DEPLOY, 'deploy script')
  const labels = learn(LABELS, 'label printer')
  learn('Book the train early.', 'train ticket', 'travel')
  // The light sleep links two that were used together in several sessions.
  appendFileSync(
    join(world().work, 'brain', 'record.jsonl'),
    `${JSON.stringify({
      kind: 'linked',
      at: '2026-01-14T12:00:00+00:00',
      topic: 'shop',
      target: deploy,
      other: labels,
    })}\n`,
  )
  await openMap(page)
  await topicButton(page, 'shop').click()
  await line(page, DEPLOY).click()
  const linked = card(page, 'Marked').getByRole('region', { name: 'Linked to' })
  await expect(linked.getByRole('button')).toHaveText([LABELS])
  await linked.getByRole('button').hover()

  // Only the first holds the link, and it leads back too.
  await linked.getByRole('button').click()
  await expect(line(page, LABELS)).toHaveAttribute('aria-current', 'true')
  await expect(linked.getByRole('button')).toHaveText([DEPLOY])

  await topicButton(page, 'travel').click()
  await line(page, 'Book the train early.').click()
  await expect(card(page, 'Marked')).toContainText('Book the train early.')
  await expect(linked).toHaveCount(0)
})

test('a click on a session shows what comes from it, and leads to each entry', async ({ page }) => {
  writeStand(STAND)
  await openMap(page)
  await clickMap(page, SESSION_PLACE)
  const session = card(page, 'Marked')
  await expect(session.getByRole('heading', { name: 'Session' })).toBeVisible()
  await expect(session).toContainText('A session of claude')

  await session.getByRole('button', { name: 'Where shop stands' }).click()
  await expect(session.getByRole('heading', { name: 'Session' })).toHaveCount(0)
  await expect(session).toContainText(STAND)
  await expect(line(page, 'Where it stands')).toHaveAttribute('aria-current', 'true')
})

test('a click on a note shows what comes from it and opens it', async ({ page }) => {
  const vault = join(world().root, 'map-vault')
  mkdirSync(join(vault, 'research'), { recursive: true })
  writeFileSync(join(vault, 'research', 'Paper.md'), '# Paper\n\nThin paper jams.\n')
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault}\n`)
  try {
    const id = brain(
      ['learn', '--cue', 'label printer', '--source', 'research/Paper.md'],
      LABELS,
    ).trim()
    const [note] = layoutOf([fakeEntry(id, { topic: '', source: 'research/Paper.md' })], {}).roots
    await openMap(page)
    await clickMap(page, note!)
    await expect(card(page, 'Marked')).toContainText(LABELS)
    await card(page, 'Marked').getByRole('button', { name: 'Open the note' }).click()
    await expect(showingPage(page).getByRole('heading', { level: 1, name: 'Paper' })).toBeVisible()
  } finally {
    rmSync(vault, { recursive: true, force: true })
  }
})

test('a prompt lights the entry it woke', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await openMap(page)
  await expect(card(page, 'Lit last')).toContainText('Nothing was used in this time.')

  await promptUntilLit(page, 'Run the deploy script', DEPLOY)
  await expect(card(page, 'Lit last')).toContainText('“deploy script”')
  await expect(events(page).first()).toContainText(`shop: “${DEPLOY}” came up`)
  await expect(canvas(page)).toHaveAccessibleName(/Lit: 1\.$/)
})

test('the mark is set and taken away with the keyboard', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await openMap(page)
  await topicButton(page, 'shop').click()
  await line(page, DEPLOY).focus()
  await page.keyboard.press('Enter')
  await expect(card(page, 'Marked')).toContainText(DEPLOY)

  await page.keyboard.press('Enter')
  await expect(card(page, 'Lit last')).toBeVisible()
  await expect(card(page, 'Marked')).toHaveCount(0)
  await expect(line(page, DEPLOY)).not.toHaveAttribute('aria-current', /.*/)
  await expect(line(page, DEPLOY)).toBeFocused()
})

test('the question before forgetting stays when another entry lights up', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  learn(LABELS, 'label printer')
  await openMap(page)
  await promptUntilLit(page, 'Run the deploy script', DEPLOY)
  const lit = card(page, 'Lit last')
  const question = page.getByRole('dialog', { name: 'Forget this fragment?' })

  await lit.getByRole('button', { name: 'Forget…' }).click()
  await expect(question).toContainText(DEPLOY)
  sendPrompt('Repair the label printer')
  // The rest of the page is hidden from roles while the question is open.
  await expect(showingPage(page).locator('.brain-events li').first()).toContainText(LABELS)
  await expect(question).toBeVisible()
  await expect(question).toContainText(DEPLOY)
  await expect(question.getByRole('button', { name: 'Cancel' })).toBeFocused()

  // Once it is answered the card follows the light again.
  await question.getByRole('button', { name: 'Cancel' }).click()
  await expect(question).toHaveCount(0)
  await expect(lit).toContainText(LABELS)
  expect(brain(['list'])).toContain(DEPLOY)
})

test('an entry is pinned, unpinned and forgotten from the card', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  learn(LABELS, 'label printer')
  await openMap(page)
  await topicButton(page, 'shop').click()
  await line(page, DEPLOY).click()
  const marked = card(page, 'Marked')

  await marked.getByRole('button', { name: 'Pin', exact: true }).click()
  await expect(line(page, `Pinned fragment ${DEPLOY}`)).toBeVisible()
  await marked.getByRole('button', { name: 'Unpin' }).click()
  await expect(marked.getByRole('button', { name: 'Pin', exact: true })).toBeVisible()

  await marked.getByRole('button', { name: 'Forget…' }).click()
  await page
    .getByRole('dialog', { name: 'Forget this fragment?' })
    .getByRole('button', { name: 'Forget', exact: true })
    .click()
  await expect(marked).toContainText(GONE)
  await expect(marked.getByRole('button')).toHaveCount(0)
  await expect(line(page, DEPLOY)).toHaveCount(0)
  await expect(line(page, LABELS)).toBeVisible()
  expect(brain(['list'])).not.toContain(DEPLOY)
})

test('an entry learned while the map shows is counted', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await openMap(page)
  await expect(showingPage(page)).toContainText('1 fragment, 0 experiences, 1 topic')
  learn(LABELS, 'label printer')
  await expect(showingPage(page)).toContainText('2 fragments, 0 experiences, 1 topic')
  await expect(canvas(page)).toHaveAccessibleName(/shop with 2\./)
})

test('an intention has its layer, and a done one is seen to become an experience', async ({
  page,
}) => {
  const about = ['--matter', 'order netting', '--topic', 'shop', '--session', 'claude:s1']
  brain(['remember', '--open', '--new-topic', ...about], 'Order netting before the cherries.')
  await openMap(page)
  await expect(canvas(page)).toHaveAccessibleName(/Layers: Intentions with 1, Sessions with 1\./)

  brain(['remember', '--closed', ...about], 'Ordered 40 metres.')
  await expect(events(page).filter({ hasText: 'finished' })).toContainText(
    'shop: finished “order netting”',
  )
  await expect(canvas(page)).toHaveAccessibleName(/Layers: Experiences with 1, Sessions with 1\./)
})

test('a time is chosen with the keyboard, and Now goes back', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  sendPrompt('Run the deploy script')
  await openMap(page)
  await expect(card(page, 'Lit last')).toContainText(DEPLOY)
  await expect(day(page)).toContainText('Live')
  const now = day(page).getByRole('button', { name: 'Now' })
  await expect(now).toHaveCount(0)

  await slider(page).focus()
  await page.keyboard.press('Home')
  await expect(now).toBeVisible()
  await expect(slider(page)).toHaveAttribute('aria-valuetext', /\d/)
  await expect(card(page, 'Lit last')).toContainText('Nothing was used in this time.')
  await expect(events(page)).toHaveCount(0)

  await now.click()
  await expect(now).toHaveCount(0)
  await expect(day(page).getByRole('button', { name: 'Play the day' })).toBeFocused()
  await expect(card(page, 'Lit last')).toContainText(DEPLOY)
})

test('the day is played and paused', async ({ page }) => {
  learn(DEPLOY, 'deploy script')
  await openMap(page)
  const valueOf = async () => Number(await slider(page).inputValue())
  await expect(slider(page)).toBeVisible()
  const start = Number(await slider(page).getAttribute('min'))

  await day(page).getByRole('button', { name: 'Play the day' }).click()
  await expect.poll(valueOf).toBeGreaterThan(start)
  await day(page).getByRole('button', { name: 'Pause' }).click()
  await expect(day(page).getByRole('button', { name: 'Play the day' })).toBeVisible()
  const paused = await valueOf()
  await page.waitForTimeout(1_000)
  expect(await valueOf()).toBe(paused)
})

test('what was forgotten since is said to be gone on an earlier day', async ({ page }) => {
  const id = learn(DEPLOY, 'deploy script')
  sendPrompt('Run the deploy script')
  moveToEarlierDay()
  learn(LABELS, 'label printer')
  brain(['forget', id])
  await openMap(page)
  await expect(events(page).first()).toContainText('shop: forgot')

  await day(page).getByLabel('Day', { exact: true }).fill('2026-01-14')
  await expect(day(page).getByRole('button', { name: 'Now' })).toBeVisible()
  await expect(events(page).first()).toContainText('something that is forgotten by now came up')
  const lit = card(page, 'Lit last')
  await expect(lit).toContainText(GONE)
  await expect(lit).toContainText('“deploy script”')
  await expect(lit.getByRole('button')).toHaveCount(0)
})

test('an experience forgotten since is not taken for where its topic stands', async ({ page }) => {
  const about = ['--matter', 'stock count', '--topic', 'shop', '--new-topic']
  const id = brain(['remember', ...about, '--session', 'claude:s1'], 'Counted twice.')
  moveToEarlierDay()
  writeStand(STAND)
  brain(['forget', id])
  await openMap(page)

  await day(page).getByLabel('Day', { exact: true }).fill('2026-01-14')
  await expect(events(page)).toHaveCount(1)
  await expect(events(page)).toContainText('shop: remembered something that is forgotten by now')
})

test('a brain that is switched off says so and opens the settings', async ({ page }) => {
  appendFileSync(world().conf, 'SYNAPSE_BRAIN=off\n')
  await openMap(page)
  const shown = showingPage(page)
  await expect(shown.getByText(/switched off by the setting SYNAPSE_BRAIN/)).toBeVisible()
  await shown.getByRole('button', { name: 'Open the settings' }).click()
  await expect(
    page.getByRole('checkbox', { name: 'Let the icon glow when the brain is used' }),
  ).toBeVisible()
})

test('an empty brain says that it is empty', async ({ page }) => {
  await openMap(page)
  await expect(
    showingPage(page).getByText('The brain is empty. It fills as agents work and learn.'),
  ).toBeVisible()
  await expect(canvas(page)).toHaveCount(0)
})

test('looking at the map writes nothing to the brain', async ({ page }) => {
  writeStand(STAND)
  sendPrompt('How far is the shop?')
  const record = join(world().work, 'brain', 'record.jsonl')
  const before = readFileSync(record, 'utf8')
  await openMap(page)
  await clickMap(page, STAND_PLACE)
  await expect(card(page, 'Marked')).toContainText(STAND)
  await slider(page).focus()
  await page.keyboard.press('Home')
  await day(page).getByRole('button', { name: 'Play the day' }).click()
  await expect(day(page).getByRole('button', { name: 'Pause' })).toBeVisible()
  expect(readFileSync(record, 'utf8')).toBe(before)
})

test.describe('with less motion', () => {
  test.use({ contextOptions: { reducedMotion: 'reduce' } })

  test('the light theme shows the map without an error', async ({ page }) => {
    const errors: string[] = []
    page.on('console', (message) => {
      if (message.type() === 'error') errors.push(message.text())
    })
    page.on('pageerror', (error) => errors.push(error.message))
    await page.addInitScript("localStorage.setItem('synapse-desktop.theme', 'light')")
    learn(DEPLOY, 'deploy script')
    await openMap(page)
    await promptUntilLit(page, 'Run the deploy script', DEPLOY)
    await expect(canvas(page)).toHaveAccessibleName(/Lit: 1\.$/)
    expect(errors).toEqual([])
  })
})
