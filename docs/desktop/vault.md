# Vault and notes

The vault is the folder of Markdown notes that Synapse reads and writes: designs, tasks, research and what agents have learned. The Vault area lets you browse and read every note, shows the vault's views and reports, and has an agent write or change a note for you. Open it with the vault icon on the rail. To choose the vault, see [Getting started](getting-started.md#choose-the-vault).

The side panel has three lists, chosen at its top: Notes, the notes of the vault, Views, its views and reports, and Schemas, the note schemas.

![The report Status, with the views and reports in the side panel](img/vault.png)

## See what needs a decision

The report Status lists the notes that wait for a person, in five sections: design notes still being discussed, design notes that are ready but not yet turned into a task, ready designs with open questions, tasks in progress and tasks waiting for review. Open it from Views in the side panel. Each section shows how many notes it holds, and a click on its title folds it. Click a note to open it. The [Home page](home.md#read-the-vault-cards) shows the report as a card.

Status is shipped with Synapse. To change it, copy it to the vault; see [Use views and reports](#use-views-and-reports).

## Browse and search the notes

The side panel shows the vault as a tree of folders. Click a folder to open or shut it, and click a note to open it in a tab.

The buttons above the tree sort the notes inside each folder. "Updated" puts the newest first, and "Name" puts them from A to Z; the arrow next to them turns the order round. Notes without an update time come after the others, by name. Folders stay first and in name order, and a folder's Index and README stay at its top. The app remembers the sort you chose; until you choose one, the newest notes come first.

A note that has an id, a status or an update time shows them on a second, muted line under its name, for example `synapse-172 · DONE · 3 days ago`. The id and the status are where the note's schema keeps them, so a note kind of your own with an id field named `ref` shows that, and a design note shows the status from its Status section. Hold the pointer over the time to see the exact time the note was updated. A note with none of these stays one line.

Type into "Search the notes" and the search starts as soon as you stop typing; Enter starts it at once. Clear the field to go back to the tree.

An id matches in any case and by its number alone: `synapse-035`, `SYNAPSE-035` and `035` all find the note `synapse-035`. When two projects have a note with the same number, both are found.

The results come in up to three groups, in this order: "Id matches", the notes whose id is what you typed; "Exact matches", the notes that have the words; and "Related", notes about the same thing. A note shows only in the first group it belongs to, and an empty group is left out. Each result shows the note's id, status and update time under its name. If one of the searches fails, its group shows why and the other groups still show.

## Read a note

![A design note, with its properties and its sections](img/note.png)

A note's page shows, from the top:

- The folder the note is in, and its title.
- Properties: the note's id, status, when it was updated, and its tags. Click the box to see every property.
- The text of the note. A link to another note opens that note; a link to a note that does not exist is greyed out. A click on a web link (`http` or `https`) opens it in the browser; any other address is shown as plain text.
- The images the note links with a relative link into the vault, such as `![alt](../assets/name.png)`: PNG, JPEG, GIF or WebP, up to 10 MB each. An image that is missing shows its alt text and "image not found". Click an image to see it over the whole window, as large as fits and never larger than it is; click it again for its full size, with scrolling. Escape, Close or a click beside it closes it.
- Links: the notes this note links to. Linked from: the notes that link to it.

"Wide" lets the note use the full width of the page. Each note keeps its own choice. The copy button copies the note's id, to paste in a prompt or a commit; it is there only for a note with a schema and an id. The refresh button reads the note again; the page also does this by itself when the note changes on disk.

Point at a code block to show its copy button, in the top right corner; on a touch screen it always shows. It copies the whole block, without a line break at the end, so a command pasted in a terminal waits for Enter. Code blocks in run results and on Home cards have it too.

To search a note, press Cmd+F on macOS, Ctrl+F elsewhere. A search box opens at the top of the page and stays there as you scroll. Type to mark every match, whatever its case, in all the text the page shows. The first match on screen or below it is shown first, and the box says which of how many it is. Enter, or the down arrow, goes to the next match; Shift+Enter, or the up arrow, to the one before. A match in the folded properties opens them. Escape closes the box.

A task note has a check beside its title, "Mark as done". Only a person sets a task to DONE: an agent that changes a note is told never to do it. Press the check again to put back the status it had.

## Jump to a section with the Outline

Open the sidebar with the icon at the top right. On a note's page the sidebar is the Outline: the note's headings, nested.

![A research note with the Outline sidebar open](img/note-outline.png)

Click a heading to scroll the note to it. Drag the sidebar's left edge to make it wider or narrower.

## Comment on a note and send the comments to an agent

You can comment on a section of a note and have an agent work the comments in. This is how you review a note an agent wrote.

1. Click "Comment" beside a heading in the Outline, or beside the heading in the note. A comment box opens. Write the comment and click "Save", or press Cmd+Enter (Ctrl+Enter on Windows and Linux). Esc or "Cancel" drops it.
2. The comments gather at the bottom of the Outline, with their number. Click the number to list them. Each comment can be edited or removed, and a click on its section scrolls the note to it. A comment whose section is no longer in the note says so. The comments stay when the page is reloaded, but not when the app is closed.
3. Click "Send to agent". One agent run changes the note to answer all the comments. The note's page then shows what the change did, as below. The comments that were sent are removed once the note has changed. If the run fails, they all stay and the sidebar says why.

To comment on a piece of the text, select it in the note and click the "Comment" button that shows under it. The box shows what you selected, and the comment joins the same review with that quote and the heading it is under. The agent gets both, and is told to change the quoted text and nothing else that the comment does not ask for. In the list, each such comment shows its quote and says when that text is no longer in the note.

The box of a selection also has "Send now", or press Cmd+Shift+Enter (Ctrl+Shift+Enter on Windows and Linux). It starts an agent run on the note with that comment only, with the harness, model and effort chosen for the review, and leaves the other comments where they are. The note's page shows the run and, after it, what the change did. If the run fails or you stop it, the comment is added to the review and the sidebar says why. "Send now" is disabled while a run on the note is in progress.

"Discard" removes all the comments. A note under `synapse/<repo>@<branch>/`, left in a vault by the code graph Synapse no longer builds, has an outline but takes no comments, and two sibling headings with the same title take none either. A comment on text selected under one of those two is filed under the nearest heading above them that has a title of its own.

## Change a note with an agent

Click the pencil beside the note's title. Write what should change, for example "tick the first item and add a note about why", choose the harness and the model, and click "Change the note". The agent changes only this note, with Synapse's skills, and nothing is asked of you while it works.

While it works, a line says which harness it is, for how long it has worked and what it does now. "Show activity" lists what it has done. "Stop" ends the run.

`synapse` refuses the run a write, rename or delete of any other note; reading them stays open. The run that sends review comments is held to its note in the same way. An agent that edits vault files with its own file tools is not stopped by this. The restriction needs a `synapse` release that has the `SYNAPSE_VAULT_ONLY_NOTE` setting; an older one refuses nothing.

When the agent is done, the note is read again, and a card says what the change did: how many lines were added and removed. "Show what changed" shows the lines. "Undo" puts the note back as it was; it refuses if the note was changed again since. If the agent moved other notes, which it was told not to, the card names them.

A note under `synapse/<repo>@<branch>/` has no pencil either. Such notes are what the old code graph wrote, and nothing reads them any more.

## Make a new note

Click the plus at the top of the side panel. Choose the kind of note:

- Note: any note to keep, such as research, an idea or something learned.
- Task note: a tracked task, with a status and a checklist.
- Design note: a design discussion, written down as it stands.

A task or design note belongs to a project. Choose one of the projects in the list, add a new one there, or leave "Let the agent decide" and the agent picks one of the projects that exist. The agent never adds a project itself.

Describe the note, choose the harness and the model, and click "Write the note". The agent writes it with Synapse's note skills: it picks the folder, adds tags and links to the notes that exist. Nothing is asked of you while it works, and "Stop" ends it with no note written. The note opens when it is written. If the agent could not write it, the page says why and keeps what you typed.

## Use views and reports

A view is a saved question about the vault: which notes it takes, which of their fields it shows, in what order and how many. A report is a named set of views, each shown as a section with a title. Both are written in the language of `.synapse` files.

Click Views at the top of the side panel to list them: the reports first, then the views. Each has a line on what it is for and a mark that says where it comes from: "shipped", shipped with Synapse, or "vault", written in the vault's own `.synapse/views/` or `.synapse/reports/` folder. A view or report in the vault takes the place of a shipped one with the same name.

Click one to open its page. A view shows its rows as a table, one column for each field it shows. A report shows each section in a card of its own, with its rows. Click a row to open its note. The page reads the vault again when a note changes.

A shipped view or report can only be read. "Copy to the vault" writes it into the vault's folder, and the copy then takes its place, ready to change.

A view or report in the vault has Edit and Delete:

- Edit opens its text in an editor, with the language reference beside it: the shape and the attributes a view or a report takes, and how the patterns of a rule are written. As you type, the text is checked, and each problem is listed under the editor and marked where it is. Under them, Preview shows the rows the text gives now. "Save" is ready once the text has no problems; "Cancel" leaves the file as it was.
- Delete asks first. When reports use the view, the question names them.

"New view" and "New report" at the top of the list open an empty one in the same editor. Write it there, or describe it under "Describe what it should do", choose the harness and the model, and click "Build": the text the agent writes replaces what is in the editor, and undo brings back what was there. The name is in the text, and the page says the file it is saved as. A new one with the name of a shipped one takes its place; one with the name of a view or report already in the vault is refused.

## Make note schemas

A note schema says what a kind of note must have: its properties, its sections and the rules a note of that kind is checked against. A note that declares a schema in its `schema` property is checked against it every time it is written. Synapse ships three schemas, for notes, design notes and task notes, and a vault can have schemas of its own, for kinds such as meeting notes, in its `.synapse/schema/` folder.

Click Schemas at the top of the side panel to list them. Each row shows the kind, the version, where it comes from, "shipped" or "vault", and how many notes declare it. A schema in the vault that uses the id of a shipped one cannot be used, and its row says so: copy the shipped schema under a kind of your own instead.

Click a schema to open its page. It shows:

- The schema's text.
- What it says in words: its properties and their rules, its sections, its checks and lints by name, and which property holds a note's id and its status.
- Its health: how many of the notes that declare it pass, and each note that fails, with its first problem. Click a failing note to open it. This checks every note of the vault, so it comes a moment after the rest of the page.
- "Language reference", folded, below the text: the shape of a schema, its parts with their attributes, and how the patterns of a check or a lint are written: each form with an example, the operators and the names. It is under the editor too, and there also for an override.

"New note of this kind" has an agent write a note of that kind. Describe the note, choose the harness and the model, and start it. The agent starts from the schema's outline of a note, fills it from your description and writes it through Synapse, so the schema checks it.

The text of a shipped schema cannot be edited, but a vault can change it with an override, a file in its `.synapse/schema-overrides/` folder that names only the parts it changes. Click "Change with an override" at the top of the shipped schema's page. The editor starts with an empty override of that schema, with the names of its properties, sections, checks and lints as comments inside, to copy from. It is checked as you type, like a schema, and "Save" writes it. Once the vault has an override, the Schemas list marks the schema "overridden", and its page says what it asks for and its health with the override applied. An Override section on the page shows the override's file, each part it changes with what it sets, such as `Lint No_Hard_Wrap: Severity Error`, and its text. "Edit the override" opens it in the editor again. "Delete the override" asks first, then removes the file, and the shipped schema is used as it is again.

A schema in the vault has Edit and Delete:

- Edit opens its text in an editor. As you type, the text is checked, and each problem is listed under the editor by its line and marked where it is. "Save" is ready once the text has no problems; "Cancel" leaves the file as it was. "Revise with an agent" takes what should change, and the agent's text replaces what is in the editor, unsaved.
- Delete asks first, and says how many notes declare the schema.

"New schema" at the top of the list asks for the kind, in lower case words joined by `-`, such as `meeting-note`. Both "Write by hand" and "Build with an agent" first write a starting schema `{kind}/v1` into the vault's `.synapse/schema/` folder, so the schema exists from that moment, and the page shows where it was written. "Write by hand" then opens the starting schema in the editor. "Build with an agent" takes a description of the notes, and the agent writes the schema into the editor, unsaved. Either way, the changes in the editor are saved only when you click "Save", and "Keep the starting text" leaves the starting schema as it was written.

## Learn more

The notes, their folders and their kinds are described in [Synapse Vault](../synapse/synapse-vault.md). The properties each kind of note has, the language of schemas and how to make one on the command line are described in [the note schema](../synapse/synapse-note-schema.md). The language of views and reports, and how to run them on the command line, are described in [Views and reports of the vault](../synapse/synapse-vault-views.md). The vault folder and how the vault is kept are set in [Settings](settings.md#vault).
