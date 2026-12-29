import { appendFileSync, readFileSync } from 'node:fs'
import { expect, test, type Locator, type Page } from './fixtures.ts'
import {
  brain,
  emptyBrain,
  openSection,
  personalityFile,
  resetWorldSettings,
  showingPage,
  sidePanel,
  world,
  writePersonality,
  type PersonalityChange,
} from './helpers.ts'

test.beforeEach(() => {
  resetWorldSettings()
  emptyBrain()
})
test.afterEach(() => {
  resetWorldSettings()
  emptyBrain()
})

const SEED = 'Curious and dry.\nLikes short words.'
const PUN = 'Ends a long day with a pun.'
const BIRDS = 'Names the birds outside.'
const TEA = 'Compares slow builds to tea.'
const DEPLOY = 'The deploy script needs a clean checkout.'

const at = (day: number): string => `2026-01-${String(day).padStart(2, '0')}T10:00:00Z`

const seeded: PersonalityChange = { kind: 'seeded', at: at(5), id: 'p-00000001', text: SEED }

function noticed(id: string, text: string, day: number): PersonalityChange {
  const session = `episode claude:s${String(day)}`
  return { kind: 'noticed', at: at(day), id, text, episode: session, shown: at(day) }
}

// A trait that entered on its third day.
function formed(id: string, text: string, firstDay: number): PersonalityChange[] {
  return [
    ...[0, 1, 2].map((more) => noticed(id, text, firstDay + more)),
    { kind: 'entered', at: at(firstDay + 2), id },
  ]
}

const section = (page: Page, name: 'Today' | 'On the way' | 'Over time'): Locator =>
  showingPage(page).getByRole('region', { name, exact: true })

async function openPersonality(page: Page) {
  await page.goto('/')
  await openSection(page, 'Brain')
  await sidePanel(page).getByRole('button', { name: 'Open the personality' }).click()
  await expect(
    showingPage(page).getByRole('heading', { level: 1, name: 'Personality' }),
  ).toBeVisible()
}

test('the tab shows the character of today and what is on the way', async ({ page }) => {
  writePersonality([
    seeded,
    ...formed('p-00000002', PUN, 6),
    ...formed('p-00000003', BIRDS, 9),
    noticed('p-00000004', 'Whistles at green tests.', 12),
    noticed('p-00000005', TEA, 13),
    noticed('p-00000005', TEA, 14),
  ])
  await openPersonality(page)

  const today = section(page, 'Today')
  await expect(today).toContainText('3 of 12 places are taken, one of them by the seed')
  await expect(today.getByText('Likes short words.')).toHaveText(SEED, { useInnerText: true })
  await expect(today).toContainText('Seed of 2026-01-05, still a part of the personality')
  await expect(today.getByRole('listitem')).toHaveText([
    `${BIRDS}Since 2026-01-11. Shown in 3 sessions, last on 2026-01-11`,
    `${PUN}Since 2026-01-08. Shown in 3 sessions, last on 2026-01-08`,
  ])
  await expect(today).not.toContainText('Goes next')

  const coming = section(page, 'On the way')
  await expect(coming).toContainText('A trait enters after it has shown in 3 sessions on 3 days.')
  await expect(coming.getByRole('listitem')).toHaveText([
    `${TEA}2 of 3 sessions, 2 of 3 days`,
    'Whistles at green tests.1 of 3 sessions, 1 of 3 days',
  ])

  await sidePanel(page).getByRole('button', { name: 'Open the personality' }).click()
  await expect(page.getByRole('tab', { name: 'Personality', exact: true })).toHaveCount(1)
})

test('a full personality says what goes next', async ({ page }) => {
  const traits = Array.from({ length: 11 }, (_, i) =>
    formed(`p-000001${String(i).padStart(2, '0')}`, `Trait number ${String(i + 1)}.`, 6 + i),
  )
  writePersonality([seeded, ...traits.flat()])
  await openPersonality(page)
  const next = section(page, 'Today').getByText('Goes next when another trait enters')
  await expect(next).toHaveCount(1)
  await expect(next.locator('..')).toContainText('Seed of 2026-01-05')

  // The seed leaves for one more trait, and the oldest trait is the next.
  writePersonality([
    { kind: 'left', at: at(20), id: 'p-00000001' },
    ...formed('p-00000200', BIRDS, 18),
  ])
  await openPersonality(page)
  await expect(section(page, 'Today')).toContainText('12 of 12 places are taken')
  await expect(section(page, 'Today')).toContainText('Seed of 2026-01-05, nothing of it is left')
  await expect(next.locator('..')).toContainText('Trait number 1.')
})

