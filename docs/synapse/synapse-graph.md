# Synapse code index

An agent that starts work in a repository does not know its layout. It greps a term, opens a file, follows an import and backs out again, and what it learns is gone at the end of the session. The code index gives it the layout up front: a short list of the areas of the repository, which files belong to each, and the words and symbols that tell them apart.

The index is data, not notes. It is one JSON file per checkout in the work directory, and it is not in the vault. Nothing in it is meant for a person to read. A person asks a question in a session, and the agent answers from the index and the code.

Everything in the index is computed from the code. No model is called to build it or keep it current, so it costs no tokens and needs no harness. Harnesses already have LSP and fast grep for finding a symbol; the index adds what they do not have, the map of the repository. When someone asks what an area does, the agent of the session reads its files and explains it then, with the question in front of it.

![How index refresh builds the index and how a session uses it](diagrams/synapse-pipeline.png)

Per-subcommand usage and exit codes are in [cli.md](cli.md).

## What an index holds

An index belongs to one namespace, `<repo>@<branch>`. The repo half comes from the remote's base name, so a linked worktree and its main checkout agree; the branch half is the current branch. A detached `HEAD` has no branch, so it has no namespace and no index. `synapse work-dir` prints the namespace's folder in the work directory (`SYNAPSE_WORK_DIR`, by default `~/.cache/synapse/work`), and the index is `_code_index.json` in that folder, next to the tags cache.

The file records the repository, branch, remote and the `HEAD` commit it was built at, a list of areas and a list of clusters. Its format is version 2; an index of another version reads as unreadable, and the next refresh rebuilds it. A cluster has:

- a key: the folder it was cut from, with `#<stem>` or `#<subfolder path>` added when a folder gave more than one cluster;
- its folder: the deepest folder that holds all its files;
- its namespace, when all its files declare the same one;
- a name: the last segment of its key;
- its files;
- its words: at most five, the ones it uses most that few other clusters use. They come from the names its code defines, the names it uses that are defined anywhere in the repository, and its file names;
- its entry symbols: at most five of its symbols that other clusters reference most;
- its related clusters: the three it references most;
- its reading set: at most three code files most worth reading first, tests left out, the file named after the cluster first;
- its area: the key of the deepest area that holds it.

An area is a group of clusters, cut from the folder tree above them (see "How clusters become areas"). An area has:

- a key: its folder, or the cluster's key when each cluster is its own area;
- its folder;
- a name: the last segment of its folder, with boilerplate chains set aside as for clusters, or the cluster's name when the area is one cluster; `(other)` or `(own)` is added for the two kinds of sub-area described below;
- its parent: the key of the area it is a sub-area of, none at the top level;
- its sub-areas, by key, none when its clusters are its children;
- its clusters, by key: every cluster under it, at any depth;
- its file count;
- its words: at most five, the ones it uses most that few of its sibling areas use, from the same names as a cluster's;
- its entry symbols: at most five of its symbols that other areas reference most;
- its related areas: the three it references most.

Areas and clusters are written in key order. Every list is sorted but the words and the reading set, which are written best first, with equals in alphabetical order. So the same index always gives the same bytes. The file is written atomically.

## `index refresh`

`synapse index refresh` brings the index of the current checkout up to date. It is idempotent: a refresh with nothing changed writes the same bytes. A refresh takes a lock in the work directory, `_code_index.lock`; a second refresh that finds the lock taken returns at once and does nothing.

A refresh enumerates the files of the checkout, new ones that are not committed included, updates the tags cache for the files that changed, rebuilds `_refs.tsv`, cuts the files into clusters by the rules below, records each cluster's facts, groups the clusters into areas and records theirs, and writes the index. It ends with `index refresh: <n> clusters`. For Synapse's 1800 files it takes about three seconds.

## How files become clusters

Clusters come from the code. The same tree always gives the same clusters. These rules decide them:

