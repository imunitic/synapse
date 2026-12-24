# Synapse Code Cache: the vault-free acceleration layer

A layer underneath the code index. It lives in the work directory — `_tags_cache.bin` and `_refs.tsv`
— and nothing in this chain needs a vault or any network dependency at all.
[synapse-graph.md](synapse-graph.md) covers the code index built on top of it.

`synapse index refresh` keeps the cache current as its first steps, and clusters files from what it
holds: the declared namespaces, the vocabulary of each group and the reference edges between files.
The binary on its own is also enough to build and query the cache by hand: `synapse callers` answers
with no index and no vault.

For the exact byte layout of `_tags_cache.bin` and `_refs.tsv` — header and record-table fields, the
payload codec, and `Parse`'s validation order — see
[synapse-code-cache-format.md](synapse-code-cache-format.md).

![Build path (tags → tags-cache → build-refs) and query path (callers) over the Code Cache](diagrams/synapse-code-cache.png)

## Build path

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

## Grammar discovery: tags.scm, locals.scm, or generated

![Two-tier grammar discovery: a real tags.scm wins outright, otherwise tier 2 always generates one from whatever source material exists](diagrams/synapse-grammar-discovery.png)

Discovery is a procedure an agent follows, with web lookups and checks against real files: the
`synapse-grammar` skill, run only when someone asks to add a language. `index refresh` never runs it;
it uses the registry as it is, and a file with no grammar is grouped by its folder.

`queries/tags.scm` is not a tree-sitter standard — it's a convention GitHub's code-navigation
feature popularized, and plenty of real grammars don't ship one: of several actively maintained
grammars for one language checked directly on GitHub, none shipped a `tags.scm`, and one had
neither `tags.scm` nor `locals.scm`. Registering every such extension `unsupported`
would make whole languages contribute zero signal — no vocabulary, no ranking, no link graph — even
though the grammar itself parses the language fine. Worse, neither a grammar's `locals.scm` nor its
`node-types.json` can ever produce reference data on their own — only a real `tags.scm`-shaped query
assigns a reference role — so discovery is two tiers, not a menu of independently-sufficient
fallbacks: tier 1 wins outright if it verifies, otherwise tier 2 always generates a real query.

**Tier 1 — `queries/tags.scm`.** Unchanged: `@name` plus a sibling `@definition.<kind>`/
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
(`"queries": "tags" | "locals" | "generated"`, absent meaning `"tags"` so every entry predating
this addition stays valid); `"locals"`/`"generated"` mean generation was attempted from that source
material and its output didn't verify well enough to write, not that the tier won without an attempt
being made — tier 2 always attempts generation once tier 1 is absent. Discovery happens once per
language, ever, not once per repository. `$SYNAPSE_GRAMMARS_QUERY_PATH/{ext}.scm`, when present,
preempts the whole cascade — a human-authored (or successfully generated) query for a grammar the
cascade doesn't handle well on its own, checked fresh every run rather than cached.

What the binary itself does with a `"locals"` or `"generated"` registry entry is definitions only:
`@local.definition.*` captures normalized through the kind-synonym rules, or the `node-types.json`
classifier's patterns plus its bounded walk, respectively. Reference data comes from a `tags.scm`
shape — the repository's own, or the one the `synapse-grammar` skill generates and writes to the override path.

## Local-reference filtering

Orthogonal to which tier won above: a second, independent query compiled from the grammar's own
`locals.scm`, used only to build a per-file set of `@local.definition.*` names — never for
extraction itself. A tier-1 grammar with a real `tags.scm` can still have a real `locals.scm`
sitting unused beside it, and a `.ref` tag whose name is actually a local binding (a function
parameter, a `let`-binding, a functor argument) has zero real candidates for `Core.Links`'
cross-file join — it should never reach `_refs.tsv` as an unresolved global name in the first
place. Any `.ref` tag whose name is in that per-file set is stripped before `synapse tags` returns,
one file at a time.

Graceful degradation, not a blocking gate: no `locals.scm`, an unparseable one, or one with every
pattern disabled all fall back to today's unfiltered behavior — a grammar's `Tagger` is never
refused over this. `locals.scm` gets the same override precedent `tags.scm` already has:
`$SYNAPSE_GRAMMARS_QUERY_PATH/{ext}.locals.scm`, checked before falling back to the grammar's own
real `locals.scm`, for the case where the shipped query misses a real local-binding construct.

## Query path

One command reads the cache directly:

