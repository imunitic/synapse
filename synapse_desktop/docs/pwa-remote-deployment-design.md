# Private PWA remote-host design

**Status:** live for two users on a private VPS since 2026-12-14, behind HTTPS, deployed only by `scripts/live-deploy.sh` (see "Live deployment"). The branch is under review and not merged.

Sections headed with a date record the design and its status at that date and are historical: their "not yet implemented", "not deployable" and "remote mode refuses startup" statements describe that day. Where they disagree with the sections without a date ("Logins", "Live deployment"), those describe what runs now.

## Preserve the current architecture

Synapse already serves the same React interface through two transports:

- Tauri desktop IPC to its embedded Rust host.
- Browser WebSocket to the Node host, using a token injected by the localhost Vite proxy.

Do not replace the shared protocol or introduce a separate application architecture. The existing Tauri desktop, local Node host and Node/Rust localhost end-to-end suites remain supported exactly as before.

## Accepted private deployment shape

```text
iPad / Android / browser (PWA)
               |
     private HTTPS origin
               |
   authenticated gateway (user/session owner)
          /                 \
  user A private route    user B private route
          |                   |
  user A Node container   user B Node container
  + PTY + CLIs + Git      + PTY + CLIs + Git
          |                   |
  user A credentials      user B credentials
  and storage volumes     and storage volumes
```

**One Node host per user.** Existing single-user terminal/session semantics may remain local to each host. The remote gateway owns authentication, session expiry and _authorization of the mapping_ between an authenticated principal and its host. The browser must never supply a trusted target container ID.

The backend must not be reachable directly from the public interface or another user's container, and the gateway-to-backend link must be independently authenticated or otherwise strongly bound to that isolated backend. No direct WebSocket upgrade may bypass gateway policy. Preserve Origin/Host checks and account for proxy headers, WebSocket reconnect, logout and session revocation.

## Container boundary

- Use a single reproducible application image, instantiated separately per user.
- Run as non-root with no privileged mode; drop unnecessary capabilities, restrict filesystem and network access, do not mount Docker's socket or arbitrary host paths.
- Keep per-user HOME, Claude/Codex login state, Vault checkout, Git credentials, workspace and terminal sessions in separate narrowly scoped persistent volumes.
- Control CPU, memory and process counts individually. Docker is isolation, not a virtual-machine-grade security guarantee: review the kernel-sharing risk before public/multi-tenant use.
- Separate live agents from deployment lifecycle. Rebuilds/restarts must account for work in progress and not discard unpushed changes.
- Keep user-owned remote Git repositories as the durable source of project content; no sole-copy manuscript or source work in disposable container storage.

## Provisional 8 GB VPS resource budget (as first planned; the live limits are in `compose.private-staging.yml`)

These are **initial caps, not measured requirements**. Both users may run at the same time. Limit the Synapse workloads while retaining room for ReadBack and the operating system:

| Service                                           | Memory cap |  CPU cap | PID cap |
| ------------------------------------------------- | ---------: | -------: | ------: |
| User A Synapse Node host, CLI and PTYs (combined) |    1.5 GiB |  1.0 CPU |     256 |
| User B Synapse Node host, CLI and PTYs (combined) |    1.5 GiB |  1.0 CPU |     256 |
| Gateway                                           |    256 MiB | 0.25 CPU |      64 |

The total configured Synapse memory ceiling is **3.25 GiB**; it is not a reservation and does not mean that 4.75 GiB is guaranteed available for ReadBack. Host memory, filesystem cache, ReadBack's worker processes and other services must all be observed. CPU caps are quotas, not dedicated cores. Disk quotas, temporary build-space limits and per-user agent concurrency must be added before actual deployment.

- Initially permit **one active CLI agent task per user**; interactive PTYs still share that user's container cap.
- Measure peak memory, CPU, swap and OOM events for ReadBack and Synapse staging before enabling simultaneous agent sessions.
- If an agent exceeds its cap, expect possible termination rather than weakening container isolation or letting Synapse exhaust host RAM. Revise caps based on actual observed demand.
- No automatic user container restart while work is running, unless required for safety; preserve and sync unsent work first.

## Authenticated gateway contract (as first planned)

