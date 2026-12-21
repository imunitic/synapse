# Links into the app

The app opens links of its own, which start with `synapse://`. A link brings the app to the front and shows one thing in it: a note, a run, a pipeline, or the run dialog of a pipeline, filled in. If the app is not running, the link starts it. You can keep such a link in a document or a message, and an agent can open one for you with [`synapse-open`](#open-a-link-from-a-terminal).

A link only shows. It never starts a run, answers one, or changes or deletes anything.

## The links

| Link | What it shows |
| --- | --- |
| `synapse://note/<id or path>` | A note of the vault, by its id, such as `synapse://note/synapse-001`, or by its path in the vault, with or without `.md`. |
| `synapse://execution/<id>` | The page of a run. |
| `synapse://pipeline/<name>` | The page of a pipeline, such as `synapse://pipeline/Develop_Feature`. |
| `synapse://run/<pipeline>` | The [run dialog](definitions.md#run-a-pipeline) of a pipeline, over the page that shows, as the pipeline's run button opens it. |
| `synapse://view/<id>` | A view of the vault, such as `synapse://view/Ready_Without_Task`. |
| `synapse://report/<id>` | A report of the vault, such as `synapse://report/Vault_Health`. |
| `synapse://schema/<id>` | A note schema, such as `synapse://schema/vault-task-note/v1`. |

A note link can name one of its sections after a `#`: `synapse://note/synapse-176#Open%20Questions` opens the note and scrolls it to that heading. Name a heading by its path below the note's title, with `::` between the levels, such as `Approach::Alternatives%20considered`, or by its last part alone when only one heading has it. When the note has no such heading, it opens at its top and the app says so.

A link to the run dialog can also fill it in. These go after a `?`, with `&` between them, and each is optional:

- `input`: the input of the run, as JSON.
- `name`: the name of the run, at most 120 characters.
- `folder`: the folder the agents work in, as a full path. A network folder is refused.
- `terminal`: `no` chooses "Without a terminal", `yes` "In a terminal", which is what the dialog starts with anyway.

For example, `synapse://run/Develop_Feature?name=Export%20to%20CSV` opens the dialog of `Develop_Feature` with the name "Export to CSV". Spaces and other special characters have to be percent-encoded, as in a web address. `synapse-open` does that for you. A link cannot choose the harness, the model or the effort; you do that in the dialog.

## Start a run from a link

When a link filled in the run dialog, the dialog says under its title: "A link filled this in. Check it before you start the run." Read the input and the folder, above all when the link came from someone else. You can change everything in the dialog, and the input is checked as if you had typed it. The run starts only when you click "Start run".

## When a dialog is open

A link does not take away what you are typing. While a dialog is open in the app, the link opens nothing yet. The app says what the link wants to open and asks:

- "Keep what is open" leaves the dialog as it is and drops the link. Escape does the same.
- "Show it" closes the dialog, with what you typed in it, and shows what the link names.

## When a link does not work

The app says why, and opens nothing:

- "There is no note ...", "There is no run ..." or "There is no pipeline ...": it is not on this machine, or not in the vault and work directory the app uses now.
- "2 notes have the id ...": link to the note by its path instead.
- "The app does not understand this link: ...", with what is wrong in it.
- "The link could not be opened: ...", with the error, when looking it up failed.

## Open a link from a terminal

`synapse-open` is a small program that comes with the app. It builds the link and opens it:

```sh
synapse-open note synapse-001
synapse-open note "synapse-176#Open Questions"
synapse-open execution <id>
synapse-open pipeline Develop_Feature
synapse-open view Ready_Without_Task
synapse-open report Vault_Health
synapse-open schema vault-task-note/v1
synapse-open run Develop_Feature --input input.json --name "Export to CSV" --folder .
synapse-open run Develop_Feature --without-terminal
```

| Option | What it does |
| --- | --- |
| `--input <file>` | Only with `run`: the file with the JSON input. `-` reads it from standard input. |
| `--name <text>` | Only with `run`: the name of the run. |
| `--folder <path>` | Only with `run`: the folder the agents work in. It has to exist, and `.` is the current folder. |
| `--without-terminal` | Only with `run`: chooses a run without a terminal. An agent that is to watch the run and answer its questions needs this, since the questions of a run in a terminal go to that terminal. |
| `--print` | Prints the link and opens nothing. |
| `--help` | Shows the usage. |

`synapse-open` is there only in the terminals and harnesses you start in the app. An agent in one of them can use it when you ask, for example, "show me that note in the app".

It is also how an agent starts a pipeline for you: it fills in the run dialog, and you start the run. That run belongs to the app, so it goes on when you close the agent's terminal. A run that an agent starts itself with `synapse-pipeline run` is part of its session and stops with it.

It does not say whether the app found what the link names: the app shows that.

In the app in a browser, as the served build is used, `synapse-open` in one of the app's terminals hands the link to the app's host, and the page you look at shows it in place, without loading again: a run dialog opens over the Terminals page. When no page of the app is open, it opens the link through the system instead and says so. Only a program in one of the app's terminals can send a link this way.

### Click a link in a terminal

A `synapse://` link printed in a terminal of the app is a link: Cmd-click on macOS, Ctrl-click elsewhere, shows what it names in the app. Agents print the id and the link of a note side by side, such as `synapse-180, synapse://note/synapse-180`, when they make one or first name it. A plain click opens nothing.

On Windows a link can have at most 2,000 characters, because Windows does not pass on much longer ones. Elsewhere the limit is 100,000. `synapse-open` refuses a longer link and says so. For a long input, start the run with `synapse-pipeline run`; see [synapse-pipeline](../synapse/synapse-pipeline.md).

## Linux and Windows

The `.deb` package and the Windows installer register the links with the system when they install the app. An AppImage is not installed, so it registers them when you first start it, and again at every start in case you moved the file.

On Linux and Windows, starting the app a second time brings its open window to the front instead of opening another one.
