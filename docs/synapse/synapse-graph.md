# Synapse code index

An agent that starts work in a repository does not know its layout. It greps a term, opens a file, follows an import and backs out again, and what it learns is gone at the end of the session. The code index gives it the layout up front: a short list of the areas of the repository, which files belong to each, and the words and symbols that tell them apart.

The index is data, not notes. It is one JSON file per checkout in the work directory, and it is not in the vault. Nothing in it is meant for a person to read. A person asks a question in a session, and the agent answers from the index and the code.

Everything in the index is computed from the code. No model is called to build it or keep it current, so it costs no tokens and needs no harness. Harnesses already have LSP and fast grep for finding a symbol; the index adds what they do not have, the map of the repository. When someone asks what an area does, the agent of the session reads its files and explains it then, with the question in front of it.

![How index refresh builds the index and how a session uses it](diagrams/synapse-pipeline.png)

Per-subcommand usage and exit codes are in [cli.md](cli.md).

## What an index holds

An index belongs to one namespace, `<repo>@<branch>`. The repo half comes from the remote's base name, so a linked worktree and its main checkout agree; the branch half is the current branch. A detached `HEAD` has no branch, so it has no namespace and no index. `synapse work-dir` prints the namespace's folder in the work directory (`SYNAPSE_WORK_DIR`, by default `~/.cache/synapse/work`), and the index is `_code_index.json` in that folder, next to the tags cache.

The file records the repository, branch, remote and the `HEAD` commit it was built at, and a list of clusters. A cluster has:

- a key: the folder it was cut from, with `#<stem>` or `#<subfolder path>` added when a folder gave more than one cluster;
- its folder: the deepest folder that holds all its files;
- its namespace, when all its files declare the same one;
- a name: the last segment of its key;
- its files;
- its words: the at most five words its code uses most that few other clusters use;
- its entry symbols: at most five of its symbols that other clusters reference most;
- its related clusters: the three it references most;
- its reading set: the three files, tests left out, most worth reading first.

Clusters are written in key order and every list but the words is sorted, so the same index always gives the same bytes. The file is written atomically.

## `index refresh`

`synapse index refresh` brings the index of the current checkout up to date. It is idempotent: a refresh with nothing changed writes the same bytes. A refresh takes a lock in the work directory, `_code_index.lock`; a second refresh that finds the lock taken returns at once and does nothing.

A refresh enumerates the tracked files, updates the tags cache for the files that changed, rebuilds `_refs.tsv`, cuts the files into clusters by the rules below, records each cluster's facts, and writes the index. It ends with `index refresh: <n> clusters`. For Synapse's 1800 files it takes about three seconds.

## How files become clusters

Clusters come from the code. The same tree always gives the same clusters. These rules decide them:

1. **Files.** The tracked source files, as `synapse enumerate` gives them. Vendored code, binaries, generated files and anything in `synapse-ignore-files.conf` are left out. Test files are set aside until rule 6.
2. **Grouping key: the folder.** A file is grouped by its folder. The namespace its code declares (from `synapse-namespace-rules.conf`) is only a label: where a cluster's namespace differs from its folder, the map shows both. It is not a key, because in some languages a namespace is one unit and not a folder; every Ada package declares its own.
3. **Size budget.** The folder tree is cut at 8 to 40 files a cluster. A folder that holds only one folder is skipped, so a cluster is keyed by the deepest folder of such a chain. A subtree within 40 files is one cluster; a larger one splits into its subfolders. A group under 8 files does not stand alone: it is passed up, and at each folder the files directly in it and the small groups passed up from below are packed, in key order, into clusters within 40 files. A packed cluster is keyed by that folder when it holds its own files, by its one member's key when it holds a single small group, and else by that folder, or `<folder>#<first member's path below the folder>` once the folder's key is taken (`costs_def#reservation/ui_service`), so two packs never share a key.
4. **Flat folders.** More than 40 files directly in one folder are split by file stem, the base name up to its first `.` (`activity.ts` and `activity.test.ts` share `activity`). A stem first joins the shortest stem it starts with at a `-` or `_` (`activity-search` joins `activity`). Stems are then joined along the strongest reference edges between them while each part stays within 40 files, and the parts still under 8 are packed. A part's key is `<folder>#<smallest stem>`.
5. **Gate.** A cluster that owns no vocabulary of its own (all its top terms are common across the repository) joins the cluster it references most, but only one under the same top-level folder, and only while the two stay within 40 files. Otherwise it stays as it is, and so does one whose files cannot be parsed.
6. **Tests.** Each test joins the cluster of the file it tests. First by its mirror: where the test's folder and a source folder are the same once the boilerplate chains are set aside (see below), a source file there with the test's stem is the one, so `mod/src/test/java/a/UtilsTest.java` goes with `mod/src/main/java/a/Utils.java` even when other folders have a `Utils` too. Else by stem: the file whose stem is the test's stem without its test marker, looked for in the whole tree, since test trees often mirror the source tree elsewhere (`tests/unit/src/core/a-tests.adb` goes with `synapse/src/core/a.adb`). When several files have that stem, the one whose folder shares most with the test's wins, and when none shares a segment the stem counts only if it is unique. Otherwise the test goes to the cluster it references most, else to the nearest cluster by key. Tests that match nothing are cut and packed by their folders like sources. Tests never tip a cluster, so a cluster with its tests can be over 40 files.
7. **Every file in exactly one cluster.** A refresh checks this. A file left out or in two clusters is an error that names the files, never a silent drop. So `index lookup` always gives one cluster.
8. **What each cluster records.** Its words, from the vocabulary of its source files (tests left out): each word scores its count in the cluster times `log (clusters / clusters using it)`, and a word more than a quarter of the clusters use is left out as the language's or the project's. Its entry symbols, related clusters and reading set, from the reference edges between the final clusters and the summary ranking of their files.

