# Private Synapse live: operator guide

Two users have used the private Synapse PWA on the VPS since 2026-12-14. This guide describes it as it runs now: the gateway's configuration, the secrets file, deployment, logins and the password reset. How the topology was chosen and what was required before the first deployment is kept, unchanged and dated, in "History" at the end.

The topology is `compose.private-staging.yml`: an authenticated gateway on its own ingress network routes each signed-in user to that user's backend container (`Dockerfile.private-host`, the Node host), each on a separate private network with its own home volume. The backends publish no port. The gateway serves plain HTTP on port 5180, published on the address `SYNAPSE_GATEWAY_PUBLISH_ADDRESS` names (host loopback by default); the HTTPS proxy in front of it terminates TLS.

## Gateway configuration

The gateway reads the JSON file that `SYNAPSE_PRIVATE_GATEWAY_CONFIG` names; in Compose it is the secret `gateway_config`, the file `SYNAPSE_GATEWAY_CONFIG` names in `.env.live`, mounted read-only. Never commit or print it. Its fields:

| Field                   | Meaning                                                                                                                                                                                                                                                                            |
| ----------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `port`                  | The listening port. In a container it must be 5180, which the healthcheck, the published port and the deploy check use.                                                                                                                                                            |
| `publicHost`            | The external host, with a port if it has one, exactly as browsers send it in `Host`.                                                                                                                                                                                               |
| `publicOrigin`          | The matching `https://` origin.                                                                                                                                                                                                                                                    |
| `buildDirectory`        | The Vite build the gateway serves after sign-in.                                                                                                                                                                                                                                   |
| `accounts`              | `username`, `userId` and `passwordHash` (made with `server/gateway-password-hash.ts`) for each person.                                                                                                                                                                             |
| `hosts`                 | For each `userId`: `backend`, the backend's literal private URL (`http://172.29.101.2:5174` and `http://172.29.102.2:5174` in Compose); `backendToken`, equal to that user's token in `.env.live`; `backendOrigin`, always `http://gateway.internal`, which each backend requires. |
| `trustedProxyAddresses` | Required in a container: the literal IP addresses the gateway sees as the TCP peer when the HTTPS proxy connects. Find the address the gateway actually sees; do not copy one.                                                                                                     |
| `proxyToken`            | Required in a container: 64 lowercase hexadecimal characters, for example from `openssl rand -hex 32`. The proxy sends it on every request; see below.                                                                                                                             |
| `sessionPolicy`         | Optional login durations; see "Logins".                                                                                                                                                                                                                                            |

A container gateway (`SYNAPSE_PRIVATE_GATEWAY_CONTAINER_BIND=1`, set in Compose with its bind address) refuses to start without `trustedProxyAddresses` and `proxyToken`, or on another port than 5180. A wrong config stops it at startup with one line naming the failed step, without printing what it read.

A config with placeholders:

```json
{
  "port": 5180,
  "publicHost": "synapse.example.test",
  "publicOrigin": "https://synapse.example.test",
  "buildDirectory": "/opt/synapse/synapse_desktop/dist",
  "trustedProxyAddresses": ["172.29.103.1"],
  "proxyToken": "<64 lowercase hex characters>",
  "accounts": [
    { "username": "<name a>", "userId": "a", "passwordHash": "<hash a>" },
    { "username": "<name b>", "userId": "b", "passwordHash": "<hash b>" }
  ],
  "hosts": [
    {
      "userId": "a",
      "backend": "http://172.29.101.2:5174",
      "backendToken": "<SYNAPSE_BACKEND_A_TOKEN>",
      "backendOrigin": "http://gateway.internal"
    },
    {
      "userId": "b",
      "backend": "http://172.29.102.2:5174",
      "backendToken": "<SYNAPSE_BACKEND_B_TOKEN>",
      "backendOrigin": "http://gateway.internal"
    }
  ]
}
```

### The HTTPS proxy

Every request except `GET /healthz` must carry exactly one `X-Synapse-Proxy-Token` header with the `proxyToken` value; any other request gets `403` with an empty body, the login page included. The proxy must also send the browser's `Host` unchanged and one `X-Forwarded-For` with the client address it verified. It must replace, never append to, any copy of either header a client sent. With Caddy, for example:

