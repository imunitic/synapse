# Settings

Settings is where you tell the app and Synapse where things are and how to work. Open it with the settings icon at the bottom of the rail. The side panel lists the settings pages, each with a line on what it sets. Click one to open it.

![The General settings page, with the work directory, the theme and the fonts](img/settings.png)

Most settings are written to `synapse.conf`, the same file the Synapse commands read in a terminal, so a change here holds there too. A setting is saved when you leave its field or press Enter. A value that does not fit is refused, with the reason under the field; Esc puts back what the file says. "Reset" removes the setting from the file, and the default applies again. Under each setting the page says where its value comes from now: the file, the environment, or the default.

The settings and what each one means are described in [synapse-config](../synapse/synapse-config.md).

## General

- Work directory: where Synapse keeps its working files. The code index has a folder in it for each repository and branch, and runs are recorded under it. Without a choice it is `~/.cache/synapse/work`. The `SYNAPSE_WORK_DIR` variable, when it is set, wins over what is saved here. Running a pipeline from its page needs a work directory; see [Definitions](definitions.md#run-a-pipeline).
- Theme: light, dark, or System, which follows the computer's setting. It is kept in this app only.
- Fonts: the font and the size of the app's text and of the terminals' text, and a scale over both sizes. A font is a list of font names as in CSS, such as `"Fira Code", Menlo`; the first the computer has is used, and the built-in fonts follow it for a character it lacks. Leave it empty, or press the button next to it, for the built-in one. A size is a whole number of pixels: 10 to 32 for the app (18 by default) and 8 to 40 for the terminals (15 by default). The scale, from 50% to 300%, multiplies both, so one number makes everything bigger. Under each font a sample shows the result; the terminal's has aligned columns, so a font that is not monospaced shows as misaligned. A name that holds `;`, braces, `<`, `>`, parentheses or a backslash is refused.
- Default harness: the harness (Claude Code, Codex or OpenCode) that writes a definition or a note when you ask an agent to.
- Default models: the model each harness is asked to use when an agent writes a definition or a note for you. Without one, the harness uses its own. A step of a pipeline names its own model in its definition.
- Default efforts: how much effort each harness's model is asked to put in when an agent runs from the app. Claude and Codex offer a list; for OpenCode it is a variant of the model, typed by name, and needs a default model. A pipeline step takes its effort from the pipeline.
- Definition folders: folders of pipeline definitions besides the default one. Their definitions show in the [Definitions](definitions.md) panel.

## Home

The pipeline, view and report cards of the [Home page](home.md#read-the-pipeline-view-and-report-cards), how often the pipeline cards refresh, and how the two columns share the width. These settings are kept in this app only and are not written to `synapse.conf`.

They are in the app's own settings file, `~/.config/synapse-desktop/config.json`, or under `$XDG_CONFIG_HOME` when that is set. The app reads the file again when it changes, so a card an agent adds there shows on Home without a restart. When the file cannot be read, the app keeps the last good settings and says so in the status bar.

- Refresh Home pipelines every: how many hours pass between two runs of each card's pipeline while the app runs, a whole number from 1 to 168. The default is 2. A result older than this is marked "Stale". Click "Save" to keep a new value.
- Columns: how the two columns of Home share the width: "Equal", "Left wider" (the default) or "Right wider". It is saved as soon as you change it. On a narrow window the columns stand one under the other.
- Home cards: the cards on Home, pipeline, view and report cards alike. Each shows its title, what it shows (such as `view Tasks_Open`), and buttons to edit and remove it. The Status card of a new install is listed here too. "Add a card" opens the card form. Cards you have not placed yet show on Home at the end of the right column, in the order of this list. To place them, [arrange them on Home](home.md#arrange-the-cards) by dragging a card's header, also into the full-width section.

The card form asks for:

- Source: "The result of a pipeline", "A view of the vault" or "A report of the vault".
- Pipeline, for a pipeline card: one of the pipelines in the [Definitions](definitions.md) panel. The app reads it to offer the fields its result declares, so you choose names and do not type them.
- View, for a view card: one of the vault's [views](vault.md#use-views-and-reports). The app offers the fields the view shows, with the note's `path`. A view card has no input and starts no run.
- Report, for a report card: one of the vault's [reports](vault.md#use-views-and-reports). The app offers the fields of the views its sections name, with the note's `path`. A report card is always a list of its rows, grouped under one heading per section, so the form does not ask how to show the result or how to group the rows. It has no input and starts no run.
- Title: the card's title on Home. Its runs are named `Home: ` and the title.
- Section: "Two columns" or "Full width", the part of Home the card shows in. A card you move to the other part goes to its end; for the two columns that is the end of the right one.
- Show the result as: "A list", "Counts" or "The summary, as text". For a list, choose the list field (a view card always lists its rows) and which of its fields give a row's title, the line under it, its link, its badge and its group. "Badge colour from" picks the field that colours the badge. "Second link" picks a field with a second link for each row; it then needs a "Label of the second link" of 1 to 40 characters. "Details, folded" picks a field with a longer text for each row, shown folded under it; it then needs a "Label of the details" of 1 to 40 characters, such as "Last comment". For counts, choose the whole-number fields to show and a label for each; a view card has one, `count`, the number of its rows. "Colour from" under each count picks a text field of the result that colours its tile, or "None". The colour fields hold `good`, `bad`, `warn` or `neutral`.
- The input, when the pipeline declares one, in the same editor as the run dialog.

## Vault

- Vault folder: the vault Synapse reads and writes. Type the path of another folder, or pick one of the recent vaults, and the app says what it finds there: how many notes, whether it has an `Index.md`, and whether it is a git repository. Then use it, add an `Index.md` and use it, or create it, as [Getting started](getting-started.md#choose-the-vault) explains. The path must be absolute.
- Keeping the vault: the settings of how the vault is kept, for example in its own git history.

## Conventions

What Synapse has learned or been told, kept in files on this machine. An agent writes most of it as it works, and you can add an entry or take one out here. Each file is a card; click it to open it. The cards come in three groups:

- Vault: Projects, the projects a task or design note can belong to, and Tag vocabulary, the tags a note may take. The New note page and the note skills read the projects.
- Code graph: the rules the graph is built by, such as which grammar serves each file extension, how a file's namespace and dependencies are found, and which files are left out.
- Prompts: Comment style rules, how comments are to be written in your code, for the agent to follow.

## Code graph

The settings of the code index and the code cache under it: where grammars are kept and how long to wait for one, and whether an edit is checked for stale docstrings. For what the code index is, see [Synapse code index](../synapse/synapse-graph.md).

## Brain

What Synapse remembers by itself, and which parts of it run. [Synapse Brain](../synapse/synapse-brain.md) explains what the parts do, and what the [deep sleep](../synapse/synapse-brain.md#deep-sleep) costs. A part is switched `on` or `off`, except for the daily sleep, where you choose `off`, `light` or `deep`; only `deep` uses a model, and it also keeps where a topic stands up to date [during a session](../synapse/synapse-brain.md#where-a-topic-stands-every-5-turns). The first choice, such as `default (light)`, leaves the setting out of `synapse.conf` and says what applies then. [synapse-config](../synapse/synapse-config.md) says what each setting does.

"Let the icon glow when the brain is used" is about the icon of the [Brain](brain.md) area on the rail. It is on by default, saved as soon as you change it, and kept in this app only. The lines in the list of the brain glow also when it is off.

## Environment

- Environment: variables the app sets for every program it starts, over the ones it was started with. They belong to the app and are not written to `synapse.conf`.
- Variables Synapse reads: each variable, what it does, its default and its value now, with where that value comes from. "Use" puts the variable and its default into the form above, ready to change.

The app takes its `PATH` from your login shell, so that it finds the same programs as your terminal also when you open it from the Dock. It asks the shell each time it starts and keeps the answer, only the `PATH` and no other variable, in `~/.local/share/synapse-desktop/login-path` (under `XDG_DATA_HOME` when that is set). When the shell takes longer than 5 seconds, as it can just after the machine has started, the app opens with the `PATH` it kept. A change to the `PATH` in your shell's start-up files reaches the whole app with its next start. On Windows the app uses the `PATH` it is given.

## Integrations

What each harness, Claude Code, Codex and OpenCode, has of Synapse, and the buttons that install or update it. The page shows the version of Synapse the app has, and one card per harness with what it has now. "Install in all harnesses" asks first, naming the command and what it writes, and then runs it in a terminal tab you can watch and stop. It needs Node and npm.

The app installs the same version it bundles. A version installed another way, by hand with npm or newer or older than the app's, is not supported: the page shows it and offers to replace it. See [Getting started](getting-started.md#install-synapse-into-your-harnesses).

## Terminals

- Start folder: where a new shell starts, unless you type another folder on the Terminals page. Empty is your home folder.

The page also says what a shell tab does: it runs your login shell, and in it `claude`, `codex` and `opencode` load the app's Synapse for that run. See [Terminals](terminals.md).
