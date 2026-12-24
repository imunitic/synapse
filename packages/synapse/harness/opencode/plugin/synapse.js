// Synapse for OpenCode: shells out to the same `synapse-hook` binary Claude
// Code's hooks.json already calls, translating OpenCode's plugin callbacks
// into the same stdin JSON payload / stdout `hookSpecificOutput` shape the
// binary already reads and writes. No engine change -- see
// `synapse_cli/src/hooks/synapse-hooks-dispatch.ads`'s own doc comment for that contract.
//
// Ported to the OpenCode v2 plugin API (2.0.x). The v2 loader rejects this
// file's old shape outright at load time -- it requires a default export
// carrying an `id` plus a `setup(ctx)` function, and it never runs a bare
// named-export factory ("Plugin must export a default definition with an id
// and an effect or setup function"). The v1 hook map is kept as `server()`
// for OpenCode 1.18.29+ hosts, which read exactly that key off the default
// export; the two implementations share all state and helpers below, and
// only the wiring differs.
//
// v1 `chat.message` -> v2 `ctx.session.hook("prompt", ...)`. The v2 prompt
// hook runs once at prompt admission, before the durable inbox write, and an
// edit to `event.prompt.text` becomes the canonical persisted user input --
// so appending the synapse blocks there lands them where v1's synthetic parts
// did: delivered to the model call answering this prompt, and persisted in
// session history. That persistence is what makes the one-per-session gate
// correct across separate `opencode run` invocations -- each CLI call is its
// own short-lived process with an empty in-memory Set, so the gate re-checks
// real session history (`ctx.session.context`), not just memory.
//
// v1 `tool.execute.before` -> v2 `ctx.tool.hook("execute.before", ...)`. An
// error thrown there stops the command, and the agent reads its message as
// the reason. `before-command` stops a command once; the same command sent
// again runs.
//
// v1 `tool.execute.after` -> v2 `ctx.tool.hook("execute.after", ...)`, same
// event fields under different names (`event.tool`, `event.input` instead of
// `input.tool`, `input.args`). Text put at the end of the result there
// reaches the agent in the same turn, so what `after-command` and `staleness`
// say goes into the result, or into the message of the error when the tool
// itself failed. A result with no place for text queues it for the next
// prompt.
//
// v1 `event` -> v2 `ctx.event.subscribe()`. The end of a turn is
// `session.idle` in v1 and `session.execution.succeeded` in v2 (measured with
// 2.5.1, where `session.idle` never came). Both only notify, so the text of
// `stop-nudge` (the periodic "worth capturing" nudge) is queued and goes with
// the session's *next* admitted prompt. A v2 `session.compaction.ended` runs
// `session-start` again, whose text goes with the next prompt too.
//
// Every call names the harness, and every payload has the session and the
// directory, because the brain works by session and project. A subagent is a
// session of its own in OpenCode, told by its `parentID`; its payloads carry
// an `agent_id`, as those of Claude Code do, and the brain stays out of it.
//
// `synapse-hook`'s own binary path isn't resolved here the usual way --
// OpenCode plugins get no `${CLAUDE_PLUGIN_ROOT}`-equivalent "where am I
// installed" value, unlike Claude Code/Codex, and an npm install's binary
// lives inside a per-platform optionalDependency package
// (node_modules/@imunitic/synapse-{platform}-{arch}/bin/), a path with no
// fixed location this file could hardcode or compute at import time.
// `synapse-setup configure opencode` resolves it once, at configure time,
// and rewrites the literal string below to the real absolute path -- this
// file as shipped in the npm package is a template, not the copy that
// actually runs. `SYNAPSE_HOOK_BIN` overrides it if ever needed.

import { spawnSync } from "child_process"
import { resolve } from "path"

const HOOK_BIN = process.env.SYNAPSE_HOOK_BIN || "__SYNAPSE_HOOK_BIN__"
const SESSION_START_MARKER = "[SYNAPSE-SESSION-START]"

