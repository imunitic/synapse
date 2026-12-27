# Synapse code index

The commands and settings of [the code index](../user/the-code-index.md). How files are grouped into clusters and areas is described in [how the code index is built](../developer/code-index.md).

The index belongs to one namespace, `<repo>@<branch>`, so a detached `HEAD` has none. It is one JSON file, `_code_index.json`, in the namespace's folder of the work directory, which `synapse work-dir` prints. Per-subcommand usage and exit codes are in [cli.md](cli.md).

## `index refresh`

`synapse index refresh` brings the index of the current checkout up to date. It is idempotent: a refresh with nothing changed writes the same bytes. It ends with `index refresh: <n> clusters`, and returns at once when another refresh is running. The first refresh on a new branch starts from the nearest index of the same repository and says `index refresh: seeded from <namespace>`, so that it tags only the files that differ.

`synapse graph-clean` removes the namespace folder of a branch whose upstream is gone (`[origin/x: gone]` after `git fetch --prune`). It reads the branch from each folder's `_code_index.json`, never from the folder name, since that name has `/` turned into `-`. A folder it cannot judge, such as one with no index, is reported and kept. It is a command you run; no hook runs it.

## How agents use it

The **SessionStart hook** refreshes the index and injects the area map. When an index exists, it runs `synapse index refresh` and waits for it. When none exists yet, it starts the first refresh detached, so a large repository's first tagging does not hold up the session, and says that the index is being built. `synapse context` prints the same text.

The area map is a heading, one line per top-level area in key order and a closing line that names the commands below. It is never a file list. An example, with made-up numbers:

```
Code index for synapse@main (12 areas, 45 clusters):
- vault -- synapse_cli/src/commands/vault/ | 3 clusters, 41 files | words: positional, violation, deadends | entry: Request | uses: core, orient
```

An area shows its folder, with each boilerplate chain as `...` and the root as `./`, then how many clusters and files it holds, then its words, entry symbols and the areas it uses, each only when it has any. An area with sub-areas adds `| <n> sub-areas`. There are at most 30 top-level areas, so the map needs no cap: it stays within 30 lines plus the heading and the closing line, however large the repository.

The cluster map, from `synapse index map --clusters`, has the same shape with one line per cluster:

```
- vault -- synapse_cli/src/commands/vault/ | words: positional, violation, deadends | entry: Request | uses: notes (synapse-core-edit), orient
```

A cluster shows the deepest folder all its files share; one whose files share no folder shows up to three of its folders.

The **prompt-context hook** says nothing about the code index. On each prompt it compares the index's recorded branch and commit with the checkout, reading `.git` directly with no process. When they differ, or there is no index, it starts a refresh detached. The fresh map is injected at the next session start, not in the middle of a session. `SYNAPSE_DISABLE_PROMPT_INJECTION` turns this off.

From the area map, the agent goes down to the clusters and files it needs, then greps or uses LSP on them:

- `synapse index show <area>` prints the area's line, then one line per sub-area, or one cluster-map line per cluster when it has no sub-areas. `<area>` is its key, or its name or folder when only one area has it.
- `synapse index show <cluster>` prints what a cluster holds: its words, entry symbols, the clusters it uses, the files to read first, and all its files. `<cluster>` is its key, a file in it, or its name or folder when only one cluster has it.
- A name can be both an area and a cluster. Then `show` takes the area, the way down; `show --cluster <name>` takes the cluster.
- `synapse index lookup <path>` prints tab-separated columns: the key and name of the cluster that holds a file, then the key and name of each area holding it, from the top level down.
- `synapse index map` prints the area map; `synapse index map --clusters` prints the cluster map, every cluster with no cap.
- `synapse index find <text>` prints the files whose path contains the text, and the areas and clusters whose name, folder or words do, ignoring ASCII case, the best match first. Each line is `file`, `area` or `cluster`, a tab, and the path or the key. `--limit <n>` sets the most it prints of each, 50 unless given. `--json` gives each file with its cluster and area, the areas and clusters with their facts, and whether the limit left any out.
- `--json` on `map` and `show` prints the same as compact JSON. The area map lists each area's key, name, folder, cluster count, file count, words, entry symbols and the area keys it uses; the cluster map does the same per cluster, with its area. `show --json` gives one area with its cluster objects, or one cluster with its files and reading set.
- `synapse callers <name>` gives a symbol's call sites from the code cache, across the repository; `--defs` gives its definitions instead, `--all` both and every other reference. Lines count from 1, as in an editor. `--json` gives the same sites as compact JSON, each with its role, kind, path, line, source text, cluster and area, whether the limit left any out, and whether the index knows any symbol at all, which it does not without a grammar; `--limit <n>`, only with `--json`, sets it, 200 unless given. The cluster and area are empty when there is no index or it does not hold the file.

