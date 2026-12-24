---
name: synapse-schema
description: Write a note schema of one's own for Synapse Vault, a new kind of note with its own fields and sections. Use when someone asks for a schema, such as "make me a schema for meeting notes", or wants a shipped kind of note shaped differently.
---

# Synapse Schema

A note schema says what a kind of note must hold: its frontmatter fields, its sections and the rules over them. The vault ships three: `vault-note/v1`, `vault-design-note/v1` and `vault-task-note/v1`. A person can add schemas of their own. This skill is how to write one.

Write schema files with file tools: they are not notes, and `synapse vault-write` does not take them. Write the notes that use a schema with the `synapse` CLI as always.

## Where a schema goes

A schema of one's own lives in the vault at `.synapse/schema/{kind}/v1.synapse`. Its id is `{kind}/v1`. The kind is lower case words joined by single dashes, such as `meeting-note`. The lookup tries the vault first, then the shipped schemas.

## The shipped ids are reserved

`vault-note`, `vault-design-note` and `vault-task-note` are reserved kinds. A vault file under one of these ids is an error for every note that declares it; it never replaces the shipped schema. To vary a shipped kind, copy it under a kind name of your own and change the copy.

## How to write one

1. Start from a file that already parses. Either run `synapse schema new <kind>`, which writes a small schema with comments at `.synapse/schema/<kind>/v1.synapse`, or read a shipped schema with `synapse schema show <id>` and copy its text into the new file under your own kind name.
2. Shape it to the request: fields, sections, checks and lints. For the language, read the reference pages "Note schemas" (`docs/synapse/synapse-note-schema.md`) and "Schema rules" (`docs/synapse/synapse-schema-rules.md`) of the Synapse documentation. Do not guess the syntax. Write a check or a lint with `Fails_When`, a list of patterns that says what is wrong; `Rule` with JsonLogic is the older form. A variable in the `Message`, such as `:link`, is replaced by its value.
3. Check the text before you save it: `synapse schema check <file>`, or pass the text on stdin with `-` in place of the file. Each problem is given with its line and column. Fix every problem and check again until it prints `no problems`.
4. Confirm it loads: `synapse schema show {kind}/v1` prints its text and then the schema in words, and exits 1 with the problem when it cannot be used. With `--json` it also gives the skeleton of a new note of that kind.

## Using it

A note uses the schema by declaring it in its frontmatter: `schema: {kind}/v1`. From then on every `synapse vault-write` and `synapse vault-patch` of that note is checked against it, and `synapse vault-check` audits it. `synapse schema list` shows each schema with the number of notes that declare it.
