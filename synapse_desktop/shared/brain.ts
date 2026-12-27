// What happened in the brain, as `synapse brain log --format json` prints it and a host publishes
// it on the `brain` topic. The Rust host has the same messages in `src-tauri/src/brain.rs`.

import { z } from 'zod'

// Every member is always there, and '' when there is nothing to say.
export const brainEventSchema = z.object({
  at: z.string(),
  topic: z.string(),
  harness: z.string(),
  session: z.string(),
  // A word this version does not know is kept: the page only reads the list again on it.
  event: z.string(),
  id: z.string(),
  other: z.string(),
  cue: z.string(),
  query: z.string(),
})

// `began`: the host follows the brain from here on, and what a page shows may be older.
export const brainMessageSchema = z.union([z.object({ began: z.literal(true) }), brainEventSchema])

// One thing that happened in the brain.
export type BrainEvent = z.infer<typeof brainEventSchema>
// What is published on the `brain` topic: an event, or that following began.
export type BrainMessage = z.infer<typeof brainMessageSchema>
