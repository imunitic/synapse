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

The list leaves out headless sessions: pipeline steps, which are on the run's [execution page](executions.md), and the app's one-shot agent actions. It also leaves out archived OpenCode sessions. The steps of a run started with `--interactive` stay listed, and so do OpenCode sessions started headless without `--archived`.

## Synapse in a harness you start here

A harness started from the app has Synapse, even one where it is not installed. When you type `claude`, `codex` or `opencode` in a shell of the app, or start a harness from its card, the app loads its own Synapse into that session only. Nothing is installed in your home folder. A harness that has Synapse installed, for example from [Integrations](settings.md), is started as it is. To install Synapse for every session, see [Getting started](getting-started.md#install-synapse-into-your-harnesses). It also has `synapse-open`, which shows a note, a run, a pipeline, a view, a report or a schema in the app; see [Links into the app](links.md#open-a-link-from-a-terminal).

This works on macOS, Linux and Windows. On Windows the shell of the app is the one `SHELL` names, else the one `COMSPEC` names, which is `cmd`; typing the harness works in `cmd` and in PowerShell.

## An interactive run an agent starts

When an agent in a terminal of the app, a harness tab or a harness you typed in a shell, runs `synapse-pipeline run <pipeline> --interactive`, the app runs it in a terminal of its own, as the run dialog does. The run gets a tab, without taking you from the page you are on, and its terminal is [on its execution page](executions.md#answer-an-interactive-step), where you answer it. The agent's command waits for the run and gets the run's result and exit code, or the failure line of a failed run; it gets no progress lines. A command you type inside a harness, such as with `!`, counts as the agent's. The same command typed into a shell runs in that shell tab, as does every other `synapse-pipeline` command. If the app cannot be reached, the agent's command runs without it.

A sandbox without network access cannot reach the app. The command then stops and says so, and no run starts. In Codex, approve running the command outside the sandbox, or add this to `~/.codex/config.toml` and start Codex again:

```toml
[sandbox_workspace_write]
network_access = true
```

## Open a link

Cmd-click on macOS, Ctrl-click elsewhere, opens a web address printed in a terminal, or a link shown as other text, in your browser. The same click on a `synapse://` link printed in a terminal shows what it names in the app; see [Links into the app](links.md#click-a-link-in-a-terminal). A plain click opens nothing: it selects and focuses as in any terminal. Only `http`, `https` and printed `synapse://` addresses open. The terminal of a pipeline run on its [execution page](executions.md) works the same way.

## Scroll a terminal

Scroll with the mouse wheel or the trackpad. On a touch screen, such as an iPad's, swipe with one finger: up for newer lines, down for older ones, and the terminal glides on when you lift the finger. In a program that takes over the whole screen, such as a harness, a swipe scrolls that program as the wheel does.

## Search a terminal

Press Cmd+F on macOS, Ctrl+Shift+F elsewhere, while you are in a terminal. A search box opens over its top right corner. Type to mark every match; the newest is shown first, and the box says which of how many it is. Enter, or the up arrow, goes to the match before; Shift+Enter, or the down arrow, to the one after. Escape closes the box. Elsewhere than macOS, Ctrl+F goes to the program in the terminal.

The search looks in what the terminal holds: the screen and about 1,000 lines above it, and 100 above it after the app attaches to the session again. Of a program that takes over the whole screen, only the screen is searched. The terminal of a pipeline run on its [execution page](executions.md) is searched the same way.

## Work with the terminal tabs

Each session has a tab. Click a tab to show it; the others go on. Double-click a tab to rename it, and the name is kept after the app reloads. Drag a tab, or press Alt with the left or right arrow, to put the tabs in another order. The cross on a tab closes it and ends its session. The plus after the tabs opens another shell.

## The bar under a terminal

Under each terminal of the Terminals page is a thin bar that says where the session works. It is the same for Claude Code, Codex and OpenCode. A part that has nothing to show is left out.

- The repository comes first, its name in bold: the name of the repository's root folder, or of the folder itself when it is not in a repository. Then the branch, and the lines added and removed against the last commit, staged or not. New files that git does not track yet are not counted. The app reads these again every 5 seconds while the terminal shows.
- Then, in a harness session, the harness, its model and its effort. The model and effort are read from the session's conversation. For Claude Code the effort is the one the session was started with, from `--effort`, `CLAUDE_CODE_EFFORT_LEVEL` or `effortLevel` in its settings; a change with `/effort` later in the session does not show. Its model is the one the conversation last answered with, so a `/model` switch shows after the next answer. Before the first answer it is the model the session was started with, from `--model`, `ANTHROPIC_MODEL` or `model` in its settings. The model shows by its name, as Claude Code's own status line shows it: `claude-opus-5-5` is `Opus 5.5`.
- Then what this session has used: tokens for Claude Code and Codex, money spent for OpenCode.
- Last, the harness's limits, the same as in the status bar: how much of the 5-hour window and of the week is used, such as `5h 14%  week 74%`. OpenCode has no limits, so none show.

A plain shell shows only the repository part. The bar follows the terminal's folder: the folder it started in, then the folder of a harness started in it, then each folder you `cd` into. A `cd` changes the bar in zsh, where the app reports the folder at each prompt, and in any other shell that reports its folder to the terminal, as fish does. After the app reloads, a shell's bar shows the folder it started in until its next prompt.

The terminal of a pipeline run on its [execution page](executions.md) has no bar.

## Follow what the agent does

Open the Changes sidebar with the icon at the top right. For a harness session it has four tabs:

- Changes: what is not committed in the session's folder, which is how it differs from its last commit, new files included. A new file is a row that you open to read its content; when it cannot be read, the reason shows with "Try again". The bar at the top shows the folder; click + and type another repository to show its changes next to it, as a group of its own. Each repository added has a row of the bar with its path and, once its changes are read, the branch it is on: click the path of any row to type another folder in its place, press Escape to leave it as it was, and click the cross on an added row to hide that repository again. Each group, and a review comment, names its repository by as much of the end of its path as tells it from the others shown. A changed PNG, JPEG, GIF, WebP or SVG image shows as pictures: the old and the new version side by side, each with its dimensions and file size, or the one version of an added or deleted image. An SVG also keeps its text diff, below the pictures. Of a version over 5 MB only the size shows, here and in the Git tab. For a PNG, JPEG, GIF or WebP image, Open beside the size opens that version in your system's default application for it; a version that is only in a commit is opened from a copy in the system's temporary folder. An SVG has no Open button, since the application opening it may run the scripts in it. Click a picture to see it over the whole window, as large as fits and never larger than it is; click it again for its full size, with scrolling. There the left and right arrow keys, or the Old and New buttons, switch between the two versions in place. Escape, Close or a click beside the picture closes it.
- Git: the commits of the branch a repository is on, newest first: the session's folder, or another repository you choose in the bar. With more than one repository in the bar, each row has a check mark button that chooses whose commits show; the session's folder is chosen until another is, and again when the chosen one is removed. Whenever the tab goes to another repository, the open commit is closed and the search cleared: when you choose another, type another folder in the chosen row or remove it, and when a harness started in the session moves the tab. Click in the box above the list and the local branches show below it, the one with the newest commit first; choose one, or type its whole name and press Enter, to list its commits instead. Nothing is checked out. To search, type in the box and press Enter. A commit that what you typed names, such as a full or short hash, a remote branch, a tag or `HEAD~3`, comes first, marked "Named commit", even when it is not on the branch. Below it, or alone, are the commits of the branch whose message, author or a changed file's path contains the text, ignoring case, newest first, with Load more as in the list. The search stays while you read a commit; empty the box to bring back the list. A review comment on a commit of an added repository names that repository, and clicking a comment chooses its repository. A changed image in a commit shows as pictures, as in the Changes tab, with both versions as committed, whatever the file holds now.
- Code: the code of a repository as a tree to open, and a search over every repository in the bar. See [Explore the code](#explore-the-code).
- Activity: the conversation of the harness, in full: your prompts, its messages and the commands it ran. Click a kind of action, such as Commands, to show only those. "Expand all" opens the output of every command. The files the conversation changed stay at the top while you scroll. Click a file to show only what the conversation did to it; click it again to show everything. The file's current state is in the Changes tab.

When you typed another folder in place of the session's own, a button with a back arrow beside the path, "Back to the folder of the session", goes back to it. On a run's page it is "Back to the folder of the run".

A session can also work in a folder that is not in a git repository. The Changes tab then says so. Click + to add a repository: its changes show as usual, below a line that says the session's own folder is not in a git repository. Any other folder you type has to be in a git repository, but the button goes back to the session's own folder also when it is not in one.

In the Changes and Git tabs, the code of a diff is coloured by its language, when the app knows it. To see the whole file, click a line of the diff, or "Open side by side" above it. The old and the new version then show next to each other over the whole window, at the line you clicked or at the first change. Stretches that did not change are folded; click one to unfold it. "Unified" at the top shows both versions in one pane instead, with the removed lines above the ones that took their place, and "Side by side" goes back. The app remembers which of the two you chose for the next file. An added or a deleted file has one version, so it opens alone, with "Open file" or a click on a line; there Cmd+F on macOS, Ctrl+F elsewhere, searches it. All of these are for reading only. Escape, Close or a click beside the view closes it. A binary file, or one with a version over 5 MB, cannot be opened this way, and its diff has no colours.

To search the Activity tab, click in the sidebar and press Cmd+F on macOS, Ctrl+F elsewhere. The search box works as the [terminal's](#search-a-terminal) does: every match is marked, the newest is shown first, Enter and Shift+Enter move among them, and Escape closes it. It looks in the actions that show, so the kinds and a file you chose narrow it, in each one's title, target and output; a folded action opens when its match is shown. Of more than 1,000 matches the newest are marked.

The Activity tab follows a harness you start from a card, and one you type in a shell. See [Executions](executions.md) for the Changes sidebar in more detail.

A pipeline run that runs in a terminal does not have a tab here: it shows on the run's own page. See [Executions](executions.md).

### Explore the code

The Code tab shows what Synapse's [code index](../synapse/synapse-graph.md) knows of a repository, so that you can find your way in it and ask the agent about it. It is there for every terminal session, a shell too, and has the same bar of folders as the Changes and Git tabs. With more than one repository in the bar, the check mark button of a row chooses whose tree shows.

The tree starts with the repository's areas, the parts its code falls into. Click a row to open it: an area holds smaller areas or clusters, which are groups of files that belong together, and a cluster holds its files, the ones to read first at the top. A row shows the name, the folder, how many clusters and files it holds, and the words that set it apart. An open row also shows its entry symbols, the names other code uses most, and which other parts it uses. The arrow keys and Enter work as well.

To search, type in the box above the tree and choose beside it what to look for:

- Files: files whose path contains the text.
- Areas: areas and clusters whose name, folder or words contain it. Click one to open it in the tree.
- Symbols: the places where a name is defined.
- Callers: the places where a name is called.

Files and Areas search as you type, from two characters on. Symbols and Callers need the whole name, then Enter, and a grammar for the repository's language; where there is none the tab says so, and the `synapse-grammar` skill adds one. The results come in a group for each repository in the bar, at most 50 files, 50 areas and 50 clusters, or 200 places, in each. Escape, or emptying the box, brings the tree back.

Click a file, a symbol or a caller to open the file over the whole window, at the line of the symbol or the call, which is marked. It is the file as it is on disk, for reading only. Cmd+F on macOS, Ctrl+F elsewhere, searches it, and Escape, Close or a click beside it closes it. A binary file, or one over 5 MB, does not open, and its row says why.

"Ask the agent" shows on a row when you point at it or reach it with the keyboard. It puts a text about the row into the agent's prompt and does not send it, so you can add your question before you press Enter. For a file that is its path, for a caller the path and line, such as `src/orders/cart.ts:42`, for a symbol its name and place, and for an area or a cluster a request to explain it. In a shell where no agent runs the button is off.

A repository without an index says "No code index yet.": click "Build". The first build of a large repository takes minutes; it goes on in the background, and the rest of the app stays usable. "Refresh" shows when the index is behind the checkout, for example after a commit, or after files were changed, added or deleted without one; until it is refreshed, the tab shows the older one. The round arrow at the top of the sidebar, "Refresh the code index", looks at how the indexes stand and does the same for the repository whose tree shows: it builds an index that is missing and refreshes one that is behind, and turns until that is done. When the index is current, it only reads it again. When a build or a refresh fails, the tab shows the error with "Try again".

## Comment on changes

In the Changes tab and in a commit of the Git tab you can comment on lines and give the comments to the agent of the session.

1. Click a line number to choose the line. Shift-click another one to choose the lines up to it.
2. Write the comment.
3. Choose what happens to it:
   - **Save** (Cmd or Ctrl+Enter) keeps it for a review. Write as many as you want, then click "Send to agent" at the bottom of the sidebar. The agent gets them all at once and is asked to address each one.
   - **Send now** (Cmd or Ctrl+Shift+Enter) sends only this comment, at once. Use it for a question: the agent gets the place, the lines and your words, and is not asked to change anything. Saved comments stay in the review.

"Send now" and "Send to agent" show when a harness runs in the session. In a shell in which you started the harness yourself, the text is pasted and you press Enter to send it. In any other shell a review can only be copied.