```
synapse.example.test {
	reverse_proxy 127.0.0.1:5180 {
		header_up Host {host}
		header_up X-Forwarded-For {remote_host}
		header_up X-Synapse-Proxy-Token "<proxyToken>"
	}
}
```

The login limit counts attempts per client address, as the trusted proxy forwards it (an IPv6 client by its /64).

## The secrets file `.env.live`

`/opt/synapse/.env.live`, owned by `synapse-deploy` with mode 600, gives Compose its secrets and settings. `live-deploy.sh` refuses to run without it. Never commit or print it.

| Variable                          | Required | Meaning                                                                                                                                                  |
| --------------------------------- | -------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `SYNAPSE_GATEWAY_CONFIG`          | yes      | The path of the gateway config file.                                                                                                                     |
| `SYNAPSE_BACKEND_A_TOKEN`         | yes      | Backend A's token; equal to the `backendToken` of user a's host in the gateway config.                                                                   |
| `SYNAPSE_BACKEND_B_TOKEN`         | yes      | The same for backend B; different from A's.                                                                                                              |
| `SYNAPSE_GATEWAY_PUBLISH_ADDRESS` | no       | Where port 5180 is published; `127.0.0.1` when unset. A private address (a Docker bridge the proxy uses) is allowed; `live-deploy.sh` refuses any other. |

## Live deployment

The private live containers on the VPS are the Compose project `synapse_desktop` (fixed by `name:` in `compose.private-staging.yml`), with the home volumes `synapse_desktop_home_a` and `synapse_desktop_home_b`. They are changed only by `scripts/live-deploy.sh`, run as `synapse-deploy` in `/opt/synapse` against rootless Docker, either by hand on the VPS or from the manually started GitHub workflow "Deploy private Synapse live" (`.github/workflows/deploy-private-staging.yml`).

```sh
live-deploy.sh status [--json]     # releases, health, backups, running terminals, last run
live-deploy.sh adopt               # once: tag the running images as the current release
live-deploy.sh deploy <commit>     # build, stop, back up homes, start, verify, roll back on failure
live-deploy.sh rollback [<commit>] # back to the previous or a named kept release; no backup
```

- A release is a commit; its images are tagged `synapse-live/{service}:{first 12 characters}`. The images of the last 3 releases are kept, so a rollback needs no build.
- A deployment stops all three containers, the gateway too, for about a minute: nobody can reach the login page, and open pages say Synapse cannot be reached until it is back. It ends every open terminal of both users, and lists the terminal processes it found in its report.
- Before the new release starts, both home volumes are backed up to `~/synapse-backups/{UTC time}-{new release}/` (mode 700, archives 600, tested with `gzip -t`). The last 5 backups are kept. They contain agent login credentials and stay on the VPS. The script never restores a home; a restore is a manual step, done only with that user's agreement.
- A rollback recreates all three containers with the older release on the same home volumes. It ends every terminal of both users too, keeps the homes as they are, and makes no backup.
- Verification, within 120 seconds: every container running and healthy without restarts and on the expected image, the pinned Synapse version in both backends, memory, process limits and `init` as in the Compose file, the expected home volumes, `GET /healthz` answering on the published gateway address, and no change to the daemon's other containers. A failed verification starts the previous release again.
- A run ended by a signal (a cancelled workflow, a lost SSH session, a kill) while containers are stopped or half replaced starts the release that was running again, and says so in `~/synapse-releases/interrupted.log` and its report.
- The script never runs `docker compose down -v`, `docker volume rm` or any prune, and never touches other Compose projects such as ReadBack or Caddy.

From GitHub:

- The workflow deploys only a commit that is on the branch it runs from and whose `tests.yml` run on that branch of this repository succeeded. It runs the script of the commit being deployed, or of the branch head for the other actions, and puts the report into the run summary.
- It sends no token to the VPS: the repository is public, so the VPS fetches the script's commit without credentials.
- On the VPS the script runs in its own session, writing to a log the workflow follows. Cancelling the workflow or losing the SSH connection therefore does not stop a run: it finishes, and its report is the next one `status` shows.

### Run reports

Each run of `adopt`, `deploy` or `rollback` writes `~/synapse-releases/reports/{UTC time}-{process id}.json` and names it in `~/synapse-releases/last-report`, also when it is refused before it starts. A report holds no token, environment value or file content. Its fields (schema 2):

