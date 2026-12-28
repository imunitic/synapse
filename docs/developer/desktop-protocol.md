# The Synapse Desktop protocol

The messages between the frontend and a host. [How Synapse Desktop is built](desktop.md) shows where the two sides are; the paths on this page are folders and files of `synapse_desktop/`. There are two hosts: the Node host (`server/`), which a page in a browser reaches over a WebSocket, and the Rust host (`src-tauri/`), which the desktop build runs in its own process. They answer the same messages, read the same example files, and pass the same end-to-end suite (`npm run e2e -- --host node` and `--host rust`).

The definition is in `shared/`: `protocol.ts` holds the envelope, `messages.ts` the table of requests, `terminal.ts` the terminal streams. The Rust types in `src-tauri/src/protocol.rs` and `messages.rs` are written by hand to match.

## Link

A Link is a pipe that carries one JSON message at a time, in both directions, and tells when it closes. What carries it is not part of the protocol: a WebSocket to the Node host on `/api/bus`, Tauri's IPC to the Rust host, a pair of channels in a test.

## Connecting

The host sends `hello` first. A frontend sends nothing before it.

```json
{
  "kind": "hello",
  "protocol": 1,
  "capabilities": { "host": "node", "shell": true, "installActions": true }
}
```

`protocol` is the version of this document, 1; it changes with any change an older frontend or host would misread. `capabilities` says what the host can do, and the frontend adapts to it:

| Field             | Meaning                                                                                                               |
| ----------------- | --------------------------------------------------------------------------------------------------------------------- |
| `host`            | `node`, `tauri` or `fake`.                                                                                            |
| `shell`           | A shell can be started in a terminal.                                                                                 |
| `installActions`  | Synapse can be installed into the harnesses from the app.                                                             |
| `transcriptPages` | Optional. Followed conversations are paged on the terminal stream (see Terminals).                                    |
| `release`         | Optional. What the host runs: `commit`, the release commit, and `synapse`, the version. Private user containers only. |

A WebSocket is checked once, when it is opened: the `Host` and `Origin` headers must be the app's own and the per-launch token must be present. A connection that passed is the page's own.

## Messages

A message is an object with a `kind`.

From the frontend:

| Kind          | Fields                 | Meaning                                                         |
| ------------- | ---------------------- | --------------------------------------------------------------- |
| `request`     | `id`, `name`, `params` | Asks for one of the requests below. `id` is 1 to 64 characters. |
| `subscribe`   | `topic`, `after?`      | Asks to be told what happens at a topic, after a cursor.        |
| `unsubscribe` | `topic`                | Stops it.                                                       |
| `stream`      | `session`, `data`      | A message to a terminal session.                                |

From the host:

| Kind     | Fields                     | Meaning                                                   |
| -------- | -------------------------- | --------------------------------------------------------- |
| `hello`  | `protocol`, `capabilities` | See above.                                                |
| `reply`  | `id`, `result` or `error`  | The answer to the request with that `id`: one of the two. |
| `event`  | `topic`, `cursor?`, `data` | Something happened at a topic.                            |
| `stream` | `session`, `data`          | A message from a terminal session.                        |

`shared/examples/_envelope.json` has one of each.

### Requests

A request has a `name` from the table below, and its `params` are the object that message takes. A request that has nothing to say answers `null`. Parameters that are not the ones the message takes are refused with `bad_request` before a handler sees them.

| Name                                                                   | What it does                                                                         |
| ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------ |
| `fs.read`, `fs.list`                                                   | Read a file or list a folder inside the folders the host may touch.                  |
| `cli`                                                                  | Run one of the listed programs with one of its listed subcommands, with no shell.    |
| `config.get`, `config.set`                                             | The app's settings and the folders they name.                                        |
| `registry.list`, `registry.add`, `registry.remove`                     | The projects and the conventions Synapse keeps in the configuration directory.       |
| `models.get`                                                           | The models of a harness, kept between runs.                                          |
| `history.get`                                                          | The sessions and workspaces of the harnesses.                                        |
| `agent.run`                                                            | Have a harness write a definition, a note, a change to a note or the input of a run. |
| `note.restore`                                                         | Put a note back as it was before an edit.                                            |
| `definition.preview`, `definition.write`                               | Check and save a definition.                                                         |
| `view.write`                                                           | Make, save or delete a view or report in the vault's `.synapse/` folder.             |
| `run.start`, `run.stop`, `run.ask`                                     | Start a run of a pipeline, stop it, and ask it about itself.                         |
| `run.answer`, `run.pause`, `run.resume`                                | Answer a run that waits, hold a run before its next step, and let it go on, below.   |
| `run.continue`                                                         | Go on with a run that failed or was interrupted, below.                              |
| `home.folder`                                                          | The scratchpad folder of a Home card, made when it is not there.                     |
| `vault.inspect`, `vault.seed`                                          | What a folder holds as a vault, and make it one.                                     |
| `vault.image`                                                          | One image of the vault, as base64.                                                   |
| `terminal.start`, `terminal.attach`, `terminal.list`, `terminal.close` | The terminal sessions, below.                                                        |
| `changes.log`                                                          | The commits of a branch, a page at a time, or a search of them, below.               |
| `changes.branches`                                                     | The local branches of a repository, newest first, and which one is checked out.      |
| `changes.file`                                                         | One version of a file of the repository, as base64; a path inside `.git` is refused. |
| `changes.open`                                                         | Open one version of a raster image in the system's default application.              |
| `changes.position`                                                     | Where a folder is: its repository's name, HEAD, and the lines changed against HEAD.  |
| `code.states`                                                          | How the code index of each folder's repository stands.                               |
| `code.refresh`                                                         | Start bringing the code index of a folder's repository up to date, without waiting.  |
| `diagnose`, `integrations`                                             | What is set up on this machine, and what Synapse is installed into.                  |

