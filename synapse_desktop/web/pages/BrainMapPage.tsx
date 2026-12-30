// The page of the brain's map.

import { useCallback, useEffect, useMemo, useState, type ReactNode } from 'react'
import { BrainCanvas } from '../components/BrainCanvas.tsx'
import { BrainDay } from '../components/BrainDay.tsx'
import { BrainEntryIcon } from '../components/BrainEntryIcon.tsx'
import { BrainLitCard } from '../components/BrainLitCard.tsx'
import { BrainOff } from '../components/BrainOff.tsx'
import { BrainSourceCard } from '../components/BrainSourceCard.tsx'
import { pause, play, settle, speedOf, stillAt, timeOf, type Clock } from '../domain/brain-clock.ts'
import { boundsOf, dayOfTime, MINUTE_MS, rangeOf, type Happening } from '../domain/brain-day.ts'
import {
  isRootAddress,
  layoutOf,
  partnersOf,
  withTitles,
  type BrainLayout,
  type MapLink,
} from '../domain/brain-layout.ts'
import { finderOf, lastLit, type Known } from '../domain/brain-light.ts'
import { assignPlaces, readPlaces, writePlaces, type Places } from '../domain/brain-regions.ts'
import { countsText, happeningText } from '../domain/brain-words.ts'
import { addressOf, dayOf, entryAt, type BrainEntry, type BrainList } from '../domain/brain.ts'
import { formatTimeOfDay, timeAgo } from '../domain/format.ts'
import { useBrain } from '../state/brain.ts'
import { usePageVisible } from '../state/page-visible.tsx'
import type { Page } from '../state/state.ts'
import { useBrainDay } from '../state/useBrainDay.ts'
import { useLoad, type LoadState } from '../state/useLoad.ts'
import { transport } from '../transport/index.ts'

// How often what is beside the map follows the day while it plays. The map itself does in each frame.
const PLAYING_MS = 100
const SHOWN_EVENTS = 8
const LIVE: Clock = { mode: 'live' }
const NOTHING: readonly Happening[] = []

// What the map is made of, from the last list that was read.
interface Mapped {
  listed: Omit<Known, 'forgotten'>
  places: Places
  // What the layout depends on.
  key: string
  layout: BrainLayout
}

function mapOf(entries: readonly BrainEntry[], before: Mapped | null): Mapped {
  const places = assignPlaces(before?.places ?? readPlaces(localStorage), entries)
  const seen = new Map(before?.listed.seen)
  for (const entry of entries) seen.set(entry.id, addressOf(entry))
  const listed = { entries, seen }
  const key = JSON.stringify([
    places,
    entries.map((entry) => [
      addressOf(entry),
      entry.topic,
      entry.uses,
      entry.pinned,
      entry.links,
      entry.source,
      dayOf(entry),
    ]),
  ])
  if (before !== null && before.key === key) return { ...before, listed }
  return { listed, places, key, layout: layoutOf(entries, places) }
}

function useMapped(entries: readonly BrainEntry[]): Mapped {
  const [mapped, setMapped] = useState(() => mapOf(entries, null))
  let current = mapped
  if (mapped.listed.entries !== entries) {
    current = mapOf(entries, mapped)
    setMapped(current)
  }
  const { places } = current
  useEffect(() => writePlaces(localStorage, places), [places])
  return current
}

// The titles of the past sessions by their ids. The map shows without them until they are read, and
// also when they cannot be.
async function readTitles(): Promise<ReadonlyMap<string, string>> {
  const { Claude, Codex, Opencode } = await transport.listSessions()
  return new Map(
    [...Claude, ...Codex, ...Opencode].flatMap(({ id, title }) =>
      title === null || title.trim() === '' ? [] : [[id, title]],
    ),
  )
}

const NO_TITLES: ReadonlyMap<string, string> = new Map()

// The time, looked at every so often while the page shows.
function useNow(everyMs: number): number {
  const visible = usePageVisible()
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    if (!visible) return
    const look = () => setNow(Date.now())
    look()
    const timer = setInterval(look, everyMs)
    return () => clearInterval(timer)
  }, [everyMs, visible])
  return now
}

