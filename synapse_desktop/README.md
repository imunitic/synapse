# Synapse Desktop

The desktop app for all of Synapse: it installs Synapse into the harnesses, shows and edits the Vault, runs and inspects pipelines, reviews what they changed, and hosts the harness terminals. It is developed as a web app first and wrapped in Tauri 2 afterwards.

How to use the app is on the docs site, starting at [docs/user/README.md](../docs/user/README.md). This README is for people building the app.

## Build and test

[Building and contributing](../docs/developer/building.md#the-desktop-app) has how to run the app from source, build the desktop build and run the tests. Installing the released app is in [Getting started](../docs/user/getting-started.md).

## Layout

| Path         | What it holds                                                                              |
| ------------ | ------------------------------------------------------------------------------------------ |
| `shared/`    | The messages of the protocol, the `Transport` contract and the values both sides agree on. |
| `web/`       | The React app. It reaches the machine only through a `Transport`, which sends messages.    |
| `server/`    | The Node host: it answers the messages over a WebSocket.                                   |
| `src-tauri/` | The Rust host: the same messages, answered in the process of the desktop build.            |

The React app in `web/` is split by role:

| Path              | What it holds                                                                                                             |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------- |
| `web/app/`        | The entry: `main.tsx`, `App.tsx` and the stylesheets.                                                                     |
| `web/layout/`     | The frame around the pages: the shell, rail, tab bar, status bar, side panel and its panels.                              |
| `web/pages/`      | One file per screen. A page can be embedded in another, such as the definition page in a pipeline.                        |
| `web/components/` | Parts a page uses: cards, badges, forms, dialogs, views and the code editor.                                              |
| `web/state/`      | What has no screen: the app state, the loading hook and the providers for config and diagnosis.                           |
| `web/domain/`     | Pure logic with its tests, and the fake transport.                                                                        |
| `web/transport/`  | The `Transport` implementation that sends messages over a bus, and the WebSocket that carries them.                       |
| `scripts/`        | `dev.ts`, which starts the host and the dev server with one per-launch token, and `e2e.ts`, which runs the browser tests. |
| `e2e/`            | The browser tests and the world they run in.                                                                              |

## The protocol

The page and a host talk by messages over one bus: requests that are answered, topics that tell what changed, and streams for the terminals. [The protocol](../docs/developer/desktop-protocol.md) describes them, and [How Synapse Desktop is built](../docs/developer/desktop.md) has the two hosts around them. Each message is defined once in `shared/`, and both hosts answer it and are tested against the same example files in `shared/examples/` and the same end-to-end suite.
