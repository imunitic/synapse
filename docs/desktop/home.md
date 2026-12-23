# Home page

Home is where the app opens. It shows what needs you, what is running now, what in the vault waits for a decision, and how the pipelines went. Open it any time with the house icon at the top of the rail.

![The Home page, with the setup check, what needs attention and the vault cards](img/home.png)

The page reads its sources again every 30 seconds, so it stays current while it is open.

## Arrange the cards

The cards under Setup check and Running now sit in two columns, and you can put them in any order, in either column. Drag a card by its header to another place: a line shows where it will land, and it stays there when you let go. Press Escape while dragging to leave the card where it was. A click on a button or a link in the header stays a click.

From the keyboard, each card has a small handle at the start of its header. It shows when you point at the card or move to it with Tab. With the handle focused, the up and down arrow keys move the card within its column, and the left and right arrow keys move it to the other column.

Setup check and Running now always stay at the top and cannot be moved. On a narrow window the two columns show as one list, left column first; there the up and down arrow keys move a card through that list, and the left and right arrow keys do nothing.

The app keeps the arrangement in its settings, so it stays after a restart.

## Fix what is not set up

The Setup check card at the top lists what `synapse doctor` found that is not right on this machine: a harness without Synapse, missing hooks, no vault chosen. Each finding has a label: "Needs doing" for something that stops Synapse from working, and "Worth a look" for a warning.

Each finding has a button that fixes it. Most open the settings page that does it, for example "Install Synapse in a harness" opens Integrations. Some show a command instead, with "Copy" and "Open a shell": the app never runs such a command for you. A warning you do not want to see again has "Dismiss". Click "Check again" after you fixed something. When everything is fine, the card is not shown.

For the same checks on the command line, see [`synapse doctor`](../synapse/cli.md#synapse-doctor).

## See what needs attention

The Needs attention card lists, in groups:

- Waiting for you: an interactive pipeline run that waits for your answer, to [an agent in a step or to an edge that asks to be taken once more](executions.md#answer-an-interactive-step).
- Interrupted runs: runs of the last 30 days whose program is gone, for example after a restart of the machine, with the step each was in. Open one and click "Continue" to [go on with it](executions.md#continue-a-run). A run that another run started is not listed here: it goes on with that run.
- Harnesses: a harness that is broken.
- Runs that went wrong: runs of the last 7 days that failed, with why, and interrupted ones that another run started.

Click an entry to open it: a run opens its page. The refresh button in the card's corner reads everything again now.

## Pick up where you left off

The Continue where you left off card lists the notes you opened in the app lately, and the notes in the vault that were updated last, as the shipped view `Recently_Updated` gives them. Click one to open it. The card is not shown while there is nothing to list.

A note you opened that was renamed or moved since shows under its new name, and a deleted one is left out. The app finds a renamed note by its id, so a note without an id is left out after a rename too.

## Follow what is running

The Running now card lists the pipeline runs that are going, with the step they are on, and the terminals whose program is running. A terminal that has ended is not listed, though its tab stays until you close it. Click a run to open its page, and a terminal to go to its tab. The card is not shown while nothing runs.

## Read the vault cards

Four cards show what in the vault waits for a decision. Each lists the notes of one shipped [view](vault.md#use-views-and-reports), the same as a section of the report Status:

- Ready, not yet compiled: design notes that are ready but have no task note yet.
- Open questions: ready design notes that still have open questions.
- In progress: tasks in progress, with their status.
- Awaiting review: tasks waiting for review.

Click a note to open it. A card reads its view again when Home opens and when a note changes; the refresh button reads it now. They are [view cards](#read-the-pipeline-view-and-report-cards) like any other: you can move, change or remove them on the [Home settings page](settings.md#home).

An app that had the earlier Vault card gets these four cards in its place, once. The earlier vault group of Needs attention is gone too: these cards show the same notes.

## Read the pipelines card

The Pipelines card shows how many pipelines are defined, how the runs of the last 7 days went (completed, failed, interrupted, running), and the latest runs. Click a run to open it. See [Executions](executions.md).

## Read the pipeline, view and report cards

The pipeline, view and report cards are the cards you added on the [Home settings page](settings.md#home). A new one shows at the end of the right column, and you can [move it](#arrange-the-cards) like any other card. A view card shows the rows of one view of the vault, read again each time Home opens and when a note changes; its refresh button reads it now. It starts no run, and a click on a row opens its note. A view card whose view is no longer defined says so, with a button that opens the Home settings page.

A report card shows the rows of one report of the vault in a list. Each section of the report has a heading with its rows under it. A section without rows has no heading. Otherwise a report card works as a view card does: it is read again when Home opens and when a note changes, it starts no run, and a click on a row opens its note. The rest of this section is about pipeline cards.

A pipeline card shows the result of the last completed run of one pipeline, laid out as you chose: a list of rows, counts as tiles, or the run's summary as text. A row can have a link, a badge and a line under its title, and rows can be grouped under headings. A row can also have a second, smaller link with a label of its own, for example a link to the build of a pull request. A row can also have details, a longer text such as the last comment on a ticket: they show folded under the row, and a click on their label opens them. The badge of a row and a count tile can take a colour that the pipeline gives in its result: `good` shows green, `bad` red and `warn` amber. `neutral`, any other word or no value leaves the default colour. The card never shows raw JSON. When part of the result does not fit the view, for example a field the pipeline no longer writes, a line under the card names those fields.

The line under the title says how long ago the result was made. When it is older than the refresh interval, a "Stale" mark shows next to it.

While the app runs, every card starts a run of its pipeline once per refresh interval, two hours unless you set another. The refresh button in the card's corner starts one now. Neither starts a run while the card's last run is still going; the button then shows "Running". The app starts no run when it opens.

Nobody watches a card's run, so it is started as an [unattended run](../synapse/synapse-pipeline.md#runs-without-a-terminal): its steps cannot ask a question, and a run that cannot get its data ends instead of waiting. Give a pipeline for a card a way to fail when its source cannot be reached, so that the card keeps its last rows and does not show an empty list.

When the latest run failed, the card keeps the rows of the last run that worked and shows "The last refresh failed." with "Open the run", which opens that run's page. A card that never ran says so and has the refresh button. A card whose pipeline is no longer defined says so, with buttons that open the Home settings page to edit or remove the card.

The runs are ordinary pipeline runs named `Home: ` and the card's title, so they also show on the [Executions](executions.md) page. Each card's runs work in a scratchpad folder of their own, which the app keeps under the work directory at `home/<card id>`. Removing a card leaves its folder and its runs.

## Start something new

The two buttons at the top right start work from Home. "New shell" opens a shell on the [Terminals](terminals.md) page. "New pipeline" opens an empty pipeline definition to fill in; see [Definitions](definitions.md).