| Field                             | Meaning                                                                                                                                            |
| --------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| `schema`                          | 2. Raised with any change a reader of the report would misread.                                                                                    |
| `action`                          | `adopt`, `deploy` or `rollback`.                                                                                                                   |
| `started`, `finished`             | UTC times.                                                                                                                                         |
| `release_before`, `release_after` | The full commit running before, and the one verified as running at the end; `null` when there is none or the run verified none.                    |
| `outcome`                         | One of the words below.                                                                                                                            |
| `steps`, `checks`                 | What the run did and each verification check, with `ok` and a detail.                                                                              |
| `failures`                        | For a service that failed verification: Docker's exit code, out-of-memory kill and error, the last healthcheck output and the last lines it wrote. |
| `terminals`                       | The terminal processes found before the containers were stopped.                                                                                   |

| `outcome`                  | Exit | Meaning                                                                                      |
| -------------------------- | ---- | -------------------------------------------------------------------------------------------- |
| `deployed`                 | 0    | The new release runs and passed verification.                                                |
| `adopted`                  | 0    | The running images were tagged as the current release; nothing was restarted.                |
| `rolled-back`              | 0    | The requested older release runs and passed verification.                                    |
| `failed-unchanged`         | 1    | Refused or failed before any container was stopped: everything runs as before.               |
| `deploy-failed-restored`   | 1    | The new release failed; the release from before runs again and passed verification.          |
| `rollback-failed-restored` | 1    | The older release failed; the release from before runs again and passed verification.        |
| `interrupted-restored`     | 1    | Ended by a signal; the release from before runs again.                                       |
| `restore-failed`           | 1    | The release from before did not come back either: the service may be down. Act at once.      |
| `interrupted`              | 1    | Ended by a signal and the release from before could not be started: the service may be down. |

`status --json` gives `current` and `previous` (commits), `services` (each with `service`, `state`, `health`, `restarts`), `releases` (each `commit` with `images_kept`), `backups`, `terminals` and `last_run`, the path of the newest report.

### Restarts and health

Every service has `restart: unless-stopped`: a container whose process ends (a crash, an out-of-memory kill) is started again by Docker, and so is every container after a restart of the Docker daemon. A stop by `live-deploy.sh` or an operator keeps it stopped. After a reboot of the VPS this needs the rootless daemon to start by itself, which it does when the user's systemd service is enabled and lingering is on: `systemctl --user enable docker` and `loginctl enable-linger synapse-deploy` (the second as root). Check with `systemctl --user is-enabled docker` and `loginctl show-user synapse-deploy -p Linger`. A crash loop is still caught during a deploy, since the verification requires a restart count of 0.

The gateway answers `GET /healthz` with `{"status":"ok"}` without a login, proxy credential, Host or Origin check, and with nothing else. Each service has a Compose `healthcheck`: the gateway fetches `/healthz` on its bind address; a backend opens a TCP connection to its private address without a token.

## Agent harnesses

Claude Code, Codex, OpenCode (`opencode-ai`) and the GitHub CLI belong to each user and live only in that user's home volume, under `~/.local`. The image installs none of them globally; it owns only the Debian packages (`git`, `procps`, `ca-certificates`) and the pinned Synapse and synapse-pipeline that `scripts/live-deploy.sh` verifies.

