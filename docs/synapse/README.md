# Documentation

How the pieces of Synapse fit together, for anyone (including future-you) who wants the fuller picture
beyond the individual command, hook and skill files. Each doc below stands alone; read whichever one
matches what you're trying to understand.

- **[synapse-vault.md](synapse-vault.md)** — **Synapse Vault**: the vault itself, its folder
  layout, and the hooks and store behaviors that keep it alive across sessions (`SessionStart`
  injection, the `Stop` nudge, and the `git` integration's auto-commit).
- **[synapse-brain.md](synapse-brain.md)** — **Synapse Brain**: a small memory beside the vault that
  the hooks search by themselves. Fragments and triggers, what the hooks do in each harness, the nap
  and the two kinds of sleep with the cost of the deep one in tokens, what is recorded, and how to
  switch it off or delete it.
- **[synapse-vault-views.md](synapse-vault-views.md)** — **views and reports of the vault**: saved
  questions about the notes, written as patterns, and named sets of them, in the language of `.synapse`
  files. Their attributes, where the files live and how a vault file replaces a shipped one,
  `vault-search --view`/`--report`, the JSON formats and `vault-check`.
- **[synapse-extended-store.md](synapse-extended-store.md)** — the optional decorator layer over
  `DiskStore` (`git`, the only one shipped, layering its own commit/push lifecycle over `write`/
  `renamer` while everything else passes straight through).
- **[synapse-graph.md](synapse-graph.md)** — **Code index**: a per-checkout map of a repository's
  areas, as one JSON file in the work directory, computed from the code with no model. What an index
  holds, `synapse index refresh`, the rules that turn files into clusters, first index and branches,
  and how the session hooks inject the map.
- **[synapse-pipeline.md](synapse-pipeline.md)** — **Synapse Pipeline**: `synapse-pipeline`, a
  separate program that runs declarative agent pipelines, one non-interactive Claude Code, Codex CLI
  or OpenCode session per step, with a result that routes to the next step. How a run works, the
  configuration, what each harness is run as and how permissions map onto it, running from a script
  with no agent, and inspecting a run in progress with `list` and `info`.
- **[synapse-pipeline-language.md](synapse-pipeline-language.md)** — the definition language
  `synapse-pipeline` reads: pipelines, systems and agents, the attributes, the result shape, guards,
  failures, and what is checked before anything runs.
- **[design-task-workflow.md](design-task-workflow.md)** — the design-note → task-note pipeline that
  runs on top of the Vault: the `synapse-design-note` and `synapse-task-note` skills, the `synapse-task` status-tracking skill,
  and the optional GitHub-issue mirror.
- **[synapse-note-schema.md](synapse-note-schema.md)** — the versioned `v1` note-schema contract: the
  `.synapse` schema language (frontmatter fields, body structure, cross-field checks), vault
  overrides, the bounded regex dialect, how enforcement relates to the declared keys, the write path through
  `SchemaValidationStore`, and `synapse vault-check`.
- **[synapse-code-cache.md](synapse-code-cache.md)** — **Synapse Code Cache**: the vault-free
  acceleration layer underneath the code index. Build path (`synapse tags` → `synapse tags-cache` →
  `synapse build-refs`) and query path (`synapse callers`), what each costs measured,
  and how much of the whole system turns out to need no vault or network dependency at all.
- **[synapse-code-cache-format.md](synapse-code-cache-format.md)** — the Code Cache's on-disk
  format reference: `_tags_cache.bin`'s header/record-table/path-region/payload-region byte
  layout, the payload codec each entry's tags are stored in, `format.parse`'s validation order,
  the `_refs.tsv` row format, and the `Tag_Line` codec at the tagging boundary.
- **[synapse-docstring-staleness.md](synapse-docstring-staleness.md)** — **Docstring Staleness
  Detection**: an opt-in check that a docstring and its declaration still agree.
  Comment/declaration pairing (independent of the tags.scm cascade), the `_docstring_index.bin`
  on-disk format, the edit-time hook (pure byte re-hashing, no tree-sitter), the read-time check
  that has no command since `comments-check`/`comments-sweep` were removed, and the shared
  historian-plague/style-rubric inspection pass.
- **[cli.md](cli.md)** — reference for every subcommand of `synapse` and every hook of
  `synapse-hook`: usage, arguments and exit codes. **Generated**, by
  `generate-cli-reference.sh`, from what the binaries print for `--help` — so it cannot
  describe a command that has moved on. Run the generator after changing a usage text;
  `--check` is wired into the test suite. It carries no rationale on purpose: that belongs
  in the docs above, and duplicating it in two places is how the copies start to differ.

  It replaced `scripts.md`, which was generated the same way from the header comment of
  every `claude/lib/synapse/*.sh`. Those scripts are gone; the guarantee got stronger in
  the move, because the source is now the exact bytes a user sees rather than a comment
  that had to match them.
- **[synapse-config.md](synapse-config.md)** — every conf file under `~/.claude/` and every
  `SYNAPSE_*` environment variable, in one place. Hand-maintained, unlike `cli.md` —
  env vars have no single declaration site to generate a reference from.

Diagrams live in [diagrams/](diagrams/). Each one is a Mermaid source file (`.mmd`) plus a rendered
`.png`, and the docs embed the PNG rather than a ```mermaid fence — a fence renders on GitHub but shows
up as raw source in Markview and other plain Markdown viewers, while a linked image works everywhere.

- `diagrams/synapse-overview.png` — the whole system in one picture: three equally-weighted pillars
  (permanent memory, the design→task workflow, the code index), the first two sharing one Synapse
  Vault underneath and the code index in the work directory.
  See "What a session actually gets" below for what this view is for and how it differs from the
  component breakdown above it.
- `diagrams/synapse-vault-overview.png` — the Vault and its hooks.
- `diagrams/synapse-code-cache.png` — the Code Cache's build path (tags → tags-cache → build-refs)
  and query path (`callers`) in one picture.
- `diagrams/synapse-code-cache-layout.png`, `-header.png`, `-record.png`, `-tag-record.png` — the
  Code Cache's on-disk byte layout: file regions, the header, the record table, and the payload
  codec's per-tag record.
- `diagrams/synapse-docstring-staleness.png` — Docstring Staleness Detection's two tiers over one
  shared `_docstring_index.bin`: the edit-time hook's pure byte re-hashing versus the read-time
  real parse, which has no command today, and where the style rubric enters.
- `diagrams/design-task-workflow.png` — the design-note → task-note pipeline.
- `diagrams/synapse-pipeline.png` — the code index in one picture: the steps of
  `synapse index refresh`, the files in the work directory, and the hooks and commands that use them.
  It opens `synapse-graph.md`.

**To change a diagram, edit its `.mmd` and run `docs/synapse/generate-diagrams.sh`.** It re-renders only the
sources whose hash has moved and records each one in `diagrams/.rendered`, so `--check` — which the test
suite runs — fails if a `.mmd` was edited and never re-rendered. That matters more than it sounds: a
stale diagram is worse than a missing one, because it is confidently wrong and nothing about looking at
it says so.

The generator hashes the **source** rather than comparing PNG bytes, because mermaid-cli output is not
byte-reproducible across versions, fonts or platforms — a byte comparison would fail for reasons that
have nothing to do with the diagram.

For the same reason the renderer itself is **pinned** (`MERMAID_CLI_VERSION` in the generator, invoked
via `npx` rather than whatever `mmdc` is on `PATH`): layout, not just bytes, is version-dependent.
mermaid-cli 11.4.2 changed dagre's cycle-breaking and rearranged `synapse-pipeline.mmd` into a shape
with a large empty quadrant. That matters beyond looks, because GitHub renders a committed `.mmd`
natively in its file view — so every diagram here is on display twice, as that render and as the linked
PNG, and the two must not disagree.

Two things worth knowing if you edit one: mermaid puts edge labels at the midpoint, so a long label on
a crossing edge lands on top of a box (keep labels to two or three words and put detail inside the
node); and a `subgraph` draws a cluster box that can enclose nodes you did not put in it, which reads
as containment that is not there. Where grouping matters, colour is the safer carrier — every diagram
here declares its palette with `classDef` and includes a legend.

## The three components, and why they are separate

Synapse is three things sharing one family of consumers — the same binaries run under Claude Code,
Codex CLI and OpenCode:

- **Synapse Vault** is the durable, cross-project knowledge base: notes that outlive any one session or
  repo.
- **The code index** is a per-checkout map of a repository: its areas, what each does and which files
  belong to it. Instead of re-exploring a codebase from scratch every session, an agent gets the map
  at session start. It is a data file in the work directory, not notes in the vault.
- **Synapse Tools** are the scripts, skills and hooks that build and maintain both — and the
  only part this repository actually ships.

The Vault and the code index do not require each other. The index is built in any repository with no
vault configured, and the Vault works in a session outside any repository. The Tools are what make
either usable from inside a session.

## What a session actually gets

The breakdown above describes what the three components *are* — a store, a map of the code, and the
scripts that build both. This is the complementary view: what a harness session actually
*gets* out of using Synapse at all, as three capabilities rather than three components.

![Three equally-weighted pillars -- permanent memory, the design-to-task workflow and the code index; the first two share one Synapse Vault underneath](diagrams/synapse-overview.png)

- **Permanent memory** — notes that survive past the session that wrote them, surfaced automatically
  (`SessionStart`, the `Stop` nudge) rather than left to be remembered unprompted.
- **A design → task workflow** — free-form discussion that only becomes a tracked checklist once it's
  actually ready to build, with status tracked separately from the discussion that produced it.
- **A code index** — the map of the repository's areas at session start, and exact per-symbol caller
  lookup, both kept current with no tokens spent except on short descriptions.

The three pillar boxes are drawn the same size on purpose. The code index is the most mechanically
elaborate of the three by a wide margin — clustering, tree-sitter acceleration, a tags cache with
parallelized backfill — but conceptually it is one benefit among three, not the main event with
two footnotes attached. A diagram sized to match that mechanical complexity would say something about
Synapse's implementation effort that isn't true of its actual value split, which is the reason this
view exists as its own diagram rather than being folded into `synapse-pipeline.png` above.
