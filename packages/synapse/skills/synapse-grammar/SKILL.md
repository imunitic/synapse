---
name: synapse-grammar
description: Adds a tree-sitter grammar, a namespace rule or a dependency rule for a language, so `synapse index refresh` can tag and group its files. Run only when someone asks to add a language.
---

# Adding a language

`synapse index refresh` tags every file with tree-sitter and groups files by their declared namespace. A language it does not know needs three things: a grammar, a namespace rule and, where the language allows it, a dependency rule. This skill is the research that adds them. Run it only when someone asks to add a language. A refresh never needs it: a file without a grammar is grouped by its folder.

Everything you write here is a fact about a language, not about one repository. It is kept in global conf files so the next project in the same language does not repeat the work. So **verify every rule against a real file in the current repository before you write it.** A rule guessed from general knowledge of an ecosystem is wrong for every future project.

## Where the conf files live

Every `synapse-*.conf` file is looked up in this order, and the first one that exists is used:

1. `$XDG_CONFIG_HOME/synapse/{name}`, or `~/.config/synapse/{name}` when `XDG_CONFIG_HOME` is unset.
2. `~/.claude/{name}`.
3. The bundled template, which is read-only.

Read and change the file at the first tier that has it. When no tier has it, create it as `{}` (or `[]` for `synapse-kind-synonyms.conf`) in tier 1 when `XDG_CONFIG_HOME` is set or `~/.config/synapse/` exists, otherwise in `~/.claude/`. Some files take an environment variable that names the path directly; it wins when set.

| File | What it holds | Path variable |
|---|---|---|
| `synapse-grammars.conf` | one grammar entry per extension | none |
| `synapse-kind-synonyms.conf` | ordered rules that map raw kind names to tag kinds | `SYNAPSE_KIND_SYNONYMS_CONF` |
| `synapse-namespace-rules.conf` | one namespace rule per extension | `SYNAPSE_NAMESPACE_RULES_CONF` |
| `synapse-dependency-rules.conf` | one dependency rule per extension | `SYNAPSE_DEPENDENCY_RULES_CONF` |

Query overrides are files in the directory `SYNAPSE_GRAMMARS_QUERY_PATH` names: `{ext}.scm` replaces the tags query for that extension and `{ext}.locals.scm` replaces its `locals.scm`. The setting has no default. Check it with `synapse config list`. When it is unset, ask the user before you run `synapse config set SYNAPSE_GRAMMARS_QUERY_PATH <dir>` (for example `~/.cache/synapse/grammar-queries`). Never overwrite an override file that is already there: a person may have written it.

## 1. Check what is there

- `synapse tags --list-extensions` lists every extension that has a usable grammar.
- `synapse tags <file>` on one real file of the language says where it stands:
  - Exit 0: the grammar works, and the output is its tags (name, kind, definition or reference, position, source text).
  - Exit 1: the extension is registered as unsupported, the grammar cannot be built (for example no C compiler), or the file has no extension.
  - Exit 2: the extension has no entry in `synapse-grammars.conf`. This is the case this skill handles.
- `synapse tags --paths <list-file>` tags many files at once. It succeeds when at least one file was tagged and leaves out files it cannot tag.

The extension is the bare suffix with no leading dot: `rs`, never `.rs`. A key with a dot never matches, so the extension stays at exit 2 for ever.

## 2. Find a grammar

1. Try `https://github.com/tree-sitter/tree-sitter-{lang}` first. Most official grammars live there.
2. If it does not exist, search the web for a maintained community grammar.
3. Note what the repository ships. Look in the repository root and in any sub-grammar folder, since repositories that hold several grammars put the queries in either place:
   - `queries/tags.scm`: definitions and references in the tags convention.
   - `queries/locals.scm`: the nvim-treesitter convention for local scopes. Its `@local.definition.<kind>` captures are good kind labels. It has no references.
   - `src/node-types.json`: the list of node types. `tree-sitter generate` produces it, so nearly every grammar has it.
   - `grammar.js`: the grammar source.

A repository that exists proves nothing. Only reading the files and running the result does.

## 3. Verify or generate the tags query

Judge every candidate the same way: run `synapse tags` on a real sample file from this repository and read the output. Check that real names, kinds and lines come out. Do not judge by reading the query text. A query that matches nothing is rejected. A query that does not compile fails to load (`Error.QueryInvalid`). A query whose patterns all use a predicate the tagger does not support, such as `#match?`, also fails to load (`Error.PredicateUnsupported`). Use `#eq?` and `#any-of?` instead, and spell out every case variant in `#any-of?`, since it has no case-insensitive form.

