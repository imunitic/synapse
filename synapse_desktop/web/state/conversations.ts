// The conversations of harnesses each terminal session follows, for the Activity tab of the Changes
// sidebar: each terminal view publishes the lines of the session files it follows as they grow, and
// takes them away when it goes. Kept on the global object, as terminal-input.ts is, so that a copy
// of this module loaded again in development finds what was published before.

import { MAX_KEPT_TRANSCRIPT_LINES } from '../../shared/constants.ts'
import type { TerminalTranscript } from '../../shared/transport.ts'
import { mergeSessionLines, type FollowedHarness } from '../domain/activity.ts'

// A conversation that is followed: the lines of the session file of a harness.
export interface FollowedConversation {
  id: string
  harness: FollowedHarness
  cwd: string
  lines: string[]
  // Whether the host keeps lines before those shown, which "Load earlier" asks for.
  earlier?: boolean
}

interface Store {
  bySession: Map<string, readonly FollowedConversation[]>
  listeners: Set<() => void>
}
const global = globalThis as typeof globalThis & { __synapseConversations?: Store }
global.__synapseConversations ??= { bySession: new Map(), listeners: new Set() }
const { bySession, listeners } = global.__synapseConversations

const NONE: readonly FollowedConversation[] = []

// Replaces the conversations followed in a session, and tells the listeners.
export function setConversations(session: string, followed: readonly FollowedConversation[]): void {
  if (followed.length === 0) bySession.delete(session)
  else bySession.set(session, followed)
  for (const listener of listeners) listener()
}

// The conversations followed in a session.
export function conversationsOf(session: string): readonly FollowedConversation[] {
  return bySession.get(session) ?? NONE
}

// Told when a session's conversations change; the way to stop is what this returns.
export function onConversationsChange(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

// Asks the host for the page before what is shown of a conversation, through the terminal view
// of its session.
type Earlier = (conversation: string) => void
const earlierGlobal = globalThis as typeof globalThis & { __synapseEarlier?: Map<string, Earlier> }
earlierGlobal.__synapseEarlier ??= new Map()
const earlierBySession = earlierGlobal.__synapseEarlier

export function registerEarlier(session: string, load: Earlier): () => void {
  earlierBySession.set(session, load)
  return () => {
    if (earlierBySession.get(session) === load) earlierBySession.delete(session)
  }
}

export function loadEarlier(session: string, conversation: string): void {
  earlierBySession.get(session)?.(conversation)
}

// The conversation with the lines that came: added after what it has, as the most recent page in
// place of what it has, or as the page before it.
export function withTranscript(
  followed: FollowedConversation,
  event: TerminalTranscript & { kind: 'lines' | 'page' },
): FollowedConversation {
  const { harness, lines } = followed
  if (event.kind === 'lines') {
    // Held to what the host keeps, so that a long resumed conversation does not grow the page
    // without end; "Load earlier" could not bring back older lines anyway.
    const merged = mergeSessionLines(harness, lines, event.lines)
    const over = merged.length - MAX_KEPT_TRANSCRIPT_LINES
    return { ...followed, lines: over > 0 ? merged.slice(over) : merged }
  }
  if (event.place === 'replace') {
    return {
      ...followed,
      lines: mergeSessionLines(harness, [], event.lines),
      earlier: event.earlier,
    }
  }
  return {
    ...followed,
    lines: mergeSessionLines(harness, event.lines, lines),
    earlier: event.earlier,
  }
}
