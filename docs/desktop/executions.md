# Executions

An execution is one run of a pipeline. The Executions panel lists the runs, and each run has a page: where it is on its pipeline, what each step did, and what it changed. Open the panel with the play icon on the rail. To start a run, see [Definitions](definitions.md#run-a-pipeline).

![The Executions panel, with a completed run](img/executions.png)

## Find a run

The panel lists the runs, the newest first. Each row shows the run's name, or its pipeline when it has none, with its status beside it. The line under it has the pipeline (for a named run), when the run started, whether it was interactive or autonomous, and the step it is on. Hover over a row to see the run's id. A run that waits for your answer says "needs you". One that waits for a used-up quota says first in that line [until when](#when-a-quota-is-used-up). The list follows new runs by itself; the refresh button reads it again now. Click a run to open its page.

A run's label is its name when it has one, with the pipeline and the start time under it. A run without a name is labelled with its pipeline and its start time, for example "Develop_Feature · 26 Nov 12:59".

## Name a run

Give a run a name in the run dialog, in "Name (optional)", when you start it; see [Definitions](definitions.md#run-a-pipeline). The name is at most 120 characters. Leave it empty for a run without a name.

To name a run later, or to change its name, click the title of its page. The title becomes a field: type the name and press Enter. Escape, or clicking elsewhere, leaves the name as it was. An empty name removes it. The page shows the name as its title, with the run's id under it.

## Read a run's page

![The page of a completed run](img/execution-page.png)

The page shows, from the top:

- The status of the run and its pipeline. A run that failed says why. A run that is [paused](#pause-a-run) says before which step it holds, and one that [waits for a quota](#when-a-quota-is-used-up) until when.
- The diagram of the pipeline, with the run on it: each box says whether the step is running, done (with the outcome it ended with), failed, interrupted or not reached, and how many times it ran. The edges the run took are marked.
- A handler, a step that runs only when another step fails (see [When a step fails: handlers](../synapse/synapse-pipeline-language.md#when-a-step-fails-handlers)), has a dashed box in a row of its own below the steps. A dashed line joins it to each step whose own `On_Fail` names it. The pipeline's handler, which catches the failures of every other step, says "catches all" in place of lines. A failed step whose failure a handler caught says "failed, caught by" and the handler, for example "failed, caught by Diagnose", and the dashed line the failure took is marked.
- A step that runs another pipeline, a pipeline step (see [Running another pipeline](../synapse/synapse-pipeline-language.md#running-another-pipeline)), has a small pipeline icon before its name. While its child run goes on, a line under the name says where the child is, for example "Build_Task · on Review, visit 2". When the child has ended, it says how, for example "Build_Task · Completed: Built" or "Build_Task · Failed at Review". When the step [chooses its pipeline by a condition](../synapse/synapse-pipeline-language.md#choosing-the-pipeline-by-a-condition), the line starts with the pipeline that was picked, once its child run has started, for example "Small_Fix · on Review · step 2". Hover over the box of such a step to see its cases. Click the line to open the child run's page. When the step failed because its child failed, the reason at the top names the child run, with a link to it. A step with `On_Fail => Continue` goes on to its own session instead, and its line shows the failure.
- A step the run was [continued](#continue-a-run) in is one visit, with the tries from before and after: the diagram counts it once, and Outcomes has one row for it.
- Summary: when the run started and ended, the step it is on and how many steps it ran.
- Questions: what the run asked, in order, each with the step that asked and its answer. The questions of the steps are here, the edges the run waited to take, the commands that ran very long and the requests for more steps. An answer somebody else gave for you, such as an agent that watches the run and answers with `synapse-pipeline answer --by claude`, is marked "answered by claude"; an answer without a mark is your own. A question that was answered in a terminal says so, without the text. A question about a command says "No longer needed" when the command ended, or the agent went on, before anybody answered. A run that asked nothing does not have this part.
- Definitions it ran: the pipeline and the files it used, as they were when the run began, or when it was last [continued](#continue-a-run). Click one to read it. The files may have changed since.
- Outcomes: one row per visit, with its outcome and the step that came next. The row of a visit that failed shows its failure, for example "execution_error: the session failed", and when a handler caught it, "caught by" and the handler, whose row follows as the next visit. The row of a visit to a pipeline step has a line above the step's own outcome: "Child run" with the child run's name or pipeline and how it ended, for example "· Completed: Built". Click it to open the child run's page. Open a row to read what the step reported, from the top: its summary, shown as Markdown; its data; and a "JSON" toggle. Each value of the data is shown by its shape: a text as Markdown; a number, `true`, `false` or `null` as it is; a list as a numbered list; and an object as rows of name and value. A click on a web link (`http` or `https`) in the summary or in a text of the data opens it in the browser; any other address is shown as plain text. Where the pipeline describes a field of the data, point at its name to read the description. Click "JSON" to open the data as a tree whose objects and lists fold; "Copy JSON" beside it copies all of the data, whether the tree is open or not. The newest visit's row is open. A run recorded by an older version of synapse-pipeline shows "not recorded".
- Events: everything the run recorded, in order.

Questions, Definitions it ran, Outcomes and Events fold and open with a click on their title. Their titles show how many rows they have. Questions and Outcomes start open, and the others start folded. The app remembers which ones you opened, on every run.

A child run's page has a line under its title, "Part of" with the run that started it, the step and the visit, for example "Part of Develop · step Build · visit 1". Click it to go back to that run. The parent's page does not show the child's diagram or what its steps did: those are on the child's page.

The page reads the run again while it goes on, so it stays current.

## Follow what the steps did

The Activity tab of the Changes sidebar shows what the agent did in each step of the run. Open the sidebar with the icon at the top right and click "Activity".

The tab has one section per visit to a step, in order, with the step's name and its outcome. A step the run came back to is marked "visit 2", "visit 3" and so on. Click a section's title to open it: it shows the agent's messages and the commands it ran, as the Activity tab of a [terminal session](terminals.md#follow-what-the-agent-does) does, and a section of a step that tried more than once shows each try. A visit without a transcript says "no transcript". A section is read when it is opened.

The step that runs now starts open, shows what the agent has done so far and follows it as it goes; scroll up to read back, and it stops following until you scroll down again. A section you folded stays folded. When the step ends, its section is read once more with the whole of the transcript.

In a visit to a pipeline step, the section says "Running Build_Task" while the child run goes on, with a link to the child's page. When the child has ended, it shows the step's own session, which turns the child's result into the step's outcome.

A file named in a section opens in the Changes tab of the sidebar, at that file. The tab is there for a run that has ended as well, also when its folder is gone.

## Answer a run

A run without a terminal asks you when one of its steps needs you, for example for a decision only you can make or for a command it was not allowed to run. The run then waits as long as it takes. It says "needs you" in the panel and on the [Home page](home.md), and its page says "Waiting for you. Answer it under the run's Activity."

The answer box is in the Activity tab of the Changes sidebar, under the step's conversation. It shows the question, a text box, "Send" and "Open in terminal":

- Type your answer and click "Send". The step's agent carries on with it, in the same conversation, which the Activity tab goes on showing with your answer as a "You" message. The box goes away once the run has your answer.
- "Open in terminal" opens the step's session in the terminal card of the run's page, as if you had started it there. Talk to the agent as long as you like. When it gives the step's result, the terminal closes and the run goes on. If you leave the session first, the run waits for an answer again.

A run without a terminal also waits before it takes an edge with [`Ask`](../synapse/synapse-pipeline-language.md#asking-before-an-edge). The box then shows the step's result, with "Take the edge", which lets the run go on along the edge, and a text box whose "Send" gives the agent instructions: the step carries on with them.

Two more questions have an answer box without "Open in terminal":

- [A command runs very long](../synapse/synapse-pipeline.md#a-command-that-runs-very-long). "Wait longer" lets it go on. "Send" stops it and tells the agent in the text box what to do instead. The box goes away by itself when the command ends first.
- [The run has reached its limit of steps](../synapse/synapse-pipeline.md#more-steps). "Allow more steps" lets it go on. There is no text to send here.

The same works from the command line: `synapse-pipeline answer <id> <text>`, `synapse-pipeline answer <id> --take` and `synapse-pipeline attach <id>`; see [Runs without a terminal](../synapse/synapse-pipeline.md#runs-without-a-terminal). The app shows runs started there too, and you can answer them here.

When a run starts to wait and the app's window is not in front, the app shows a system notification with the run's pipeline, its name and the question. It does so for every run in the work directory, also the ones started on the command line, and also an interactive one. Turn it off with "Notify me when a run waits for me" in [Settings](settings.md). In the desktop app the notification only says which run waits: open it from the Executions panel. In a browser, clicking the notification opens the run's page.

## Answer an interactive step

An interactive run runs in a terminal on its page, under the diagram. It has no tab on the Terminals page. A run that [an agent started](terminals.md#an-interactive-run-an-agent-starts) has its terminal here too. Click in the terminal to type to the agent. "Hide terminal" folds it away, and "Show terminal" brings it back; the session goes on while it is hidden.

When an agent in an interactive step gets stuck, for example on a command it was not allowed to run, it asks in the terminal and waits instead of ending the run. The page then says "Waiting for you.", with what the agent asked, and the run says "needs you" in the panel and on the [Home page](home.md). Answer in the terminal, and the step carries on.

An interactive run also waits between steps, with no agent session open, when an edge with `Max_Extensions` is past its own limit and [asks whether it may be taken once more](../synapse/synapse-pipeline.md#interactive-runs). The page says "Waiting for you.", with the question, and the run says "needs you" the same way. Type `y` or `n` in the run's terminal and press Enter. The app has no buttons for the answer. A long question scrolls in its box above the terminal, and the Home page shows its start.

The child run of an interactive run runs in the same terminal. The terminal stays on the parent's page; the child's page has "Attach terminal" to move it there, with what came before on the screen. The parent's page then says "The terminal is with the child run", with "Open", which opens the child's page, and "Bring back", which moves the terminal back. When the child run ends, the terminal goes back to the parent's page by itself, since the step's own session runs next in it. A child that waits for you says "needs you" as any run does, and the parent's page also says "Waiting for you.", with a link to the page the terminal is on. With nested pipelines, the terminal can be attached on the page of whichever run uses it at the moment.

An interactive run also waits before it takes an edge with [`Ask`](../synapse/synapse-pipeline-language.md#asking-before-an-edge), with the step's outcome, summary and data in the question. Press Enter in the run's terminal to take the edge, or type instructions for the agent and press Enter: the step's session opens again with them, and the step carries on.

## Pause a run

"Pause" at the top of the page holds a run between two steps, for example to change the task before the next step reads it. The step that runs now is not interrupted. The page says "Pausing after the step" with its name until the step has ended, and then "Paused before the step" with the name of the next one. When the step turns out to be the last one, the run completes as usual.

While a run is paused, or about to be, the button is "Resume". Click it to let the run go on, or to take the pause back before the step has ended.

Only the run whose page it is holds. A run that is paused while its child run goes on holds after the step that started the child; to pause the child, use the button on its own page. The runs of a card on the [Home page](home.md) have no "Pause".

The same works from the command line, with `synapse-pipeline pause <id>` and `synapse-pipeline resume <id>`, and the page shows a pause that was asked for there; see [Pausing a run](../synapse/synapse-pipeline.md#pausing-a-run).

## When a quota is used up

A run without a terminal that meets a used-up quota waits until it resets and then goes on, unless it is an unattended run that was not told to wait; see [Quota](../synapse/synapse-pipeline.md#quota). The page and the run's row say "Waiting for the quota until" with the time, and the date when that is not today. Nothing is needed from you. Click "Resume" at the top of the page to try at once, for example after you bought more usage. When the step's session goes on, the Activity tab shows what the run told it as a message of "The run".

## Stop a run

"Stop run" at the top of the page ends a run that goes on. For an interactive run the app asks first, and its terminal closes with it. A run without a terminal can be stopped here only if the app started it. Stop one started on the command line there.

"Stop run" on a child run's page ends only the child. The parent's pipeline step then fails because its child failed, or, with `On_Fail => Continue`, goes on to its own session. "Stop run" on the parent's page ends the parent and its child.

## Continue a run

"Continue" at the top of the page goes on with a run that failed, or that was interrupted because its program is gone, for example after a restart of the machine. The run goes on from the step it was in: the steps it has finished are not repeated, and it keeps its id, its name and its record. Nothing in its folder is undone, so what the failed or interrupted try changed is still there. The [Home page](home.md#see-what-needs-attention) lists the runs that were interrupted.

The definitions are used as they are now, so you can correct a prompt or a time limit first. Steps and edges must be the same as before; otherwise the run cannot be continued.

The run goes on without a terminal, also when it ran in one before. When a step needs you, [answer it](#answer-a-run) in the Activity tab. The app started it, so "Stop run" stops it. A run that waited for your answer when it was interrupted asks again.

While the run starts, the button is disabled. When it cannot be continued, the error line at the top of the page says why, and its record stays as it was.

There is no "Continue" while a terminal of the app still runs the run, or the run that started it. The runs of a card on the [Home page](home.md) have none either.

The same works from the command line, with `synapse-pipeline run --continue <id>`; see [Continuing a run](../synapse/synapse-pipeline.md#continuing-a-run).

## Restart a run

A restart starts a new run like an earlier one, from its first step. To go on with a run that failed or was interrupted, [continue it](#continue-a-run). Only a run that is completed, failed or interrupted can be restarted, in two places:

- Its page: "Restart" at the top, between "Continue", when the run has it, and "Delete". It starts the new run at once.
- Its row in the Executions panel: the play button before the bin, "Restart this run". It asks first, under the row. Click "Restart" to start the new run, or "Cancel" to start nothing. The row of a running run shows the button disabled, as does every row while you select runs.

The new run takes the pipeline, the input, the folder, the name and the harness, model and effort chosen in the run dialog, if any, of the old one. It runs from the first step with the definitions as they are now, and has an id and a record of its own. Nothing of the old run is continued, and its record stays. It starts as a run from the [run dialog](definitions.md#run-a-pipeline) does: in a terminal when the pipeline can run in one, and without one otherwise. The app then shows the new run.

While a restart is starting, the run's restart buttons are disabled. A run that cannot start says why, and nothing is started. Where the reason shows depends on what refuses the run:

- The check before the start, for example because the pipeline is gone or its input no longer fits it, and anything that refuses a run without a terminal, such as a folder that is gone: the error line at the top of the run's page and a box under the run's row in the panel. The reason is still there when you come back to them later, until you click "Close" under the row or press a restart button again.
- The start of an interactive run in its terminal, for example because the folder is gone: only the "Starting run" page.

## Delete runs

Deleting a run removes its record: its transcripts, patches and outcomes. The changes it made in the repository stay. A running run cannot be deleted. The app asks before it deletes anything, and it cannot be undone. When a run cannot be deleted, the app names it and says why: in a line above the list when you deleted from the list, and in the error line at the top of the page when you deleted from the run's page.

- One run: point at its row and click the bin, "Delete this run". Or click "Delete" at the top of its page, which closes the page.
- Several runs: click "Select" at the top of the panel. Each row gets a box to tick, which is how you choose a run: meanwhile the rest of the row and its buttons are disabled. A running run cannot be ticked. "Select all" ticks every run that is not running, and clears them all when all are ticked. "Delete N" deletes the ticked runs. "Cancel", or Escape, leaves without deleting.
- Old runs: click "Clean up" at the top of the panel. Choose "Older than" and a number of days, typed or set with "1 day", "7 days" or "30 days". Or choose "Every finished run"; an interrupted run is kept until it is 30 days old. The dialog lists the runs that will be removed, or says "Nothing to remove.". "Remove" removes them. The app remembers the number of days for the next time.

Tabs of deleted runs close.

## Review what a run changed

Open the Changes sidebar with the icon at the top right. The number on the icon is how many files changed. A file named in the [Activity tab](#follow-what-the-steps-did) opens the sidebar at that file.

![The Changes sidebar, showing the files a run changed and the diff of one of them](img/changes-sidebar.png)

**When the run has ended**, completed or failed, the sidebar shows what it changed in its folder from its start to its end, committed or not. The run saves this in its record, so it stays the same whatever happens to the folder afterwards, and can be read when the folder is gone. The files are listed by folder, with the lines added and removed. Click a folder to shut or open it. Click a file to show its diff. Commits that were pulled or made by hand in the folder during the run are part of it; work that was not committed before the run is not.

**While the run goes on**, the sidebar shows the run's folder as it shows the folder of a [terminal session](terminals.md#follow-what-the-agent-does), in two tabs:

- Changes: what is not committed in the folder, which is how it differs from its last commit, new files included. A new file is a row that you open to read its content.
- Git: the commits of the branch a repository is on, newest first: the run's folder, or another repository you choose in the bar. Click a commit to see what it changed. To search the commits, type in the box above the list and press Enter; empty the box to bring back the list. [Terminals](terminals.md#follow-what-the-agent-does) says what a search finds.

In both tabs the code of a diff is coloured, and a click on a line opens the whole file, as in a [terminal session](terminals.md#follow-what-the-agent-does); the saved changes of a run that has ended show only the diff, without colours.

The bar at the top shows the folder, which at first is the run's folder. A step can move its work elsewhere, such as into a new worktree: click the path, type another folder of a git repository and click the check mark beside it, or press Enter. The sidebar then shows that folder in place of the run's own. Click + and type another repository to show its changes next to it, as a group of its own. Each repository added has a row of the bar with its path and, once its changes are read, the branch it is on: click the path to type another folder in its place, press Escape to leave it as it was, and click the cross on the row to hide that repository again. In the Git tab, with more than one repository in the bar, each row has a check mark button that chooses whose commits show; the first row's folder is chosen until another is, and again when the chosen one is removed. Going to another repository closes the open commit and clears the search. All this changes only what is shown, not where the run works, and is forgotten when the app quits.

A run that saved nothing, such as one that was killed, is shown in the same way.

Comments on lines are for a terminal session only. To comment on what a run changed, open the Changes sidebar of the terminal session you work in.

On the command line, `synapse-pipeline changes` prints what each step changed, from the run's record; see [synapse-pipeline](../synapse/synapse-pipeline.md).