### Stopping a run

`run.stop` stops a run the host started, with everything that run started. A run the host did not start is stopped only when it is a child run, one another run started for a pipeline step. The host looks for its record in the work directory's `pipelines` folder, then in the `pipelines` folder of each Home card's records folder. The record must have a `parent` object, a `pid` above 1 and the status `running`, and the run must answer on its socket. A record that a killed run left behind can name a process id the system has since given to another program; the socket check leaves that program alone. The host then ends the child's process and every process below it, its agent included, so a child can be stopped from its own page. Any other run, a top-level run started outside the app included, is `not_found`, as before. The host reads its configuration only for a run it did not start.

### Answering, pausing and resuming a run

`run.answer`, `run.pause` and `run.resume` run `synapse-pipeline answer`, `pause` and `resume` with the run's `id`, and answer `{ "ok": true }` when the command did it. They work for every run of the work directory, also one the host did not start, since the commands leave what they say in the run's record. The host never gives `--by`: what is said in the app is said by the person. A command that refuses, such as `pause` for a run that is over, is a `conflict` with what it said on standard error; so is a host with no work directory set. A program that cannot be run is `unavailable`.

### Continuing a run

`run.continue` goes on with a run that failed or was interrupted. The host starts `synapse-pipeline run --continue` with the run's `id`, as `run.start` starts a new run: with the same environment, in a process group of its own and without a terminal. It answers `{ "ok": true }` once the run's `events.jsonl` has a `run.continued` after the events it had before. The run is then one the host started, so `run.stop` stops it. A program that ends first, such as for a run that has completed, is a `conflict` with what it said on standard error; so is a host with no work directory set. A program that cannot be run is `unavailable`. The run is looked for in the work directory's `pipelines` folder only, so a run of a Home card is not continued.

### Searching commits

`changes.log` with a `query` that is the whole name of a local branch answers that branch's commits, as without a query HEAD's. With any other `query` of 1 to 200 characters, on one line, it answers the first parents of HEAD whose message, author (name or email) or a changed file's path contains it, newest first, `limit` at a time with `before` and `more` as without it. Case is ignored, in paths for ASCII letters only. A commit's line counts are those of the whole commit.

The first page also has `named`, when the query names a commit as a commit-ish: a full or short hash, a branch, a tag or an expression such as `HEAD~3`, from anywhere in the repository. That commit is not among `commits` on any page. Nothing in a query is read as an option, a revision range or a pattern.

### Fonts

`config.get` answers, and `config.set` takes, five settings of the text:

| Setting            | Value                                                                                |
| ------------------ | ------------------------------------------------------------------------------------ |
| `appFont`          | A CSS font list of 1 to 200 characters, or `null` for the built-in one.              |
| `terminalFont`     | The same, for the terminals.                                                         |
| `appFontSize`      | The app's root font size in pixels, a whole number from 10 to 32. The default is 18. |
| `terminalFontSize` | A terminal's font size in pixels, a whole number from 8 to 40. The default is 15.    |
| `fontScale`        | A percentage over both sizes, a whole number from 50 to 300. The default is 100.     |

A font has none of `;`, `{`, `}`, `<`, `>`, `(`, `)`, a backslash or a control character, so it is only ever font names. It is used as typed, followed by the built-in stack. A value outside these is refused with `bad_request`, and nothing is saved.

### Errors

An error is `{ "code", "message" }`. The code says what went wrong without saying what carried the message:

| Code          | Meaning                                                                                               |
| ------------- | ----------------------------------------------------------------------------------------------------- |
| `bad_request` | The parameters are not the ones the message takes.                                                    |
| `not_found`   | What was asked for is not there.                                                                      |
| `forbidden`   | The host refuses it: outside the folders it may touch, or not allowed.                                |
| `conflict`    | The state of things does not allow it: nothing set up yet, or the file changed since it was read.     |
| `too_large`   | A file or an input is over the limit, or an answer is larger than the private gateway relays (1 MiB). |
| `unavailable` | Something the host depends on failed: a program or a harness.                                         |
| `internal`    | Anything else. The message does not carry the detail.                                                 |

