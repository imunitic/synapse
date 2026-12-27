# <img src="docs/logo.svg" width="28" height="28" alt=""> Synapse

[![tests](https://github.com/imunitic/synapse/actions/workflows/tests.yml/badge.svg)](https://github.com/imunitic/synapse/actions/workflows/tests.yml)

Synapse gives Claude Code, Codex CLI and OpenCode a memory that outlives a session: notes in a folder of
plain Markdown, a map of each repository's code, and pipelines of agent steps. **Synapse Desktop**, the
app for macOS, Linux and Windows, is the way in. It installs Synapse into your harnesses, shows and edits
the notes, runs and inspects pipelines, and hosts the harness terminals.

![A design note open in Synapse Desktop, with the folders of the vault beside it](docs/user/img/note.png)

## Install

Download the installer for your platform from the
[GitHub Releases page](https://github.com/imunitic/synapse/releases).

| Platform | Install |
| -------- | ------- |
| macOS on Apple Silicon | `curl -fsSL https://github.com/imunitic/synapse/releases/latest/download/install.sh \| sh`, or open the `.dmg` and drag the app to Applications |
| Linux x64 | `sudo apt install ./synapse-desktop_<version>_linux-x64.deb`, or run the `.AppImage` (it needs FUSE 2) |
| Windows x64 | Run `synapse-desktop_<version>_windows-x64-setup.exe`. It installs for the current user. |

The installers are not signed with a paid certificate, so your system may warn you the first time.
[Getting started](docs/user/getting-started.md) says what to do then, and takes you from the first launch
to a first note and a first pipeline run.

## Documentation

- [User guide](docs/user/README.md): using the app, and what the vault, the brain, the code index and
  pipelines are for.
- [CLI](docs/cli/README.md): using the programs from a terminal or an agent.
- [Developer](docs/developer/README.md): how Synapse is built, and how to
  [build it and contribute](docs/developer/building.md).

## Without the app

The command line programs also install with npm, and need no app:
`npm install -g @imunitic/synapse`, then `synapse-setup configure claude` (or `codex`, `opencode`).
[Install with npm](docs/cli/README.md#install-with-npm) has the rest of the setup.

## License

MIT. See [LICENSE](LICENSE).
