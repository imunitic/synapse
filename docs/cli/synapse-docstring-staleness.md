# Docstring staleness detection

An opt-in check that a docstring and the declaration it documents still agree. It looks for two failures: a docstring that narrates how the code changed ("no longer does X", "used to be Y") instead of describing what is true, and a docstring whose claim went wrong as the code moved on. How it works is described in [how docstring staleness detection is built](../developer/synapse-docstring-staleness.md).

A docstring is the comment block attached directly to a declaration, with no blank line between them. Comments inside a function body and Markdown documents are not checked.

## Turning it on

Set `SYNAPSE_DOCSTRING_STALENESS_DETECTION` in `synapse.conf`, or as an environment variable, which overrides the file. Any non-empty value turns it on. It is off by default.

## What it reports

After an edit by the agent (`Write`, `Edit` or `MultiEdit`), the `synapse-hook staleness` hook tells the session which tracked docstrings or declarations of that file changed. It needs no vault. It reports only on pairs that are already recorded in the work directory, and no command records new ones.

## Style rules

A finding also carries the rules of `synapse-comment-style-rules.conf`, which the agent judges the docstring against when it has a tell such as "used to". The file ships empty: add a rule when you find a style problem the check missed. See [configuration](synapse-config.md) for where it lives, and `SYNAPSE_GRAMMARS_QUERY_PATH` there for telling Synapse which node types of a grammar are comments and declarations.