- The browser continues using the existing same-origin `/api/bus` WebSocket URL. No new client-provided backend IDs or changes to Synapse bus messages.
- The gateway validates a real server-side authenticated session before any WebSocket upgrade, maps the verified user ID to a fixed operator-owned backend allowlist, and refuses unknown or mismatched mappings. See `server/gateway-routing.ts` for a **pure routing-policy helper only**, not an actual gateway or auth implementation.
- The gateway must use secure, HttpOnly cookies and anti-CSRF/Origin rules appropriate to the eventual private HTTPS origin; authenticate page delivery and WebSocket upgrades consistently.
- Expiry, logout or revocation must terminate already-upgraded sockets too; checking a cookie only at upgrade is not sufficient.
- Do not forward user-supplied destination, Host, identity, session or backend-token headers as trusted. The gateway injects only its own per-container internal token or equivalent private backend authentication.
- Node hosts must validate that gateway-injected credential and remain unreachable directly from user browsers or neighboring user containers. A private Docker network alone does not replace these checks.
- Authentication provider and session persistence mechanism remain design choices; no login UI or listener is enabled by the routing-policy helper.
- Testing needs end-to-end cases for forged user headers, cookie replay, revoked sessions during an open WebSocket, cross-container routing, and direct backend bypass.

## Gateway WebSocket implementation status (2026-11-20)

The branch includes a **detached, opt-in gateway transport** in `server/gateway.ts`, with integration tests in `server/gateway.test.ts`.

- Attaches to a provided Node HTTP server's existing `/api/bus` WebSocket upgrade path. Does **not** create a public listener, expose a login endpoint or replace any existing Synapse host.
- Requires exact public Host and Origin; rejects unknown paths.
- Requires caller-supplied _server-side_ session authentication and an independent session-validity callback. Both must be implemented securely before a remotely runnable gateway exists.
- Selects the per-user backend using `hostForPrincipal` and an operator-owned map. Never accepts target container selection from the browser.
- Connects to the existing private Node WebSocket with a gateway-owned per-container token and Origin; does not forward browser cookies or identity headers.
- Relays text WebSocket messages in both directions without interpreting or replacing Synapse's protocol. Refuses binary frames and bounds message/queued-byte sizes.
- Revalidates the session periodically and terminates both sockets on revocation, failure or disconnection. Applies per-user concurrent WebSocket caps (default two then; 8 now, see "Logins"), protocol keepalive pings and pause/resume flow control between a high and low buffer watermark; disconnects a persistently stalled client after 20 seconds.
- Integration tests use fake private hosts and test-only session lookup; they verify routes, message relay, forged headers, refusal and revocation.

**Not yet implemented:** actual login and credential issuance, shared/restart-safe session store, private gateway HTTP frontend, backend remote-mode listener/Origin policy, container image/network/isolation, deployment and production hardening. Current `SYNAPSE_DESKTOP_HOST_MODE=remote` continues to refuse startup. None of this work is deployable yet.

## Opaque session-store foundation (2026-11-20)

The development branch adds `server/gateway-sessions.ts` with tests. It is a bounded, **in-memory** session store intended to be connected to the existing `attachGateway` callbacks later:

- Issue a 256-bit random, opaque session token; store only a SHA-256 digest for lookups, and map the record to one fixed user identity.
- Accept the token from a single strictly validated `synapse_session` cookie; reject absent, malformed and duplicated session cookies.
- Produce `Secure`, `HttpOnly`, `SameSite=Lax`, root-scoped cookie attributes; provide a matching cookie-clearing value. Lax, not Strict: Chrome on iPad leaves a Strict cookie off the first load of a new tab, so each new tab asked for the password; every request that changes state is a POST or a WebSocket that checks Origin.
- Enforce a configurable fixed expiry (default eight hours), bounded active sessions (default 32), per-user cap (default eight), per-session revocation and per-user revocation. When a user reaches their cap, the oldest _same-user_ session is evicted, and the WebSocket revalidation callback sees it as revoked.
- The gateway revalidates active WebSockets periodically. The opt-in private gateway entrypoint now wires session issuance and revocation to the HTTP authentication handlers; this does not provision a public listener or HTTPS termination.

