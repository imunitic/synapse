# Home page

Home is where the app opens. It shows what needs you and what is running now, and under that the cards you choose: notes of the vault and results of pipelines. On a new install that is one card with the notes that wait for a decision. Open it any time with the house icon at the top of the rail.

![The Home page, with the setup check, a card over the full width and two columns under it](img/home.png)

The page reads its sources again every 30 seconds, so it stays current while it is open.

## Arrange the cards

Home has a section over the full width and two columns under it. Every card in them is one you can move, change or remove. Drag a card by its header to another place, in the full-width section or in either column. While you drag, a dashed outline shows each of the three places, also an empty one, and a line shows where the card will land. It stays there when you let go. Press Escape while dragging to leave the card where it was. A click on a button or a link in the header stays a click. While the full-width section holds no card, it takes no room and shows only during a drag.

From the keyboard, each card has a small handle at the start of its header. It shows when you point at the card or move to it with Tab. With the handle focused, the up and down arrow keys move the card within its section or column. Up from the top of a column moves it to the end of the full-width section, and down from the end of the full-width section moves it to the top of the left column. The left and right arrow keys move a card to the other column; they do nothing in the full-width section.

You can also choose the section in the card's form, and how the two columns share the width, on the [Home settings page](settings.md#home).

On a narrow window the two columns show as one list under the full-width section, left column first. There the up and down arrow keys move a card through that list too, and the left and right arrow keys do nothing.

Setup check, Needs attention and Running now always stay at the top and cannot be moved. Each shows only when it has something to say.

The app keeps the arrangement in its settings, so it stays after a restart. When you remove every card, Home says so, with a link to the settings page where you add one.

## Fold a card

Click the title of a card, or the arrow in front of it, to fold the card to one line. Click again to open it. A folded card still says how many rows it has, and whether its result is stale, its run is going or something went wrong. Its refresh button stays, and it is refreshed as before.

The app remembers for each card whether it is folded, also after a restart and when you move or rename the card. This is kept on this computer and not in the settings. Setup check and Needs attention cannot be folded.

## Fix what is not set up

The Setup check card at the top lists what `synapse doctor` found that is not right on this machine: a harness without Synapse, missing hooks, no vault chosen. Each finding has a label: "Needs doing" for something that stops Synapse from working, and "Worth a look" for a warning.

Each finding has a button that fixes it. Most open the settings page that does it, for example "Install Synapse in a harness" opens Integrations. Some show a command instead, with "Copy" and "Open a shell": the app never runs such a command for you. A warning you do not want to see again has "Dismiss". Click "Check again" after you fixed something. When everything is fine, the card is not shown.

