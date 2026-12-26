# Synapse Configuration Reference

Every `synapse-*.conf` file and every `SYNAPSE_*` environment variable the compiled
binaries and hooks read, in one place. Unlike [cli.md](cli.md), this is hand-maintained, not
generated: a `--help` string has one canonical declaration site to generate from, an
`env.get("SYNAPSE_...")` call does not — it's just scattered through `src/`. Treat this page as
best-effort-current rather than push-button-verified — before it existed, documentation coverage
was bimodal: vault- and work-dir-adjacent settings were documented, while grammar/cache/identity-
adjacent ones existed only in source comments and the test suite. This page closes that gap.

## Where a conf file actually lives

Every `synapse-*.conf` file resolves through the same three-tier order, first match wins:

1. `$XDG_CONFIG_HOME/synapse/{name}` if `$XDG_CONFIG_HOME` is set, else `~/.config/synapse/{name}`
   — for anyone who's adopted XDG config directories.
2. `~/.claude/{name}` — today's default location, and where every pre-plugin install already has
   its files. Survives indefinitely as a tier, not as a stopgap.
3. The installed package's bundled `{name}.template`, read live from `$SYNAPSE_CONTENT_ROOT`
   (`$CLAUDE_PLUGIN_ROOT` remains a compatibility lookup) — only reached when neither tier above
   has a file at all. Read-only by construction: this tier is never a write
   target, and nothing here is ever copied or seeded into `~/.claude/` on install the way a
   pre-plugin install once did. A curated-default registry (see below) effectively ships "for free"
   this way — no seeding step, no install-time copy, just the shipped file read directly until a
   real override appears at tier 1 or 2.

A self-managed file with no default content at all (`synapse-projects.conf` is the only current
example — plain-text, agent-appended, never touched by a compiled binary) follows a related but
distinct rule when nothing resolves yet: create fresh at tier 1 if `$XDG_CONFIG_HOME` is set, else
tier 1's `~/.config/synapse/` if that directory already exists, else `~/.claude/` as the final
fallback — never tier 3, which is read-only by construction and was never a real option for a file
meant to be written to.