// When the brain last did something, as far as the page knows it. Null when nothing says it.
function lastActive(
  entries: readonly BrainEntry[],
  happenings: readonly Happening[],
): number | null {
  const times = [
    ...entries.flatMap(({ made, changed, lastUsed, lastWoken }) =>
      [made, changed, lastUsed, lastWoken?.at ?? ''].map((time) => Date.parse(time)),
    ),
    ...happenings.map(({ at }) => at),
  ].filter((time) => !Number.isNaN(time))
  return times.length === 0 ? null : times.reduce((a, b) => Math.max(a, b))
}

function Events({ events }: { events: readonly { at: number; text: string }[] }) {
  return (
    <section className="card" aria-label="What happened">
      <h2 className="card-title">What happened</h2>
      {events.length === 0 && <p className="muted">Nothing in this time.</p>}
      <ul className="brain-events">
        {events.map(({ at, text }, i) => (
          <li key={i}>
            <span className="muted">{formatTimeOfDay(new Date(at))}</span>
            <span>{text}</span>
          </li>
        ))}
      </ul>
    </section>
  )
}

function LegendMark({
  kind,
}: {
  kind: 'came-up' | 'used' | 'stopped' | 'pinned' | 'round' | 'triangle' | 'diamond' | 'root'
}) {
  return (
    <svg className="brain-legend-mark" data-kind={kind} viewBox="0 0 24 24" aria-hidden="true">
      {(kind === 'came-up' || kind === 'used' || kind === 'stopped') && (
        <circle className="brain-legend-glow" cx="12" cy="12" r={kind === 'came-up' ? 9 : 11} />
      )}
      {kind === 'triangle' && <path d="M12 7l5 9H7z" />}
      {kind === 'diamond' && <path d="M12 7l5 5-5 5-5-5z" />}
      {kind === 'root' && <rect x="6" y="8" width="12" height="8" rx="2" />}
      {kind !== 'triangle' && kind !== 'diamond' && kind !== 'root' && (
        <circle cx="12" cy="12" r="4.5" />
      )}
      {kind === 'pinned' && <circle className="brain-legend-ring" cx="12" cy="12" r="8" />}
    </svg>
  )
}

// Keeps the place of an icon, so that all words of the legend stand below each other.
function NoIcon() {
  return <span className="brain-mark" aria-hidden="true" />
}

function Legend() {
  return (
    <section className="card" aria-label="What the light means">
      <h2 className="card-title">What the light means</h2>
      <ul className="brain-legend">
        <li>
          <LegendMark kind="came-up" />
          <NoIcon /> Came up
        </li>
        <li>
          <LegendMark kind="used" />
          <NoIcon /> Used
        </li>
        <li>
          <LegendMark kind="stopped" />
          <NoIcon /> Stopped a command
        </li>
        <li>
          <LegendMark kind="pinned" />
          <BrainEntryIcon icon="pinned" /> Pinned
        </li>
        <li>
          <LegendMark kind="round" />
          <BrainEntryIcon icon="fragment" /> Lesson
        </li>
        <li>
          <LegendMark kind="triangle" />
          <BrainEntryIcon icon="intention" /> Intention
        </li>
        <li>
          <LegendMark kind="diamond" />
          <BrainEntryIcon icon="experience" /> Experience
        </li>
        <li>
          <LegendMark kind="root" />
          <NoIcon /> Session or note
        </li>
      </ul>
    </section>
  )
}