## Topics

A topic is what a client subscribes to to be told of a change.

| Topic               | Event                                                                   |
| ------------------- | ----------------------------------------------------------------------- |
| `files.work`        | Something under the work directory's `pipelines` folder changed.        |
| `files.definitions` | Something in the definition folders changed.                            |
| `files.vault`       | Something in the vault changed. `.git` and `.obsidian` are not watched. |
| `run.<id>`          | An event of the run with that id.                                       |
| `brain`             | An event of the brain, or that the host began to follow it.             |

The `files.*` events have no cursor and no data: a client that is told reads again what it shows. A `run.<id>` event has the index of the run's event as its cursor. `subscribe` takes `after`, the cursor of the last event the client has, and the host sends what follows it. When a Link closes and another is given, the frontend subscribes again to every topic from the last cursor of each. Changes are gathered for 250 ms before a client is told. A `brain` event has no cursor: its data is a line of `synapse brain log --format json`, or `{"began": true}`, which a client gets when it subscribes and each time the host starts to follow the brain again, and after which it reads again what it shows.

## Terminals

A terminal session belongs to the host, not to a connection: a connection that goes leaves its sessions running, and a connection that attaches later is given the screen as the program drew it. A session belongs to the user who started it, and only that user can attach to it, type into it, close it or list it.

`terminal.start` makes a session and attaches the connection to it. `terminal.attach` attaches another connection, with its size, and with `pages: true` when the frontend pages conversations itself (below). `terminal.list` lists the sessions of the user. `terminal.close` ends a session and its program.

After that the session's messages travel as `stream` messages with the session's name as `session`.

From the frontend, `data` is one of:

| `type`            | Fields                          | Meaning                                                                                                 |
| ----------------- | ------------------------------- | ------------------------------------------------------------------------------------------------------- |
| `input`           | `data`                          | What is typed.                                                                                          |
| `resize`          | `cols`, `rows`                  | The size of the terminal.                                                                               |
| `transcript-page` | `id`, optional `before`/`after` | Asks for a page of a followed conversation: the latest, the lines before a number, or from a number on. |

Input and size are taken only from a connection that is attached to the session, and not once the program has ended.

From the host, `data` is one of:

| `type`              | Fields                                                              | Meaning                                                                                                                                                                                 |
| ------------------- | ------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `snapshot`          | `data`                                                              | The screen and its scrollback, as escape sequences that draw it. Sent when a connection attaches, before anything else.                                                                 |
| `output`            | `data`                                                              | What the program printed.                                                                                                                                                               |
| `transcript-source` | `id`, `harness`, `cwd`, optional `effort`, `model`, `first`, `next` | A conversation of a harness in the terminal is being followed; the host keeps its lines `first` up to `next`. For Claude, the effort and model it was started with when they are known. |
| `transcript`        | `id`, `lines`, `from`                                               | Lines of that conversation, in order, the first numbered `from`.                                                                                                                        |
| `transcript-page`   | `id`, `lines`, `from`, `first`, `next`                              | The answer to a `transcript-page`, with what the host keeps now.                                                                                                                        |
| `exit`              | `code`                                                              | The program ended with that code.                                                                                                                                                       |

A snapshot has 100 lines above the screen, or none when that would pass 512 KiB.

### Conversation lines

The host numbers the lines of each followed conversation: the first it kept is 0, each later one the next. It keeps the last 5000 lines and at most 4 MiB of them; `first` and `next` say which. A line over 512 KiB gets no number and is never sent. Lines go in `transcript` messages of at most 256 KiB, and a burst larger than what is kept, such as a resumed conversation read from its start, sends only what is kept of it.

A host with `transcriptPages` names each conversation on attach with `transcript-source`. A frontend that attached with `pages: true` then asks for the pages it lacks with `transcript-page`: with no `before` or `after`, the most recent lines; with `before`, the lines just before that number; with `after`, the lines from that number on. Each answer is at most 256 KiB and has at least one line when there is one to give. Pages are answered in the order they were asked, after the snapshot. A frontend that attached without `pages` is sent the kept lines in `transcript` messages after the sources, as a host without `transcriptPages` does. A frontend holds no more lines of a conversation than the host keeps. A session whose program has ended is kept, readable, until its tab is closed. A session that no connection has been attached to for 12 hours ends. At most 8 sessions whose programs are running are open at once.

## Adding a message

1. Add its schemas to `shared/messages.ts` and, for a Rust type, to `src-tauri/src/messages.rs` with its rules.
2. Write its example in `shared/examples/<name>.json`: both hosts' tests read it, so the two sides agree on its form.
3. Answer it in `server/calls.ts` and in `src-tauri/src/families.rs`.
4. Call it from `web/transport/bus-transport.ts`.
