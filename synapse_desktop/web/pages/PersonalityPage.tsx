// The page of the personality. It is only to look at.

import type { ReactNode } from 'react'
import { BrainOff } from '../components/BrainOff.tsx'
import { PersonalityChart } from '../components/PersonalityChart.tsx'
import {
  dayOf,
  enterText,
  onTheWay,
  placesText,
  progressText,
  shownText,
  type Personality,
} from '../domain/personality.ts'
import type { Page } from '../state/state.ts'
import { usePersonality } from '../state/usePersonality.ts'

function Off({ setting, onOpen }: { setting: string; onOpen: (page: Page) => void }) {
  return (
    <>
      {setting === 'SYNAPSE_BRAIN' ? (
        <BrainOff />
      ) : (
        <p>
          The personality is switched off by the setting <span className="mono">{setting}</span>.
        </p>
      )}
      <button className="secondary" onClick={() => onOpen({ kind: 'settings', section: 'brain' })}>
        Open the settings
      </button>
    </>
  )
}

function GoesNext() {
  return <p className="personality-next">Goes next when another trait enters</p>
}

function Today({ personality }: { personality: Personality }) {
  const { seed, traits, nextToGo } = personality
  const present = traits.filter(({ state }) => state === 'in')
  const seedStands =
    seed.state === 'in' ? 'still a part of the personality' : 'nothing of it is left'
  return (
    <section className="card" aria-label="Today">
      <h2 className="card-title">Today</h2>
      <p className="muted">{placesText(personality)}</p>
      <div>
        <p className="brain-text">{seed.text}</p>
        <p className="muted">
          Seed of {dayOf(seed.entered)}, {seedStands}
        </p>
        {seed.id === nextToGo && <GoesNext />}
      </div>
      {present.length === 0 ? (
        <p>No trait has formed yet.</p>
      ) : (
        <ul className="personality-traits" aria-label="Traits">
          {present.map((trait) => (
            <li key={trait.id}>
              <p className="brain-text">{trait.text}</p>
              <p className="muted">
                Since {dayOf(trait.entered)}. {shownText(trait)}
              </p>
              {trait.id === nextToGo && <GoesNext />}
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

function OnTheWay({ personality }: { personality: Personality }) {
  const { limits } = personality
  const coming = onTheWay(personality)
  return (
    <section className="card" aria-label="On the way">
      <h2 className="card-title">On the way</h2>
      <p className="muted">{enterText(limits)}</p>
      {coming.length === 0 ? (
        <p>Nothing is on the way.</p>
      ) : (
        <ul className="personality-traits" aria-label="Traits on the way">
          {coming.map((trait) => (
            <li key={trait.id}>
              <p className="brain-text">{trait.text}</p>
              <p className="muted">{progressText(trait, limits)}</p>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

function Content({ onOpen }: { onOpen: (page: Page) => void }): ReactNode {
  const state = usePersonality()
  if (state.status === 'loading') return <p className="muted">Loading…</p>
  if (state.status === 'failed') {
    return <p role="alert">Could not read the personality: {state.error}</p>
  }
  const { read, at } = state.data
  if (read.state === 'off') return <Off setting={read.setting} onOpen={onOpen} />
  if (read.state === 'none') {
    return (
      <p>
        There is no personality yet. This command begins one:{' '}
        <span className="mono">synapse personality seed</span>
      </p>
    )
  }
  return (
    <>
      <Today personality={read.personality} />
      <OnTheWay personality={read.personality} />
      <section className="card" aria-label="Over time">
        <h2 className="card-title">Over time</h2>
        <PersonalityChart personality={read.personality} now={at} />
      </section>
    </>
  )
}

// The character of today, the traits on their way, and how both changed over time.
export function PersonalityPage({ onOpen }: { onOpen: (page: Page) => void }) {
  return (
    <div className="page full personality">
      <h1 className="page-title">Personality</h1>
      <Content onOpen={onOpen} />
    </div>
  )
}