- The image carries pinned copies in `/opt/harness-seed` (versions in `Dockerfile.private-host`, `gh` verified against its release checksums). The container's start script, `private-host/synapse-host-start` (in the image `/opt/synapse/bin`), copies every harness whose command is missing from `~/.local/bin` and then starts the Node host. It never replaces an existing installation, needs no network, and a failure is logged to `~/.local/state/synapse-harnesses.log` without stopping the host.
- `NPM_CONFIG_PREFIX=/home/node/.local` and `/home/node/.local/bin` early on `PATH`, so `npm install -g` and the harnesses' self-updates write to the home without root. Only `/opt/synapse-pinned` comes before it: it links the pinned Synapse commands, so a Synapse installed into the home (for example from the Integrations page) cannot replace the release's version.
- `synapse-harnesses status [--json]` lists each harness with its version and whether it is the seeded copy or a user update, and warns about files in `~/.local/bin` that hide image programs such as `ps`. `synapse-harnesses update [claude|codex|opencode|gh|all]` updates into the home (`gh` from its latest release, checksum verified). `synapse-harnesses reseed <name>` replaces a broken installation with the image's copy.
- `synapse-open` and `synapse-wrap`, the app's own programs, come from the Linux app of the same Synapse release, checked against its checksums. `SYNAPSE_VERSION` in `Dockerfile.private-host` is the only place that names the release: raise it after merging one, or CI's `private-host-image` job fails.
- In a login shell of a terminal, `private-host/shell-wrappers.sh` makes `claude`, `codex`, `opencode` and `synapse-pipeline` start through `synapse-wrap`, whatever the user's `~/.profile` does to `PATH`.
- Each user signs in to every harness and to GitHub (`gh auth login`) in their own container. No credential is part of the image or the seed.
- A deployment's verification requires `synapse-harnesses status --json` to report all four harnesses in both backends.

## Logins

