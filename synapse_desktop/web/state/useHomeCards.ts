// The Home cards: each pipeline card with its runs and the final result of its last completed run,
// and the app-wide timer that refreshes them. A view card is listed here with no run; it reads its
// view itself each time it shows. One state is shared through a context, so the Home
// page and the timer see the same runs.

import {
  createContext,
  createElement,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type JSX,
  type ReactNode,
} from 'react'
import type { HomeCard } from '../../shared/transport.ts'
import { listDefinitions } from '../domain/definitions.ts'
import {
  cardState,
  cardsToRefresh,
  isPipelineCard,
  readCardRuns,
  startCardRun,
  type CardResult,
  type CardRuns,
  type CardWork,
} from '../domain/home-cards.ts'
import { transport } from '../transport/index.ts'
import { useConfig } from './config.tsx'
import { useWatch } from './useWatch.ts'

const HOUR_MS = 60 * 60 * 1000
// How often the cards are read again while one has a run: the card's records folder is not
// watched, so its run's end is found by reading.
const RUNNING_POLL_MS = 3000

// A Home card with all its face shows.
export interface HomeCardView {
  card: HomeCard
  runs: CardRuns
  result: CardResult | null
  // What the running run is doing; null while no run goes.
  work: CardWork | null
  // The pipeline is no longer among the definitions.
  missing: boolean
  // Why the last refresh could not start a run, or null when it started or none was asked for.
  startError: string | null
}

interface HomeCardsApi {
  cards: HomeCardView[]
  refresh: (card: HomeCard) => Promise<void>
}

const HomeCardsContext = createContext<HomeCardsApi | null>(null)

// Reads every card's runs and result, and refreshes every card on the configured interval while
// the app runs. It starts no run when it mounts.
export function HomeCardsProvider({ children }: { children: ReactNode }): JSX.Element {
  const { state: config } = useConfig()
  const homeCards = config.status === 'ready' ? config.config.homeCards : null
  const refreshHours = config.status === 'ready' ? config.config.homeRefreshHours : null
  const [read, setRead] = useState<Omit<HomeCardView, 'startError'>[]>([])
  // Why a card's last refresh could not start a run, by card id. Kept here, since no run record
  // is made for it.
  const [startErrors, setStartErrors] = useState<ReadonlyMap<string, string>>(new Map())
  const cards = useMemo(
    () => read.map((view) => ({ ...view, startError: startErrors.get(view.card.id) ?? null })),
    [read, startErrors],
  )
  const [version, setVersion] = useState(0)
  const reread = useCallback(() => setVersion((v) => v + 1), [])
  useWatch('work', reread)
  useWatch('definitions', reread)

  useEffect(() => {
    if (homeCards === null || homeCards.length === 0) {
      setRead((now) => (now.length === 0 ? now : []))
      return
    }
    let current = true
    void readCards(homeCards).then((views) => {
      if (current) setRead(views)
    })
    return () => {
      current = false
    }
  }, [homeCards, version])

  const anyRunning = read.some((view) => view.runs.running !== null)
  useEffect(() => {
    if (!anyRunning) return
    const timer = setInterval(reread, RUNNING_POLL_MS)
    return () => clearInterval(timer)
  }, [anyRunning, reread])

  // The cards whose run is being started, so a second press does not start another before the
  // first run shows among the runs.
  const starting = useRef(new Set<string>())
  const latest = useRef(cards)
  useEffect(() => {
    latest.current = cards
  })

  const refresh = useCallback(
    async (card: HomeCard) => {
      if (!isPipelineCard(card)) return
      const known = latest.current.find((view) => view.card.id === card.id)
      if (known?.runs.running != null || starting.current.has(card.id)) return
      starting.current.add(card.id)
      const startError = (error: string | null) =>
        setStartErrors((now) => {
          if ((now.get(card.id) ?? null) === error) return now
          const next = new Map(now)
          if (error === null) next.delete(card.id)
          else next.set(card.id, error)
          return next
        })
      try {
        await startCardRun(transport, card)
        startError(null)
      } catch (error) {
        startError(error instanceof Error ? error.message : String(error))
      } finally {
        starting.current.delete(card.id)
        reread()
      }
    },
    [reread],
  )

  // The app-wide timer: started when the app shows, whatever page is visible.
  useEffect(() => {
    if (refreshHours === null) return
    const timer = setInterval(() => {
      const views = latest.current
      const running = new Set(
        views.filter((view) => view.runs.running !== null).map((view) => view.card.id),
      )
      for (const id of starting.current) running.add(id)
      const due = cardsToRefresh(
        views.map((view) => view.card),
        running,
      )
      for (const card of due) void refresh(card).catch(() => undefined)
    }, refreshHours * HOUR_MS)
    return () => clearInterval(timer)
  }, [refreshHours, refresh])

  const api = useMemo(() => ({ cards, refresh }), [cards, refresh])
  return createElement(HomeCardsContext, { value: api }, children)
}

// The cards of the surrounding provider.
export function useHomeCards(): HomeCardsApi {
  const api = useContext(HomeCardsContext)
  if (api === null) throw new Error('useHomeCards needs a HomeCardsProvider')
  return api
}

// Every card with its runs, its last completed run's result, and whether its pipeline is gone.
async function readCards(cards: readonly HomeCard[]): Promise<Omit<HomeCardView, 'startError'>[]> {
  const definitions = await listDefinitions(transport).catch(() => null)
  const pipelines =
    definitions === null
      ? null
      : new Set(definitions.filter((d) => d.kind === 'pipeline').map((d) => d.name))
  return Promise.all(
    cards.map(async (card) => {
      if (!isPipelineCard(card)) {
        const none = { running: null, lastCompleted: null, failedSince: null }
        return { card, runs: none, result: null, work: null, missing: false }
      }
      const { runs, result, work } = await readCardRuns(transport, card).catch(() => ({
        runs: cardState([], card),
        result: null,
        work: null,
      }))
      // When the definitions cannot be read, a card is not said to be missing its pipeline.
      const missing = pipelines !== null && !pipelines.has(card.pipeline)
      return { card, runs, result, work, missing }
    }),
  )
}
