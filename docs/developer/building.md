# Building and contributing

How to build Synapse from source, test it and send a change. How the parts fit together is in
[How Synapse is built](architecture.md).

## Dependencies

| Tool | Needed for |
|---|---|
| [Alire](https://alire.ada.dev) (`alr`) | The Ada programs. It fetches GNAT, gprbuild, AUnit and GNATprove on first use. |
| [just](https://just.systems) | The task runner. Every command below is a recipe of the `justfile`. |
| A C compiler | The grammars of the code index, which are native libraries built on first use. |
| Node 24 or later, with npm | Building (`just build`), the desktop app, the npm package checks and rendering the diagrams. |
| A Rust toolchain (`rustup`) | The desktop app's Rust host. `synapse_desktop/rust-toolchain.toml` fixes the version. |
| Python 3.11 or later | The validator of the skills, which `just npm-check` downloads on its first run. |
| [mdBook](https://rust-lang.github.io/mdBook/) 0.5.4 | Building the documentation site. |
| [GNATdoc](https://github.com/AdaCore/gnatdoc) 26.0.0 | The site's Ada API reference. The `gnatdoc_bin` crate has it built, on [its release page](https://github.com/alire-project/GNAT-FSF-builds/releases/tag/gnatdoc-26.0.0-1). |

Alire and just are needed for everything. Each of the others is needed only by what its row names.
libtree-sitter is in the repository and linked into the programs, so the `tree-sitter` command line
program is not needed. The first run of the tests downloads the Unicode data files and the JSON test
suite.

## Build the programs

```sh
git clone https://github.com/imunitic/synapse
cd synapse
just build
```

`just build` makes `synapse` and `synapse-hook` in `synapse_cli/bin/` and `synapse-pipeline` in
`synapse_pipeline/bin/`, with contracts checked at run time.

| Recipe | What it does |
|---|---|
| `just release` | Builds the release programs. |
| `just linux-release` | Builds the Linux release programs against glibc 2.28, in a container (`podman` or `docker`). |
| `just package` | Makes the npm packages from the release programs, installs them into a scratch folder and checks the installed programs. Needs `jq`. |

## Try a build in a harness

The `synapse` on your `PATH` is the one you installed, not the one you built. To install a build into a
harness, run the built program with the package of the checkout as its content:

```sh
SYNAPSE_CONTENT_ROOT="$PWD/packages/synapse" synapse_cli/bin/synapse configure claude   # or: codex, opencode
SYNAPSE_CONTENT_ROOT="$PWD/packages/synapse-pipeline" synapse_pipeline/bin/synapse-pipeline configure claude
```

The hooks it installs run the `synapse-hook` beside the program you ran.

## Tests

```sh
just test                              # AUnit: the Ada units
just test-one "Synapse.Core.Arith"     # one test, one package or a family of packages
just prove                             # GNATprove on the SPARK units
just acceptance                        # the built programs, run as subprocesses, and the shipped text
just acceptance-one "<name>"           # the acceptance suite, narrowed the same way
just desktop-check                     # the desktop app: type-check, build, lint, format and tests
just desktop-host-check                # the Rust host: format, clippy and tests
just docs-check                        # generated documentation, screenshots and links
just check                             # everything CI runs
```

A filter of `test-one` or `acceptance-one` matches the start of a test's full name,
`{test case name} : {routine name}`, so `"Synapse.Core.Arith"` runs that package's tests and
`"Synapse.Core.Note"` every package whose name starts with it. Acceptance test cases have names such as
`Acceptance: usage and exit codes`. `--list` prints every full name and runs nothing. Quote a filter,
because routine names contain spaces. A filter that matches no test fails. Without an argument, the
runners read the filter from `SYNAPSE_TEST_FILTER`.

On a pull request, CI runs one macOS job, and only when the change touches the Ada code, the Rust host,
the `justfile` or the test workflow, because GitHub has too few macOS machines. The Linux and Windows jobs
always run. On `main` everything runs, also on macOS, so look at that run after a merge.

The AUnit suite is in `tests/unit`, and the acceptance suite in `tests/acceptance`, a crate of its own.
The acceptance suite runs against a home folder, a repository and a vault made for each test, so it
touches neither your configuration nor your vault.

### What to run

`just check` is the gate before a push. While you work, run what covers the change:

| You changed | Run |
|---|---|
| Ada code | `just build && just test` |
| The output of a command | `just acceptance` |
| A proved unit | `just prove` |
| `packages/` | `just acceptance` and `just npm-check` |
| `synapse_desktop/` | `just desktop-check` |
| `synapse_desktop/src-tauri/` | `just desktop-host-check` |
| `docs/` or a README | `just docs-check` |

The files under `packages/` are not documentation: they are installed into the harnesses. The acceptance
suite checks that every `synapse` command their instructions name exists, and `just npm-check` checks the
shape of each skill against the [Agent Skills](https://agentskills.io/specification) specification.

### Generated files

`docs/cli/cli.md` is generated from the programs' `--help`, and each diagram in `docs/diagrams/` is
rendered from its `.mmd` file. Both are committed, and `just docs-check` fails when one is out of date.
`just fix` writes them again. `just sync-reference` copies the reference pages that the package ships
from `docs/cli/`.

To change a diagram, edit its `.mmd` file and run `docs/generate-diagrams.sh`; the script says why the
renderer is pinned. Mermaid puts an edge label at the middle of its edge, so a long label on a crossing
edge covers a box: keep labels to two or three words. A `subgraph` can enclose nodes that are not in it,
so colour groups nodes more safely.

### Pages

Each of `docs/user/`, `docs/cli/` and `docs/developer/` lists its chapters in `SUMMARY.md`. A new page
goes in there, and `just docs-check` fails on a page that is missing from it.

`docs/generate-site.sh <folder>` builds the documentation site into a folder with mdBook, one book per
section, and fails on a relative link or fragment of the HTML that leads nowhere. All the books share the
theme in `docs/theme/`, which `synapse_desktop/e2e/docs-site.spec.ts` tests where mdBook, GNATdoc and
`cargo` are installed.

The build also makes the [API references](api.md), which `docs/api/` gives the site's look, and needs
`gnatdoc` and `alr` for Ada, `cargo` for Rust and Node with npm for TypeScript, all on the `PATH`.
GNATdoc takes a package's comment from directly above `package`, after the `with` clauses. TypeDoc,
set up in `synapse_desktop/typedoc.json`, reads `//` comments, and takes the one a file starts with as
the module's.

## The desktop app

The app is a web app in `synapse_desktop/web/` with [two hosts](desktop.md#the-two-hosts). It needs the
programs of this checkout (`just build`).

```sh
cd synapse_desktop
npm install
npm run dev      # the Node host on :5174 and the Vite dev server on :5173
```

Open <http://127.0.0.1:5173>. The Node host needs `synapse-pipeline` on the `PATH`, and `npm run dev`
builds `synapse-wrap` with `cargo` and puts it there.

The desktop build is a Tauri 2 window with the Rust host in its own process, and needs no Node at run
time.

```sh
npm run app:dev     # the window on the dev server, with hot reload
npm run app:build   # Synapse Desktop.app in src-tauri/target/release/bundle/macos
```

`just desktop` runs the window with the programs it builds first. On macOS, `just desktop-launcher` makes
a Dock app that does the same without a terminal.

`npm run stage`, part of both `app:` commands, copies what the app brings with it into
`src-tauri/resources`: `bin/` with `synapse`, `synapse-hook`, `synapse-pipeline`, `synapse-open` and
`synapse-wrap`, and `packages/` with the skills and harness files of the two npm packages.
`synapse-open` and `synapse-wrap` belong to the app and not to the packages; `stage` builds them with
`cargo`.

On macOS, `npm run app:dev` cannot receive [`synapse://` links](../user/links.md) from the system,
because macOS knows only the schemes of a built app. In the web build, `#open=<link>` on the page's
address does the same, for example
<http://127.0.0.1:5173/#open=synapse://pipeline/Develop_Feature>.

### End-to-end tests

`just desktop-e2e` runs the app in a browser (Playwright, Chromium) against the Node host, and
`just desktop-e2e rust` against the Rust host. In `synapse_desktop/`, `npm run e2e -- --host node` does
the same once `npx playwright install chromium` has run.

The tests run on a temporary configuration folder with a few definitions, a `synapse.conf`, a finished
run with a transcript and a folder that looks like a vault. Runs are scripted, so no agent is started and
nothing costs anything. The ports of `npm run dev` have to be free.

CI splits the suite of each host into three shards. Each shard is a job with a world of its own, and a
failed job uploads its report as `playwright-report-<host>-<shard>`. In `synapse_desktop/`,
`npm run e2e -- --host node --shard=2/3` runs one shard locally. A shard has only some of the spec files,
so a test must make the state it needs and not rely on what another spec file left.

`just docs-screenshots` takes the screenshots of the user pages into `docs/user/img/`. A normal test run
takes them into a temporary folder, so it fails when a screen or control the pages show is gone. Take
them again before a release, so that the pages show the app as it ships.

## Contributing

- Make the change on a branch and open a pull request. The `tests` workflow runs what `just check` runs,
  and it has to pass.
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org), such as
  `fix(vault): ...` or `feat(desktop): ...`.
- A change that moves or renames a page or a heading has to keep the links whole, which
  `just docs-check` checks.