// The whole parsed answer, or null when the hook failed or said nothing.
function runHook(subcommand, payload) {
  const res = spawnSync(HOOK_BIN, [subcommand, "--harness", "opencode"], {
    input: JSON.stringify(payload),
    encoding: "utf8",
  })
  if (res.status !== 0 || !res.stdout) return null
  try {
    return JSON.parse(res.stdout)
  } catch {
    return null
  }
}

function contextOf(answer) {
  return answer?.hookSpecificOutput?.additionalContext || null
}

// Why the command must not run, or null when it may.
function denialOf(answer) {
  const output = answer?.hookSpecificOutput
  if (output?.permissionDecision !== "deny") return null
  return output.permissionDecisionReason || "Stopped by Synapse."
}

// What every payload has. `getSession` answers with the session's own record;
// a session it cannot tell counts as a subagent, which only keeps the brain
// out of it.
async function payloadBase(getSession, sessionID, directory) {
  const base = { session_id: sessionID, cwd: directory }
  try {
    const session = await getSession(sessionID)
    if (session && !session.parentID) return base
  } catch {
    // Not known, as below.
  }
  return { ...base, agent_id: sessionID }
}

function partID() {
  return "prt_" + Math.random().toString(36).slice(2) + Date.now().toString(36)
}

function textPart(sessionID, output, text) {
  return {
    id: partID(),
    sessionID,
    messageID: output.message.id,
    type: "text",
    text,
    synthetic: true,
  }
}

const injected = new Set()

// In-memory `injected` is a fast path only, good within one long-lived
// process (the interactive TUI). Each `opencode run` invocation is its own
// process, so `--continue`/`--session` against an existing session starts
// with an empty Set -- checking real session history is what makes this
// correct across separate CLI invocations, not just within one, confirmed
// live: without this check, a second `opencode run --continue` call
// re-injected the full vault index every time.
//
// The Set claim happens synchronously *before* the awaited history read, so
// two prompts admitted concurrently in one process cannot both pass the
// check (v1 marked only after the await, leaving that race open).
async function alreadyInjected(fetchHistory, sessionID) {
  if (injected.has(sessionID)) return true
  injected.add(sessionID)
  try {
    const history = await fetchHistory(sessionID)
    return history.some(messageHasMarker)
  } catch {
    return false
  }
}

// v1 messages carry text in `parts`; v2 session-context messages (user and
// synthetic alike) carry it flat on `text`.
function messageHasMarker(m) {
  if (typeof m?.text === "string") return m.text.startsWith(SESSION_START_MARKER)
  return (m?.parts ?? []).some((p) => p.type === "text" && p.text.startsWith(SESSION_START_MARKER))
}

const EDIT_TOOLS = new Set(["write", "edit"])

// `shell` in v2, `bash` in v1.
const SHELL_TOOLS = new Set(["shell", "bash"])

// sessionID -> nudge text from a `stop-nudge` call that had nowhere to land
// yet -- delivered on that session's next admitted prompt.
const pendingNudge = new Map()

// sessionID -> blocks of a finished tool whose result had no place for them,
// delivered the same way.
const pendingResults = new Map()

// sessionID -> what `session-start` said after the session was compacted,
// delivered the same way.
const pendingStart = new Map()

function stopReason(base, command) {
  if (!command) return null
  return denialOf(runHook("before-command", { ...base, tool_input: { command } }))
}

// The blocks for a finished tool: `outcome` has the `text` of its result, the
// `exit` status when there is one, and `failed` when the tool itself failed.
// A command's result goes to the hook in the shape of Claude Code.
function resultBlocks(base, tool, input, outcome) {
  const blocks = []
  if (SHELL_TOOLS.has(tool) && input?.command) {
    const exit = outcome.exit ?? 0
    const failed = outcome.failed || exit !== 0
    const text = contextOf(
      runHook("after-command", {
        ...base,
        hook_event_name: failed ? "PostToolUseFailure" : "PostToolUse",
        tool_input: { command: input.command },
        ...(failed
          ? { error: outcome.failed ? outcome.text || "failed" : `Exit code ${exit}\n${outcome.text}` }
          : { tool_response: { stdout: outcome.text } }),
      }),
    )
    if (text) blocks.push(`[SYNAPSE-AFTER-COMMAND]\n${text}`)
  }

  // `path` in v2, `filePath` in v1; either may be relative.
  const filePath = input?.path ?? input?.filePath
  if (EDIT_TOOLS.has(tool) && filePath && !outcome.failed) {
    const text = contextOf(
      runHook("staleness", { ...base, tool_input: { file_path: resolve(base.cwd, filePath) } }),
    )
    if (text) blocks.push(`[SYNAPSE-STALENESS]\n${text}`)
  }
  return blocks
}