**Tier 1: the grammar ships `queries/tags.scm`.** Register the grammar (step 4) without a `queries` field and run `synapse tags` on the sample. If the output is right, you are done.

**Tier 2: there is no `queries/tags.scm`.** Write one yourself. References come only from a tags query, so **every generated query must include reference patterns**, such as `@reference.call` on the grammar's call-expression node. Build the definitions from what the grammar has, in this order:

1. **`locals.scm` exists.** Translate its definition captures into tags patterns. If a capture already has the `local.definition.<kind>` form, translate it directly. If it lacks the `local.` prefix, translate it by adding the field name and `@name`: `(some_declaration (identifier) @definition.namespace)` becomes `(some_declaration name: (identifier) @name) @definition.namespace`. A bare `@local.definition` with no kind is valid; it maps through the kind-synonym rules under the empty string.
2. **`locals.scm` and `node-types.json` both exist.** Take kind labels from `locals.scm` wherever it covers a node type. Use `node-types.json` for the node types it does not cover and for the call-expression types the reference patterns need.
3. **Only `node-types.json` exists, and it has declaration-shaped types.** Find the declaration types by their names (`_declaration`, `_definition`, `_item`, and `class`, `struct`, `enum` and similar prefixes). If the result is weak (real declarations missing or given a vague kind), read `node-types.json` for what the name scan missed. Two common shapes: a defining keyword used as a prefix instead of a suffix, and a full function with body that carries none of the usual suffixes. Add a rule to `synapse-kind-synonyms.conf` for it (see below), run `synapse tags` on the same sample again, and keep the rule only if the output improved. Some languages have no distinct node type for their defining forms at all (everything is a generic list or call); no rule can fix that.
4. **`node-types.json` exists but has almost no named types.** Write the query from your knowledge of the language's defining forms, reference patterns included, using only `#eq?` and `#any-of?`.
5. **`node-types.json` is missing.** If the `tree-sitter` CLI and `grammar.js` are both present, run `tree-sitter generate` to produce `node-types.json` and continue with case 3 or 4. Do not install the CLI. If either is missing, use case 4.

If the output looks right, write the query to `$SYNAPSE_GRAMMARS_QUERY_PATH/{ext}.scm`. It takes precedence over everything else for that extension. If no candidate produces correct output, write no query.

Two quirks are expected and are not a reason to reject a query. A defining form's name can be tagged twice, once as a definition and once as a call from a catch-all call pattern, because the tagger does not let an earlier `@ignore` capture suppress a later pattern. And an unusual casing can slip past `#any-of?`.

### Kind synonyms

`synapse-kind-synonyms.conf` is an ordered JSON array. Rules are tried top to bottom and the first match wins, by position, not by how specific a rule is. Put a rule with a `scope` before a general rule for the same `match`.

```json
[
  {"match": "ctor", "scope": "source.langA", "kind": "constructor"},
  {"match": "ctor", "kind": "method"},
  {"match": "", "kind": "variable"}
]
```

`match` is a `locals.scm` kind suffix (the empty string for a bare `@local.definition`) or a raw node type name from `node-types.json`, such as `SubroutineBody`. `scope` is the grammar's tree-sitter scope; leave it out to match every grammar. For `locals.scm`, an unmapped kind is dropped. For `node-types.json`, a rule can relabel a guessed kind or classify a type the name scan missed. Scope your rules to the grammar you are adding.

## 4. Register the grammar

Write one entry per extension to `synapse-grammars.conf`, keyed by the bare extension:

```json
{
  "xx": {"repo": "https://github.com/tree-sitter/tree-sitter-xx", "scope": "source.xx"},
  "yy": {"repo": "https://github.com/some-org/tree-sitter-multi", "scope": "source.yy",
         "path": "grammars/yy", "symbol": "tree_sitter_yy", "queries": "locals"},
  "zz": {"unsupported": true}
}
```

- `repo` and `scope` are required for a usable grammar.
- `path` is the sub-grammar's folder in a repository that holds several grammars. `symbol` is the C function the compiled grammar exports; by default it is `tree_sitter_` plus the repository name without its `tree-sitter-` prefix, with `-` turned into `_`. Give it only when the grammar exports another name.
- `queries` says where tags come from when there is no `{ext}.scm` override:
  - left out, or `"tags"`: the grammar's own `queries/tags.scm` (tier 1).
  - `"locals"`: definitions only, from the grammar's `locals.scm`.
  - `"generated"`: definitions only, from the `node-types.json` name scan.
  For tier 2, write `"locals"` when the grammar has a usable `locals.scm`, else `"generated"`. This is also the fallback when you wrote an override.