- **`synapse callers <name>`** — repo-wide:
  every call site of an exact name, anywhere, as `path:line ⇥ calling expression`, reading `_refs.tsv`
  directly. The lookup is an in-process binary search over the index, read a 4 KB block at a time
  — a query touches the blocks its handful of lines sit on, where reading the file first meant paying
  for the full index's I/O and resident memory to reach a small fraction of it. Defaults to `ref | call`
  matches; `--all` widens to every def and ref.

  The lookup is a binary search over raw bytes, so on a large repo's multi-gigabyte, multi-million-line
  index it answers in a fraction of a second where a full scan would take tens of seconds. Names match
  exactly, not by prefix: asking for `bet` does not return every `beta`. The byte order the writer
  sorts in and the reader bisects on is the same bytewise order in one program, not a contract between
  two tools.

**`callers` needs no index and no vault.** Filling the cache is worth doing on its own, independently
of the code index.

## The index, its stamp and other checkouts

The code index sits next to the cache in the same work directory, as `_code_index.json`. Besides the
repository, branch, remote and head commit, it records `root`: the absolute path of the checkout that
built it. An index written by an older version has no `root` and reads with an empty one. Two clones
of one repository on one branch share a namespace, so `root` is the one that refreshed last.

After each refresh, `index refresh` writes a stamp, `_code_index.head`, with six lines:

1. the branch;
2. the head commit;
3. the root;
4. the build time, `YYYY-MM-DD HH:MM` (the shape of `synapse now --built-at`);
5. the number of clusters;
6. the number of areas.

The build time is only in the stamp. In `_code_index.json` it would change the file on every refresh,
and a second refresh with no change writes the same index bytes. Anything else, such as the two-line
stamp of an older version, is not a stamp: the prompt hook then starts a refresh, which writes a new
one.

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

The prompt hook compares only the commit. A refresh of a large repository takes minutes, and with
changes counted it would start one after nearly every prompt.

A namespace with an older stamp shows as `unknown`, with a hint to refresh in its checkout; one with
no index is not listed. `--json` prints the same fields as one array.

`index refresh` takes one of two options to refresh another checkout than the current directory's:

- `--repo <dir>` builds or updates the index of the checkout at `<dir>`;
- `--namespace <repo>@<branch>` refreshes the checkout the namespace's stamp names, when `index list`
  would call it `current` or `behind`. Otherwise it fails and points at `--repo`.

## What this buys, priced against the alternative

Precision measured on a real repo: for one common method name, 38% of raw `grep` hits were noise; for
another, 61%. That is the real saving — not smaller output, but skipping the file-opening needed to
tell a call from a definition, a comment, or an unrelated same-named method. Priced against "`grep`,
then open ~5 files to disambiguate" (the realistic baseline), a `callers` query runs 3–14× cheaper.

What it honestly does not have: no summaries and no "explain this subsystem"; the code index's cluster
map covers that. A fast exact-name index — `grep` with the noise removed, no tree walk — with nothing
but this binary as its price of entry.

## Vault-freedom, measured

Counting vault references (`SYNAPSE_VAULT_DIR`, `Ports.Store`, `Ports.Link_Graph`, or a
vault-resident path resolved from either) across `synapse`'s subcommands: the code-index and cache side
is vault-free outright — `tags`, `tags-cache`, `enumerate`, `build-refs`, `build-deps`,
`build-namespaces`, `callers`, `index` (its `_code_index.json` lives in the work dir, never the vault),
`namespace`, `work-dir`, `context`, `graph-clean` and `now`. `frontmatter` and `doctor` read
or write vault files with plain disk I/O, and `doctor` has no live-reachability check at all. The rest
are the `vault-*` family itself (`vault-read` through `vault-delete`), vault-bound by design, since
being the vault's own read/write/search/link-graph surface is their whole reason to exist.

The counting is easy because the tooling is one binary whose vault access is a single function
(`Conf_Files.Vault_Dir`) with a countable set of callers.

`Disk_Store` has real `Search`/`Link_Graph`/`Renamer` of its own (rarity-weighted ranking, wikilink
resolution, rename-with-referrer-rewrite), not stubs, and it is the only backend the `vault-*`
commands ever reach -- `git`, the one optional integration, layers a commit lifecycle over `write`/
`renamer` without touching how any of this resolves. `vault-search`'s structured filtering
(`Core.Vault_Query`) is built the same way: `Store.List` + `Store.Read` per candidate + pure evaluation
of the rule, patterns or JsonLogic, one code path under every backend.

Not yet decided: whether the Code Cache ships as a separate repo, given it needs only `git` and
a C compiler to stand alone as `git ls-files → tags-cache → build-refs → callers`. libtree-sitter is
linked into the binary and the grammar's own query (`tags.scm`, `locals.scm`, or a tier-3 generated
one) runs in-process.