function BrainMap({
  entries,
  marked,
  onMark,
  onOpen,
}: {
  entries: readonly BrainEntry[]
  marked: string | null
  onMark: (address: string | null) => void
  onOpen: (page: Page) => void
}) {
  const { reload } = useBrain()
  const visible = usePageVisible()
  const { listed, places, layout: untitled } = useMapped(entries)
  const sessions = useLoad(readTitles)
  const titles = sessions.state.status === 'ready' ? sessions.state.data : NO_TITLES
  const layout = useMemo(() => withTitles(untitled, titles), [untitled, titles])
  const root = layout.roots.find(({ address }) => address === marked)
  // The mark on a session or a note is not one on an entry.
  const markedEntry = marked !== null && isRootAddress(marked) ? null : marked

  // The day is null while the map is live, so that it goes on with the new day after midnight.
  const [chosen, setChosen] = useState<{ day: string | null; clock: Clock }>({
    day: null,
    clock: LIVE,
  })
  const playing = chosen.clock.mode === 'playing'
  const looked = useNow(playing ? PLAYING_MS : MINUTE_MS)
  const today = dayOfTime(looked)
  const day = chosen.day ?? today
  const { state, live: arrived, forgotten: forgottenIds } = useBrainDay(day)
  const known = useMemo(() => ({ ...listed, forgotten: forgottenIds }), [listed, forgottenIds])

  // A day that cannot be read leaves the map live.
  const failed = state.status === 'failed'
  const happenings = state.status === 'ready' ? state.data : failed ? arrived : NOTHING
  const clock = failed ? LIVE : chosen.clock
  const isLive = clock.mode === 'live'
  // An event that came in since the last look is not after now.
  const newest = useMemo(
    () => happenings.reduce((last, { at }) => Math.max(last, at), 0),
    [happenings],
  )
  const now = Math.max(looked, newest)
  const { start, end } = rangeOf(day, happenings, now)
  const range = useMemo(() => ({ start, end }), [start, end])
  const time = isLive ? now : timeOf(clock, range, now)

  const look = useCallback(() => {
    const at = Date.now()
    if (clock.mode === 'live') return { now: at, past: false, speed: 1 }
    return { now: timeOf(clock, range, at), past: true, speed: speedOf(clock, range) }
  }, [clock, range])

  useEffect(() => {
    if (!playing || !visible) return
    const timer = setInterval(() => {
      setChosen((before) => {
        const after = settle(before.clock, range, Date.now())
        return after === before.clock ? before : { ...before, clock: after }
      })
    }, PLAYING_MS)
    return () => clearInterval(timer)
  }, [playing, visible, range])

  const find = useMemo(() => finderOf(happenings, known), [happenings, known])
  // The entry on the card while the person is asked about it or a command for it runs. What lights
  // up meanwhile does not take its place.
  const [held, setHeld] = useState<string | null>(null)
  const kept = markedEntry ?? held
  const ofKept = useMemo(
    () =>
      kept === null
        ? NOTHING
        : happenings.filter(({ event }) => find(event.id, event.topic).address === kept),
    [happenings, find, kept],
  )
  const lit = lastLit(kept === null ? happenings : ofKept, time)
  const litSubject = lit === null ? null : find(lit.event.id, lit.event.topic)
  const address = kept ?? litSubject?.address ?? null
  const hold = useCallback((busy: boolean) => setHeld(busy ? address : null), [address])

  // Hides a forgotten entry only until the list is read again, as its tab does.
  const [forgotten, setForgotten] = useState<{
    address: string
    entries: readonly BrainEntry[]
  } | null>(null)
  const isForgotten = forgotten?.address === address && forgotten?.entries === entries
  const entry = address === null || isForgotten ? undefined : entryAt(entries, address)

  const linked = useMemo(
    () =>
      address === null
        ? []
        : partnersOf(layout.links, address).flatMap((one) => entryAt(entries, one) ?? []),
    [layout, entries, address],
  )
  const [pointedAt, setPointedAt] = useState<MapLink | null>(null)
  // Another entry may have come onto the card under the pointer.
  const pointed = pointedAt?.a === address ? pointedAt : null

  // The same array while no more has happened, since the texts are looked up in everything held.
  const inOrder = useMemo(() => happenings.toSorted((a, b) => a.at - b.at), [happenings])
  const count = inOrder.filter(({ at }) => at <= time).length
  const events = useMemo(
    () =>
      inOrder
        .slice(Math.max(0, count - SHOWN_EVENTS), count)
        .reverse()
        .map((happening) => ({
          at: happening.at,
          text: happeningText(happening, happenings, known),
        })),
    [inOrder, count, happenings, known],
  )
  const active = useMemo(() => lastActive(entries, happenings), [entries, happenings])

  return (
    <>
      <p className="muted">
        {countsText(entries)}
        {active !== null &&
          `, last active ${timeAgo(new Date(active).toISOString(), new Date(now))}`}
      </p>
      <div className="brain-map-columns">
        <div className="brain-map-column">
          <BrainCanvas
            layout={layout}
            places={places}
            happenings={happenings}
            known={known}
            clock={look}
            playing={clock.mode === 'playing'}
            marked={root === undefined ? markedEntry : marked}
            pointed={pointed}
            onMark={onMark}
          />
          <BrainDay
            day={day}
            today={today}
            state={state}
            range={range}
            time={time}
            live={chosen.day === null}
            playing={playing}
            onDay={(next) =>
              setChosen(
                next === today
                  ? { day: null, clock: LIVE }
                  : {
                      day: next,
                      clock: { mode: 'still', at: boundsOf(next).end, isAtEnd: true },
                    },
              )
            }
            onTime={(at) => setChosen({ day, clock: stillAt(at, range, Date.now()) })}
            onPlay={() => setChosen({ day, clock: play(clock, range, Date.now()) })}
            onPause={() => setChosen({ day, clock: pause(clock, range, Date.now()) })}
            onNow={() => setChosen({ day: null, clock: LIVE })}
          />
        </div>
        <div className="brain-map-column">
          {root !== undefined && (
            <BrainSourceCard
              root={root}
              entries={root.entries.flatMap((one) => entryAt(entries, one) ?? [])}
              onMark={onMark}
              onOpen={onOpen}
            />
          )}
          <BrainLitCard
            marked={markedEntry !== null}
            loading={state.status === 'loading'}
            entry={entry}
            linked={linked}
            topic={litSubject?.topic ?? ofKept.at(-1)?.event.topic ?? null}
            lit={lit}
            past={!isLive}
            now={now}
            onMark={onMark}
            onPoint={(to) =>
              setPointedAt((before) => {
                if (to === null || address === null) return null
                const isSame = before?.a === address && before.b === to
                return isSame ? before : { a: address, b: to }
              })
            }
            onOpen={onOpen}
            onBusy={hold}
            onChanged={reload}
            onForgotten={() => {
              if (address !== null) setForgotten({ address, entries })
              reload()
            }}
          />
          <Events events={events} />
          <Legend />
        </div>
      </div>
    </>
  )
}