- A standard login ends after 24 hours without use and 30 days after sign-in in any case; with "Remember me" (off by default) after 30 days without use and 90 days in any case. Either kind outlives the browser: a shared computer needs a sign-out, as both sign-in forms say. Signing out ends it at once. The durations can be set in the gateway's JSON configuration as `sessionPolicy: { standard: { idleMs, absoluteMs }, remembered: { idleMs, absoluteMs } }`; startup refuses zero, negative, non-integer values and an idle limit longer than the total.
- An account has at most 8 logins: a ninth sign-in ends its oldest login without notice, which that device shows as "Your session has expired". The gateway holds at most 32 logins in all.
- An account has at most 8 open connections, one per open tab or window. At the limit, a new connection of a login that already has one takes the place of its older one: that tab is closed with code 4001, shows "Synapse is open in another tab or window" with "Use here", and does not retry. A new connection of another login is closed with code 4029; the page says so and retries with growing waits.
- Only real use extends a login: typing, tapping or returning to the app sends `POST /auth/activity` (exact Host and Origin, valid login) at most once every five minutes. An open tab nobody uses does not. The cookie's `Max-Age` is the time left until the login would expire, and is renewed by each activity answer.
- Logins survive a gateway restart: `SYNAPSE_PRIVATE_GATEWAY_SESSION_FILE` (set in `compose.private-staging.yml` to `/var/lib/synapse-gateway/sessions.json` on the gateway's private volume `gateway_state`) holds each login's token digest, user, session ID, times and a digest of the account's password hash; never a token. The file is replaced as a whole with mode 600. At startup, expired logins and those of removed accounts or changed passwords are dropped; a missing or damaged file means everyone signs in again.
- `GET /auth/me` returns `{ authenticated: true, userId }` when signed in and only `{ authenticated: false }` otherwise.
- When the connection closes for another reason than 4001 or 4029, the PWA asks `/auth/me`, giving up after 5 s: 401 shows a sign-in dialog ("Your session has expired. Please sign in again.") and stops retrying; 200 says the workspace is not responding; anything else, or no answer, says Synapse cannot be reached. Retries wait 1 s, doubling up to 30 s, and happen at once when the browser comes back online or the app returns to the foreground. A connection that closes within 10 s of opening does not start the waits over. Signing in again as the same account reconnects without reloading; another account clears stored state and reloads. Signing out and the login page clear what the browser stored too. The desktop app and localhost development keep their one-second retry.
- The WebSocket upgrade on `/api/bus` answers 401 without a valid login, 403 for a wrong Host or Origin or a user without a host, 429 with `Retry-After` at the connection limit when the 4029 close cannot be sent, 502 when the user's backend cannot be reached, and 503 when the login store fails. Any other path is dropped without an answer.

## Installing the app

The PWA can be installed on iPad, Android and desktop browsers. The browser offers installation only after sign-in, because the manifest needs a login like the rest of the app. On iPad there is no install prompt: Share, then Add to Home Screen, in Safari.

- The gateway serves a fixed list of root files besides `/` and the hashed `/assets/*`: `/manifest.webmanifest`, `/sw.js`, `/favicon.ico`, `/apple-touch-icon.png`, `/icon-192.png`, `/icon-512.png` and `/icon-maskable-512.png`. Each is sent `Cache-Control: private, no-cache`. A build without one of them stops the gateway at startup.
- The manifest and `/sw.js` need a valid login (401 without one). The five icon files (`PUBLIC_ICON_PATHS` in `server/gateway-protected-frontend.ts`) are served without one: iPadOS fetches the apple-touch-icon for the home screen without the login cookie and shows a placeholder when it is refused. They are the desktop app's artwork, already public in this repository. After a change of icon, remove the app from the iPad home screen and add it again: iPadOS keeps the icon it fetched first.
- The service worker (`public/sw.js`) caches only the hashed `/assets/*` files, in a cache named after the build, and deletes older caches when a new build activates. It never answers `/`, `/login`, `/auth/*` or `/api/*` from a cache. When a navigation fails because the host cannot be reached, it shows "Synapse host unreachable, retrying" and retries every 5 s. The desktop app and development builds do not register it.
- `npm run icons:web` regenerates the icons in `public/` from `src-tauri/icons/icon.png`. Commit its output.

Manual acceptance check, on iPad Safari and on Android Chrome, against the live host after a deployment:

1. Sign in, then use Add to Home Screen (Safari: Share, Add to Home Screen; Chrome: menu, Install app or Add to Home screen).
2. Launch the app from the home screen. It opens standalone, without the browser's address bar, with the Synapse icon and name.
3. Sign in if asked, and open a terminal. It takes input and shows output.
4. After the login has expired or been signed out on another device, the open app shows "Your session has expired. Please sign in again.", and launching the app again shows the login page, not the app.

## Reset a password

There is no reset by email: the operator sets a new password on the VPS, as `synapse-deploy` in `/opt/synapse`.

1. Make the hash of the new password in the running gateway container, which has the tool and Node. The password is typed twice and not shown; it is never passed on the command line. Only the hash is printed.

   ```sh
   docker exec -it synapse_desktop-gateway-1 node server/gateway-password-hash.ts
   ```

2. In the gateway config file (the path `SYNAPSE_GATEWAY_CONFIG` names in `.env.live`; never commit or print the file), replace that account's `passwordHash` with the printed hash. Keep the file's owner and mode.
3. Restart the gateway alone: `docker restart synapse_desktop-gateway-1`. This changes no container or release, so `scripts/live-deploy.sh` stays the only way to change them; the backends and their terminals keep running, and open tabs reconnect by themselves. A wrong config stops the gateway at startup with one line naming the failed step (`docker logs synapse_desktop-gateway-1`).

The new hash ends every existing login of that account at startup, since the session file keeps a digest of the hash each login was made with. So a reset also signs out a lost or stolen device; the other account's logins are kept.

## Version shown in the app

Each user container's image carries the release it was built from: `live-deploy.sh` sets `SYNAPSE_RELEASE` to the first 12 characters of the commit, and Compose passes it to `Dockerfile.private-host` as a build argument. At startup the Node host reads it and `synapse --version`, and sends both as the optional `release` of its hello capabilities. The Settings panel shows them as "Synapse {version} · release {commit}". The desktop app's Rust host sends no `release`, and the line is not shown.

## History: the staging foundation (2026-11-24 to 2026-12-14)

Kept as written before the first deployment. It describes requirements and a state that the live deployment above has since replaced; where they differ, the sections above are current.

The repository contains `synapse_desktop/Dockerfile.private-host`, a Node 24 image for the existing **local-mode** Node host. From the repository root, its intended build command is:

```sh
docker build -f synapse_desktop/Dockerfile.private-host -t synapse-private-host:dev .
```

This is **not yet a deployable PWA stack**. The image has no published port. The repository has a detached authenticated gateway dispatcher, login page, session store and protected Vite asset loader, and an opt-in gateway entrypoint and a private staging Compose topology, but no provisioned runtime configuration or HTTPS termination. By default the Node process binds `127.0.0.1` in its own network namespace. It can now opt in to an explicit RFC1918 IPv4 bind address with `SYNAPSE_DESKTOP_PRIVATE_BIND_ADDRESS` and `SYNAPSE_DESKTOP_TOKEN`; the gateway can route to literal RFC1918 IPv4 backend URLs. This does **not** provision or enforce private Docker networks, and must not be deployed before network isolation is tested. Never map its port to the public interface or enable `SYNAPSE_DESKTOP_HOST_MODE=remote`.

### Architecture decision: isolated backend containers (2026-11-24)

**Chosen direction:** one authenticated HTTPS-facing gateway routes each user to a separately provisioned Node backend container through **private container networking**, rather than sharing a network namespace between all users. The repository implements a candidate topology in `compose.private-staging.yml`; runtime isolation still requires verification.

- Each user gets a distinct backend container, writable home/workspace volume, backend token, and agent/Git authentication context. No user shares a terminal or writable workspace with another user.
- Only the gateway is reachable through the authorized HTTPS reverse proxy. Backend services must not publish host/public ports. Gateway routing must derive the backend from the authenticated server-side user identity, never a client-supplied container address or token.
- The Node backend and gateway now support **opt-in literal RFC1918 IPv4 addresses**, retaining loopback defaults and backend token/Origin checks. The staging Compose file supplies separate ingress and per-user networks; verify cross-user isolation in the intended runtime. Do not enable `SYNAPSE_DESKTOP_HOST_MODE=remote`.
- Private networking alone does not guarantee user isolation. Explicitly restrict east-west traffic, container privileges, mounted paths, and access to Docker control sockets; verify that user A cannot connect to user B's backend even with a known address.
- Adding user C should be provisioning/configuration (new isolated backend, volume, secret and authenticated routing entry), not an application code change. A container per user is the scaling unit, subject to VPS resource limits.
- Before any deployment: prove gateway-to-container WebSocket/PTY flow, session revocation, two-user cross-access rejection, and clean container restart in automated tests. Keep secrets out of the repository and CI logs. Do not deploy or alter the VPS without fresh authorization.

Before an authorized private staging deployment:

1. Build the frontend with `npm run build` in `synapse_desktop`. The opt-in gateway entrypoint is `npm run gateway:private` and requires `SYNAPSE_PRIVATE_GATEWAY_CONFIG` pointing to an operator-owned JSON file (never commit the file). It loads the Vite build from `buildDirectory` and uses existing login/logout and session issuance; do not build a second authentication stack. The required JSON fields are `port` (gateway listening port), `publicHost` (external HTTPS host and optional port), `publicOrigin` (matching exact HTTPS origin), `buildDirectory`, `accounts` (username, userId, scrypt passwordHash) and `hosts` (userId, literal loopback or RFC1918 IPv4 backend URL, backendToken, backendOrigin). No accounts or backend tokens are supplied by the repository. HTTPS termination and correct Host/Origin forwarding are required for a real browser session; this command alone is not a browser demo. The default listener is loopback-only. Dedicated container ingress requires `SYNAPSE_PRIVATE_GATEWAY_CONTAINER_BIND=1`, an explicit `SYNAPSE_PRIVATE_GATEWAY_BIND_ADDRESS`, and a nonempty `trustedProxyAddresses` array of literal proxy IPs in the JSON configuration. Startup rejects missing or invalid trusted proxy addresses in this mode. Configure the HTTPS proxy to replace client-supplied forwarding headers with one verified client IP; determine the actual TCP peer address seen by the gateway rather than copying a fixture address.
2. Review and verify `synapse_desktop/compose.private-staging.yml` and `synapse_desktop/scripts/private-staging-smoke.sh`. The candidate topology binds the gateway to its dedicated ingress interface, publishes gateway port 5180 only on host loopback, and gives each backend a separate private network and home volume. Backends publish no host ports. Two gateway users must never share the same Node host/terminal namespace.
3. Supply a unique backend token per private host at runtime via secret injection, not Docker build args, committed files or browser headers. Set `SYNAPSE_DESKTOP_PRIVATE_BACKEND_ORIGIN` to the gateway's exact private Origin.
4. Keep the authenticated gateway → Node bus → real PTY smoke test green, and verify reconnect/revocation and two-user separation in CI. The CI Docker image build and native PTY module import have passed on Linux; continue checking container startup and actual gateway-to-container PTY behavior.
5. Only after separate authorization, select a private staging hostname and TLS/auth approach, review VPS resource isolation with ReadBack, and perform a reversible staging rollout with no shared-service modifications.

No commands in this document have been executed on a VPS. Repository CI and smoke tests do not establish that a particular VPS proxy, network, or secret configuration is safe.
