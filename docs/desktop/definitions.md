# Definitions

A pipeline is a set of steps that agents work through, one after another. It is written in files: the pipeline itself, and the systems, agents and prompts its steps use. Together these are the definitions. The Definitions panel lists them, shows what each one does, lets you edit them and starts a pipeline. Open it with the list icon on the rail.

For how pipelines work and how their files are written, see [synapse-pipeline](../synapse/synapse-pipeline.md) and [the pipeline language](../synapse/synapse-pipeline-language.md).

![The Definitions panel, with the list of pipelines](img/definitions.png)

## Find a definition

The panel has a tab for each kind: Pipelines, Systems, Agents and Prompts. Click a tab to list that kind. A definition that has a description shows it next to its name, cut short when it is long. Type in "Filter..." to show only the names that contain what you typed; case does not matter, and the filter stays when you change the tab. The refresh button reads the lists again. A file that cannot be read is listed under "Did not load", with why, and the other definitions are still listed.

## Open a pipeline

Click a pipeline's name to open its page.

![The page of a pipeline, with its diagram and the details of its first step](img/definition-details.png)

The page shows:

- The diagram of the pipeline: a box for each step, with the harness it runs on, and an arrow for each edge. An edge that goes back says the outcome it waits for and how many times at most it is taken. An edge with `Max_Extensions` also says how many more times it may be taken on a person's yes. An edge with `Ask` says "asks first": an interactive run asks before it takes it. A step that runs another pipeline has a small pipeline icon before its name. Click a box to show that step below.
- The step: its harness, model, permissions, time limits and retries, the agent it is built from, its role and assignment, the outcomes it can end with and where each one leads ("Routes on"). A step that [chooses its pipeline by a condition](../synapse/synapse-pipeline-language.md#choosing-the-pipeline-by-a-condition) also has a list "Runs": each condition with the pipeline it leads to, in the order they are tried, and last "otherwise". Click a pipeline to open its page. "The prompt" opens the full prompt the step gets, with what Synapse adds to it.
- Edges and limits: every edge, with the outcome it waits for and its limit, and the limits of the whole pipeline. A limit that is not set says "none".
- Source: the file as it is on disk.

When a pipeline has an error, its page says "This pipeline cannot run" and lists the problems with file and line.

A system, an agent or a prompt opens a page of its own. Its description, if it has one, is under its name. A system or an agent lists its attributes and the pipelines and systems that use it. A prompt shows its text and the pipeline steps, systems and agents that use it. Click a name under "Used by" to open it.

## Edit a definition

Click "Edit" on a definition's page. The name cannot change, because it is the name of the file. You can write the change yourself or let an agent do it:

- Write by hand: change the text in the editor. "Language reference" under the editor shows the shape, the attributes and the rules of the language.
- Revise with an agent: say what should change, and an agent writes the new text into the editor for you to look at.

The app checks the text as you type. Problems are listed under the editor, with their line, and the editor marks them. For a pipeline, the diagram follows the text; while the text has an error, it shows the last version that was valid. "Save" is enabled once there is no problem left. "Cancel" leaves the file as it was.

To make a new definition, click the plus at the top of the panel. It makes one of the kind of the tab you are on. "Build with an agent" writes a first version from your description.

## Clone a pipeline

Click the copy button on a pipeline's row in the Pipelines list, between its run and delete buttons, to make a copy of it under a new name. The name starts as the pipeline's name with "_Copy" added; change it as you like. A name has letters, digits and underscores and starts with a letter. A name that another definition already has is refused, and so is a name that breaks the rule: the dialog says why, and "Clone" stays disabled. Only the pipeline's own name changes in the copy. The copy uses the same systems, agents and prompts. Systems, agents and prompts have no copy button. When the copy is written, its page opens; click "Edit" there to change it.

## Share a pipeline

You can give a pipeline to someone else as one JSON file. The file holds the pipeline and every system, agent, prompt and other pipeline it needs.

To export, open the pipeline's page and click "Export". The desktop app asks where to save the file; in a browser it is downloaded. A pipeline that has an error cannot be exported, so the button is disabled.

To import, do one of these:

- Click "Import a pipeline" at the top of the Definitions panel and pick the file under "Export file".
- Drop the file on the Definitions panel, one file at a time.
- Click "Import a pipeline", open "Paste the export instead", paste the content of the file and click "Preview".

The app then shows what the import would do. Nothing is written yet.

**Read the prompts before you import.** A pipeline runs agents that may change files in your repositories. The preview shows the whole text of every definition, prompts included.

Each definition has one of three states:

- new: you have no definition with this name. The import adds it.
- same: you have it with exactly the same text. The import leaves it as it is.
- different: you have a definition with this name, but with another text or of another kind. "Compare" shows yours and the imported one side by side. Check "Replace mine" to overwrite yours with the imported one. "Import" stays disabled until you have checked it for every definition that is different. To keep yours, click "Cancel"; nothing is imported.

The warnings above the definitions say what the pipeline may lack on your machine: a harness that is not installed, a model that was not found or could not be checked, and a reminder that prompts may rely on skills you have to install yourself. They do not stop the import.

Click "Import" to write the definitions. The app then checks the pipeline and says "Imported. It can run.", or lists what is still wrong with it. The definitions stay written in both cases. The button "Open" with the pipeline's name opens its page.

On the command line, `synapse-pipeline export` and `synapse-pipeline import` do the same; see [Sharing a pipeline](../synapse/synapse-pipeline.md#sharing-a-pipeline).

## Delete a definition

Click the bin next to a name. A definition that another one uses cannot be deleted: the app says which pipelines, systems or agents use it, and you delete those first. Otherwise it asks once, and "Yes, delete" removes the file. It cannot be undone.

## Run a pipeline

Click the play button next to a pipeline in the list, or "Run" on its page. "Run" on the page needs a work directory, the folder where runs are recorded. It is set under General in [Settings](settings.md); until it is, the page says "Set a work directory first." The run dialog opens. A [link](links.md#start-a-run-from-a-link) can open the dialog too, filled in.

![The run dialog, with the input in the JSON editor, the fields of the input, the name and the folder](img/run-dialog.png)

1. Say what the pipeline should work on. On the Text tab, type it as a sentence. On the JSON tab, write JSON in the editor; it is handed to the first step as it is. The Text tab shows only when the pipeline takes a sentence: when it declares no input, or when its input has one required field and that field is text.

   A pipeline that declares its input opens on a sample of it. Under the editor, a list shows each field: its name, its type, whether it is required, and what it is for. Problems with the input show under the editor as you type, such as a missing required field or text that is not JSON. "Start run" stays disabled until there are none.

   To have an agent write the input for you, click the pencil on the JSON editor. A box opens, "Describe this run": say in a sentence what the run should work on, for example the task note by its words, choose the harness and model, and press Enter. The agent may only read and search the vault; it changes nothing. The JSON it writes replaces the editor's text as one change, which you can undo. It is checked like anything you type, and the run does not start: you start it with "Start run". When the agent answers with something that is not JSON, the dialog shows what it said and the editor stays as it was.
2. Choose how the run asks you, under "How the run asks you":
   - "In a terminal", the default: the run runs in a terminal of the app, where you watch the agents and answer what they ask.
   - "Without a terminal (asks you only when a step needs you)": the steps run in the background. When a step needs you, the run waits and asks you on its page; see [Answer a run](executions.md#answer-a-run).

   A pipeline that cannot run in a terminal offers only "Without a terminal", and says why. Runs started with `synapse-pipeline run` on the command line show in the app like any other run.
3. Give the run a name, if you like, in "Name (optional)". The name labels the run in the Executions panel.
4. Give the folder its agents work in. Leave it empty for your home folder. The field starts with the folder you last used for this pipeline.

   When you open the dialog from the Definitions sidebar while the Terminals page shows a harness that is still running, the field starts with that harness's folder instead. A line under the field says where it came from, for example "From Claude Code in Claude Code 1", until you type in the field. A shell tab gives its folder only once the app has seen a harness's conversation start in it.

   Whatever folder the field names, the dialog warns about each running harness that works in it: "Claude Code in Claude Code 1 is working in this folder. Its changes and the run's will mix." It is only a warning: you can still start the run, for example a review of the work that harness just did.
5. To run every step with another harness, model or effort than the definitions say, open the folded line "Harness, model and effort". The line says what is chosen, "as the definitions say" until you choose. Open, it shows Harness, Model and Effort in one row. The first harness choice leaves it all to the definitions. Once a harness is chosen, Model and Effort are enabled; they stay disabled with no harness. Click Model to choose from the models the harness lists, or type to search them; a name that is not listed can be typed too. The effort is chosen from the ones the harness offers, or typed for OpenCode, which needs a model for one. Empty fields are left to the harness's own default. The choice replaces the harness, model and effort of every step, even where a step declares its own. It starts empty each time the dialog opens, the check of the pipeline is made with it, and "Start run" stays disabled while the choice is refused.
6. To see what the first step will get, open "The prompt of the first step, with this input". It follows what you type.
7. Click "Start run".

A run in a terminal opens on the Terminals page, where you follow it and answer its agents. A run without a terminal starts and leaves you on the page you were on; it is in the Executions list. See [Executions](executions.md) for following a run.

On the command line, `synapse-pipeline run` starts a run; see [synapse-pipeline](../synapse/synapse-pipeline.md).