test('a seed alone says that no trait has formed', async ({ page }) => {
  writePersonality([seeded])
  await openPersonality(page)
  await expect(section(page, 'Today')).toContainText('1 of 12 places is taken, by the seed')
  await expect(section(page, 'Today')).toContainText('No trait has formed yet.')
  await expect(section(page, 'On the way')).toContainText('Nothing is on the way.')
})

test('without a personality the tab names the command that begins one', async ({ page }) => {
  await openPersonality(page)
  await expect(
    showingPage(page).getByText(
      'There is no personality yet. This command begins one: synapse personality seed',
    ),
  ).toBeVisible()
})

test('a personality that cannot be read says so', async ({ page }) => {
  writePersonality([])
  appendFileSync(personalityFile(), 'no line of it\n')
  await openPersonality(page)
  await expect(showingPage(page).getByRole('alert')).toContainText(
    /^Could not read the personality: .*cannot be read/,
  )
})

for (const [setting, what] of [
  ['SYNAPSE_BRAIN', 'brain'],
  ['SYNAPSE_PERSONALITY', 'personality'],
] as const) {
  test(`switched off by ${setting}, the tab says so and opens the settings`, async ({ page }) => {
    writePersonality([seeded])
    appendFileSync(world().conf, `${setting}=off\n`)
    await openPersonality(page)
    const shown = showingPage(page)
    await expect(
      shown.getByText(`The ${what} is switched off by the setting ${setting}.`),
    ).toBeVisible()
    await shown.getByRole('button', { name: 'Open the settings' }).click()
    await expect(
      page.getByRole('checkbox', { name: 'Let the icon glow when the brain is used' }),
    ).toBeVisible()
  })
}

test('a text shows as it is written', async ({ page }) => {
  const text = 'Says <b>no</b> and **means** it.'
  writePersonality([seeded, noticed('p-00000002', text, 6)])
  await openPersonality(page)
  await expect(section(page, 'On the way').getByText(text, { exact: true })).toBeVisible()
})

test('a trait noticed while the tab shows appears by itself', async ({ page }) => {
  brain(
    ['learn', '--cue', 'deploy script', '--session', 'claude:s1', '--topic', 'shop', '--new-topic'],
    DEPLOY,
  )
  writePersonality([seeded])
  await openPersonality(page)
  await expect(section(page, 'On the way')).toContainText('Nothing is on the way.')
  // The panel's list is there while the tab is open.
  await expect(sidePanel(page).getByRole('button', { name: /^shop \d+$/ })).toBeVisible()

  writePersonality([noticed('p-00000002', PUN, 6)])
  brain(
    ['learn', '--cue', 'label printer', '--session', 'claude:s1', '--topic', 'shop'],
    'The label printer jams on thin paper.',
  )
  await expect(section(page, 'On the way')).toContainText(PUN)
})

test('looking at the personality writes nothing to it', async ({ page }) => {
  writePersonality([seeded, ...formed('p-00000002', PUN, 6)])
  const before = readFileSync(personalityFile(), 'utf8')
  await openPersonality(page)
  await expect(section(page, 'Today')).toContainText(PUN)
  expect(readFileSync(personalityFile(), 'utf8')).toBe(before)
})