1. **Files.** The source files, as `synapse enumerate` gives them: those git tracks and new ones it does not know yet, without what `.gitignore` names. Vendored code, binaries, generated files and anything in `synapse-ignore-files.conf` are left out. Test files are set aside until rule 6.
2. **Grouping key: the folder.** A file is grouped by its folder. The namespace its code declares (from `synapse-namespace-rules.conf`) is only a label: where a cluster's namespace differs from its folder, the map shows both. It is not a key, because in some languages a namespace is one unit and not a folder; every Ada package declares its own.
3. **Size budget.** The folder tree is cut at 8 to 40 files a cluster. A folder that holds only one folder is skipped, so a cluster is keyed by the deepest folder of such a chain. A subtree within 40 files is one cluster; a larger one splits into its subfolders. A group under 8 files does not stand alone: it is passed up, and at each folder the files directly in it and the small groups passed up from below are packed, in key order, into clusters within 40 files. A packed cluster is keyed by that folder when it holds its own files, by its one member's key when it holds a single small group, and else by that folder, or `<folder>#<first member's path below the folder>` once the folder's key is taken (`p#a/ui`), so two packs never share a key.
4. **Flat folders.** More than 40 files directly in one folder are split by file stem, the base name up to its first `.` (`activity.ts` and `activity.test.ts` share `activity`). A stem first joins the shortest stem it starts with at a `-` or `_` (`activity-search` joins `activity`). Stems are then joined along the strongest reference edges between them while each part stays within 40 files, and the parts still under 8 are packed. A part's key is `<folder>#<smallest stem>`.
5. **Gate.** A cluster that owns no vocabulary of its own (all its top terms are common across the repository) joins the cluster it references most, but only one under the same top-level folder, and only while the two stay within 40 files. Otherwise it stays as it is, and so does one whose files cannot be parsed. The gate judges by the words of every name in the code, library calls included, and not by the narrower words of rule 8.
6. **Tests.** Each test joins the cluster of the file it tests. First by its mirror: where the test's folder and a source folder are the same once the boilerplate chains are set aside (see below), a source file there with the test's stem is the one, so `mod/src/test/java/a/UtilsTest.java` goes with `mod/src/main/java/a/Utils.java` even when other folders have a `Utils` too. Else by stem: the file whose stem is the test's stem without its test marker, looked for in the whole tree, since test trees often mirror the source tree elsewhere (`tests/unit/src/core/a-tests.adb` goes with `synapse/src/core/a.adb`). When several files have that stem, the one whose folder shares most with the test's wins, and when none shares a segment the stem counts only if it is unique. Otherwise the test goes to the cluster it references most, else to the nearest cluster by key. Tests that match nothing are cut and packed by their folders like sources. Tests never tip a cluster, so a cluster with its tests can be over 40 files.
7. **Every file in exactly one cluster.** A refresh checks this. A file left out or in two clusters is an error that names the files, never a silent drop. So `index lookup` always gives one cluster.
8. **What each cluster records.** Its words, its entry symbols, its related clusters and its reading set.
   - **Words** come from its source files, tests left out. Every name a file defines counts. A name it references counts only when the repository defines that name, so a library call counts for nothing. The words of a file's name count once for each distinct name the file defines, at most 20 times. Words of three letters count here; the gate needs four. Each word scores its count in the cluster times `log (clusters / clusters using it)`, and a word more than a quarter of the clusters use is left out as the language's or the project's.
   - **Entry symbols** and **related clusters** come from the reference edges between the final clusters.
   - **The reading set** orders the code files in three steps. First by name: a file whose stem is the last segment of the cluster's folder or of its `#` part, then one whose stem starts with such a name and a `-` or `_`. Then by outside use: how often other clusters reference the entry symbols the file defines. Then by definitions per kilobyte. When that gives fewer than three files, the code files that use the cluster's declarative files follow, the one that uses most first.

### What the per-machine files do

Three files of `~/.config/synapse/` (or `$XDG_CONFIG_HOME/synapse/`) shape the clusters, and each falls back to the one Synapse ships:

- `synapse-ignore-files.conf` keeps paths out of the index altogether: the place for vendored trees, such as a `deps/` folder, that would otherwise form clusters of their own.
- `synapse-prompt-stopwords.conf` keeps words out of every cluster's vocabulary. Project jargon added there stops crowding the distinctive words.
- `synapse-module-boilerplate.conf` names the path chains that carry no meaning, `src/main/java`, `src/test/java` and `src/main/resources` by default (`SYNAPSE_MODULE_BOILERPLATE_CONF` names another file). Tests are mirrored across them, a cluster keyed at the end of one is named by the segment before it (`mod/src/main/java` is `mod`, not `java`), and the map shows each chain as `...`, so `src/main/java/a` and `src/test/java/a` share the folder `.../a`. Add the chains of your own layouts, such as `src/commonMain/kotlin`. The index records the chains it was built with, so the map renders the same without reading the file again.

