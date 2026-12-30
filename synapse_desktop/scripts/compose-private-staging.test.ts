// Settings of the live Compose file that keep the site up; resolved as Compose does, merge keys
// included. The containers themselves are checked by private-staging-smoke.sh in CI.
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { parse } from 'yaml'

interface Service {
  readonly restart?: string
}

const compose = parse(
  readFileSync(join(import.meta.dirname, '..', 'compose.private-staging.yml'), 'utf8'),
  { merge: true },
) as { services: Record<string, Service> }

describe('compose.private-staging.yml', () => {
  it('starts every service again after a crash, an out-of-memory kill or a daemon restart', () => {
    expect(Object.keys(compose.services).sort()).toEqual(['backend_a', 'backend_b', 'gateway'])
    for (const [name, service] of Object.entries(compose.services)) {
      expect(service.restart, name).toBe('unless-stopped')
    }
  })
})
