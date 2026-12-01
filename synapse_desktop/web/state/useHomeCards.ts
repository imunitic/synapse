// The Home pipeline cards: each card with its runs and the final result of its last completed run,
// and the app-wide timer that refreshes them. One state is shared through a context, so the Home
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
import { listExecutions } from '../domain/executions.ts'
import {
  cardRunName,
  cardState,
  cardsToRefresh,
  readFinalResult,
  type CardResult,
  type CardRuns,
} from '../domain/home-cards.ts'
import { transport } from '../transport/index.ts'
import { useConfig } from './config.tsx'
import { useWatch } from './useWatch.ts'

const HOUR_MS = 60 * 60 * 1000

export interface HomeCardView {
  card: HomeCard
  runs: CardRuns
  result: CardResult | null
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

  // The cards whose run is being started, so a second press does not start another before the
  // first run shows among the runs.
  const starting = useRef(new Set<string>())
  const latest = useRef(cards)
  useEffect(() => {
    latest.current = cards
  })

  const refresh = useCallback(
    async (card: HomeCard) => {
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
        const { path } = await transport.homeCardFolder(card.id)
        await transport.startRun(card.pipeline, card.input, path, cardRunName(card))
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

export function useHomeCards(): HomeCardsApi {
  const api = useContext(HomeCardsContext)
  if (api === null) throw new Error('useHomeCards needs a HomeCardsProvider')
  return api
}

// Every card with its runs, its last completed run's result, and whether its pipeline is gone.
async function readCards(cards: readonly HomeCard[]): Promise<Omit<HomeCardView, 'startError'>[]> {
  const [runs, definitions, paths] = await Promise.all([
    listExecutions(transport).catch(() => []),
    listDefinitions(transport).catch(() => null),
    transport.getPaths().catch(() => null),
  ])
  const pipelines =
    definitions === null
      ? null
      : new Set(definitions.filter((d) => d.kind === 'pipeline').map((d) => d.name))
  const recordsDir = paths?.recordsDir ?? null
  return Promise.all(
    cards.map(async (card) => {
      const state = cardState(runs, card)
      const completed = state.lastCompleted
      const result =
        completed === null || recordsDir === null
          ? null
          : await transport
              .readText(`${recordsDir}/${completed.id}/execution.json`)
              .then(readFinalResult)
              .catch(() => null)
      // When the definitions cannot be read, a card is not said to be missing its pipeline.
      const missing = pipelines !== null && !pipelines.has(card.pipeline)
      return { card, runs: state, result, missing }
    }),
  )
}