Cluster boundaries will not always match how a person would cut the code. That is acceptable: the map tells an agent where to look, and a boundary in the wrong place costs one more grep.

## How clusters become areas

A large repository has thousands of clusters, too many for an overview. Areas give the overview: at most 30 at the top level, cut from the folder tree above the clusters, and an area too large to read is cut again below itself. Clusters do not change; each one only records its deepest area. These rules decide the areas:

1. **A cluster sits at the folder of its key.** That is its own source folder; a split part `<folder>#...` sits at its folder, and the root is the empty folder. The folder all of a cluster's files share is not used: once tests from another tree (`tests/unit/src/...`) are attached, it is the root for most clusters, which could then never be split apart.
2. **At most 30 clusters: one area per cluster.** Each cluster is its own area, keyed by the cluster's key, so two split parts of one folder still give two areas.
3. **Otherwise, start with one area at the root and split.** A folder that holds no clusters directly and only one subfolder stands for that subfolder, so an area is keyed by the deepest folder of such a chain.
4. **The largest area splits first.** While there are fewer than 30 areas, the area with the most clusters among those that have a subfolder holding clusters splits; a tie goes to the smaller key. An area whose clusters all sit at its own folder cannot split and is passed over.
5. **A split gives the subfolders.** The area is replaced by its subfolders that hold clusters, each keyed as in rule 3. When clusters sit directly at its own folder, the area stays as well, holding only those.
6. **The limit stops the cut.** A split that would take the count past 30 is not made, and the cut ends there. It also ends when no area has a subfolder left to split into.
7. **Every cluster is in exactly one top-level area.** The result does not depend on the order the clusters come in.
8. **A large area is cut again.** An area with more than 30 clusters whose clusters do not all sit at its own folder is cut by rules 3 to 6 again, starting from its own folder. Its sub-areas record it as their parent, and a sub-area with more than 30 clusters is cut again in turn.
9. **Too many subfolders leave an "other" area.** When an area has more subfolders than fit, its 29 largest subfolders (most clusters first, ties to the smaller folder) become its sub-areas and the rest, with any clusters at its own folder, one more keyed `<its key>#(other)`. In a large repository, one top-level folder can hold dozens of modules. A sub-area that would take the key of an area already there, such as the clusters sitting directly at its parent's folder, is keyed `<parent key>#(own)`.
10. **An area that cannot split stays whole.** An area whose clusters all sit at its own folder (one flat folder split into many parts) has no sub-areas, however many clusters it holds.

Every area at every level has words, entry symbols and related areas. Its words are summed from its clusters' word counts, which the refresh reads once, and scored among its siblings, the areas with the same parent: they say what sets an area apart from its neighbours. Its entry symbols and related areas come from the reference edges between the areas of its level, a file below its deepest area counting for that area; one pass over `_refs.tsv` gives every level. No model is called, and the areas add seconds to a refresh, not minutes, even on a repository of over a hundred thousand files.

## First index and branches

A checkout with no index gets one on its first refresh.

The first refresh on a new branch seeds from a sibling first. Among the other namespaces of the same repository whose index has the same remote, it takes the one whose recorded commit is nearest (the fewest commits from the merge base to `HEAD`), copies its tags cache in, and says `index refresh: seeded from <namespace>`. The refresh then tags only the files that differ.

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

`lookup`, `show`, `map`, `find` and `callers` take `--namespace <repo>@<branch>` to read another checkout's index. `synapse index list` shows which indexes exist, where their checkouts are and whether they are current; [synapse-code-cache.md](synapse-code-cache.md) describes it.

## Grammars

`index refresh` uses the grammars in `synapse-grammars.conf` as they are. A file in a language with no grammar is grouped by its folder and has no vocabulary, so the gate cannot judge it and it stays where the folder puts it.

Finding a grammar for a new language is research: web lookups and checks against real files. It does not belong in an automatic refresh. The procedure is the `synapse-grammar` skill, run only when someone asks to add a language. It also covers writing a namespace rule and a dependency rule for the language. [synapse-code-cache.md](synapse-code-cache.md) describes the grammar tiers themselves.

## The code cache

The tags cache and the reference index under the code index are a separate layer that needs no vault: `_tags_cache.bin`, `_refs.tsv` and `synapse callers`. See [synapse-code-cache.md](synapse-code-cache.md) for how they are built and read.