For the same checks on the command line, see [`synapse doctor`](../cli/cli.md#synapse-doctor).

## See what needs attention

Needs attention is a notice at the top of the page. It shows only when there is something to look at, or when the app could not read the runs, the harnesses or its settings. It lists, in groups:

- Waiting for you: an interactive pipeline run that waits for your answer, to [an agent in a step or to an edge that asks to be taken once more](executions.md#answer-an-interactive-step).
- Interrupted runs: runs of the last 30 days whose program is gone, for example after a restart of the machine, with the step each was in. Open one and click "Continue" to [go on with it](executions.md#continue-a-run). A run that another run started is not listed here: it goes on with that run.
- Harnesses: a harness that is broken.
- Runs that went wrong: runs of the last 7 days that failed, with why, and interrupted ones that another run started.

Click an entry to open it: a run opens its page. The refresh button in the notice's corner reads the runs and the harnesses again now.

## Follow what is running

The Running now card lists the pipeline runs that are going, with the step they are on, and the terminals whose program is running. A terminal that has ended is not listed, though its tab stays until you close it. Click a run to open its page, and a terminal to go to its tab. The card is not shown while nothing runs.

## Read the vault cards

A new install starts with one card, Status, in the full-width section. It shows the shipped [report](vault.md#use-views-and-reports) Status: the notes in the vault that wait for a decision, under up to five headings.

- Discussing: design notes still being discussed.
- Ready, not yet compiled: design notes that are ready but have no task note yet.
- Open questions: ready design notes that still have open questions.
- In progress: tasks in progress, with their status.
- Awaiting review: tasks waiting for review.

Click a note to open it. The card reads the report again when Home opens and when a note changes; the refresh button reads it now. It is a [report card](#read-the-pipeline-view-and-report-cards) like any other: you can move, change or remove it. While no vault is chosen, it says "No vault is chosen."

An app that was set up earlier keeps the cards it has, for example one card for each of these five lists. To get the Status card there, add a card over the report `Status` on the [Home settings page](settings.md#home).

To see the notes that were updated last, add a card over the shipped view `Recently_Updated`. The pipeline runs are listed in the [Executions](executions.md) panel.

## Read the pipeline, view and report cards

You add pipeline, view and report cards on the [Home settings page](settings.md#home). A new one shows at the end of the right column unless you choose the full width in its form, and you can [move it](#arrange-the-cards) like any other card. A view card shows the rows of one view of the vault, read again each time Home opens and when a note changes; its refresh button reads it now. It starts no run, and a click on a row opens its note. A view card whose view is no longer defined says so, with a button that opens the Home settings page.

A report card shows the rows of one report of the vault in a list. Each section of the report has a heading with its rows under it. A section without rows has no heading. Otherwise a report card works as a view card does: it is read again when Home opens and when a note changes, it starts no run, and a click on a row opens its note.

In the full-width section a card shows the sections of a report, or the groups of a list, side by side in as many columns as fit. A short section can stand below another one, so that a long section leaves no gap. In a column, and on a narrow window, they stand one under another.

The rest of this section is about pipeline cards.

A pipeline card shows the result of the last completed run of one pipeline, laid out as you chose: a list of rows, counts as tiles, or the run's summary as text. A row can have a link, a badge and a line under its title, and rows can be grouped under headings. A row can also have a second, smaller link with a label of its own, for example a link to the build of a pull request. A row can also have details, a longer text such as the last comment on a ticket: they show folded under the row, and a click on their label opens them. The badge of a row and a count tile can take a colour that the pipeline gives in its result: `good` shows green, `bad` red and `warn` amber. `neutral`, any other word or no value leaves the default colour. The card never shows raw JSON. When part of the result does not fit the view, for example a field the pipeline no longer writes, a line under the card names those fields.

The line under the title says how long ago the result was made. When it is older than the refresh interval, a "Stale" mark shows next to it.

While the app runs, every card starts a run of its pipeline once per refresh interval, two hours unless you set another. The refresh button in the card's corner starts one now. Neither starts a run while the card's last run is still going; the button then shows "Running". The app starts no run when it opens.

Nobody watches a card's run, so it is started as an [unattended run](../cli/synapse-pipeline.md#runs-without-a-terminal): its steps cannot ask a question, and a run that cannot get its data ends instead of waiting. Give a pipeline for a card a way to fail when its source cannot be reached, so that the card keeps its last rows and does not show an empty list.

When the latest run failed, the card keeps the rows of the last run that worked and shows "The last refresh failed." with "Open the run", which opens that run's page. A card that never ran says so and has the refresh button. A card whose pipeline is no longer defined says so, with buttons that open the Home settings page to edit or remove the card.

The runs are ordinary pipeline runs named `Home: ` and the card's title, so they also show on the [Executions](executions.md) page. Each card's runs work in a scratchpad folder of their own, which the app keeps under the work directory at `home/<card id>`. Removing a card leaves its folder and its runs.

## Start something new

The two buttons at the top right start work from Home. "New shell" opens a shell on the [Terminals](terminals.md) page. "New pipeline" opens an empty pipeline definition to fill in; see [Definitions](definitions.md).
