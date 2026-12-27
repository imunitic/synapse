# How the code index is built

What [the code index](../user/the-code-index.md) records and how a refresh computes it. The commands and settings are in [Synapse code index](../cli/synapse-graph.md). The tags cache and reference index underneath are the [code cache](#the-code-cache), and [docstring staleness detection](synapse-docstring-staleness.md) keeps its own index in the same work directory.

![How index refresh builds the index and how a session uses it](../diagrams/synapse-pipeline.png)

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

## The steps of a refresh

A refresh takes a lock in the work directory, `_code_index.lock`; a second refresh that finds the lock taken returns at once and does nothing. It enumerates the files of the checkout, new ones that are not committed included, updates the tags cache for the files that changed, rebuilds `_refs.tsv`, cuts the files into clusters by the rules below, records each cluster's facts, groups the clusters into areas and records theirs, and writes the index.

## How files become clusters

Clusters come from the code. The same tree always gives the same clusters. These rules decide them:

1. **Files.** The source files, as `synapse enumerate` gives them: those git tracks and new ones it does not know yet, without what `.gitignore` names. Vendored code, binaries, generated files and anything in `synapse-ignore-files.conf` are left out. Test files are set aside until rule 6.
2. **Grouping key: the folder.** A file is grouped by its folder. The namespace its code declares (from `synapse-namespace-rules.conf`) is only a label: where a cluster's namespace differs from its folder, the map shows both. It is not a key, because a namespace can be a single unit, not a folder.
3. **Size budget.** The folder tree is cut at 8 to 40 files a cluster. A folder that holds only one folder is skipped, so a cluster is keyed by the deepest folder of such a chain. A subtree within 40 files is one cluster; a larger one splits into its subfolders. A group under 8 files does not stand alone: it is passed up, and at each folder the files directly in it and the small groups passed up from below are packed, in key order, into clusters within 40 files. A packed cluster is keyed by that folder when it holds its own files, by its one member's key when it holds a single small group, and else by that folder, or `<folder>#<first member's path below the folder>` once the folder's key is taken (`p#a/ui`), so two packs never share a key.
4. **Flat folders.** More than 40 files directly in one folder are split by file stem, the base name up to its first `.` (`activity.ts` and `activity.test.ts` share `activity`). A stem first joins the shortest stem it starts with at a `-` or `_` (`activity-search` joins `activity`). Stems are then joined along the strongest reference edges between them while each part stays within 40 files, and the parts still under 8 are packed. A part's key is `<folder>#<smallest stem>`.
5. **Gate.** A cluster that owns no vocabulary of its own (all its top terms are common across the repository) joins the cluster it references most, but only one under the same top-level folder, and only while the two stay within 40 files. Otherwise it stays as it is, and so does one whose files cannot be parsed. The gate judges by the words of every name in the code, library calls included, and not by the narrower words of rule 8.
6. **Tests.** Each test joins the cluster of the file it tests. First by its mirror: where the test's folder and a source folder are the same once the boilerplate chains are set aside (see below), a source file there with the test's stem is the one, so a test under `mod`'s test tree goes with the file it mirrors in `mod`'s source tree even when other folders have a file of that stem too. Else by stem: the file whose stem is the test's stem without its test marker, looked for in the whole tree, since test trees often mirror the source tree elsewhere (a `widget_test` under `tests/core/` goes with the `widget` under `src/core/`). When several files have that stem, the one whose folder shares most with the test's wins, and when none shares a segment the stem counts only if it is unique. Otherwise the test goes to the cluster it references most, else to the nearest cluster by key. Tests that match nothing are cut and packed by their folders like sources. Tests never tip a cluster, so a cluster with its tests can be over 40 files.
7. **Every file in exactly one cluster.** A refresh checks this. A file left out or in two clusters is an error that names the files, never a silent drop. So `index lookup` always gives one cluster.
8. **What each cluster records.** Its words, its entry symbols, its related clusters and its reading set.
   - **Words** come from its source files, tests left out. Every name a file defines counts. A name it references counts only when the repository defines that name, so a library call counts for nothing. The words of a file's name count once for each distinct name the file defines, at most 20 times. Words of three letters count here; the gate needs four. Each word scores its count in the cluster times `log (clusters / clusters using it)`, and a word more than a quarter of the clusters use is left out as the language's or the project's.
   - **Entry symbols** and **related clusters** come from the reference edges between the final clusters.
   - **The reading set** orders the code files in three steps. First by name: a file whose stem is the last segment of the cluster's folder or of its `#` part, then one whose stem starts with such a name and a `-` or `_`. Then by outside use: how often other clusters reference the entry symbols the file defines. Then by definitions per kilobyte. When that gives fewer than three files, the code files that use the cluster's declarative files follow, the one that uses most first.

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

## The stamp and the checkout

![When a refresh runs: awaited or detached at session start, detached after a prompt when the branch or commit moved](../diagrams/synapse-code-index-freshness.png)

The code index sits next to the cache in the same work directory, as `_code_index.json`. Besides the
repository, branch, remote and head commit, it records `root`: the absolute path of the checkout that
built it. An index without `root` reads with an empty one. Two clones
of one repository on one branch share a namespace, so `root` is the one that refreshed last.

After each refresh, `index refresh` writes a stamp, `_code_index.head`, with six lines:

1. the branch;
2. the head commit;
3. the root;
4. the build time, `YYYY-MM-DD HH:MM` (the shape of `synapse now --built-at`);
5. the number of clusters;
6. the number of areas.

The build time is only in the stamp. In `_code_index.json` it would change the file on every refresh,
and a second refresh with no change writes the same index bytes. A file of any other shape is not a stamp: the prompt hook then starts a refresh, which writes a new
one.

The prompt hook compares only the branch and the commit, reading `.git` directly with no process. A refresh of a large repository takes minutes, and counting uncommitted changes would start one after nearly every prompt.

## The code cache

It is two files in the work directory, `_tags_cache.bin` and `_refs.tsv`, and building or querying
them needs no vault and no network. Their byte layout is in the
[code cache on-disk format](synapse-code-cache-format.md).

`synapse index refresh` keeps the cache current as its first steps, and clusters files from what it holds: the declared namespaces, the vocabulary of each group and the reference edges between files. The [commands](../cli/synapse-graph.md#callers) also build and query it by hand.

![Build path (tags → tags-cache → build-refs) and query path (callers) over the Code Cache](../diagrams/synapse-code-cache.png)

### Build path

`git ls-files --cached --others --exclude-standard` (tracked and new files, without what `.gitignore`
names) feeds `synapse tags`, a tree-sitter
acceleration layer: given a file, it prints real definitions and name-based call references, extracted
by parsing rather than text guessing. It fails soft — no C compiler, an unsupported
language — and every caller falls back to reading the file directly, exactly as if `synapse tags` did not
exist. Which query file actually does the extracting is a two-tier decision of its own — see
[Grammar discovery](#grammar-discovery-tagsscm-localsscm-or-generated) below.

`synapse tags-cache` keeps `_tags_cache.bin` (`path → {hash, tags}`) current for a set of files,
by a per-file hash comparison: unchanged paths
are skipped, changed-or-missing ones are (re-)tagged. The paths that need tagging are cut into slices
(at least 500 paths each, or enough to give each processor one), each slice is tagged by
its own task with an extractor of its own — a grammar is loaded once per extension per extractor — and
the slices are put back in path order before a single commit, so the cache does not depend on how many
tasks there were. A set small enough for one slice is tagged on the calling task.

`synapse build-refs` projects that cache into `_refs.tsv`, a flat, byte-sorted index —
`name ⇥ def|ref ⇥ kind ⇥ path:line ⇥ expression`. A separate artifact because the constraint is
*format*, not size: a query over several hundred megabytes of structured cache that parsed each record
would cost seconds for something meant to feel interactive, while the same data as flat sorted lines
is answered by a binary search that reads a few blocks. The sorted line index is what that search
wants.

### Grammar discovery: tags.scm, locals.scm, or generated

![Two-tier grammar discovery: a real tags.scm wins outright, otherwise tier 2 always generates one from whatever source material exists](../diagrams/synapse-grammar-discovery.png)

Discovery is a procedure an agent follows, with web lookups and checks against real files: the
`synapse-grammar` skill, run only when someone asks to add a language. `index refresh` never runs it;
it uses the registry as it is, and a file with no grammar is grouped by its folder.

`queries/tags.scm` is not a tree-sitter standard — it's a convention GitHub's code-navigation
feature popularized, and plenty of real grammars don't ship one: some have neither `tags.scm` nor `locals.scm`. Registering every such extension `unsupported`
would make whole languages contribute zero signal — no vocabulary, no ranking, no link graph — even
though the grammar itself parses the language fine. Worse, neither a grammar's `locals.scm` nor its
`node-types.json` can ever produce reference data on their own — only a real `tags.scm`-shaped query
assigns a reference role — so discovery is two tiers, not a menu of independently-sufficient
fallbacks: tier 1 wins outright if it verifies, otherwise tier 2 always generates a real query.

**Tier 1 — `queries/tags.scm`.** `@name` plus a sibling `@definition.<kind>`/
`@reference.<kind>` capture.

**Tier 2 — generate a tags.scm, when tier 1 is absent.** Draws on whichever of `locals.scm` and
`node-types.json` exist, with reference-pattern generation unconditional every time — the one thing
neither source file can supply by itself. `locals.scm` is nvim-treesitter's convention for
scope-aware syntax highlighting, not a tags format, so only its `@local.definition.<kind>` captures
are ground truth for kind labels, never `@local.reference`, the least standardized part of the
convention across grammars: one grammar's definitions can be genuinely well-formed and per-kind,
while another's `locals.scm` captures a bare `@reference` on *every identifier in the file* — inert
here, since only the prefixed `@local.definition.*` captures are ever read. A capture with no kind
suffix at all is a real, common nvim-treesitter shape in some grammars, not a defect — every kind
spelling, suffixed or bare, is normalized onto `Tag.kind`'s shared vocabulary through an ordered rule list
(`~/.claude/synapse-kind-synonyms.conf`), first match wins, unmapped dropped rather than guessed.

`node-types.json` fills whatever `locals.scm` doesn't cover, or stands alone when `locals.scm` is
absent, and supplies the node-type list reference patterns build from. It is a `tree-sitter generate`
build artifact every real grammar ships, so it is available almost everywhere — which makes it about
*quality*, not *presence*. A suffix/prefix heuristic (`_declaration`, `_item`, a
`class`/`struct`/`enum`/… prefix) guesses which node types are declaration-shaped; a type with a
literal `name` field becomes an ordinary tags.scm-shaped query pattern, compiled and cached the same
way tier 1's is, and one without a `name` field falls to a breadth-first walk capped at depth 3 for
the nearest `identifier`/`name` descendant. This is weaker grounding than reading `locals.scm`
directly, in two distinct ways real grammars show: a grammar can name its own declaration-shaped
nodes entirely outside the suffix convention, so the naming heuristic matches nothing at all; or it
can name things conventionally but wrap one declaration-shaped node inside another in a way no
structural heuristic over `node-types.json` alone can derive — real signal, but weaker grounding
than a grammar author's own `locals.scm` captures wherever
both exist. Same `synapse-kind-synonyms.conf` rule list as above, keyed here on the grammar's raw
node type name instead of a `locals.scm` suffix, can relabel a guessed kind or force-classify a type
the heuristic missed outright.

Every case is checked against real source before being trusted — a candidate matching zero
definitions is an automatic reject, everything past that zero-cost floor is read and judged by eye
— the same standard tier 1 already applies, extended rather than relaxed for material with less to
work with. The registry (`synapse-grammars.conf`, resolved through the same `$XDG_CONFIG_HOME`/`~/.config/synapse/` tiering every other conf file gets, falling back to `~/.claude/synapse-grammars.conf` last) records which tier won per extension
(`"queries": "tags" | "locals" | "generated"`, absent meaning `"tags"`); `"locals"`/`"generated"` mean generation was attempted from that source
material and its output didn't verify well enough to write, not that the tier won without an attempt
being made — tier 2 always attempts generation once tier 1 is absent. Discovery happens once per
language, ever, not once per repository. `$SYNAPSE_GRAMMARS_QUERY_PATH/{ext}.scm`, when present,
preempts the whole cascade — a human-authored (or successfully generated) query for a grammar the
cascade doesn't handle well on its own, checked fresh every run rather than cached.

What the binary itself does with a `"locals"` or `"generated"` registry entry is definitions only:
`@local.definition.*` captures normalized through the kind-synonym rules, or the `node-types.json`
classifier's patterns plus its bounded walk, respectively. Reference data comes from a `tags.scm`
shape — the repository's own, or the one the `synapse-grammar` skill generates and writes to the override path.

### Local-reference filtering

Orthogonal to which tier won above: a second, independent query compiled from the grammar's own
`locals.scm`, used only to build a per-file set of `@local.definition.*` names — never for
extraction itself. A tier-1 grammar with a real `tags.scm` can still have a real `locals.scm`
sitting unused beside it, and a `.ref` tag whose name is actually a local binding (a function
parameter, a `let`-binding, a functor argument) has zero real candidates for `Core.Links`'
cross-file join — it should never reach `_refs.tsv` as an unresolved global name in the first
place. Any `.ref` tag whose name is in that per-file set is stripped before `synapse tags` returns,
one file at a time.

Graceful degradation, not a blocking gate: no `locals.scm`, an unparseable one, or one with every
pattern disabled all leave the references unfiltered — a grammar's `Tagger` is never
refused over this. `locals.scm` gets the same override precedent `tags.scm` already has:
`$SYNAPSE_GRAMMARS_QUERY_PATH/{ext}.locals.scm`, checked before falling back to the grammar's own
real `locals.scm`, for the case where the shipped query misses a real local-binding construct.

### Query path

`synapse callers <name>` reads `_refs.tsv` directly. The lookup is a binary search over raw bytes, read a 4 KB block at a time, so a query touches only the blocks its lines sit on, however large the index. Names match exactly. The writer sorts and the reader bisects in the same bytewise order. It defaults to `ref | call` matches; `--all` widens to every def and ref.

The cache holds exact names and no summaries: the code index's cluster map is what says what a part of the repository is for.