function queueResults(sessionID, blocks) {
  pendingResults.set(sessionID, [...(pendingResults.get(sessionID) ?? []), ...blocks])
}

// Blocks delivered alongside a prompt, in v1's part order: session-start,
// queued nudge, queued results, prompt-context.
async function collectBlocks(base, promptText, isInjected) {
  const sessionID = base.session_id
  const blocks = []

  const queuedStart = pendingStart.get(sessionID)
  if (queuedStart) {
    pendingStart.delete(sessionID)
    blocks.push(`${SESSION_START_MARKER}\n${queuedStart}`)
  } else if (!(await isInjected())) {
    const text = contextOf(runHook("session-start", { ...base, source: "startup" }))
    if (text) blocks.push(`${SESSION_START_MARKER}\n${text}`)
  }

  const queuedNudge = pendingNudge.get(sessionID)
  if (queuedNudge) {
    pendingNudge.delete(sessionID)
    blocks.push(`[SYNAPSE-STOP-NUDGE]\n${queuedNudge}`)
  }

  const queuedResults = pendingResults.get(sessionID)
  if (queuedResults) {
    pendingResults.delete(sessionID)
    blocks.push(...queuedResults)
  }

  const known = contextOf(runHook("prompt-context", { ...base, prompt: promptText || "x" }))
  if (known) blocks.push(`[SYNAPSE-PROMPT-CONTEXT]\n${known}`)

  return blocks
}

function nudge(base) {
  const text = contextOf(runHook("stop-nudge", base))
  if (text) pendingNudge.set(base.session_id, text)
}

// ---------------------------------------------------------------------------
// v1 wiring (OpenCode 1.x): named factory plus `server()` on the default
// export, per the v1->v2 migration guide's dual-entrypoint shape.
// ---------------------------------------------------------------------------

export const Synapse = async ({ directory, client }) => {
  const getSession = async (id) => (await client.session.get({ path: { id } }))?.data
  const history = async (id) => {
    const res = await client.session.messages({ path: { id } })
    return res?.data ?? []
  }

  return {
    "chat.message": async (input, output) => {
      const sessionID = input.sessionID
      const promptText = (output.parts || [])
        .filter((p) => p.type === "text")
        .map((p) => p.text)
        .join("\n")
      const base = await payloadBase(getSession, sessionID, directory)
      const blocks = await collectBlocks(base, promptText, () => alreadyInjected(history, sessionID))
      if (blocks.length) output.parts.push(...blocks.map((block) => textPart(sessionID, output, block)))
    },

    "tool.execute.before": async (input, output) => {
      if (!SHELL_TOOLS.has(input.tool)) return
      const base = await payloadBase(getSession, input.sessionID, directory)
      const reason = stopReason(base, output?.args?.command)
      if (reason) throw new Error(reason)
    },

    "tool.execute.after": async (input, output) => {
      if (!SHELL_TOOLS.has(input.tool) && !EDIT_TOOLS.has(input.tool)) return
      const base = await payloadBase(getSession, input.sessionID, directory)
      const hasText = typeof output?.output === "string"
      const blocks = resultBlocks(base, input.tool, input.args, {
        text: hasText ? output.output : "",
        exit: output?.metadata?.exit,
      })
      if (!blocks.length) return
      if (hasText) output.output = [output.output, ...blocks].join("\n\n")
      else queueResults(input.sessionID, blocks)
    },

    event: async ({ event }) => {
      if (event.type !== "session.idle") return
      const sessionID = event.properties?.sessionID ?? event.data?.sessionID
      if (sessionID) nudge(await payloadBase(getSession, sessionID, directory))
    },
  }
}