### What the per-machine files do

Three files of `~/.config/synapse/` (or `$XDG_CONFIG_HOME/synapse/`) shape the clusters, and each falls back to the one Synapse ships:

- `synapse-ignore-files.conf` keeps paths out of the index altogether: the place for vendored trees, such as a `deps/` folder, that would otherwise form clusters of their own.
- `synapse-prompt-stopwords.conf` keeps words out of every cluster's vocabulary. Project jargon added there stops crowding the distinctive words.
- `synapse-module-boilerplate.conf` names the path chains that carry no meaning, `src/main/java`, `src/test/java` and `src/main/resources` by default (`SYNAPSE_MODULE_BOILERPLATE_CONF` names another file). Tests are mirrored across them, a cluster keyed at the end of one is named by the segment before it (`mod/src/main/java` is `mod`, not `java`), and the map shows each chain as `...`, so `src/main/java/a` and `src/test/java/a` share the folder `.../a`. Add the chains of your own layouts, such as `src/commonMain/kotlin`. The index records the chains it was built with, so the map renders the same without reading the file again.

Cluster boundaries will not always match how a person would cut the code. That is acceptable: the map tells an agent where to look, and a boundary in the wrong place costs one more grep.

## First index and branches

A checkout with no index gets one on its first refresh.

The first refresh on a new branch seeds from a sibling first. Among the other namespaces of the same repository whose index has the same remote, it takes the one whose recorded commit is nearest (the fewest commits from the merge base to `HEAD`), copies its tags cache in, and says `index refresh: seeded from <namespace>`. The refresh then tags only the files that differ.

`synapse graph-clean` removes the namespace folder of a branch whose upstream is gone (`[origin/x: gone]` after `git fetch --prune`). It reads the branch from each folder's `_code_index.json`, never from the folder name, since that name has `/` turned into `-`. A folder it cannot judge, such as one with no index, is reported and kept. It is a command you run; no hook runs it.

## How agents use it

The **SessionStart hook** refreshes the index and injects the cluster map. When an index exists, it runs `synapse index refresh` and waits for it. When none exists yet, it starts the first refresh detached, so a large repository's first tagging does not hold up the session, and says that the index is being built. `synapse context` prints the same text.

The map is one line per cluster, never a file list:

```
- vault -- synapse_cli/src/commands/vault/ | words: positional, violation, deadends | entry: Request | uses: notes (synapse-core-edit), orient
```

A cluster shows the deepest folder all its files share, with each boilerplate chain as `...`; one whose files share no folder shows up to three of its folders. The map the hook injects is capped at 60 clusters: with more, it shows the 60 largest, in key order, and says how many more there are. For Synapse it is 45 lines and about 8 KB.

The **prompt-context hook** says nothing. On each prompt it compares the index's recorded branch and commit with the checkout, reading `.git` directly with no process. When they differ, or there is no index, it starts a refresh detached. The fresh map is injected at the next session start, not in the middle of a session. `SYNAPSE_DISABLE_PROMPT_INJECTION` turns this off.

Inside a cluster, the agent greps or uses LSP on the files the map names. When the map is not enough:

- `synapse index lookup <path>` prints the key and name of the cluster that holds a file.
- `synapse index show <cluster>` prints what a cluster holds: its words, entry symbols, the clusters it uses, the files to read first, and all its files. `<cluster>` is its key, a file in it, or its name or folder when only one cluster has it.
- `synapse index map` prints the whole map.
- `synapse callers <name>` gives a symbol's call sites from the code cache, across the repository.

`lookup`, `show` and `map` take `--namespace <repo>@<branch>` to read another checkout's index.

## Grammars

`index refresh` uses the grammars in `synapse-grammars.conf` as they are. A file in a language with no grammar is grouped by its folder and has no vocabulary, so the gate cannot judge it and it stays where the folder puts it.

Finding a grammar for a new language is research: web lookups and checks against real files. It does not belong in an automatic refresh. The procedure is the `synapse-grammar` skill, run only when someone asks to add a language. It also covers writing a namespace rule and a dependency rule for the language. [synapse-code-cache.md](synapse-code-cache.md) describes the grammar tiers themselves.

## The code cache

The tags cache and the reference index under the code index are a separate layer that needs no vault: `_tags_cache.bin`, `_refs.tsv` and `synapse callers`. See [synapse-code-cache.md](synapse-code-cache.md) for how they are built and read.