**Not a production authentication system:** the private gateway has operator-provisioned password verification, bounded login throttling, authenticated HTTP/WebSocket routing, and live-socket logout. Durable session persistence, HTTPS termination, and verified runtime container isolation remain deployment concerns. (Historical: logins now survive a gateway restart in a file of token digests; see "Logins".)

## Detached HTTP authentication handlers (2026-11-20)

The feature branch includes `server/gateway-http-auth.ts` and integration tests for `POST /auth/session`, `POST /auth/logout`, and `GET /auth/me`. This module attaches handlers only to an explicitly supplied HTTP server. It neither creates a listener nor modifies the existing localhost Node/Tauri hosts.

- Login uses a caller-supplied asynchronous `verifyCredentials(username, password)` function; only a verified, server-assigned user ID can acquire a session. No default credentials or passwords are included.
- Login returns a secure opaque session cookie and never exposes the raw token in a JSON response.
- Logout revokes the presented token and issues a clearing cookie. In the composed private gateway, logout also disconnects live WebSockets for that session. Session status returns only authenticated true/false, not credential or container details.
- Requests require exact Host; state-changing POST requires exact Origin. GET `/auth/me` accepts an absent Origin, as normal same-origin browser GET does, while rejecting a mismatched supplied Origin.
- Login accepts JSON media types with a charset parameter, limits request bytes, and enforces a 10-second total request-body read deadline (slow clients are disconnected).
- Login uses a bounded in-memory per-peer limiter. `gateway-trusted-peer.ts` accepts forwarded client addresses only from configured trusted TCP proxies, and rejects ambiguous or malformed forwarded addresses. Operators must configure the reverse proxy to strip untrusted forwarding headers. All login attempts, including successful ones, remain counted to bound expensive authentication work. A refused attempt gets 429 with `Retry-After` (whole seconds until the peer's window, or the aggregate bound, admits again) and `retryAfterSeconds` in the body; both sign-in screens show that wait. Accepted risk for this two-user deployment: attempts from many addresses can use up the aggregate bound of 30 per window and so refuse real sign-ins until it passes, and there is no per-account backoff (which would let anyone lock an account). Existing logins are unaffected and last 30 or 90 days, passwords are long and random, and the gateway logs when the aggregate bound refuses (at most once a minute, with the number of addresses but no address or name). A trusted-device exception to the aggregate bound is the planned answer if that log ever shows an attack.
- Tests cover valid and invalid credentials, missing/expired cookies, logout reuse, origin rejection, method rejection, and rate limiting.

**Deployment verification still required:** provision and protect operator credentials; configure HTTPS termination with the exact public Host/Origin; verify authenticated asset delivery, login throttling, connection limits, and request timeout/body-size handling through the intended ingress; deliberately operate a single gateway instance while limiter state remains in memory (logins are kept in the session file, see "Logins"); and verify lifecycle cleanup and container network isolation. The trusted-proxy resolver requires an explicit proxy IP allowlist, and the reverse proxy must replace untrusted forwarding headers. Attaching these handlers alone does not authorize remote mode or deployment.

## Operator-provisioned password verifier (2026-11-20)

The feature branch adds `server/gateway-password-verifier.ts` and unit tests, an optional verifier that may be injected into the HTTP auth layer's existing `verifyCredentials` callback. It uses Node's asynchronous scrypt with a 128-bit random salt, fixed `N=16384, r=8, p=1` (since raised to N=32768, p=3; see "Logins"), a 256-bit derived key, and timing-safe comparison. Unknown usernames follow the same derivation path using a dummy record.

- The operator must explicitly provide the username, stable user ID, and scrypt password hash through **external protected configuration**. No default account, password, hash, or environment fallback is embedded in the repository.
- Reject duplicate or malformed user IDs, usernames, and hash settings at initialization; no account auto-provisioning or browser-supplied user IDs.
- A provisioning workflow will later collect passwords without command-line arguments, shell history, CI logs, or commits. The supplied `hashGatewayPassword` helper is a library primitive, **not** an authenticated account-management interface.
- Unicode passwords are normalized to NFC during provisioning and verification for cross-device consistency. Scrypt concurrency is limited to two operations; saturation produces a distinct HTTP 503 busy response rather than claiming credentials are invalid.
- A deployed gateway must protect the account configuration on disk, validate backend host mappings against those fixed user IDs, and support credential changes and revocation.
- This verifier has not been attached to a public HTTP server or PWA login interface. Authentication remains **not deployable** until reverse-proxy, per-user container, login UI, static asset authorization, timeout, and network constraints are addressed.

## Protected PWA frontend foundation (2026-11-20)

The feature branch adds `server/gateway-protected-frontend.ts` and tests. It is an opt-in, detached handler on a caller-provided HTTP server, not a remotely runnable gateway.

- Requests for `/`, versioned frontend scripts, the web manifest and `sw.js` must present a valid server-side session cookie. Missing or revoked sessions are rejected. The only exception is the five app icon files (`PUBLIC_ICON_PATHS`), served without a session because iPadOS fetches the home-screen icon without the cookie.
- Frontend content comes from an explicit operator-supplied in-memory asset manifest, plus a fixed list of root files (`ROOT_FILES` in `server/gateway-vite-assets.ts`: the web manifest, `sw.js`, the favicon and the app icons). Request paths are matched exactly: no filesystem traversal, directory listing, implicit SPA fallback, or user-controlled filesystem paths.
- Only exact known authentication endpoints pass to the separate HTTP authentication handler. Other unhandled paths fail closed; the WebSocket bus remains an upgrade-only route.
- Valid authenticated assets receive restrictive browser security headers. The page (`/`) is `private, no-store`, so a deploy or a sign-out takes effect at the next load. Content-hashed files under `/assets/` are `private, max-age=31536000, immutable` with a strong ETag per representation and a 304 for a matching If-None-Match; text over 1 KiB is sent Brotli or gzip compressed by Accept-Encoding, with `Vary: Accept-Encoding`. All of it is prepared once at startup. The login is checked before any of it, a 304 included. Only GET and HEAD are accepted.
- Integration tests cover denial before login, delivery after session issuance, revocation, unexpected paths, malformed/encoded paths, reserved paths and missing assets.

**Remaining work:** securely load a real Vite build manifest and assets, compose the detached frontend/auth/WebSocket handlers on a single HTTPS-only gateway, ensure correct CSP and service-worker behavior, implement an unauthenticated login view without exposing the application bundle, and perform a browser/PWA integration test. Remote mode still refuses startup; no live listener, private containers, or deployment exists.

## Unified detached gateway composition (2026-11-20)

The feature branch now includes `server/gateway-private-entry.ts` and an HTTP integration test. Instead of attaching independent HTTP `request` listeners, the composer obtains the authentication and protected asset handlers and registers exactly **one** request dispatcher. Only the three exact auth endpoint paths reach the login/status/logout handler; all other HTTP requests go through the protected frontend allowlist (including ordinary requests to the WebSocket bus path, which are not upgrades). The WebSocket gateway remains a separate `upgrade` handler on the same server.

- The composer refuses a server with existing `request` or `upgrade` listeners, to avoid attaching to a live desktop host or causing overlapping HTTP responses.
- Account configuration, protected assets, identity mapping and the session store are supplied explicitly. The composer does not start an HTTP listener, read real secrets, enable remote mode or deploy services.
- The integration test exercises a missing session, login using a synthetic password hash, authenticated asset delivery, session status, logout, and denial after revocation.
- Existing direct handler APIs remain available to preserve standalone test coverage and compatibility.

**Review gate:** an independent code-reading review identified browser Origin behavior, trusted-proxy rate limiting, NFC password normalization, session eviction, WebSocket buffering, and redundant attachment concerns. These have implementation changes and tests, but browser-level behavior, proxy configuration, actual slow-client conditions, and macOS execution still require independent validation. Ask the reviewer to re-check the exact HTTP dispatch, authentication/session coupling, websocket upgrade path, backend isolation assumptions, and resource/timeout behavior before implementing a publicly reachable service. A safe unauthenticated login UI, a real build manifest loader, reverse-proxy configuration, hardened security headers, and Docker isolation are still outstanding.

## Detached unauthenticated sign-in page (2026-11-21)

The foundation now includes a minimal login page served from **three fixed public paths** (`/login`, `/login.js`, `/login.css`) by `server/gateway-login-page.ts`. The single private gateway dispatcher routes these explicit paths to the login-page handler; the existing `POST /auth/session` endpoint still owns authentication and issues only an HttpOnly session cookie.

- The login page embeds no application bundle, backend mapping, account list, credential, or session token. Successful sign-in navigates to `/` so the authenticated frontend handler—not the public login handler—serves application assets.
- Exact Host matching, GET/HEAD-only methods, fixed responses, no-store headers and a restricted CSP apply to the public login assets. Login errors do not echo submitted credentials.
- Regression coverage checks that the three login assets are available unauthenticated. Only an unauthenticated GET navigation to `/` requesting HTML is redirected to `/login`; application scripts, APIs and other private assets remain denied.
- **Not a deployed PWA:** no listener, real Vite manifest loader, service worker or public reverse proxy has been enabled. Login usability still requires a real browser/CSP integration test before deployment.

## Production Vite asset allowlist (2026-11-21)

The detached `server/gateway-vite-assets.ts` loader accepts an operator-supplied Vite `dist` directory, parses the generated `.vite/manifest.json` (enabled through `vite.config.ts`), and constructs a bounded in-memory `ReadonlyMap<string, ProtectedAsset>`. It never resolves HTTP request URLs to filesystem paths.

- Only `/` from the built `index.html` and paths explicitly listed in Vite's manifest under `assets/` are included. The manifest itself, source maps, undeclared files, encoded paths and dot-segments are not served.
- Asset types, file and aggregate byte budgets, asset count and symlink containment are validated before the map is returned. Invalid/incomplete builds fail closed.
- Unit tests cover exact asset selection, malicious paths, malformed manifests, symlinks escaping the build directory and oversize files.
- The loader has **not** been wired to a live operator configuration, gateway listener, container or reverse proxy. The existing authenticated frontend handler takes this map as an input; deploy-time asset lifecycle and browser/PWA validation remain outstanding.

## Logins

The private gateway ends a login after an idle limit and a total limit (defaults: 24 hours and 30 days, or 30 and 90 days with "Remember me"), extends it only on activity the app reports through `POST /auth/activity`, gives the cookie a matching `Max-Age`, and keeps logins across restarts in a file of token digests on its own volume. The PWA tells an ended login apart from an unavailable host or gateway by asking `/auth/me` after a closed connection, and signs in again in place. An account has at most 8 logins and 8 open connections; passwords are hashed with scrypt N=32768, r=8, p=3, and the verifier accepts no other parameters. Details: `PRIVATE_STAGING.md`, "Logins".

## Live deployment

The live containers are deployed, verified and rolled back only by `scripts/live-deploy.sh`, started by hand on the VPS or from the manually triggered workflow `deploy-private-staging.yml`. Each deployment backs up both home volumes on the VPS, verifies health, limits, versions and volumes, and starts the previous release again when verification fails. Its JSON status and reports are the interface a later in-app update page will use, with the contract in `PRIVATE_STAGING.md`, "Run reports"; the gateway itself never receives Docker access. Details: `PRIVATE_STAGING.md`, "Live deployment".

## Host and deployment constraints

- The new remote mode must continue to fail closed until these protections are implemented and tested.
- Keep existing localhost test runner and Vite proxy in local mode.
- New gateway/container deployment tests supplement, not replace, Node/Rust desktop regressions.
- Synapse staging and eventual CI/CD will be separate from ReadBack's containers, secrets, deployment and volumes.
- ReadBack's current operator-reported usage is low; no VPS capacity change is assumed necessary yet. Measure RAM/CPU and reserve resources for ReadBack before running concurrent agent workloads.

## Security acceptance gates

1. Unauthenticated or expired sessions cannot connect to the gateway or WebSocket backend.
2. User A cannot route to user B's backend or access their terminals, repository paths, home, login credentials or volumes.
3. A direct request to a backend without the gateway's trusted credentials is rejected.
4. Container policy forbids cross-user mounts, Docker socket, host root, privileged capabilities and unbounded resource usage.
5. Browser Node/Rust localhost E2E tests and desktop build checks remain green.
6. Nothing is merged upstream before review, and nothing is deployed without the owner's approval.

## Work tracking

The design notes, research and tasks are in the separate private `dainalogue/aeris-synapse-vault` repository: the work is tracked as `pwa-*` task notes under `tasks/synapse/`, with design notes under `designs/synapse/` and the first audit in `research/Synapse PWA architecture - initial audit.md`.

## Opt-in production Chromium smoke test (2026-11-21)

After `npm run build` and `npx playwright install chromium`, run `npm run check:gateway-browser` from `synapse_desktop`. The test creates a **temporary loopback-only** HTTP server with synthetic credentials and the **real protected Vite production build**, then exercises Chrome/Chromium login and secure-cookie behavior, protected app and JS loading, React shell mount, and logout revocation. It shuts down the browser and server afterward. It does not start Synapse remote mode, containers, the VPS gateway or any public listener.

This command is intentionally separate from `npm run check` until Chromium availability and cross-platform behavior are verified; the existing desktop CI/build check is unaffected. It is an HTTP loopback test relying on Chromium's potentially special treatment of loopback secure cookies, **not a substitute for a production HTTPS certificate or reverse proxy**. The optional browser smoke now additionally uses a loopback simulated private WebSocket backend that rejects missing gateway-owned credentials, and checks a browser-originated `/api/bus` message round-trip through the authenticated gateway. This verifies basic gateway relay but does **not** prove functioning terminal/PTY, real Synapse bus responses, xterm.js rendering, or production container isolation; those require a dedicated real-backend browser test. The CI browser test additionally checks that logout closes an already-established authenticated WebSocket within a bounded interval, rather than merely denying subsequent requests. A passing smoke test is not a deployment approval.

## Real Node bus integration test (2026-11-21)

The test `server/gateway-real-bus.test.ts` exercises the genuine Node bus and its terminal-session handlers behind the authenticated gateway, using an operator-owned backend mapping, gateway-injected private token and the normal Synapse message protocol. It verifies a bus hello, terminal creation, terminal listing, input/output streaming and terminal closure. The extended regression test disconnects the initial WebSocket without ending its terminal, reconnects with a valid session, reattaches, checks the serialized screen snapshot contains earlier output, sends new input and finally closes the terminal. The operating-system PTY is replaced with a deterministic in-memory fake, and agent execution is disabled; the test creates only temporary files and loopback listeners. This test runs in the existing desktop unit suite.

This is an intermediate boundary check, not a remotely deployable host. It does **not** verify real shell/PTY lifetime, terminal rendering in Chromium/xterm.js, cross-user container isolation, HTTPS termination or credential provisioning. Remote mode still refuses startup.

## Chromium terminal UI test (2026-11-21)

The isolated `gateway-browser` smoke test now exercises Synapse's **real React terminal component and xterm.js renderer** using the authenticated gateway, production frontend assets and a deterministic protocol-level fake backend. The fake responds to terminal creation and streams output/input echoes; Chromium checks that xterm.js renders the initial output and that keyboard input appears through the terminal stream. The browser test also reloads the production app and verifies that it adopts the same server-held terminal via `terminal.list` and `terminal.attach`, restores its snapshot in xterm.js and does not start a duplicate terminal. The browser fixture now persists the terminal's actual echoed output across a reload, verifies the earlier typed marker reappears rather than relying on a static welcome message, and confirms fresh keyboard input still reaches the existing session after recovery. The existing browser auth, private gateway token, WebSocket relay and logout checks remain in the same job.

This browser test does **not** spawn a real PTY or prove production server isolation. Separately, `gateway-real-bus.test.ts` validates genuine Node bus and terminal-session behavior through a fake PTY. Together they cover complementary boundaries, not a deployed end-to-end stack. Browser terminal checks are pending CI verification and must not be described as passed until the dedicated job is green.

## Backend uniqueness guard

The private gateway rejects configuration where two authenticated account IDs map to the same canonical WebSocket backend endpoint (including URL spellings that differ only by the trailing slash), and rejects map entries whose account key does not match the host's declared user. The current Node bus uses a single local terminal owner, so allowing two gateway identities to reach one Node host would collapse their terminal separation despite independent browser cookies and gateway tokens. These are startup-time fail-closed checks with unit regression coverage; **they do not establish container or operating-system isolation**, and DNS aliases, proxies or different URLs pointing to the same backend remain an operator configuration risk. A remotely deployable service will still require one isolated host/runtime per account, verified provisioning and authorization controls.
