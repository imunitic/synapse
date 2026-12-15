# Terminals

The app hosts terminals: a shell, or Claude Code, Codex or OpenCode started in a folder. A terminal goes on while you look at another page of the app. Open the Terminals page with the prompt icon on the rail.

![The Terminals page, with the Shell card and a card for each harness](img/terminals.png)

## Start a shell

The Shell card starts a shell. "Start in" is the folder it starts in; leave it empty for your home folder. The default folder is set in [Settings](settings.md). Click "New shell". "New shell" on the [Home page](home.md) does the same.

## Start a harness in a folder

Each harness has a card: Claude Code, Codex and OpenCode. A harness that is not installed on this machine says "Not found", with why. Click a card's heading to open or shut it; the app keeps each card as you left it.

The Folders tab lists the folders the harness already works in, the newest first. Click a folder to start the harness there. To start in another folder, type it under "Another folder" and click "Start". A harness may ask whether to trust a folder it has not worked in before.

## Resume a past session

The Sessions tab of a harness card lists its past sessions, the newest first, with their title, folder and when they were used. Click "Resume" to continue a session in the folder it was held in.

## Synapse in a harness you start here

A harness started from the app has Synapse, even one where it is not installed. When you type `claude`, `codex` or `opencode` in a shell of the app, or start a harness from its card, the app loads its own Synapse into that session only. Nothing is installed in your home folder. A harness that has Synapse installed, for example from [Integrations](settings.md), is started as it is. To install Synapse for every session, see [Getting started](getting-started.md#install-synapse-into-your-harnesses).

## Open a link

Cmd-click on macOS, Ctrl-click elsewhere, opens a web address printed in a terminal, or a link shown as other text, in your browser. A plain click opens nothing: it selects and focuses as in any terminal. Only `http` and `https` addresses open. The terminal of a pipeline run on its [execution page](executions.md) works the same way.

## Search a terminal

Press Cmd+F on macOS, Ctrl+Shift+F elsewhere, while you are in a terminal. A search box opens over its top right corner. Type to mark every match; the newest is shown first, and the box says which of how many it is. Enter, or the up arrow, goes to the match before; Shift+Enter, or the down arrow, to the one after. Escape closes the box. Elsewhere than macOS, Ctrl+F goes to the program in the terminal.

The search looks in what the terminal holds: the screen and about 1,000 lines above it, and 100 above it after the app attaches to the session again. Of a program that takes over the whole screen, only the screen is searched. The terminal of a pipeline run on its [execution page](executions.md) is searched the same way.

## Work with the terminal tabs

Each session has a tab. Click a tab to show it; the others go on. Double-click a tab to rename it, and the name is kept after the app reloads. Drag a tab, or press Alt with the left or right arrow, to put the tabs in another order. The cross on a tab closes it and ends its session. The plus after the tabs opens another shell.

## Follow what the agent does

Open the Changes sidebar with the icon at the top right. For a harness session it has three tabs:

- Changes: what is not committed in the session's folder, which is how it differs from its last commit, new files included. The bar at the top shows the folder; click + and type another repository to show its changes next to it, as a group of its own. Each repository added has a row of the bar with its path and, once its changes are read, the branch it is on: click the path of any row to type another folder in its place, press Escape to leave it as it was, and click the cross on an added row to hide that repository again. Each group, and a review comment, names its repository by as much of the end of its path as tells it from the others shown. A changed PNG, JPEG, GIF, WebP or SVG image shows as pictures: the old and the new version side by side, each with its dimensions and file size, or the one version of an added or deleted image. An SVG also keeps its text diff, below the pictures. Of a version over 5 MB only the size shows, here and in the Git tab. For a PNG, JPEG, GIF or WebP image, Open beside the size opens that version in your system's default application for it; a version that is only in a commit is opened from a copy in the system's temporary folder. An SVG has no Open button, since the application opening it may run the scripts in it. Click a picture to see it over the whole window, as large as fits and never larger than it is; click it again for its full size, with scrolling. There the left and right arrow keys, or the Old and New buttons, switch between the two versions in place. Escape, Close or a click beside the picture closes it.
- Git: the commits of the branch a repository is on, newest first: the session's folder, or another repository you choose in the bar. With more than one repository in the bar, each row has a check mark button that chooses whose commits show; the session's folder is chosen until another is, and again when the chosen one is removed. Whenever the tab goes to another repository, the open commit is closed and the search cleared: when you choose another, type another folder in the chosen row or remove it, and when a harness started in the session moves the tab. To search, type in the box above the list and press Enter. A commit that what you typed names, such as a full or short hash, a branch, a tag or `HEAD~3`, comes first, marked "Named commit", even when it is not on the branch. Below it, or alone, are the commits of the branch whose message, author or a changed file's path contains the text, ignoring case, newest first, with Load more as in the list. The search stays while you read a commit; empty the box to bring back the list. A review comment on a commit of an added repository names that repository, and clicking a comment chooses its repository. A changed image in a commit shows as pictures, as in the Changes tab, with both versions as committed, whatever the file holds now.
- Activity: the conversation of the harness, in full: your prompts, its messages and the commands it ran. Click a kind of action, such as Commands, to show only those. "Expand all" opens the output of every command. The files the conversation changed stay at the top while you scroll. Click a file to show only what the conversation did to it; click it again to show everything. The file's current state is in the Changes tab.

In the Changes and Git tabs, the code of a diff is coloured by its language, when the app knows it. To see the whole file, click a line of the diff, or "Open side by side" above it. The old and the new version then show next to each other over the whole window, at the line you clicked or at the first change. Stretches that did not change are folded; click one to unfold it. "Unified" at the top shows both versions in one pane instead, with the removed lines above the ones that took their place, and "Side by side" goes back. The app remembers which of the two you chose for the next file. An added or a deleted file has one version, so it opens alone, with "Open file" or a click on a line; there Cmd+F on macOS, Ctrl+F elsewhere, searches it. All of these are for reading only. Escape, Close or a click beside the view closes it. A binary file, or one with a version over 5 MB, cannot be opened this way, and its diff has no colours.

To search the Activity tab, click in the sidebar and press Cmd+F on macOS, Ctrl+F elsewhere. The search box works as the [terminal's](#search-a-terminal) does: every match is marked, the newest is shown first, Enter and Shift+Enter move among them, and Escape closes it. It looks in the actions that show, so the kinds and a file you chose narrow it, in each one's title, target and output; a folded action opens when its match is shown. Of more than 1,000 matches the newest are marked.

The Activity tab follows a harness you start from a card, and one you type in a shell. See [Executions](executions.md) for the Changes sidebar in more detail.

A pipeline run that runs in a terminal does not have a tab here: it shows on the run's own page. See [Executions](executions.md).
