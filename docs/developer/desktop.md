# How Synapse Desktop is built

One web app and two hosts that answer it. [The app's pages](../user/README.md) say how to use it, and
[Building and contributing](building.md#the-desktop-app) how to build and test it.

## The two hosts

![The web app sends the messages of the protocol to the Node host over a WebSocket or to the Rust host over Tauri's IPC; a host runs the Synapse programs, holds the terminals and reads the files](../diagrams/synapse-desktop-hosts.png)

The page has no access to the machine. It sends messages to a host, and the host reads files, runs programs
and holds terminals for it.

| Folder of `synapse_desktop/` | What it holds |
|---|---|
| `web/` | The React app. It reaches the machine only through a `Transport`, which sends messages. |
| `shared/` | The messages as schemas, the dispatch of a connection and the values both sides agree on. |
| `server/` | The Node host: the same web app in a browser, developed with `npm run dev`. |
| `src-tauri/` | The Rust host, and the Tauri window of the desktop build, which needs no Node at run time. |

Each host answers every message by itself, in its own language. They stay the same because a message is
defined once in `shared/`, both hosts' tests read the same example files, and one end-to-end suite runs
against either.

## Messages

![The host says hello; the page sends requests and gets replies, subscribes to topics and gets events, and exchanges stream messages with a terminal session](../diagrams/synapse-desktop-messages.png)

There are three kinds of traffic: a request with one reply, a topic that tells what changed, and the stream
of a terminal session. [The protocol](desktop-protocol.md) has every message.

## What a host does

- **Programs.** It runs `synapse` and `synapse-pipeline` with no shell, and only the subcommands it lists.
  A run is started with an id the host draws, and is asked about itself over its
  [socket](pipeline.md#the-socket).
- **Files.** It watches the work directory, the definition folders and the vault, and tells the page that
  something changed; the page reads again what it shows.
- **Terminals.** A session belongs to the host and not to a connection. The host keeps what the screen
  shows, so a page that attaches later gets it as the program drew it.
- **Harnesses.** A harness that has no Synapse installed gets the app's own for
  [that session](harness-integration.md#the-desktop-apps-sessions).

The desktop build brings `synapse`, `synapse-hook`, `synapse-pipeline` and the content of both packages in
its resource folder, and puts them first on the `PATH` of what it starts.

## What a program in a terminal may ask

A program in a terminal of the app gets no access to the page's messages. Two narrow requests are open to
it, each with a token of its own:

- `synapse-open` sends a `synapse://` link, which the page shows. In the desktop build the system hands
  such a link to the app.
- An agent's interactive `synapse-pipeline run` is handed to the app, which runs it in a terminal tab the
  person can see, and gives the caller the result and the exit code.

## How the Node host protects itself

Any web page can open a connection to a localhost server, so a WebSocket must come from an allowed `Host` and
`Origin` and carry the per-launch token; this is checked once, when it opens. File access is limited to the
work directory's records and the definition directories, with symbolic links resolved first. The `cli`
message runs only the listed subcommands of the listed programs, with no shell. `synapse-pipeline import` is
given the text of an export on standard input and never a path, so the page cannot make it read a file.

The desktop build's window is given no file or shell access of its own: the Rust host does that, and only for
the messages of the protocol.
