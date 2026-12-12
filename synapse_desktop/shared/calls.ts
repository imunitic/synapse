// The values the parameters of the messages are made of, validated at the host's boundary.

import { z } from 'zod'
import { effortSchema, isEffortFor } from './efforts.ts'
import { MODEL_NAME } from './models.ts'
import type { HomeLayout, RunRequest } from './transport.ts'

// `<repo>@<branch>`: a folder's name, with no separator and no dots alone.
export const namespaceSchema = z.string().regex(/^[A-Za-z0-9._+-]{1,128}@[A-Za-z0-9._+-]{1,128}$/)

export const harnessSchema = z.enum(['Claude', 'Codex', 'Opencode'])

// A variable's name: the form every shell takes.
export const envNameSchema = z
  .string()
  .regex(/^[A-Za-z_][A-Za-z0-9_]*$/)
  .max(128)

// A model as a harness is given it on its command line.
export const modelSchema = z.string().regex(MODEL_NAME)

// A run's selection: the harness every step uses, and optionally its model and effort, which are
// only given with the harness they are for.
export const runSelectionSchema = z
  .object({
    harness: harnessSchema,
    model: modelSchema.optional(),
    effort: effortSchema.optional(),
  })
  .superRefine((selection, ctx) => {
    if (selection.effort !== undefined && !isEffortFor(selection.harness, selection.effort)) {
      ctx.addIssue({
        code: 'custom',
        path: ['effort'],
        message: `${selection.harness} does not offer effort '${selection.effort}'`,
      })
    }
  })

// A Home card's id names its scratchpad folder, so it may not hold a separator or a dot.
export const homeCardIdSchema = z
  .string()
  .regex(/^[A-Za-z0-9_-]{1,64}$/, 'a card id is 1 to 64 letters, digits, - or _')

const fieldNameSchema = z.string().min(1, 'a field name must not be empty')

const homeViewSchema = z.discriminatedUnion('layout', [
  z
    .object({
      layout: z.literal('list'),
      items: fieldNameSchema,
      title: fieldNameSchema,
      subtitle: fieldNameSchema.optional(),
      link: fieldNameSchema.optional(),
      badge: fieldNameSchema.optional(),
      tone: fieldNameSchema.optional(),
      link2: fieldNameSchema.optional(),
      link2Label: z.string().optional(),
      details: fieldNameSchema.optional(),
      detailsLabel: z.string().optional(),
      group: fieldNameSchema.optional(),
    })
    .superRefine((view, ctx) => {
      // A label without its field is accepted and ignored.
      const labelled = [
        { field: view.link2, label: view.link2Label, path: 'link2Label', what: 'a second link' },
        { field: view.details, label: view.detailsLabel, path: 'detailsLabel', what: 'details' },
      ]
      for (const { field, label, path, what } of labelled) {
        if (field === undefined) continue
        const length = label?.length ?? 0
        if (length < 1 || length > 40) {
          ctx.addIssue({
            code: 'custom',
            path: [path],
            message: `${what} needs a label of 1 to 40 characters`,
          })
        }
      }
    }),
  z.object({
    layout: z.literal('tiles'),
    tiles: z.array(
      z.object({ field: fieldNameSchema, label: z.string(), tone: fieldNameSchema.optional() }),
    ),
  }),
  z.object({ layout: z.literal('text') }),
])

export const builtInHomeCardIds = [
  'needs-attention',
  'continue',
  'vault',
  'pipelines',
  'code-graph',
] as const

// The layout of a config without one: the Home page as it was before cards could be arranged.
export const defaultHomeLayout: HomeLayout = {
  left: ['needs-attention', 'continue'],
  right: ['vault', 'pipelines', 'code-graph'],
}

// Ids the app does not know are kept, so a layout written by a newer version still loads.
const homeLayoutSchema = z
  .object({ left: z.array(homeCardIdSchema), right: z.array(homeCardIdSchema) })
  .refine(
    (layout) => layout.left.length + layout.right.length <= 64,
    'homeLayout holds at most 64 cards',
  )
  .refine(
    (layout) =>
      new Set([...layout.left, ...layout.right]).size === layout.left.length + layout.right.length,
    'a card shows once in homeLayout',
  )

const homeCardSchema = z.object({
  id: homeCardIdSchema.refine(
    (id) => !(builtInHomeCardIds as readonly string[]).includes(id),
    'a pipeline card id must not be the id of a built-in card',
  ),
  pipeline: z.string().min(1, 'a card names its pipeline'),
  title: z
    .string()
    .min(1, 'a card title is 1 to 200 characters')
    .max(200, 'a card title is 1 to 200 characters'),
  input: z.unknown(),
  view: homeViewSchema,
})

function wholeNumber(name: string, min: number, max: number) {
  const message = `${name} is a whole number from ${min} to ${max}`
  return z.number().int(message).min(min, message).max(max, message)
}

const fontMessage =
  'a font is a CSS font list of 1 to 200 characters, without ; { } < > ( ) or a backslash'

