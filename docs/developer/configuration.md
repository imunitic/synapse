# How configuration is read

Which part of the programs reads each setting. What the settings and files mean is in the
[configuration reference](../cli/synapse-config.md).

## Resolution

Every `synapse.conf` key resolves through `core.conf.resolve`; `vaultDir` is that function fixed to
`SYNAPSE_VAULT_DIR`. The files are found through [the three tiers](../cli/synapse-config.md#where-a-conf-file-actually-lives).

## What the registries feed

| File | What uses it |
|---|---|
| `synapse-namespace-rules.conf` | The declared namespace `synapse index refresh` groups files by, and the per-file `_namespaces.tsv` of `synapse build-namespaces`. |
| `synapse-dependency-rules.conf` | `_deps.tsv`, the per-file dependency edges `Core.Links` uses to narrow an ambiguous reference. |
| `synapse-fence-languages.conf` | `core.emit.languageFor`, which has a compiled-in table for when no conf file resolves at all: a from-source checkout with nothing configured, or a hermetic test. |

## Who reads each environment variable

| Variable | Read by |
|---|---|
| `SYNAPSE_NAMESPACE`, `SYNAPSE_REPO_ROOT`, `SYNAPSE_BRANCH`, `SYNAPSE_REMOTE` | `Commands.Context`, `Hooks.Common` |
| `SYNAPSE_WORK_DIR` | `Commands.Context`, `Hooks.Common` |
| `SYNAPSE_EXTRA_EXCLUDE_RE`, `SYNAPSE_MAX_FILE_BYTES` | `Commands.Enumerate` |
| `SYNAPSE_MAX_LISTING_BYTES` | `Commands.Graph_Support` (`Enumerate`, `Tags_Cache`) |
| `SYNAPSE_VAULT_PUSH_EVERY` | `Adapters.Git_Store`, `Adapters.Conf_Files` |
| `SYNAPSE_CONTENT_ROOT` | The npm shims, configuration resolution, `Schema_Validation_Store` |
| `SYNAPSE_DOCSTRING_STALENESS_DETECTION` | `Adapters.Docstring_Cache`, read from `Hooks.Staleness` |

## Variables that are not set by hand

- **Identity.** `SYNAPSE_NAMESPACE`, `SYNAPSE_REPO_ROOT`, `SYNAPSE_BRANCH` and `SYNAPSE_REMOTE` are exported together,
  so a compiled command does not resolve an identity apart from the one already resolved. They are read as a set: if
  any one is unset, the identity is resolved from the checkout instead of mixing an exported value with a fresh one.
- **`SYNAPSE_WORK_DIR`** also overrides the work folder of one namespace for a command, so `index refresh`,
  `enumerate`, `build-refs` and `callers` run with no vault.
- **`SYNAPSE_MAX_LISTING_BYTES`** is read from the environment only, so raising it is a per-invocation act and not a
  `synapse.conf` value every later clone inherits.
- **`SYNAPSE_BIN`, `SYNAPSE_HOOK_BIN`** are development and CI settings: they point the CLI reference generator and
  its acceptance test at a binary other than `bin/synapse` and `bin/synapse-hook`. The running programs do not read
  them. An installed package resolves the platform's `@imunitic/synapse-{platform}-{arch}` package through
  `resolve-binaries.cjs`.
