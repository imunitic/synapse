// What a private user container runs: the release commit its image was built
// from (SYNAPSE_RELEASE, set by scripts/live-deploy.sh) and the installed
// Synapse version. Read once at startup; anything unknown is left out.
import { execFileSync } from 'node:child_process'
import type { Capabilities } from '../shared/protocol.ts'

type Release = NonNullable<Capabilities['release']>

export function hostRelease(
  env: NodeJS.ProcessEnv,
  synapseVersion: () => string = () =>
    execFileSync('synapse', ['--version'], { encoding: 'utf8', timeout: 5000 }),
): Release | undefined {
  const release: { commit?: string; synapse?: string } = {}
  const commit = env.SYNAPSE_RELEASE
  if (commit !== undefined && /^[0-9a-f]{7,40}$/.test(commit)) release.commit = commit
  try {
    const version = /\d+\.\d+\.\d+[0-9A-Za-z.+-]*/.exec(synapseVersion())?.[0]
    if (version !== undefined) release.synapse = version
  } catch {
    // Synapse is not installed or does not answer: leave the version out.
  }
  return Object.keys(release).length === 0 ? undefined : release
}