// ---------------------------------------------------------------------------
// v2 wiring (OpenCode 2.x): registrations through the plugin context.
// ---------------------------------------------------------------------------

// What a finished tool of v2 gave: its error, or its result.
function outcomeOf(event) {
  if (event.status === "error") return { text: event.error?.message ?? "", failed: true }
  const { output, content, metadata } = event.result ?? {}
  const text =
    typeof output?.output === "string"
      ? output.output
      : (Array.isArray(content) ? content : [])
          .filter((part) => part.type === "text")
          .map((part) => part.text)
          .join("\n")
  return { text, exit: output?.exitCode ?? metadata?.exit }
}

// Whether the blocks found a place in what the agent gets from the tool.
function addToOutcome(event, blocks) {
  if (event.status === "error") {
    if (typeof event.error?.message !== "string") return false
    try {
      event.error.message = [event.error.message, ...blocks].join("\n\n")
      return true
    } catch {
      return false
    }
  }
  if (!Array.isArray(event.result?.content)) return false
  event.result = {
    ...event.result,
    content: [...event.result.content, { type: "text", text: blocks.join("\n\n") }],
  }
  return true
}

async function setup(ctx) {
  const directory = ctx.location.directory
  const getSession = async (id) => {
    const res = await ctx.session.get({ sessionID: id })
    return res?.data ?? res
  }
  const history = async (id) => {
    const res = await ctx.session.context({ sessionID: id })
    return Array.isArray(res) ? res : res?.data ?? []
  }

  await ctx.session.hook("prompt", async (event) => {
    const sessionID = event.sessionID
    const promptText = event.prompt?.text ?? ""
    const base = await payloadBase(getSession, sessionID, directory)
    const blocks = await collectBlocks(base, promptText, () => alreadyInjected(history, sessionID))
    if (blocks.length) {
      event.prompt.text = promptText ? `${promptText}\n\n${blocks.join("\n\n")}` : blocks.join("\n\n")
    }
  })

  await ctx.tool.hook("execute.before", async (event) => {
    if (!SHELL_TOOLS.has(event.tool)) return
    const base = await payloadBase(getSession, event.sessionID, directory)
    const reason = stopReason(base, event.input?.command)
    if (reason) throw new Error(reason)
  })

  await ctx.tool.hook("execute.after", async (event) => {
    if (!SHELL_TOOLS.has(event.tool) && !EDIT_TOOLS.has(event.tool)) return
    const base = await payloadBase(getSession, event.sessionID, directory)
    const blocks = resultBlocks(base, event.tool, event.input, outcomeOf(event))
    if (blocks.length && !addToOutcome(event, blocks)) queueResults(event.sessionID, blocks)
  })

  // A server loads this plugin once for each directory, and the subscription
  // is not limited to one of them: only the plugin of the session's own
  // directory answers, or a turn could count several times.
  async function isElsewhere(sessionID) {
    try {
      const home = (await getSession(sessionID))?.location?.directory
      return Boolean(home) && home !== directory
    } catch {
      return false
    }
  }

  async function onEvent(event) {
    const ended = event?.type === "session.execution.succeeded"
    if (!ended && event?.type !== "session.compaction.ended") return
    const sessionID = event.data?.sessionID
    if (!sessionID || (await isElsewhere(sessionID))) return
    const base = await payloadBase(getSession, sessionID, directory)
    if (ended) {
      nudge(base)
      return
    }
    const text = contextOf(runHook("session-start", { ...base, source: "compact" }))
    if (text) {
      injected.add(sessionID)
      pendingStart.set(sessionID, text)
    }
  }

  const controller = new AbortController()
  void (async () => {
    for await (const event of ctx.event.subscribe({ signal: controller.signal })) await onEvent(event)
  })().catch(() => {})

  return () => controller.abort()
}

export default {
  id: "synapse",
  setup,
  // v1 hook factory, read by OpenCode 1.18.29+ loaders; v2 hosts ignore it.
  server: Synapse,
}