function contentOf(
  list: LoadState<BrainList>,
  onOpen: (page: Page) => void,
  mapOfEntries: (entries: readonly BrainEntry[]) => ReactNode,
): ReactNode {
  if (list.status === 'loading') return <p className="muted">Loading…</p>
  if (list.status === 'failed') {
    return <p role="alert">Could not read the brain: {list.error}</p>
  }
  if (list.data.state === 'off') {
    return (
      <>
        <BrainOff />
        <button
          className="secondary"
          onClick={() => onOpen({ kind: 'settings', section: 'brain' })}
        >
          Open the settings
        </button>
      </>
    )
  }
  if (list.data.entries.length === 0) {
    return <p className="muted">The brain is empty. It fills as agents work and learn.</p>
  }
  return mapOfEntries(list.data.entries)
}

// The map of the brain. The marked entry is the one the panel marks too, by its address.
export function BrainMapPage({
  marked,
  onMark,
  onOpen,
}: {
  marked: string | null
  onMark: (address: string | null) => void
  onOpen: (page: Page) => void
}): ReactNode {
  const { list } = useBrain()
  return (
    <div className="page brain-map">
      <h1 className="page-title">Brain</h1>
      {contentOf(list, onOpen, (entries) => (
        <BrainMap entries={entries} marked={marked} onMark={onMark} onOpen={onOpen} />
      ))}
    </div>
  )
}