- `{"unsupported": true}` is for a language with no grammar you could make work. `synapse tags` then exits 1 for it and no project tries again.

Then run `synapse tags <sample>` once more to confirm exit 0 and correct output.

## 5. Report the outcome

Always tell the user what happened, in one or two sentences. Say whether tier 1 worked, whether you generated a query and what its output looked like, and what you wrote. For example: "generated a tags query for `.xx` from `locals.scm` and registered it", "generation from `node-types.json` did not produce correct output; registered `.xx` with `queries: generated`, definitions only", or "no usable grammar for `.xx`; registered as unsupported". When generation did not work, mention that a person can place a hand-written `{ext}.scm` in `SYNAPSE_GRAMMARS_QUERY_PATH`.

## Local bindings that leak as references

A grammar's `locals.scm` is also used to drop references to local bindings (parameters, `let` bindings, functor arguments). A grammar's `locals.scm` can miss a binder construct, and references to those names then leak through as unresolved global names.

The sign: a name that has reference rows but no definition anywhere in the repository (`synapse callers <name> --all` shows no `def` row), in a grammar that has some `locals.scm`. A grammar with no `locals.scm` gets no filtering, and there is nothing to fix.

1. Read the grammar's `locals.scm` and the syntax tree of the binder (`tree-sitter parse <file>`, if the CLI is available) to find the node type that binds the name and is not captured.
2. Write `$SYNAPSE_GRAMMARS_QUERY_PATH/{ext}.locals.scm`: the grammar's `locals.scm` plus a capture for that node type in its `@local.definition[.kind]` form. Do not overwrite an existing file.
3. Run `synapse tags` on the file that showed the problem and confirm the name's reference is gone.
4. Tell the user whether the override worked, or what you tried when it did not.

## Namespace rules

A namespace rule tells `synapse index refresh` what a file calls itself, so files are grouped by their declared namespace instead of by folder. `synapse-namespace-rules.conf` is an object keyed by bare extension, one rule each:

```json
{
  "xx": {"kind": "in-file", "prefix": "package ", "terminator": ";"},
  "yy": {"kind": "build-file", "file": "manifest.yy", "prefix": "module ",
         "aliases": [{"prefix": "published-name ", "terminator": ""}]}
}
```

- `in-file`: the declaration is a line in the source file itself.
- `build-file`: the declaration is in the nearest file named `file` in the source file's folder or a parent folder.
- `prefix` and `terminator` bracket the declared value on its own line. `terminator` is optional.
- `aliases` (optional) are more `prefix`/`terminator` pairs read from the same file, for a file known by more than one name (for example a build system's internal name and the name it publishes for dependents).

Each ecosystem is research the first time: find the line or file that declares the namespace, confirm the `prefix` and `terminator` against a real file in this repository, then write the rule. Check it with `synapse build-namespaces --out <scratch-file>` and read the rows for a few files.

## Dependency rules

A dependency rule tells Synapse which libraries a file declares it depends on. When a reference matches definitions in several files, Synapse prefers the file whose library the referencing file depends on. `synapse-dependency-rules.conf` has the same shape as `synapse-namespace-rules.conf` (one rule per extension, `kind`, `file`, `prefix`, `terminator`).

**A language qualifies only if its import mechanism is a reserved construct with a fixed text form**, such as a keyword, that can be told apart from ordinary code. Check the language's own specification; the language family predicts nothing. A language whose files are loaded by an ordinary function call does not qualify and gets no rule.

For a language that qualifies, find the import construct in the specification, confirm the `prefix` and `terminator` against a real file in this repository, and write the rule. Check it with `synapse build-deps --out <scratch-file>`. A rule matches one line with one `prefix` and `terminator`, so an import spread over several lines or grouped in brackets produces no edge. That is expected, and needs no workaround.

If an ambiguous reference stays unresolved because the dependency names a library by a different name than the one the namespace rule reads, confirm both names in the real file and add the second name to the namespace rule's `aliases`.

When you meet an ambiguous reference in a language with no dependency rule, tell the user which of these happened:

1. A rule already existed and was used.
2. You wrote a rule and verified it against a real file (give the `prefix` and `terminator`).
3. You tried a rule and it did not verify (say what you tried).
4. The language does not qualify (say why).