test.describe('over time', () => {
  const WHISTLE = 'Whistles at green tests.'

  // The pun leaves on the 12th and enters again on the 16th, the birds leave, and tea is coming.
  const changes: PersonalityChange[] = [
    seeded,
    ...formed('p-00000002', PUN, 6),
    ...formed('p-00000003', BIRDS, 7),
    { kind: 'left', at: at(11), id: 'p-00000003' },
    { kind: 'left', at: at(12), id: 'p-00000002' },
    ...formed('p-00000002', PUN, 14),
    ...formed('p-00000006', WHISTLE, 13),
    noticed('p-00000005', TEA, 17),
  ]
  changes.sort((a, b) => a.at.localeCompare(b.at))

  const chart = (page: Page): Locator => section(page, 'Over time')
  const row = (page: Page, name: string): Locator =>
    chart(page).getByRole('group', { name, exact: true })
  const told = (page: Page): Locator => chart(page).locator('.personality-told')

  const names = (page: Page): Locator => chart(page).locator('.personality-row-name')

  test.beforeEach(async ({ page }) => {
    await page.clock.setFixedTime(new Date(at(20)))
  })

  test('each trait has a row, and those that left are folded away', async ({ page }) => {
    writePersonality(changes)
    await openPersonality(page)
    await expect(row(page, 'Seed')).toBeVisible()
    await expect(names(page)).toHaveText(['Seed', PUN, WHISTLE, TEA])

    // A trait with two times in the personality has two bars.
    await expect(row(page, PUN).getByRole('button', { name: /^In the personality/ })).toHaveCount(2)
    await expect(
      row(page, PUN).getByRole('button', {
        name: 'In the personality from 2026-01-08 to 2026-01-12',
      }),
    ).toBeVisible()

    const words = chart(page).getByRole('list', { name: 'The chart in words' })
    await expect(words.getByRole('listitem')).toHaveCount(4)
    await expect(words).toContainText(`"${TEA}", on the way: claude, session s17, 2026-01-17.`)

    const left = chart(page).getByRole('button', { name: 'Left (1)' })
    await expect(left).toHaveAttribute('aria-expanded', 'false')
    await left.click()
    await expect(left).toHaveAttribute('aria-expanded', 'true')
    await expect(names(page)).toHaveText(['Seed', PUN, WHISTLE, TEA, BIRDS])
    await expect(words.getByRole('listitem')).toHaveCount(5)
    await left.click()
    await expect(row(page, BIRDS)).toHaveCount(0)
    await expect(words.getByRole('listitem')).toHaveCount(4)
  })

  test('a mark says what it is under the mouse and with the keys', async ({ page }) => {
    writePersonality(changes)
    await openPersonality(page)
    await row(page, TEA)
      .getByRole('button', { name: /session s17/ })
      .hover()
    await expect(told(page)).toHaveText('claude, session s17, 2026-01-17')
    await showingPage(page).getByRole('heading', { level: 1 }).hover()
    await expect(told(page)).toContainText('Point at a mark')

    const seedBar = row(page, 'Seed').getByRole('button')
    await seedBar.focus()
    await expect(told(page)).toHaveText('In the personality since 2026-01-05')
    await page.keyboard.press('ArrowDown')
    await expect(told(page)).toHaveText('claude, session s6, 2026-01-06')
    await page.keyboard.press('ArrowRight')
    await expect(told(page)).toHaveText('claude, session s7, 2026-01-07')
    await page.keyboard.press('End')
    await expect(told(page)).toHaveText('claude, session s16, 2026-01-16')
    await page.keyboard.press('ArrowDown')
    await page.keyboard.press('ArrowDown')
    const tea = row(page, TEA).getByRole('button', { name: /session s17/ })
    await expect(tea).toBeFocused()

    const left = chart(page).getByRole('button', { name: 'Left (1)' })
    await page.keyboard.press('Tab')
    await expect(left).toBeFocused()
    await expect(told(page)).toContainText('Point at a mark')
    await page.keyboard.press('Shift+Tab')
    await expect(tea).toBeFocused()
  })

  test('a reset is a line with its day', async ({ page }) => {
    writePersonality([
      ...changes,
      { kind: 'reset', at: at(18) },
      { kind: 'reset', at: at(19), to: '2026-01-17' },
    ])
    await openPersonality(page)
    await expect(names(page).first()).toHaveText('Resets')
    const marks = row(page, 'Resets').getByRole('button')
    await expect(marks).toHaveText(['2026-01-18', '2026-01-19'])
    await marks.first().hover()
    await expect(told(page)).toHaveText('Went back to the seed on 2026-01-18')
    await marks.last().hover()
    await expect(told(page)).toHaveText('Went back to the end of 2026-01-17 on 2026-01-19')

    // Each line goes through every row.
    const lines = chart(page).locator('.personality-reset-line')
    await expect(lines).toHaveCount(2)
    const line = await lines.first().boundingBox()
    const lowest = await row(page, TEA).boundingBox()
    expect(line!.y + line!.height).toBeGreaterThanOrEqual(lowest!.y + lowest!.height)
  })

  test('in the light theme a narrow window shows all of it', async ({ page }) => {
    const errors: string[] = []
    page.on('console', (message) => {
      if (message.type() === 'error') errors.push(message.text())
    })
    page.on('pageerror', (error) => errors.push(error.message))
    await page.addInitScript("localStorage.setItem('synapse-desktop.theme', 'light')")
    writePersonality([...changes, { kind: 'reset', at: at(19), to: '2026-01-17' }])
    await openPersonality(page)

    // Beside its track in a wide page, above it in a narrow one.
    const nameBottom = async () => {
      const name = await row(page, PUN).locator('.personality-row-name').boundingBox()
      const track = await row(page, PUN).locator('.personality-track').boundingBox()
      return { bottom: name!.y + name!.height, track: track!.y }
    }
    const wide = await nameBottom()
    expect(wide.bottom).toBeGreaterThan(wide.track)
    await page.setViewportSize({ width: 600, height: 800 })
    await chart(page).getByRole('button', { name: 'Left (1)' }).click()
    const narrow = await nameBottom()
    expect(narrow.bottom).toBeLessThanOrEqual(narrow.track)

    // The shell is never narrower than 40rem, so the page is measured and not the window.
    const sideways = await showingPage(page).evaluate((slot) => slot.scrollWidth - slot.clientWidth)
    expect(sideways).toBe(0)
    expect(errors).toEqual([])
  })
})
