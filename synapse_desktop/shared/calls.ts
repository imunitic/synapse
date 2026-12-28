// The values the parameters of the messages are made of, validated at the host's boundary.

import { z } from 'zod'
import { effortSchema, isEffortFor } from './efforts.ts'
import { MODEL_NAME } from './models.ts'
import type { HomeCard, HomeLayout, ReportHomeCard, RunRequest, ViewHomeCard } from './transport.ts'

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

// The most cards a config holds.
export const MAX_HOME_CARDS = 32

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

// The cards the app once drew itself: a stored layout that still names one loses it.
export const removedHomeCardIds = [
  'needs-attention',
  'continue',
  'pipelines',
  'code-graph',
] as const

// The built-in Vault card, which is gone: a stored layout that still names it gets the cards over
// the shipped views in its place, once (see `withVaultViewCards`).
export const removedVaultCardId = 'vault'

// The cards over the shipped views that took the place of the Vault card, titled as the sections of
// the report `Status` are. A person can change or remove them like any card.
export const vaultViewCards: ViewHomeCard[] = [
  {
    id: 'designs-discussing',
    vaultView: 'Designs_Discussing',
    title: 'Discussing',
    view: {
      layout: 'list',
      items: 'rows',
      title: 'frontmatter.title',
      subtitle: 'frontmatter.note_id',
    },
  },
  {
    id: 'ready-without-task',
    vaultView: 'Ready_Without_Task',
    title: 'Ready, not yet compiled',
    view: {
      layout: 'list',
      items: 'rows',
      title: 'frontmatter.title',
      subtitle: 'frontmatter.note_id',
    },
  },
  {
    id: 'open-questions',
    vaultView: 'Ready_With_Open_Questions',
    title: 'Open questions',
    view: {
      layout: 'list',
      items: 'rows',
      title: 'frontmatter.title',
      subtitle: 'frontmatter.note_id',
    },
  },
  {
    id: 'tasks-open',
    vaultView: 'Tasks_Open',
    title: 'In progress',
    view: {
      layout: 'list',
      items: 'rows',
      title: 'frontmatter.title',
      subtitle: 'frontmatter.task_id',
      badge: 'frontmatter.status',
    },
  },
  {
    id: 'tasks-in-review',
    vaultView: 'Tasks_In_Review',
    title: 'Awaiting review',
    view: {
      layout: 'list',
      items: 'rows',
      title: 'frontmatter.title',
      subtitle: 'frontmatter.task_id',
    },
  },
]

// The layout of a config written before cards could be arranged, which still has the Vault card.
const storedDefaultHomeLayout: HomeLayout = {
  wide: [],
  left: ['needs-attention', 'continue'],
  right: [removedVaultCardId, 'pipelines'],
}

// The one card of a new config.
export const statusCard: ReportHomeCard = {
  id: 'status',
  vaultReport: 'Status',
  title: 'Status',
  view: {
    layout: 'list',
    items: 'rows',
    title: 'frontmatter.title',
    subtitle: 'frontmatter.note_id',
    badge: 'frontmatter.status',
    group: 'section',
  },
}

// The layout of a new config.
export const defaultHomeLayout: HomeLayout = { wide: ['status'], left: [], right: [] }

// Ids the app does not know are kept, so a layout written by a newer version still loads.
const homeLayoutSchema = z
  .object({
    // A layout written before the wide section existed has no card in it.
    wide: z.array(homeCardIdSchema).default([]),
    left: z.array(homeCardIdSchema),
    right: z.array(homeCardIdSchema),
  })
  .refine(
    ({ wide, left, right }) => wide.length + left.length + right.length <= 64,
    'homeLayout holds at most 64 cards',
  )
  .refine(
    ({ wide, left, right }) =>
      new Set([...wide, ...left, ...right]).size === wide.length + left.length + right.length,
    'a card shows once in homeLayout',
  )

const homeCardSchema = z
  .object({
    id: homeCardIdSchema,
    // Exactly one of the three is the card's source.
    pipeline: z.string().min(1, 'a card names its pipeline').optional(),
    vaultView: z
      .string()
      .regex(/^[A-Za-z][A-Za-z0-9_]*$/, 'a card names its view by its id')
      .optional(),
    vaultReport: z
      .string()
      .regex(/^[A-Za-z][A-Za-z0-9_]*$/, 'a card names its report by its id')
      .optional(),
    title: z
      .string()
      .min(1, 'a card title is 1 to 200 characters')
      .max(200, 'a card title is 1 to 200 characters'),
    // A pipeline card's run input; a view or report card has none.
    input: z.unknown().optional(),
    view: homeViewSchema,
  })
  .superRefine((card, ctx) => {
    const sources = [card.pipeline, card.vaultView, card.vaultReport].filter(
      (source) => source !== undefined,
    )
    if (sources.length > 1) {
      ctx.addIssue({
        code: 'custom',
        message: 'a card shows one of a pipeline, a view or a report',
      })
    } else if (sources.length === 0) {
      ctx.addIssue({ code: 'custom', message: 'a card names its pipeline, its view or its report' })
    }
  })
  // The card as the app knows it: one with a view or a report keeps no input, one with a pipeline
  // always has one, null when none was given.
  .transform(({ pipeline, vaultView, vaultReport, input, ...card }): HomeCard => {
    if (vaultView !== undefined) return { ...card, vaultView }
    if (vaultReport !== undefined) return { ...card, vaultReport }
    return { ...card, pipeline: pipeline ?? '', input: input ?? null }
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
  homeCards: z.array(homeCardSchema).max(MAX_HOME_CARDS, 'at most 32 cards'),
  homeLayout: homeLayoutSchema,
  homeColumns: z.enum(['equal', 'left-wider', 'right-wider']),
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
  brainGlow: z.boolean(),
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
  homeCards: configFields.homeCards.default([]),
  homeLayout: configFields.homeLayout.default(storedDefaultHomeLayout),
  homeColumns: configFields.homeColumns.default('left-wider'),
  homeRefreshHours: configFields.homeRefreshHours.default(2),
  appFont: configFields.appFont.default(null),
  terminalFont: configFields.terminalFont.default(null),
  appFontSize: configFields.appFontSize.default(18),
  terminalFontSize: configFields.terminalFontSize.default(15),
  fontScale: configFields.fontScale.default(100),
  notifyWhenWaiting: configFields.notifyWhenWaiting.default(true),
  brainGlow: configFields.brainGlow.default(true),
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
  homeCards: [statusCard],
  homeLayout: defaultHomeLayout,
  homeColumns: 'left-wider',
  homeRefreshHours: 2,
  appFont: null,
  terminalFont: null,
  appFontSize: 18,
  terminalFontSize: 15,
  fontScale: 100,
  notifyWhenWaiting: true,
  brainGlow: true,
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

// What a person tells a waiting run.
export type RunReplyParams = z.infer<typeof runReplyParamsSchema>

// The run that `run.pause` holds, `run.resume` lets go on and `run.continue` goes on with.
export const runPauseParamsSchema = z.object({ id: executionIdSchema })

// A definition's name is its file's name: an identifier.
export const definitionNameSchema = z
  .string()
  .regex(/^[A-Za-z][A-Za-z0-9_]*$/)
  .max(128)
