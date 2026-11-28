# Executions

An execution is one run of a pipeline. The Executions panel lists the runs, and each run has a page: where it is on its pipeline, what each step did, and what it changed. Open the panel with the play icon on the rail. To start a run, see [Definitions](definitions.md#run-a-pipeline).

![The Executions panel, with a completed run](img/executions.png)

## Find a run

The panel lists the runs, the newest first. Each row shows the run's name, or its pipeline when it has none, with its status beside it. The line under it has the pipeline (for a named run), when the run started, whether it was interactive or autonomous, and the step it is on. Hover over a row to see the run's id. A run that waits for your answer says "needs you". The list follows new runs by itself; the refresh button reads it again now. Click a run to open its page.

A run's label is its name when it has one, with the pipeline and the start time under it. A run without a name is labelled with its pipeline and its start time, for example "Develop_Feature · 26 Nov 12:59".

## Name a run

Give a run a name in the run dialog, in "Name (optional)", when you start it; see [Definitions](definitions.md#run-a-pipeline). The name is at most 120 characters. Leave it empty for a run without a name.

To name a run later, or to change its name, click the title of its page. The title becomes a field: type the name and press Enter. Escape, or clicking elsewhere, leaves the name as it was. An empty name removes it. The page shows the name as its title, with the run's id under it.

## Read a run's page

![The page of a completed run](img/execution-page.png)

The page shows, from the top:

- The status of the run and its pipeline. A run that failed says why.
- The diagram of the pipeline, with the run on it: each box says whether the step is running, done (with the outcome it ended with), failed, interrupted or not reached, and how many times it ran. The edges the run took are marked.
- Summary: when the run started and ended, the step it is on and how many steps it ran.
- Definitions it ran: the pipeline and the files it used, as they were when the run began. Click one to read it. The files may have changed since.
- Outcomes: one row per visit, with its outcome and the step that came next. Open a row to read what the step reported: its summary, the problems a review listed, and its data as a tree that you can fold and copy. When the step declares its data, the row names each declared field the data holds, with its description. The newest visit's row is open. A run recorded by an older version of synapse-pipeline shows "not recorded".
- Trace: each visit to a step, in order, with its outcome and the step that came next. "Activity" opens what the agent did in that visit: its messages and the commands it ran.
- Events: everything the run recorded, in order.

Outcomes, Trace and Events fold and open with a click on their title. Their titles show how many rows they have. Outcomes starts open, and Trace and Events start folded. The app remembers which ones you opened, on every run.

The page reads the run again while it goes on, so it stays current.

## Follow a running step

A run without a terminal shows a "Running:" card with the step that runs now. The card shows what the agent has done so far and follows it as it goes; scroll up to read back, and it stops following until you scroll down again. When the step ends, the card goes, and the step is in the Trace.

## Answer an interactive step

An interactive run runs in a terminal on its page, under the diagram. It has no tab on the Terminals page. Click in the terminal to type to the agent. "Hide terminal" folds it away, and "Show terminal" brings it back; the session goes on while it is hidden.

When an agent in an interactive step gets stuck, for example on a command it was not allowed to run, it asks in the terminal and waits instead of ending the run. The page then says "Waiting for you.", with what the agent asked, and the run says "needs you" in the panel and on the [Home page](home.md). Answer in the terminal, and the step carries on.

## Stop a run

"Stop run" at the top of the page ends a run that goes on. For an interactive run the app asks first, and its terminal closes with it. A run without a terminal can be stopped here only if the app started it, which it does for a pipeline that cannot run in a terminal. Stop one started on the command line there.

## Delete runs

Deleting a run removes its record: its transcripts, patches and outcomes. The changes it made in the repository stay. A running run cannot be deleted. The app asks before it deletes anything, and it cannot be undone. When a run cannot be deleted, the app names it and says why: in a line above the list when you deleted from the list, and in the error line at the top of the page when you deleted from the run's page.

- One run: point at its row and click the bin, "Delete this run". Or click "Delete" at the top of its page, which closes the page.
- Several runs: click "Select" at the top of the panel. Each row gets a box to tick; clicking a row ticks it. A running run cannot be ticked. "Select all" ticks every run that is not running, and clears them all when all are ticked. "Delete N" deletes the ticked runs. "Cancel", or Escape, leaves without deleting.
- Old runs: click "Clean up" at the top of the panel. Choose "Older than" and a number of days, typed or set with "1 day", "7 days" or "30 days". Or choose "Every finished run"; an interrupted run is kept until it is 30 days old. The dialog lists the runs that will be removed, or says "Nothing to remove.". "Remove" removes them. The app remembers the number of days for the next time.

Tabs of deleted runs close.

## Review what a run changed

Open the Changes sidebar with the icon at the top right. The number on the icon is how many files changed. A file named in a visit's Activity opens the sidebar at that file.

![The Changes sidebar, showing the files a run changed and the diff of one of them](img/changes-sidebar.png)

The sidebar shows what the run changed in the folder it works in, from the start of the run to its end, [leaving out the commits that came in](#commits-that-came-in) from the default branch. While the run goes on, it shows the folder as it is now; "Refresh" reads it again. The files are listed by folder, with the lines added and removed. Click a folder to shut or open it. Click a file to show its diff. A new file is a row that you open to read its content.

The bar at the top shows the folder you are looking at, which at first is the run's folder. A step can move its work elsewhere, such as into a new worktree: click the path and type another folder of a git repository (its root). The sidebar then shows that folder in place of the run's own, and the app keeps your choice for the run. The folder is compared from its last commit when you first move to it, so work that is not committed at that time shows, and work committed before it does not. A repository you added with + (see below) is different: moving to it shows it in place of the run's own, takes it off the added repositories, and keeps the start it has. To see the recorded changes again, type the run's own folder. Only the view moves: the run's record and `synapse-pipeline changes` hold the changes of the run's own folder only.

A run can also change more than one repository. Click + and type another repository to add it to the run. The sidebar then shows one group per repository, with its name, how many files changed and the lines added and removed; click a group to shut or open it. An added repository is compared from its last commit at the time you added it, or, if you moved to it earlier, at the time you first did. The cross next to an added repository removes it.

For a folder you moved to and for an added repository, the app takes the end when the run ends. If you are not looking at the run's page then, it takes it the next time you do, so what changed in between is included. On a run that has already ended, the end is the folder as it is when you first move to it or add it.

An ended run that has no end snapshot, for example one that was stopped, is shown live: the sidebar says so, and shows the folder as it is now.

### Commits that came in

A pull or a merge during a run brings in commits that no step made. The sidebar leaves out what came in from the default branch of the remote `origin`: commits pulled, merged, rebased onto or reset to between the start of the run and its end, or until now while the run goes on or is shown live. What remains is the run's own commits and edits, including its edits to a file those commits changed. For a folder you moved to and for an added repository it counts from the start of that folder. The number on the icon counts the same files.

The sidebar says how many commits it leaves out, as in "Leaving out 2 commits from origin/main", also when no file is left to list. Click the line to show them, each with its short hash, subject, author and time, and click it again to hide them. The list holds the newest 200, and says how many more there are. With several repositories each group has its own line.

The default branch can also go back or be rewritten, as by a force push. Commits the folder still holds are then not taken out of the comparison, so they do not show as the run's changes: only commits the folder let go of, as with a reset, are. For an ended run this is judged from the files at its end: a run that itself took out what those commits added counts as having let go of them. Where those files have the lines in another way, the commits count as let go of if the files hold what the branch added by the end, as after a reset to a rewritten branch; otherwise, also when the branch only went back, nothing is moved.

Commits pushed straight to the default branch count as incoming, those the run pushed too. Nothing is left out, and there is no line:

- in a repository where `origin/HEAD` is not set (`git remote set-head origin --auto` sets it);
- with a git older than 2.38, which cannot do this merge;
- where git's configuration, in any of its files, defines a merge driver (`merge.<name>.driver`), also one no file uses: the merge would run it in your folder;
- when the incoming commits conflict with what the folder held at the start;
- in a partial clone, when comparing needs file contents that were never fetched. The sidebar does not fetch them, though a git that cannot be told not to may;
- when the commit at the start or at the end is not known, as in a record without these commits.

The recorded step patches and `synapse-pipeline changes --step` hold what happened in the folder while each step ran, incoming commits included.

A run's page has only its changes: the Git and Activity tabs are there for a terminal session, and so are comments on lines. To comment on what a run changed, open the Changes sidebar of the terminal session you work in. See [Terminals](terminals.md#follow-what-the-agent-does).

On the command line, `synapse-pipeline` shows the same record of a run; see [synapse-pipeline](../synapse/synapse-pipeline.md).
