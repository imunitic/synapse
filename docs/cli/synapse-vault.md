# Synapse Vault

The commands, settings, views and schemas of [the Vault](../user/the-vault.md). How it is built is described in [how the Vault is built](../developer/vault.md).

## Settings

`synapse.conf` (found through the tiered lookup in [synapse-config](synapse-config.md#where-a-conf-file-actually-lives)) holds `SYNAPSE_VAULT_DIR`, the folder of the vault. That is the one machine-local setting the vault needs.

### Version control (`SYNAPSE_VAULT_INTEGRATIONS=git`)

`git` is the one configurable integration: it keeps the vault in git. Choosing it is the opt-in. Enable it by naming it in `SYNAPSE_VAULT_INTEGRATIONS`, a comma-separated list of integrations from the outermost in; unset keeps the vault a plain folder. The disk store is never named, and schema validation is not an integration and cannot be turned off. A vault with no `.git` yet gets one initialized on its first write, and a vault with no remote gets local versioned history only.

When a command cannot get the vault for itself within ten seconds, because another one is writing or rebasing, it changes nothing and says that the vault is busy. Once enough local commits pile up (`SYNAPSE_VAULT_PUSH_EVERY`, default 5, counted in commits), Synapse pushes them in the background. It also pulls once at the start of a session. [How the Vault is built](../developer/vault.md#gitstore) has the details.

## Commands on notes and links

Every `vault-*` command and its options are in the [CLI reference](cli.md).

`vault-backlinks`, `vault-links`, `vault-unresolved`, `vault-orphans`, `vault-deadends` and `vault-ambiguous` answer questions about wikilinks, which are matched without regard to case. `vault-rename` renames a note and rewrites every wikilink to it.

`vault-edit` replaces one exact piece of text that occurs once in the note, and fails without
writing when the text occurs zero times or more than once (`--all` replaces every occurrence).
A `vault-patch --heading --replace` that would drop sub-headings of the replaced section fails
without writing and names them, unless `--drop-subsections` is passed.

## Frontmatter and schemas

Newly authored notes declare one of three shipped
contracts: `vault-note/v1`, `vault-design-note/v1` or `vault-task-note/v1`. Their schema files
ship under `packages/synapse/schema/` and resolve at runtime from
`$SYNAPSE_CONTENT_ROOT/schema/{schema-id}.synapse`.

The validator checks required typed frontmatter, filename/title/H1 equality, the note kind's
Markdown outline, configured project/tag vocabularies, immutable creation/identity fields, and
creation-only identity uniqueness. Validation is open-world: undeclared frontmatter and Markdown
sections are preserved. Existing notes without a `schema` field remain valid legacy notes; a
declared, missing, malformed, or unsupported schema fails closed.

All v1 notes use local RFC3339 values (`YYYY-MM-DDTHH:MM:SS` then `Z` or a colon-separated numeric offset) for `created` and `updated`. Creation samples
one value for both fields. Every successful `vault-write` update, `vault-patch` and `vault-edit` refreshes
`updated` immediately before validation and persistence.

The schema contract itself — the DSL, the v1 reference, how enforcement relates to the
declared keys, and the write path — is documented in
[synapse-note-schema.md](synapse-note-schema.md).

A vault can also have note schemas of its own, for kinds of note Synapse does not ship, at `<vault>/.synapse/schema/{kind}/v{n}.synapse`. They are looked up before the shipped ones, the shipped ids are reserved, and `synapse schema list|show|check|new` lists, shows, checks and starts them; see [Where schema files live](synapse-note-schema.md#where-schema-files-live) and [The `synapse schema` commands](synapse-note-schema.md#the-synapse-schema-commands). The `synapse-schema` skill builds one with an agent in a terminal.

### Checking conformance

`synapse vault-check` runs a read-only audit over every schema-declaring note in one pass:
it lists the vault, resolves the schema each note declares, validates the schema document
and the note itself, prints one `note <TAB> schema-id (vault|package|missing) <TAB> message`
line per violation, and exits `0` when all declared notes conform or `1` when any doesn't. It
reports a summary like

```
244 notes: 0 schema-declaring (0 conformant, 0 violations), 244 legacy
```

and is the tool for a whole-vault check (a migration, a review) when a write-by-write
yes isn't enough. Legacy notes — no `schema` field — are counted but never flagged: the
audit is over the schema contract, and notes that opted out of it have nothing to
conform to.

It also checks every view and report file, the vault's and the shipped ones. Each problem
prints as `file:line:column: message`, the summary line ends with the count of those files
and their problems, and any problem makes it exit `1`. Two options:

- `--source -` checks only the one view or report on standard input, and no notes. Use it
  on a draft before saving it.
- `--format json` prints the result as `synapse-vault-check/v1`, for Synapse Desktop and
  scripts. The default is `text`.

See [synapse-vault-views.md](synapse-vault-views.md#checking-them) for both formats.

## Searching with views and reports

`synapse vault-search` takes a rule on standard input and prints a row per matching note. A rule
that begins with `[` is a list of [patterns](synapse-schema-rules.md#patterns):

```sh
echo '[[:note, folder, "tasks"], [:note, "status", "REVIEW"]]' |
  synapse vault-search --fields frontmatter.title
```

Any other rule is JsonLogic, the older form. A rule worth keeping can be saved as a **view**, and a set of views as a **report**, in the
vault's `.synapse/views/` and `.synapse/reports/`. Synapse ships the report `Status`, what in the
vault needs a decision, and its views. The language, the files and the formats are in
[synapse-vault-views.md](synapse-vault-views.md).

The options of `vault-search`:

| Option | What it does |
|---|---|
| `--fields <f1,f2,...>` | With a rule on standard input: the values to print after each path. |
| `--view <id>` | Run the view `<id>` instead of a rule. |
| `--report <id>` | Run the report `<id>`: each section under its title. |
| `--views`, `--reports` | List the views or the reports: `id<TAB>shipped\|vault<TAB>description`. |
| `--source -` | With `--view` or `--report`: read that definition from standard input instead of its file, to try a draft. |
| `--format json\|text` | `text` (the default) for a person, `json` (`synapse-vault-search/v1`) for the app and for scripts. |

`--view`, `--report` and a rule on standard input exclude each other.