// A font list is written into a CSS property, so it holds font names and nothing that
// could end the declaration or open a function.
const fontSchema = z
  .string()
  .min(1, fontMessage)
  .max(200, fontMessage)
  // eslint-disable-next-line no-control-regex
  .regex(/^[^;{}<>()\\\u0000-\u001f\u007f]*$/, fontMessage)
  .nullable()

const configFields = {
  workDir: z.string().min(1).nullable(),
  definitionPaths: z.array(z.string().min(1)),
  defaultHarness: harnessSchema.nullable(),
  // The model each harness is asked to use when nothing says another; none is its own default.
  defaultModels: z.partialRecord(harnessSchema, modelSchema),
  // The effort each harness is asked for when nothing says another; none is its own default.
  defaultEfforts: z.partialRecord(harnessSchema, effortSchema).superRefine((efforts, ctx) => {
    for (const harness of harnessSchema.options) {
      const effort = efforts[harness]
      if (effort !== undefined && !isEffortFor(harness, effort)) {
        ctx.addIssue({
          code: 'custom',
          path: [harness],
          message: `${harness} does not offer effort '${effort}'`,
        })
      }
    }
  }),
  env: z
    .record(envNameSchema, z.string().max(4096))
    .refine((env) => Object.keys(env).length <= 64, 'at most 64 variables'),
  recentVaults: z.array(z.string().min(1)).max(8),
  terminalFolder: z.string().min(1).max(4096).nullable(),
  graphRepos: z
    .record(namespaceSchema, z.string().min(1).max(4096))
    .refine((repos) => Object.keys(repos).length <= 64, 'at most 64 repositories'),
  homeCards: z.array(homeCardSchema).max(32, 'at most 32 cards'),
  homeLayout: homeLayoutSchema,
  homeRefreshHours: z
    .number()
    .int('homeRefreshHours is a whole number from 1 to 168')
    .min(1, 'homeRefreshHours is a whole number from 1 to 168')
    .max(168, 'homeRefreshHours is a whole number from 1 to 168'),
  appFont: fontSchema,
  terminalFont: fontSchema,
  appFontSize: wholeNumber('appFontSize', 10, 32),
  terminalFontSize: wholeNumber('terminalFontSize', 8, 40),
  fontScale: wholeNumber('fontScale', 50, 300),
  notifyWhenWaiting: z.boolean(),
}

export const appConfigSchema = z.object(configFields)

// The file as it is read: one written before a setting existed has its default.
export const storedConfigSchema = z.object({
  ...configFields,
  env: configFields.env.default({}),
  recentVaults: configFields.recentVaults.default([]),
  terminalFolder: configFields.terminalFolder.default(null),
  defaultModels: configFields.defaultModels.default({}),
  defaultEfforts: configFields.defaultEfforts.default({}),
  graphRepos: configFields.graphRepos.default({}),
  homeCards: configFields.homeCards.default([]),
  homeLayout: configFields.homeLayout.default(defaultHomeLayout),
  homeRefreshHours: configFields.homeRefreshHours.default(2),
  appFont: configFields.appFont.default(null),
  terminalFont: configFields.terminalFont.default(null),
  appFontSize: configFields.appFontSize.default(18),
  terminalFontSize: configFields.terminalFontSize.default(15),
  fontScale: configFields.fontScale.default(100),
  notifyWhenWaiting: configFields.notifyWhenWaiting.default(true),
})

export const defaultConfig: z.infer<typeof appConfigSchema> = {
  workDir: null,
  definitionPaths: [],
  defaultHarness: null,
  defaultModels: {},
  defaultEfforts: {},
  env: {},
  recentVaults: [],
  terminalFolder: null,
  graphRepos: {},
  homeCards: [],
  homeLayout: defaultHomeLayout,
  homeRefreshHours: 2,
  appFont: null,
  terminalFont: null,
  appFontSize: 18,
  terminalFontSize: 15,
  fontScale: 100,
  notifyWhenWaiting: true,
}

// A run's id names a directory, so it may not hold a separator or a dot.
export const executionIdSchema = z.string().regex(/^[A-Za-z0-9_-]{1,64}$/)

export const runRequestSchema: z.ZodType<RunRequest> = z.discriminatedUnion('command', [
  z.object({ command: z.literal('info') }),
  z.object({ command: z.literal('state') }),
  z.object({ command: z.literal('pipeline') }),
  z.object({ command: z.literal('events'), after: z.number().int().nonnegative().optional() }),
  z.object({ command: z.literal('query'), expression: z.unknown() }),
])

// What a person tells a run that waits without a terminal (`synapse-pipeline answer`): an answer to
// its question, or instructions for the step at an edge, as text; or, at an edge, to take it. Exactly
// one of the two.
export const runReplyParamsSchema = z
  .object({
    id: executionIdSchema,
    text: z.string().min(1).max(200_000).optional(),
    take: z.literal(true).optional(),
  })
  .refine((reply) => (reply.text === undefined) !== (reply.take === undefined), {
    message: 'give either text or take',
  })

export type RunReplyParams = z.infer<typeof runReplyParamsSchema>

// A definition's name is its file's name: an identifier.
export const definitionNameSchema = z
  .string()
  .regex(/^[A-Za-z][A-Za-z0-9_]*$/)
  .max(128)