`lookup`, `show`, `map`, `find` and `callers` take `--namespace <repo>@<branch>` to read another checkout's index. [Other checkouts](#other-checkouts) shows which indexes exist.

## Callers

`synapse callers <name>` prints every call site of an exact name in the repository as `path:line <TAB> calling expression`. Names match exactly, not by prefix. It reads the [code cache](../developer/code-index.md#the-code-cache) only, so it needs no index and no vault. Without an index, fill the cache first with `synapse tags-cache` and `synapse build-refs`; see the [CLI reference](cli.md).

## Other checkouts

`synapse index list` shows every index on this machine, one line per namespace in name order:

```
- widget@main -- /Users/me/widget | built 2026-12-15 09:12 at 4d726c45 | 412 clusters, 27 areas | current
```

It reads the stamps and a few files under each checkout's `.git`, and never an index. Only for a
checkout that is still at the stamp's head does it run `git status`, to find changes without a commit,
so it stays fast with many indexes. The state is one of three:

- `current`: the checkout at `root` is on the stamp's branch at the stamp's head, and no file changed
  since the index was written;
- `behind`: it is on that branch, at another commit, or at the same one with a file that `git status`
  names and that changed after the index was written, or was deleted and is still in the index. Files
  the index leaves out, such as images and lockfiles, do not count. When `git status` fails, only the
  commit decides;
- `gone`: there is no checkout at `root`, it has a detached head, or it is on another branch.

A namespace whose stamp cannot be read shows as `unknown`, with a hint to refresh in its checkout; one with
no index is not listed. `--json` prints the same fields as one array.

`index refresh` takes one of two options to refresh another checkout than the current directory's:

- `--repo <dir>` builds or updates the index of the checkout at `<dir>`;
- `--namespace <repo>@<branch>` refreshes the checkout the namespace's stamp names, when `index list`
  would call it `current` or `behind`. Otherwise it fails and points at `--repo`.

## Settings

The [work directory](synapse-config.md#synapseconf--the-one-hand-edited-file) is `SYNAPSE_WORK_DIR`, by default `~/.cache/synapse/work`.

Three files of `~/.config/synapse/` (or `$XDG_CONFIG_HOME/synapse/`) shape the clusters, and each falls back to the one Synapse ships:

- `synapse-ignore-files.conf` keeps paths out of the index altogether: the place for vendored trees, such as a `deps/` folder, that would otherwise form clusters of their own.
- `synapse-prompt-stopwords.conf` keeps words out of every cluster's vocabulary. Project jargon added there stops crowding the distinctive words.
- `synapse-module-boilerplate.conf` (`SYNAPSE_MODULE_BOILERPLATE_CONF` names another file) names the path chains that carry no meaning, such as the fixed folders a build tool puts between a module and its packages. Tests are mirrored across them, a cluster keyed at the end of one is named by the segment before it, and the map shows each chain as `...`, so the source and test folders of one package read alike. Add the chains of your own layouts. The index records the chains it was built with, so the map renders the same without reading the file again.

Cluster boundaries will not always match how a person would cut the code. That is acceptable: the map tells an agent where to look, and a boundary in the wrong place costs one more grep.

## Grammars

`index refresh` uses the grammars in `synapse-grammars.conf` as they are. A file in a language with no grammar is grouped by its folder and has no vocabulary, so it stays where the folder puts it.

Finding a grammar for a new language is research: web lookups and checks against real files. It does not belong in an automatic refresh. The procedure is the `synapse-grammar` skill, run only when someone asks to add a language. It also covers writing a namespace rule and a dependency rule for the language. The folders for grammars and hand-written queries are [settings](synapse-config.md), and [grammar discovery](../developer/code-index.md#grammar-discovery-tagsscm-localsscm-or-generated) describes how a grammar's query is found.