Schema overrides are not configuration files and do not use these tiers. They live in the vault, at `<vault>/.synapse/schema-overrides/{kind}/v{n}.synapse` (see [synapse-note-schema.md](synapse-note-schema.md#schema-overrides)). A `schema-overrides/` folder in a configuration tier is not read.

## `synapse.conf` — the one hand-edited file

Everything else is either self-populating (discovered and cached automatically) or a plain list a
human edits directly; this is the one file a fresh install actually requires editing, since
`SYNAPSE_VAULT_DIR` is inherently machine-specific and nothing can guess it. A plugin install has
no interactive step to prompt for this — the `SessionStart` hook says so directly, every session,
until the file exists and resolves to a real directory. Resolved via the same three-tier order
every `synapse-*.conf` file uses (see "Where a conf file actually lives" below): typically
`~/.claude/synapse.conf`, or `$XDG_CONFIG_HOME/synapse/synapse.conf` on a machine that's adopted
XDG config directories. Shell-syntax subset: `KEY=value`, `KEY="value"`, an optional `export` prefix,
`#`-comments, blank lines, and inside a value a leading `~` or `$VAR`/`${VAR}` expanding against
whatever the *caller's* environment holds — not just `$HOME` as a special case. Not supported:
`~user`, `${VAR:-default}`, command substitution, arithmetic. An unset variable expands to nothing,
the way a shell does; a resulting bad path is reported, never silently substituted with a guess.
`second-brain.conf` (this file's name before 2026-08-04) is tried as a fallback, for a machine not
reinstalled since.

Every key below resolves through `core.conf.resolve` (`vaultDir` is that same function, fixed to
`SYNAPSE_VAULT_DIR`): a real environment variable of the same name wins if set and non-empty;
otherwise the first conf file in the tier order above that defines the key. Setting one in
`synapse.conf` and exporting it as a real environment variable are both real, working ways to
configure it — the row below just documents the value, not which of the two you used.

| Key | Default if unset | What it controls |
|---|---|---|
| `SYNAPSE_VAULT_DIR` | — (required) | The vault path. |
| `SYNAPSE_VAULT_INTEGRATIONS` | — (plain disk store) | A comma-separated, outer-to-inner list of integrations layered on the one real store, `DiskStore` -- today just `git` (owns the vault's own git lifecycle -- see [synapse-vault.md](synapse-vault.md#version-control-synapse_vault_integrationsgit)). `disk` is never named -- it's always the implicit innermost element -- and naming it, an unrecognized name, or a name repeated is each a hard error, not a silent fallback. |
| `SYNAPSE_VAULT_ONLY_NOTE` | — (no restriction) | The vault-relative path of the one note that may be written. While it is set, `vault-write`, `vault-patch`, `vault-edit`, `frontmatter set`, `vault-rename` and `vault-delete` on any other path fail, change nothing and name the permitted note; so does a rename of the permitted note onto an existing note. Reading and searching stay open. Paths are compared exactly, so another spelling of the same file is refused. Read from the environment only, never from `synapse.conf`; unset or empty restricts nothing. |
| `SYNAPSE_GRAMMARS_DIR` | `~/.cache/synapse/grammars` | Where tree-sitter grammar repos are cloned and their compiled `.so`/`.dylib` libraries cached — shared across every project, not per-repo. |
| `SYNAPSE_GRAMMARS_QUERY_PATH` | — (no overrides) | Directory of hand-authored `{ext}.scm` tags queries that preempt the entire grammar tier cascade for that extension, for the rare grammar neither automatic tier handles well (one shipping `locals.scm` and `node-types.json` but no `queries/tags.scm`, say). The same directory holds `{ext}.locals.scm`, the analogous override for local-reference filtering, and, for docstring staleness detection, `{ext}.comments.scm` (which node type is a comment) and `{ext}.declarations.scm` (additional node kinds to treat as declarations even without a tree-sitter `name` field) — see [synapse-code-cache.md](synapse-code-cache.md) and [synapse-docstring-staleness.md](synapse-docstring-staleness.md). Checked fresh every run, never cached. |
| `SYNAPSE_GRAMMAR_LOCK_TRIES` | `300` (~60s) | How many 200ms retries a grammar clone or compile lock waits before giving up. Bounds the wait on a wedged lock left by a crashed process, not the clone or compile itself. |
| `SYNAPSE_VAULT_PUSH_EVERY` | `5` | When `git` is one of the configured integrations, how many local commits pile up before `GitStore` spawns a detached push. `0` disables pushing. Only acts when the vault has an upstream and is genuinely ahead of it. |
| `SYNAPSE_DOCSTRING_STALENESS_DETECTION` | — (disabled) | Opt-in gate for docstring staleness detection (see [synapse-docstring-staleness.md](synapse-docstring-staleness.md)): any non-empty value enables the edit-time hook check, no boolean parsing. Absent or empty is disabled. |
| `SYNAPSE_WORK_DIR` | `~/.cache/synapse/work` | The root of Synapse's working files. The code index keeps a folder in it for each namespace, `<repo>@<branch>`, with `_code_index.json` and the caches (`synapse work-dir` prints the one of the repository you are in, and `synapse work-dir --root` the root), and `synapse-pipeline` records its runs in `pipelines/` under it, handing the variable to every session it starts. A variable of the same name overrides the file; on Windows the default is under `USERPROFILE`. |
| `SYNAPSE_BRAIN` | `on` | The brain as a whole: what Synapse remembers by itself and brings up when it fits. `on` or `off`; `off` turns every part of it off. |
| `SYNAPSE_BRAIN_LOOKUP` | `on` | Fragments and pointers to notes with a prompt and with the result of a command. `on` or `off`. |
| `SYNAPSE_BRAIN_STOP` | `on` | A pinned fragment stops a command once, with its text as the reason, and any other one that fits stops a command that can't be taken back. A due intention that names a command stops it too. `on` or `off`. |
| `SYNAPSE_BRAIN_IRREVERSIBLE` | — (nothing more) | Commands that can't be taken back, beside those Synapse knows, with commas between them, such as `docker push, terraform apply`. Each is a program and the words that follow it; options may stand between them. See [Which commands can't be taken back](synapse-brain.md#which-commands-cant-be-taken-back). |
| `SYNAPSE_BRAIN_SLEEP` | `light` | What runs once a day: `off`, `light` or `deep`. `light` puts in order what the brain holds, without a model. `deep` does that too, and then sends transcripts and changed notes to a model to find new fragments, keeps where a topic stands up to date during a session, and so uses tokens. Any other value counts as `light`. See [Sleep](synapse-brain.md#sleep). |
| `SYNAPSE_BRAIN_EVICT` | `oldest` | Which fragment leaves the full list: `oldest` or `random`. |
| `SYNAPSE_BRAIN_SIZE` | `1000` | How many fragments the brain holds, at least 1. The pinned ones are not counted. |
| `SYNAPSE_BRAIN_SHOWN` | `2` | How many fragments one lookup shows at most, at least 1. |
| `SYNAPSE_BRAIN_SLEEP_TOKENS` | `300000` | The most tokens the sleep runs of one day use, all harnesses together. |
| `SYNAPSE_BRAIN_STAND_TURNS` | `5` | After how many turns of a session the brain writes anew where its topic stands, in the background. `0` never does. Only with `SYNAPSE_BRAIN_SLEEP` set to `deep`. |
| `SYNAPSE_BRAIN_EXPERIENCE` | `on` | What happened in past sessions and where a topic stands. `on` or `off`; `off` neither brings it up nor writes it. |
| `SYNAPSE_BRAIN_EXPERIENCE_SESSION` | `5` | The most experiences one session writes, at least 1. The one on where a topic stands is not counted. |
| `SYNAPSE_BRAIN_EXPERIENCE_SIZE` | `100` | The most experiences of all topics together, at least 1. Those on where a topic stands are not counted. |
| `SYNAPSE_BRAIN_EXPERIENCE_DAYS` | `30` | Days until an experience is forgotten, at least 1. The one on where a topic stands goes too when nobody changed it for so long. |
| `SYNAPSE_BRAIN_EXPERIENCE_SMALL_DAYS` | `7` | The same for small things and for open points that were closed, at least 1. |
| `SYNAPSE_BRAIN_INTENTION_SIZE` | `10` | The most open intentions, things still to be done, of one topic, at least 1. Those without a topic count together. |
| `SYNAPSE_PERSONALITY` | `on` | The character of the agent, which grows from a seed. `on` or `off`; `off` neither loads it nor lets it change. |
| `SYNAPSE_PERSONALITY_EVICT` | `oldest` | Which trait leaves a full personality: `oldest`, the one that has not shown for the longest time, or `random`. |

### Reading and changing these settings

`synapse config list [--format json|text]` shows every key in the table above with the value in force, where it comes from (`environment`, `file`, `default` or `unset`), the file that defines it, and whether a variable of the same name shadows what the file says. `--format json` is `synapse-config/v1`: the conf file read and the one a new setting would be written to, and for each key its kind (`path`, `list`, `number`, `toggle`, `switch` or `choice`), description, default, whether it is required, whether a variable can set it, the words a `choice` takes (`choices`, an empty array for every other kind), its value, its source, and the file's own text for it.

`synapse config set <KEY> <value>` writes a key into the file that holds it now, else into the file a new setting goes in (the same choice `Resolve_Write_Path` makes), and changes no other byte: comments, `export` prefixes, indentation, line endings and a comment after the value stay as they were, and the last assignment of a key, the one that is read, is the one replaced. A value is checked first: a whole number for a number, a list that `SYNAPSE_VAULT_INTEGRATIONS` accepts, a non-empty path or switch. A value with a blank, a tab, a `#` or a quote is written in quotes. If a variable of the same name is set, the file is written all the same and the command says that the variable wins. The shipped template is never written. `synapse config unset <KEY>` removes the key's lines from the file that holds it and does nothing when there are none.

## Self-populating registries (JSON)

Discovered once per language/extension during grammar or namespace discovery, then cached
permanently — never hand-curated in the ordinary case, though all three are plain JSON and safe to
edit directly if a cached decision needs correcting.

- **`synapse-grammars.conf`** — one entry per file extension: `{"repo": "...", "scope": "...",
  "queries": "tags"|"locals"|"generated", "path": "...", "symbol": "..."}` for a usable grammar, or
  `{"unsupported": true}` when neither discovery tier verified (see
  [Grammar discovery](synapse-code-cache.md#grammar-discovery-tagsscm-localsscm-or-generated) in
  synapse-code-cache.md). `path`/`symbol` are only needed for a multi-grammar repo
  (a grammar whose sub-grammars share one upstream clone). No environment-variable path
  override.
- **`synapse-namespace-rules.conf`** (`SYNAPSE_NAMESPACE_RULES_CONF` overrides the path) — object
  keyed by bare extension, one rule per ecosystem's own "what does this file call itself" signal (a
  source file's own in-language namespace declaration, or a build manifest's declared package
  name). Feeds the declared namespace `synapse index refresh` groups files by, and
  `synapse build-namespaces`'s per-file `_namespaces.tsv`. Silently answers nothing for an
  extension with no rule yet, never guesses. A rule may carry an optional `"aliases"` array
  (`[{"prefix": "...", "terminator": "..."}]`, terminator optional, unbounded), each entry an
  independent extraction against the *same* nearest-ancestor file as the rule's own primary
  `prefix`/`terminator` — for an ecosystem where one file has more than one valid self-reference
  (a build system's internal name versus the name it publishes for other files to depend on),
  giving that file more than one row in `_namespaces.tsv`.
- **`synapse-dependency-rules.conf`** (`SYNAPSE_DEPENDENCY_RULES_CONF` overrides the path) — same
  shape and extension-keyed registry as `synapse-namespace-rules.conf`, kept as a separate file
  because it answers a different question about the same file (what it *depends on*, not what it
  *is*) and a rule per extension leaves no room for both facts in one object. Feeds `_deps.tsv`, the
  per-file dependency-edge artifact `Core.Links` consumes to narrow an ambiguous reference to
  the candidate the referencing file actually declares a dependency on. Ships with only whichever
  rule has already been dogfooded against a real ambiguous-reference finding; the `synapse-grammar`
  skill carries the qualification test and self-population procedure every other language's
  rule gets written from.
- **`synapse-kind-synonyms.conf`** (`SYNAPSE_KIND_SYNONYMS_CONF` overrides the path) — normalizes a
  `locals.scm` grammar's own capture-kind spellings onto `Tag.kind`'s shared vocabulary (`"class"`,
  `"method"`, `"call"`, `"function"`, ...), since `locals.scm` was written for nvim-treesitter's
  scope tracking, not for a shared tags vocabulary the way `tags.scm` converges on one across
  grammars (Tier 2 of grammar discovery).

  An *ordered array*, not an object — order **is** the mechanism, a JSON array guarantees it and an
  object's keys don't:

  ```json
  [
    {"match": "ctor", "scope": "source.langA", "kind": "constructor"},
    {"match": "ctor", "kind": "method"},
    {"match": "", "kind": "variable"}
  ]
  ```

  Tried top to bottom, **first match wins — by list position, not by which rule is more specific.**
  Above, a bare `ctor` scoped to `langA` gets `constructor` because that rule comes first; every
  other grammar's `ctor` falls through to the general `method` rule below it. Reversing the two
  would make the scoped rule dead code — nothing checks "is there a more specific rule later," so a
  general rule placed first always wins. `scope` is a tree-sitter scope (`source.langB`) or absent
  to match any grammar; `match` may be the empty string, a real, matchable value for a bare
  `@local.definition` capture with no kind suffix at all (some grammars' own `locals.scm` do this
  — the third rule above). An unmapped spelling is dropped, never defaulted to a guessed
  kind; a malformed entry (missing or wrong-typed `match`/`kind`) is silently skipped at load, and
  every rule around it still applies.

  Also read when Tier 2 generates from `node-types.json` (no `locals.scm`, or filling what it
  doesn't cover), where the same file can do two things instead of one — relabel a kind the
  suffix/prefix heuristic already guessed, or **force-classify a type the heuristic missed
  outright**, one it would otherwise never treat as declaration-shaped at all. `match` there is the
  grammar's raw node *type name* (e.g. `"TypeDecl"`, `"SubroutineBody"`), not a
  `@local.definition` suffix. Some grammars need exactly this: a node type naming a full
  function-with-implementation but carrying none of the recognized suffixes
  (`_declaration`/`_definition`/`decl`/`def`), so without a rule it never becomes a candidate to
  relabel — a matching rule is what lets it be classified at all. Same rule list, same precedence,
  two different `match` vocabularies depending on which source material is being classified;
  unmapped keeps the `node-types.json` classifier's own verdict (a guess, or nothing) instead of
  being dropped — that path has no "no tag" state the way a `locals.scm` capture does.

## Curated-default registries (JSON)

Unlike the self-populating registries above, this file is never empty in the ordinary case: it
ships with real content via `packages/synapse/*.conf.template`, read live as tier 3 of the resolution order
above the moment nothing overrides it at tier 1 or 2 — no seeding, no install-time copy. Once a
real file resolves at tier 1 or 2 instead, it is authoritative on its own — an extension it doesn't
mention is simply unmapped, never silently filled in from anything else. A compiled-in fallback
table exists only for the case where no conf resolves at all (no plugin installed and nothing at
tier 1/2 either — a from-source checkout with nothing configured, or a hermetic test environment).

- **`synapse-fence-languages.conf`** (`SYNAPSE_FENCE_LANGUAGES_CONF` overrides the path) — object
  keyed by file extension (with its leading dot, e.g. `".java"`), valued with the fence language a
  crux block's code fence opens with (`"java"`, `"ocaml"`, ...). Matched by suffix, same as the
  compiled-in fallback in `core.emit.languageFor` — add a line for any extension the shipped
  template doesn't cover.

## Plain per-line conf files

- **`synapse-ignore-files.conf`** — extra paths that `synapse index refresh` leaves out of the code
  index, on top of the built-in exclusions (compiled objects, archives, media, model weights,
  lockfiles, minified bundles, source maps): a machine-wide list of whatever *this machine's*
  projects carry that's noise everywhere (vendored dependencies, tracked-but-generated sources,
  fixture corpora, IDE metadata). An excluded path is in no cluster at all: the cluster map never
  points at it and `synapse index lookup` names no cluster for it. That is the right call for build
  output and vendored code, and the wrong one for a file that's just *uninteresting to read* (a
  generated config whose edits still change behavior belongs in the cluster of the code it
  configures). No environment-variable override. One extended regular expression per line (blank
  lines and `#`-comments ignored), matched against the repo-relative path, OR'd together —
  deliberately not gitignore syntax (no anchoring rules, no `**` globs, no negation).
  `$SYNAPSE_EXTRA_EXCLUDE_RE` layers one more pattern on top, OR'd with whatever the file holds,
  for a one-off invocation that doesn't want a persistent rule.
- **`synapse-prompt-stopwords.conf`** — no environment-variable override. One English function word
  per line (570 words, from [stopwords-json](https://github.com/6/stopwords-json), MIT), matched
  whole-word after case folding. `synapse index refresh` drops these from the words it takes from
  each cluster's symbol names before it judges whether a cluster has words of its own, and
  `synapse vault-search-text` drops them from its query terms.
- **`synapse-tag-vocabulary.conf`** — one allowed Vault-note tag per line. Newly authored v1 notes
  carry a `tags` list (which may be empty); `SchemaValidationStore` checks every present value
  against this file before persistence.
- **`synapse-module-boilerplate.conf`** (`SYNAPSE_MODULE_BOILERPLATE_CONF` overrides the path) —
  hand-curated, not self-populating: one literal path-segment chain per line (e.g. `src/main/java`),
  stripped wholesale when `synapse context` aggregates a file list into module buckets. Anything *not* listed keeps one path segment past `src/` instead of
  collapsing it, since for most non-Java layouts that next segment is the real subsystem, not
  boilerplate.
- **`synapse-comment-style-rules.conf`** — not itemized like the files above: read whole, as one
  free-form rubric a docstring's actual text is judged against by inference, not parsed line by
  line. Ships empty, the same "ship empty, earn every rule" shape as the curated-default registries
  below, just for stylistic taste instead of ecosystem convention — see
  [synapse-docstring-staleness.md](synapse-docstring-staleness.md). Self-populated the same way
  `synapse-tag-vocabulary.conf` is: appended to whenever a human flags a style problem the
  inference check missed.

## Machine-local project registry

- **`synapse-projects.conf`** — `project-name=prefix` pairs (e.g. `my-app=myapp`) resolving a
  repo to its task-note ID prefix for the `synapse-note` skill's task mode and the other authoring skills. Deliberately outside the
  portable `packages/synapse/` package and never copied between machines, so contexts that shouldn't mix
  (personal vs. work projects) never land in the same file. Self-managed by the `synapse-note` skill, which
  adds a newly resolved pair with `synapse projects add` the first time it has to ask (`synapse projects list`
  prints the pairs), and safe to hand-edit any time. The
  authoring workflow reads it to resolve IDs and folders; `SchemaValidationStore` reads the values
  on schema-declaring writes to validate `project` frontmatter.

## Every environment variable, by what it touches

Conf-file path overrides (`SYNAPSE_*_CONF`, `SYNAPSE_VAULT_DIR`, `SYNAPSE_VAULT_INTEGRATIONS`) are
listed with their files above, not repeated here.

| Variable | Read by | What it does |
|---|---|---|
| `SYNAPSE_NAMESPACE`, `SYNAPSE_REPO_ROOT`, `SYNAPSE_BRANCH`, `SYNAPSE_REMOTE` | `Commands.Context`, `Hooks.Common` | Identity overrides, normally exported together so a compiled command never re-resolves identity independently of what already resolved it. All four are read as a set — if any one is unset, identity is re-resolved from the checkout instead of mixing an exported value with a freshly-derived one. Not meant to be hand-set; setting one without the others risks exactly the disagreement this exists to prevent. |
| `SYNAPSE_WORK_DIR` | `Commands.Context`, `Hooks.Common` | Overrides `~/.cache/synapse/work/{namespace}`, the derived cache location for `_code_index.json`, `_tags_cache.bin` and `_refs.tsv`. Lets `index refresh`/`enumerate`/`build-refs`/`callers` run with no vault at all. |
| `SYNAPSE_DISABLE_PROMPT_INJECTION` | `Hooks.Prompt_Context` | Any value turns off the `UserPromptSubmit` hook for a session: it no longer starts a code-index refresh when the branch or `HEAD` moved, and gives nothing from the brain with a prompt. |
| `SYNAPSE_EXTRA_EXCLUDE_RE` | `Commands.Enumerate` | One extra ERE, OR'd with `synapse-ignore-files.conf`'s patterns; see the plain-conf-files section above. |
| `SYNAPSE_MAX_FILE_BYTES` | `Commands.Enumerate` | Per-file size cap during enumeration, default 1,048,576 (1 MiB). A file over this is skipped and the skip is reported, never silent — a silent skip would make `enumerated` disagree with the repo. |
| `SYNAPSE_MAX_LISTING_BYTES` | `Commands.Graph_Support` (`Enumerate`, `Tags_Cache`) | Overrides the read cap on every listing that scales with the repo's file count — `all.txt` (default 256 MiB), tags-cache's `--paths` (default 64 MiB) — with one number. One knob, not one per file, since a repo large enough to outgrow one of these defaults usually outgrows more than one. Deliberately environment-only: raising it is a per-invocation act, not a `synapse.conf` value every future clone would inherit. |
| `SYNAPSE_VAULT_PUSH_EVERY` | `Adapters.Git_Store`, `Adapters.Conf_Files` | See the `synapse.conf` table above. |
| `SYNAPSE_CONTENT_ROOT` | npm shims, config resolution, `Schema_Validation_Store` | Root of the installed `@imunitic/synapse` content package. Schema identifiers resolve directly beneath its `schema/` directory. The npm shims set it automatically when the caller has not supplied an override. |
| `SYNAPSE_DOCSTRING_STALENESS_DETECTION` | `Adapters.Docstring_Cache`, read from `Hooks.Staleness` | See the `synapse.conf` table above. |
| `SYNAPSE_BIN`, `SYNAPSE_HOOK_BIN` | dev/CI tooling only (`tests/acceptance/src/acceptance-cli_reference_tests.adb`, `docs/synapse/generate-cli-reference.sh`) | Point the doc generator and its check at a specific binary instead of `bin/synapse` and `bin/synapse-hook`. Not read by the running binaries themselves, and not part of the plugin install path at all -- that resolves the platform-specific `@imunitic/synapse-{platform}-{arch}` optionalDependency package via `resolve-binaries.cjs`, with no fetch and no `~/.cache/synapse/bin/`. |
