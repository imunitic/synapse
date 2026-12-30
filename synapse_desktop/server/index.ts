// The Node host of the served build: it serves the bus on a WebSocket and nothing else.

import { randomBytes } from 'node:crypto'
import { createServer } from 'node:http'
import { homedir } from 'node:os'
import { BUS_PATH } from '../shared/constants.ts'
import { ports } from '../shared/ports.ts'
import { runCli, runCliBytes } from './cli.ts'
import { contentRootToSet } from './inject.ts'
import { configFile } from './config-store.ts'
import { systemBrainFollower } from './brain.ts'
import { attachBus, GATEWAY_MAX_MESSAGE_BYTES, LOCAL_USER, nodeCapabilities } from './bus.ts'
import { dropUnclaimedUpgrades } from './upgrade.ts'
import { agentRunsEnvironment, handleAgentRuns, newAgentRunsToken } from './agent-runs.ts'
import { runAgent } from './generate.ts'
import { createLinkHub, handleLinks, linksEnvironment, newLinksToken } from './links.ts'
import { createModelStore, modelCacheFile } from './model-store.ts'
import { createNoteSession } from './note-agent.ts'
import { createNoteRuns } from './note-runs.ts'
import { systemOpener } from './open-file.ts'
import { askLoginShell } from './doctor.ts'
import { createRunStarter } from './runs.ts'
import { planSession } from './inject.ts'
import { defaultPlan, injectDeps, sessionsRoot, spawnPty } from './terminal.ts'
import { createSessions } from './terminal-sessions.ts'
import { requireSupportedHostMode } from './host-mode.ts'
import { privateBackendOrigin } from './private-backend-origin.ts'
import { privateNetworkBind } from './private-network-bind.ts'
import { createUsage, systemProviders } from './usage.ts'
import { hostRelease } from './release.ts'

requireSupportedHostMode(process.env)

const { web: WEB_PORT, server: SERVER_PORT } = ports(process.env)
// The app's own programs find the shipped views and reports by the content root.
const contentRoot = await contentRootToSet(process.env)
if (contentRoot !== null) process.env.SYNAPSE_CONTENT_ROOT = contentRoot
const environment = { env: process.env, home: homedir() }
const suppliedToken = process.env.SYNAPSE_DESKTOP_TOKEN
const bindAddress = privateNetworkBind(process.env)
// The backend credential belongs to the bus policy, not to spawned programs.
delete process.env.SYNAPSE_DESKTOP_TOKEN
const token = suppliedToken ? suppliedToken : randomBytes(24).toString('hex')
// The links of the host's terminals, for the page; their token only sends a link.
const links = createLinkHub()
const linksToken = newLinksToken()
// What a tab hands an agent's interactive run over with; its token only starts such a run.
const runsToken = newAgentRunsToken()

const policy = {
  allowedHosts: new Set([
    `127.0.0.1:${SERVER_PORT}`,
    `localhost:${SERVER_PORT}`,
    `${bindAddress}:${SERVER_PORT}`,
  ]),
  allowedOrigins: new Set([
    `http://127.0.0.1:${WEB_PORT}`,
    `http://localhost:${WEB_PORT}`,
    ...privateBackendOrigin(process.env),
  ]),
  token,
}

const models = createModelStore({ file: modelCacheFile(environment), env: process.env })

const usage = createUsage({ providers: systemProviders(environment, configFile(environment)) })

const context = {
  environment,
  models,
  configFile: configFile(environment),
  runCli,
  runCliBytes,
  openFile: systemOpener(process.platform, process.env),
  agent: runAgent,
  runs: createRunStarter('synapse-pipeline', process.env, undefined, () =>
    askLoginShell(process.env),
  ),
  noteRuns: createNoteRuns(),
  noteSession: createNoteSession((harness) => planSession(harness, injectDeps(environment))),
  usage,
  links,
  brain: systemBrainFollower(environment, configFile(environment)),
}

// Everything but the bus, the terminals, and the links and runs of the terminals is refused.
const server = createServer((req, res) => {
  if (handleLinks(req, res, links, linksToken)) return
  if (handleAgentRuns(req, res, agentRuns)) return
  res.writeHead(404, { 'content-type': 'text/plain' })
  res.end('not found')
})
dropUnclaimedUpgrades(server, [BUS_PATH])
const sessions = createSessions({
  environment,
  configFile: context.configFile,
  spawn: spawnPty,
  plan: defaultPlan(environment),
  maxTerminals: 8,
  sessionsRoot: sessionsRoot(environment),
  terminalEnvironment: linksEnvironment(bindAddress, SERVER_PORT, linksToken),
  tabEnvironment: agentRunsEnvironment(bindAddress, SERVER_PORT, runsToken),
  // A harness that just ended has likely changed its usage.
  onExit: usage.nudge,
})
const agentRuns = {
  sessions,
  owner: LOCAL_USER,
  token: runsToken,
  environment,
  configFile: context.configFile,
}
// A private user container also tells the page which release it runs.
const release = hostRelease(process.env)
attachBus(server, {
  policy,
  context,
  sessions,
  capabilities: release === undefined ? nodeCapabilities : { ...nodeCapabilities, release },
  // A private address means a user container behind the gateway, which relays at most this much.
  ...(bindAddress === '127.0.0.1' ? {} : { maxMessageBytes: GATEWAY_MAX_MESSAGE_BYTES }),
})
server.listen(SERVER_PORT, bindAddress, () => {
  console.log(`synapse-desktop server listening on ${bindAddress}:${SERVER_PORT}`)
  // The models of the harnesses are read again, behind whatever is kept of them.
  void models.refreshAll()
  if (!suppliedToken) console.log(`token: ${token}`)
})

// How long a terminal session has to end after SIGHUP before it is killed, and how long the whole
// shutdown may take before the host exits anyway.
const SESSION_GRACE_MS = 2000
const SHUTDOWN_LIMIT_MS = 3000

// Stopping the host ends everything it started: the runs it started, every terminal session and
// the command that follows the brain.
async function shutdown(): Promise<void> {
  setTimeout(() => process.exit(0), SHUTDOWN_LIMIT_MS).unref()
  context.runs.stopAll()
  context.brain.stop()
  await sessions.shutdown(SESSION_GRACE_MS)
  server.close()
  process.exit(0)
}
process.once('SIGINT', () => void shutdown())
process.once('SIGTERM', () => void shutdown())
