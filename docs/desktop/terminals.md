# Terminals

The app hosts terminals: a shell, or Claude Code, Codex or OpenCode started in a folder. A terminal goes on while you look at another page of the app. Open the Terminals page with the prompt icon on the rail.

![The Terminals page, with the Shell card and a card for each harness](img/terminals.png)

## Start a shell

The Shell card starts a shell. "Start in" is the folder it starts in; leave it empty for your home folder. The default folder is set in [Settings](settings.md). Click "New shell". "New shell" on the [Home page](home.md) does the same.

## Start a harness in a folder

Each harness has a card: Claude Code, Codex and OpenCode. A harness that is not installed on this machine says "Not found", with why. Click a card's heading to open or shut it; the app keeps each card as you left it.

The Folders tab lists the folders the harness already works in, the newest first. Click a folder to start the harness there. To start in another folder, type it under "Another folder" and click "Start". A harness may ask whether to trust a folder it has not worked in before.

## Resume a past session

The Sessions tab of a harness card lists its past sessions, the newest first, with their title, folder and when they were used. Click "Resume" to continue a session in the folder it was held in. The Changes sidebar of a resumed session shows what is not committed in that folder, since the session's work is already there.

## Synapse in a harness you start here

A harness started from the app has Synapse, even one where it is not installed. When you type `claude`, `codex` or `opencode` in a shell of the app, or start a harness from its card, the app loads its own Synapse into that session only. Nothing is installed in your home folder. A harness that has Synapse installed, for example from [Integrations](settings.md), is started as it is. To install Synapse for every session, see [Getting started](getting-started.md#install-synapse-into-your-harnesses).

## Work with the terminal tabs

Each session has a tab. Click a tab to show it; the others go on. Double-click a tab to rename it, and the name is kept after the app reloads. Drag a tab, or press Alt with the left or right arrow, to put the tabs in another order. The cross on a tab closes it and ends its session. The plus after the tabs opens another shell.

## Follow what the agent does

Open the Changes sidebar with the icon at the top right. For a harness session it has three tabs:

- Changes: what changed in the session's folder. The bar at the top shows the folder; click + and type another repository to show its changes next to it, as a second group. The cross next to it hides it again.
- Git: the commits of the session.
- Activity: the conversation of the harness, in full: your prompts, its messages and the commands it ran. Click a kind of action, such as Commands, to show only those. "Expand all" opens the output of every command. The files the conversation changed stay at the top while you scroll. Click a file to show only what the conversation did to it; click it again to show everything. The file's current state is in the Changes tab.

The Changes tab compares the folder with how it was when the session started, or, after a switch to another branch, with how it was on the switch; "Not committed" compares it with the last commit instead.

The comparison since the start leaves out what came in from the default branch of the remote `origin`: commits you or the agent pulled, merged, rebased onto or reset to after that point. What remains is the session's own commits and edits, including its edits to a file those commits changed. The sidebar says how many commits it leaves out, as in "Leaving out 2 commits from origin/main", also when no file is left to list. Click the line to show them, each with its short hash, subject, author and time, and click it again to hide them. The list holds the newest 200, and says how many more there are. With several repositories each group has its own line.

The default branch can also go back or be rewritten, as by a force push. Commits your folder still holds are then not taken out of the comparison, so they do not show as the session's changes: only commits your folder let go of, as with a reset, are.

Commits pushed straight to the default branch count as incoming, the session's own too. Nothing is left out, and there is no line:

- under "Not committed";
- in a repository where `origin/HEAD` is not set (`git remote set-head origin --auto` sets it);
- with a git older than 2.38, which cannot do this merge;
- where git's configuration, in any of its files, defines a merge driver (`merge.<name>.driver`), also one no file uses: the merge would run it in your folder;
- when the incoming commits conflict with what the folder held at the point compared with;
- in a partial clone, when comparing needs file contents that were never fetched. The sidebar does not fetch them, though a git that cannot be told not to may;
- when no commit is known for that point.

The Activity tab follows a harness you start from a card, and one you type in a shell. See [Executions](executions.md) for the Changes sidebar in more detail.

A pipeline run that runs in a terminal does not have a tab here: it shows on the run's own page. See [Executions](executions.md).
