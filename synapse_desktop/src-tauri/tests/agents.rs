//! Having an agent write for the person: a definition, a note, a change to a note. The same cases as
//! the Node host's `generate.test.ts`, `note-agent.test.ts`, `note-edit.test.ts` and `note-call.test.ts`.

mod support;

use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::fs;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use support::environment;
use synapse_desktop_host::agents::{
    agent_command, created_path, edit_note, edit_prompt, failure_of, find_pipeline_skill,
    find_schema_reference, find_vault_skill, folder_sentence, generate_text, note_command,
    note_path_problem, note_prompt, note_prompt_with, note_schema_from, paths_of, prompt_for,
    reason_of, reference_from, restore_note, schema_reference_text, session_prompt, stream_text,
    system_for, text_of, touched_elsewhere, vault_dir_of, view_reference_from, Access, AgentChoice,
    AgentRun, AgentRunner, GenerateRequest, NoteSchema, NoteSession, NoteSessionRun,
    SchemaReference, Seen,
};
use synapse_desktop_host::cli::{CliRun, CliRunner};
use synapse_desktop_host::dispatch::{serve, Handlers, ServeOptions};
use synapse_desktop_host::families::{agent_families, first_families, next_families, Context};
use synapse_desktop_host::harness::claude::launch::{note_tools, read_tools};
use synapse_desktop_host::harness::opencode::launch::{
    opencode_permission, opencode_read_permission,
};
use synapse_desktop_host::inject::SessionPlan;
use synapse_desktop_host::link::{link_pair, ClientLink};
use synapse_desktop_host::messages::{
    AgentRunParams, AppConfig, CliResult, DefinitionKind, DefinitionName, Harness, HomeColumns,
    HomeLayout, NoteKind, Project,
};
use synapse_desktop_host::models::ModelStore;
use synapse_desktop_host::note_runs::NoteRuns;
use synapse_desktop_host::protocol::{
    Capabilities, ClientMessage, ErrorCode, HostKind, HostMessage,
};
use synapse_desktop_host::run_input::{json_answer, run_input_prompt};
use synapse_desktop_host::status::{LoginPath, VersionOf};
use tempfile::{tempdir, TempDir};

// ---------------------------------------------------------------------------------------------
// What the agent is given
// ---------------------------------------------------------------------------------------------

const SKILL: &str = "---\nname: synapse-pipeline\n---\n# synapse-pipeline\n## Crafting a pipeline\nsteps about files\n## Definitions\nA definition file has the extension .synapse.\n## Results and routing\nOutcomes route.\n## Trying a pipeline without agents\nscripted";

fn reviewer() -> Vec<DefinitionName> {
    vec![
        DefinitionName {
            name: "Reviewer".into(),
            kind: DefinitionKind::Agent,
        },
        DefinitionName {
            name: "Review_Code".into(),
            kind: DefinitionKind::Prompt,
        },
    ]
}

fn request<'a>(
    kind: DefinitionKind,
    definitions: &'a [DefinitionName],
    current: Option<&'a str>,
) -> GenerateRequest<'a> {
    GenerateRequest {
        kind,
        prompt: "  Build, then review.  ",
        current,
        definitions,
    }
}

#[test]
fn the_agent_is_given_the_reference_part_of_the_skill_and_not_the_steps_about_files() {
    let d = reviewer();
    let system = system_for(&request(DefinitionKind::Pipeline, &d, None), SKILL).unwrap();
    assert!(system.contains("A definition file has the extension .synapse."));
    assert!(system.contains("Outcomes route."));
    assert!(!system.contains("steps about files") && !system.contains("scripted"));
}

#[test]
fn what_exists_is_named_so_that_it_is_reused_and_its_names_are_not_taken() {
    let d = reviewer();
    let prompt = prompt_for(&request(DefinitionKind::Pipeline, &d, None));
    assert!(prompt.contains("Build, then review."));
    assert!(prompt.contains("- agent Reviewer"));
    assert!(prompt.contains("- prompt Review_Code"));
    assert!(prompt_for(&request(DefinitionKind::Prompt, &d, None)).contains("- agent Reviewer"));
}

#[test]
fn a_revision_is_given_the_current_text_and_asked_for_as_a_change_not_a_new_definition() {
    let d = reviewer();
    let asked = request(DefinitionKind::Pipeline, &d, Some("Pipeline P {}\n"));
    assert!(prompt_for(&asked).contains("Change this pipeline"));
    assert!(prompt_for(&asked).contains("The current text:\n\nPipeline P {}"));
    assert!(
        prompt_for(&request(DefinitionKind::Pipeline, &d, None)).contains("Write a new pipeline")
    );
    assert!(system_for(&asked, SKILL).unwrap().contains("same name"));
    assert!(
        !system_for(&request(DefinitionKind::Pipeline, &d, None), SKILL)
            .unwrap()
            .contains("same name")
    );
}

#[test]
fn a_prompt_is_asked_for_as_a_prompt_definition_with_the_reference() {
    let d = reviewer();
    let system = system_for(&request(DefinitionKind::Prompt, &d, None), SKILL).unwrap();
    assert!(system.contains("a Prompt definition: `Prompt Name [Description => \"...\", Prompt =>"));
    assert!(system.contains("A definition file has the extension .synapse."));
    assert!(!system.contains("SKILL.md"));
    assert!(prompt_for(&request(DefinitionKind::Prompt, &d, None)).contains("Write a new prompt"));
}

#[test]
fn the_kind_skill_is_refused_and_the_kind_prompt_is_taken() {
    let ask = |what: &str| {
        serde_json::from_value::<AgentRunParams>(json!({
            "kind": "definition", "what": what, "prompt": "p", "definitions": [],
        }))
    };
    assert!(ask("skill").is_err());
    assert!(ask("prompt").is_ok());
}

const VAULT_SKILL: &str = "---\nname: synapse-vault\n---\n# Synapse Vault\n## Search before you answer\nsearch first\n## Views and reports\nA view is a saved vault-search.\nView Tasks_Open [Where => {}, Fields => []];\n## Which command changes a note\nvault-edit";

#[test]
fn the_section_on_views_and_reports_is_cut_exactly_out_of_the_vault_skill() {
    assert_eq!(
        view_reference_from(VAULT_SKILL).unwrap(),
        "## Views and reports\nA view is a saved vault-search.\nView Tasks_Open [Where => {}, Fields => []];"
    );
    let last = VAULT_SKILL.split("\n## Which").next().unwrap();
    assert!(view_reference_from(last).unwrap().contains("Tasks_Open"));
    assert!(view_reference_from("# nothing here")
        .unwrap_err()
        .message
        .contains("layout"));
}

#[test]
fn a_view_or_a_report_is_written_with_that_section_and_none_of_the_pipeline_skill() {
    let d = reviewer();
    let view = system_for(&request(DefinitionKind::View, &d, None), VAULT_SKILL).unwrap();
    assert!(view.contains("Synapse Vault. Write a View"));
    assert!(view.contains("A view is a saved vault-search."));
    assert!(view.contains("synapse vault-check --source -"));
    assert!(!view.contains("search first") && !view.contains("vault-edit"));
    assert!(!view.contains("synapse-pipeline"));
    assert!(
        system_for(&request(DefinitionKind::Report, &d, None), VAULT_SKILL)
            .unwrap()
            .contains("Write a Report")
    );
    assert!(prompt_for(&request(DefinitionKind::Report, &d, None)).contains("Write a new report"));
    let views = [DefinitionName {
        name: "Tasks_Open".into(),
        kind: DefinitionKind::View,
    }];
    assert!(
        prompt_for(&request(DefinitionKind::Report, &views, None)).contains("- view Tasks_Open")
    );
    assert!(serde_json::from_value::<AgentRunParams>(json!({
        "kind": "definition", "what": "report", "prompt": "p",
        "definitions": [{ "name": "Tasks_Open", "kind": "view" }],
    }))
    .is_ok());
}

#[test]
fn the_section_is_in_the_vault_skill_that_ships_with_the_synapse_package() {
    let real = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../packages/synapse/skills/synapse-vault/SKILL.md");
    let reference = view_reference_from(&fs::read_to_string(real).unwrap()).unwrap();
    assert!(reference.contains("synapse vault-check --source -"));
    assert!(!reference.contains("## Which command changes a note"));
}

fn schema_reference() -> SchemaReference {
    SchemaReference {
        note_schema: "# Vault note schemas\nA schema file has fields.".into(),
        rules: "# Schema rules\nA rule is JsonLogic.".into(),
        example: "Schema Vault_Task_Note [Version => 1] {\n   Field task_id [Type => Id];\n};"
            .into(),
    }
}

#[test]
fn a_schema_is_written_with_both_reference_pages_and_the_example_schema() {
    let text = schema_reference_text(&schema_reference());
    let system = system_for(&request(DefinitionKind::Schema, &[], None), &text).unwrap();
    assert!(system.contains("You write note schemas for Synapse Vault"));
    assert!(system.contains("synapse schema check -"));
    assert!(system.contains("When the current text is an Override"));
    assert!(system.contains("A schema file has fields."));
    assert!(system.contains("A rule is JsonLogic."));
    assert!(system.contains("Field task_id [Type => Id];"));
    assert!(!system.contains("synapse-pipeline"));
    assert!(!system.contains("same name"));
    assert!(prompt_for(&request(DefinitionKind::Schema, &[], None)).contains("Write a new schema"));
}

#[test]
fn a_schema_is_revised_from_its_current_text() {
    let current = "Schema Meeting_Note [Version => 1] {};\n";
    let asked = request(DefinitionKind::Schema, &[], Some(current));
    let prompt = prompt_for(&asked);
    assert!(prompt.contains("Change this schema"));
    assert!(prompt.contains("The current text:\n\nSchema Meeting_Note [Version => 1] {};"));
    let text = schema_reference_text(&schema_reference());
    assert!(system_for(&asked, &text).unwrap().contains("same name"));
    assert!(serde_json::from_value::<AgentRunParams>(json!({
        "kind": "definition", "what": "schema", "prompt": "p",
        "current": current, "definitions": [],
    }))
    .is_ok());
}

#[test]
fn the_schema_reference_is_read_from_the_package_else_from_docs_in_the_checkout() {
    let dir = tempdir().unwrap();
    let pkg = dir.path().join("packages/synapse");
    fs::create_dir_all(pkg.join("harness")).unwrap();
    fs::create_dir_all(pkg.join("skills")).unwrap();
    fs::create_dir_all(pkg.join("schema/vault-task-note")).unwrap();
    let wanted = schema_reference();
    fs::write(
        pkg.join("schema/vault-task-note/v1.synapse"),
        &wanted.example,
    )
    .unwrap();
    let docs = dir.path().join("docs/cli");
    fs::create_dir_all(&docs).unwrap();
    fs::write(docs.join("synapse-note-schema.md"), "docs page").unwrap();
    fs::write(docs.join("synapse-schema-rules.md"), "docs rules").unwrap();
    let root = pkg.to_string_lossy().to_string();
    let env = environment(
        dir.path(),
        &[("PATH", ""), ("SYNAPSE_CONTENT_ROOT", root.as_str())],
    );
    let from_docs = find_schema_reference(&env, &[]).unwrap();
    assert_eq!(from_docs.note_schema, "docs page");
    assert_eq!(from_docs.rules, "docs rules");
    assert_eq!(from_docs.example, wanted.example);
    fs::create_dir_all(pkg.join("reference")).unwrap();
    fs::write(
        pkg.join("reference/synapse-note-schema.md"),
        &wanted.note_schema,
    )
    .unwrap();
    fs::write(pkg.join("reference/synapse-schema-rules.md"), &wanted.rules).unwrap();
    assert_eq!(find_schema_reference(&env, &[]).unwrap(), wanted);
    fs::remove_dir_all(pkg.join("reference")).unwrap();
    fs::remove_dir_all(&docs).unwrap();
    let none = find_schema_reference(&env, &[]).unwrap_err();
    assert!(none.message.contains("not found"));
    assert_eq!(none.code, ErrorCode::Conflict);
}

#[test]
fn the_schema_reference_of_this_checkout_is_found() {
    let pkg = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../packages/synapse");
    let root = pkg.to_string_lossy().to_string();
    let dir = tempdir().unwrap();
    let env = environment(
        dir.path(),
        &[("PATH", ""), ("SYNAPSE_CONTENT_ROOT", root.as_str())],
    );
    let found = find_schema_reference(&env, &[]).unwrap();
    assert!(found.note_schema.contains("# Vault note schemas"));
    assert!(found.example.contains("Schema Vault_Task_Note"));
}

#[test]
fn the_vault_skill_is_read_from_the_synapse_package_and_its_absence_is_said() {
    let dir = tempdir().unwrap();
    let pkg = dir.path().join("synapse");
    fs::create_dir_all(pkg.join("harness")).unwrap();
    fs::create_dir_all(pkg.join("skills/synapse-vault")).unwrap();
    fs::write(pkg.join("skills/synapse-vault/SKILL.md"), VAULT_SKILL).unwrap();
    let root = pkg.to_string_lossy().to_string();
    let env = environment(
        dir.path(),
        &[("PATH", ""), ("SYNAPSE_CONTENT_ROOT", root.as_str())],
    );
    assert_eq!(find_vault_skill(&env, &[]).unwrap(), VAULT_SKILL);
    fs::remove_dir_all(pkg.join("skills/synapse-vault")).unwrap();
    let none = find_vault_skill(&env, &[]).unwrap_err();
    assert!(none.message.contains("not found"));
    assert_eq!(none.code, ErrorCode::Conflict);
}

#[test]
fn a_layout_that_is_not_known_is_refused() {
    assert!(reference_from("# nothing here")
        .unwrap_err()
        .message
        .contains("layout"));
}

#[test]
fn the_headings_are_in_the_skill_that_ships_with_the_program() {
    let real = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../packages/synapse-pipeline/skills/synapse-pipeline/SKILL.md");
    let text = fs::read_to_string(real).unwrap();
    assert!(reference_from(&text)
        .unwrap()
        .contains("## Results and routing"));
}

fn run(harness: Harness, model: Option<&str>) -> AgentRun {
    run_with(harness, model, None)
}

fn run_with(harness: Harness, model: Option<&str>, effort: Option<&str>) -> AgentRun {
    AgentRun {
        env: BTreeMap::new(),
        harness,
        model: model.map(String::from),
        effort: effort.map(String::from),
        system: "RULES".into(),
        prompt: "ASK".into(),
        stop: None,
        on_line: None,
    }
}

#[test]
fn claude_prints_stream_json_only_when_it_is_given_a_line_handler() {
    let plain = agent_command(&run(Harness::Claude, None)).args;
    let at = plain.iter().position(|a| a == "--output-format").unwrap();
    assert_eq!(plain[at + 1], "text");
    assert!(!plain.contains(&"--verbose".to_string()));

    let mut streaming = run(Harness::Claude, None);
    streaming.on_line = Some(Arc::new(|_| {}));
    let args = agent_command(&streaming).args;
    let at = args.iter().position(|a| a == "--output-format").unwrap();
    assert_eq!(args[at + 1], "stream-json");
    assert!(args.contains(&"--verbose".to_string()));
}

#[test]
fn claude_gets_the_instructions_as_a_system_prompt_and_no_tools() {
    let made = agent_command(&run(Harness::Claude, None));
    assert_eq!(made.program, "claude");
    let at = made.args.iter().position(|a| a == "--tools").unwrap();
    assert_eq!(made.args[at + 1], "");
    let at = made
        .args
        .iter()
        .position(|a| a == "--append-system-prompt")
        .unwrap();
    assert_eq!(made.args[at + 1], "RULES");
    assert_eq!(made.stdin, "ASK");
}

#[test]
fn codex_gets_the_instructions_before_the_prompt_in_a_read_only_sandbox() {
    let made = agent_command(&run(Harness::Codex, None));
    assert_eq!(
        made.args,
        [
            "exec",
            "--ephemeral",
            "--skip-git-repo-check",
            "-s",
            "read-only"
        ]
    );
    assert_eq!(made.stdin, "RULES\n\nASK");
}

#[test]
fn opencode_is_denied_every_tool_that_changes_or_reaches_out() {
    let made = agent_command(&run(Harness::Opencode, None));
    assert_eq!(made.args.last().unwrap(), "RULES\n\nASK");
    let given: Value = serde_json::from_str(&made.env["OPENCODE_CONFIG_CONTENT"]).unwrap();
    assert_eq!(
        given,
        json!({ "permission": { "edit": "deny", "bash": "deny", "webfetch": "deny", "external_directory": "deny" } })
    );
}

#[test]
fn the_model_of_a_headless_session_is_given_by_the_flag_of_each_harness_and_else_left_to_it() {
    let model = Some("some/model");
    let claude = agent_command(&run(Harness::Claude, model)).args;
    assert_eq!(&claude[claude.len() - 2..], ["--model", "some/model"]);
    assert!(agent_command(&run(Harness::Codex, model))
        .args
        .windows(2)
        .any(|w| w == ["-m", "some/model"]));
    let opencode = agent_command(&run(Harness::Opencode, model)).args;
    assert_eq!(
        &opencode[..6],
        [
            "run",
            "--standalone",
            "--auto",
            "--archived",
            "-m",
            "some/model"
        ]
    );
    assert!(opencode.last().unwrap().contains("ASK"));
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        let args = agent_command(&run(harness, None)).args;
        assert!(!args.contains(&"--model".to_string()) && !args.contains(&"-m".to_string()));
    }
}

#[test]
fn claude_is_given_effort() {
    let args = agent_command(&run_with(Harness::Claude, Some("opus"), Some("high"))).args;
    assert_eq!(
        &args[args.len() - 4..],
        ["--model", "opus", "--effort", "high"]
    );
}

#[test]
fn codex_is_given_model_reasoning_effort() {
    let args = agent_command(&run_with(Harness::Codex, Some("gpt-x"), Some("xhigh"))).args;
    assert_eq!(
        &args[args.len() - 4..],
        ["-m", "gpt-x", "-c", "model_reasoning_effort=\"xhigh\""]
    );
}

#[test]
fn opencode_is_given_model_hash_variant() {
    let args = agent_command(&run_with(
        Harness::Opencode,
        Some("prov/model"),
        Some("high"),
    ))
    .args;
    assert_eq!(
        &args[..6],
        [
            "run",
            "--standalone",
            "--auto",
            "--archived",
            "-m",
            "prov/model#high"
        ]
    );
}

#[test]
fn no_effort_adds_no_argument() {
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        let args = agent_command(&run_with(harness, Some("m"), None)).args;
        assert!(!args
            .iter()
            .any(|a| a == "--effort" || a.contains('#') || a.contains("model_reasoning_effort")));
    }
}

#[test]
fn a_code_fence_is_taken_off_a_reply_that_has_one() {
    assert_eq!(
        text_of("```synapse\nAgent A [Prompt => \"x\"];\n```\n"),
        "Agent A [Prompt => \"x\"];\n"
    );
    assert_eq!(
        text_of("Agent A [Prompt => \"x\"];"),
        "Agent A [Prompt => \"x\"];\n"
    );
}

#[test]
fn the_skill_is_read_from_the_package_the_launcher_on_path_belongs_to() {
    let dir = tempdir().unwrap();
    let pkg = dir.path().join("lib/pkg");
    fs::create_dir_all(pkg.join("bin")).unwrap();
    fs::create_dir_all(pkg.join("skills/synapse-pipeline")).unwrap();
    fs::write(pkg.join("bin/synapse-pipeline"), "").unwrap();
    fs::write(pkg.join("skills/synapse-pipeline/SKILL.md"), SKILL).unwrap();
    fs::create_dir(dir.path().join("bin")).unwrap();
    #[cfg(unix)]
    std::os::unix::fs::symlink(
        pkg.join("bin/synapse-pipeline"),
        dir.path().join("bin/synapse-pipeline"),
    )
    .unwrap();
    // A launcher without a skill beside it does not stop the search.
    fs::create_dir(dir.path().join("other")).unwrap();
    fs::write(dir.path().join("other/synapse-pipeline"), "").unwrap();
    let path = format!(
        "{}:{}",
        dir.path().join("other").display(),
        dir.path().join("bin").display()
    );
    #[cfg(unix)]
    assert_eq!(
        find_pipeline_skill(&environment(dir.path(), &[("PATH", &path)]), &[]).unwrap(),
        SKILL
    );
    // None says so.
    let none = find_pipeline_skill(&environment(dir.path(), &[("PATH", "")]), &[]).unwrap_err();
    assert!(none.message.contains("not found"));
    assert_eq!(none.code, ErrorCode::Conflict);
    let _ = path;
}

// ---------------------------------------------------------------------------------------------
// The prompt for a note
// ---------------------------------------------------------------------------------------------

fn p(name: &str, prefix: &str) -> Project {
    Project {
        name: name.into(),
        prefix: prefix.into(),
    }
}

#[test]
fn a_note_of_a_schema_is_written_from_its_starting_note_and_one_without_is_unchanged() {
    let schema = NoteSchema {
        id: "meeting-note/v1".into(),
        skeleton: "---\nschema: meeting-note/v1\ntitle: \"\"\n---\n\n# Title\n\n## Attendees\n"
            .into(),
    };
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        let text = note_prompt_with(
            NoteKind::Note,
            "Weekly sync",
            harness,
            &[],
            None,
            Some(&schema),
        );
        assert!(text.contains("Write a note that declares the schema meeting-note/v1."));
        assert!(text.contains(&format!(
            "The starting note of meeting-note/v1:\n\n{}",
            schema.skeleton.trim_end()
        )));
        assert!(text.contains("`synapse vault-write`, which checks it against the schema"));
        assert!(!text.contains("synapse-note skill to make a note, not a tracked task"));
        assert!(text.ends_with("Description:\nWeekly sync"));
        assert_eq!(
            note_prompt_with(NoteKind::Note, "x", harness, &[], None, None),
            note_prompt(NoteKind::Note, "x", harness, &[], None)
        );
    }
}

#[test]
fn the_starting_note_of_a_schema_comes_from_schema_show_and_one_without_is_refused() {
    let result = |code: i32, stdout: &str, stderr: &str| CliResult {
        code,
        stdout: stdout.into(),
        stderr: stderr.into(),
    };
    let shown = json!({"id": "a/v1", "skeleton": "---\nschema: a/v1\n---\n", "problem": null});
    assert_eq!(
        note_schema_from("a/v1", &result(0, &shown.to_string(), "")).unwrap(),
        NoteSchema {
            id: "a/v1".into(),
            skeleton: "---\nschema: a/v1\n---\n".into()
        }
    );
    let broken = json!({"id": "a/v1", "skeleton": null, "problem": "line 3: bad"});
    let refused = note_schema_from("a/v1", &result(1, &broken.to_string(), "")).unwrap_err();
    assert_eq!(refused.code, ErrorCode::Conflict);
    assert_eq!(
        refused.message,
        "No note of a/v1 can be written: line 3: bad"
    );
    let missing = note_schema_from("b/v1", &result(1, "", "no schema b/v1\n")).unwrap_err();
    assert_eq!(
        missing.message,
        "No note of b/v1 can be written: no schema b/v1"
    );
}

#[test]
fn a_note_prompt_names_the_skill_of_the_kind_of_note_and_holds_the_description() {
    let note = note_prompt(
        NoteKind::Note,
        "  Why the cache is keyed by branch  ",
        Harness::Claude,
        &[],
        None,
    );
    assert!(note.contains("use the synapse-note skill to make a note, not a tracked task"));
    assert!(note.contains("Description:\nWhy the cache is keyed by branch"));
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        assert!(note_prompt(NoteKind::Task, "x", harness, &[], None)
            .contains("synapse-note skill to track this as a task"));
        assert!(note_prompt(NoteKind::Design, "x", harness, &[], None)
            .contains("use the synapse-design-note skill"));
        assert!(note_prompt(NoteKind::Note, "x", harness, &[], None)
            .contains("use the synapse-note skill to make a note, not a tracked task"));
    }
}

#[test]
fn it_says_nobody_can_answer_which_commands_work_how_to_write_and_what_to_end_with() {
    let text = note_prompt(NoteKind::Note, "x", Harness::Claude, &[], None);
    for phrase in [
        "Nobody can answer questions",
        "Only these commands work in this session: synapse, ls, cat",
        "one command in each Bash call",
        "to note.md in the current folder",
        "`synapse vault-write <path> < note.md`",
        "`synapse vault-search < query.json`",
        "never as a here-document and never through cat, echo or <<<",
        "add the folder to Index.md",
        "path in the vault",
        "FAILED:",
    ] {
        assert!(text.contains(phrase), "{phrase}");
    }
}

#[test]
fn a_session_may_never_add_a_project_whichever_harness_writes_the_note() {
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        let text = note_prompt(NoteKind::Task, "x", harness, &[p("a", "b")], None);
        assert!(text.contains("Never add a project"));
        assert!(text.contains("so that the person can add one on the page"));
    }
}

#[test]
fn the_projects_there_are_are_listed_for_a_task_or_design_note_to_match_the_description_to() {
    let projects = [p("synapse", "sb"), p("eon", "ecs")];
    let task = note_prompt(NoteKind::Task, "x", Harness::Claude, &projects, None);
    assert!(task.contains("as name=prefix: synapse=sb, eon=ecs"));
    assert!(task.contains("is in tasks/NAME/ and has the project PREFIX"));
    assert!(task.contains("matching loosely"));
    assert!(
        note_prompt(NoteKind::Design, "x", Harness::Codex, &projects, None)
            .contains("designs/NAME/")
    );
    assert!(
        note_prompt(NoteKind::Task, "x", Harness::Claude, &[], None).contains("There are none.")
    );
}

#[test]
fn the_project_that_was_chosen_is_named_with_its_folder_and_prefix_and_no_other_is_asked_for() {
    let chosen = p("synapse", "sb");
    let text = note_prompt(
        NoteKind::Design,
        "x",
        Harness::Claude,
        &[chosen.clone(), p("eon", "ecs")],
        Some(&chosen),
    );
    assert!(text.contains("The project of this note is synapse, with the prefix sb"));
    assert!(text.contains("in designs/synapse/ and its project is sb"));
    assert!(!text.contains("eon=ecs") && !text.contains("Never add a project"));
    assert!(!note_prompt(
        NoteKind::Note,
        "x",
        Harness::Claude,
        &[p("synapse", "sb")],
        None
    )
    .contains("project"));
}

#[test]
fn the_commands_that_work_are_named_to_the_harnesses_held_to_them_and_not_to_codex() {
    assert!(
        note_prompt(NoteKind::Note, "x", Harness::Opencode, &[], None)
            .contains("Only these commands work")
    );
    let codex = note_prompt(NoteKind::Note, "x", Harness::Codex, &[], None);
    assert!(!codex.contains("Only these commands work"));
    assert!(codex.contains("on standard input as a here-document"));
    // Claude Code writes a new note to a file, since a command with the whole note is refused.
    let claude = note_prompt(NoteKind::Note, "x", Harness::Claude, &[], None);
    assert!(!claude.contains("Give a note's text to `synapse vault-write <path>`"));
    for other in [
        &codex,
        &note_prompt(NoteKind::Note, "x", Harness::Opencode, &[], None),
    ] {
        assert!(other.contains("Give a note's text to `synapse vault-write <path>`"));
        assert!(!other.contains("note.md"));
    }
    assert!(edit_prompt("a.md", "x", Harness::Claude).contains("Only these commands work"));
    assert!(!edit_prompt("a.md", "x", Harness::Codex).contains("Only these commands work"));
    // A new note has no text to change yet, so its prompt says nothing of vault-edit.
    for harness in [Harness::Claude, Harness::Opencode, Harness::Codex] {
        assert!(!note_prompt(NoteKind::Note, "x", harness, &[], None).contains("vault-edit"));
    }
}

#[test]
fn the_prompt_to_change_a_note_keeps_what_was_not_asked_about_and_says_what_to_end_with() {
    let text = edit_prompt("tasks/p/Work.md", "tick the first item", Harness::Claude);
    for phrase in [
        "keeping every frontmatter field, section, link and line you were not asked to change",
        "Never change `schema`, `note_id`, `task_id`, `created` or `project`",
        "synapse-task skill",
        "end your reply with the line EDITED",
        "FAILED:",
    ] {
        assert!(text.contains(phrase), "{phrase}");
    }
    for harness in [Harness::Claude, Harness::Opencode, Harness::Codex] {
        assert!(edit_prompt("a.md", "x", harness).contains("synapse vault-edit"));
    }
}

#[test]
fn claude_code_is_told_to_change_a_copy_of_the_note_in_its_folder_and_the_others_to_give_it_on_standard_input(
) {
    let text = edit_prompt("tasks/p/Work.md", "x", Harness::Claude);
    for phrase in [
        "`synapse vault-read <path> > note.md`",
        "with the Edit tool",
        "`synapse vault-write <path> < note.md`",
    ] {
        assert!(text.contains(phrase), "{phrase}");
    }
    assert!(!text.contains("Give a note's text to `synapse vault-write <path>`"));
    assert!(text.contains("--old-file old.md < new.md"));
    for harness in [Harness::Opencode, Harness::Codex] {
        let other = edit_prompt("a.md", "x", harness);
        assert!(other.contains("on standard input as a here-document"));
        assert!(other.contains("--old <text>"));
        assert!(!other.contains("old.md"));
    }
}

// ---------------------------------------------------------------------------------------------
// The headless session for a note
// ---------------------------------------------------------------------------------------------

fn plan(command: &str, args: &[&str], env: &[(&str, &str)]) -> SessionPlan {
    SessionPlan {
        command: command.into(),
        args: args.iter().map(|a| a.to_string()).collect(),
        env: env
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect(),
        loaded: true,
        note: String::new(),
    }
}

fn claude_plan() -> SessionPlan {
    plan(
        "claude",
        &["--add-dir", "/overlay", "--settings", "/settings.json"],
        &[],
    )
}

fn arg_after(args: &[String], flag: &str) -> String {
    let at = args.iter().position(|a| a == flag).unwrap();
    args[at + 1].clone()
}

#[test]
fn claude_reads_the_prompt_from_standard_input_refuses_what_is_not_allowed_and_loads_synapse() {
    let command = note_command(
        Harness::Claude,
        &claude_plan(),
        "the prompt",
        &["/vault".into()],
        None,
        None,
        false,
        Access::Write,
    );
    assert_eq!(command.stdin, "the prompt");
    for flag in [
        "-p",
        "--permission-mode",
        "dontAsk",
        "--no-session-persistence",
    ] {
        assert!(command.args.contains(&flag.to_string()), "{flag}");
    }
    assert_eq!(
        &command.args[command.args.len() - 4..],
        ["--add-dir", "/overlay", "--settings", "/settings.json"]
    );
    // The tools are one argument, so that no flag can be taken into them.
    assert_eq!(arg_after(&command.args, "--allowedTools"), note_tools());
}

#[test]
fn it_may_also_read_the_synapse_package_folder_when_it_is_loaded_for_the_session() {
    let loaded = plan("claude", &[], &[("SYNAPSE_CONTENT_ROOT", "/pkg/synapse")]);
    let command = note_command(
        Harness::Claude,
        &loaded,
        "p",
        &[],
        None,
        None,
        false,
        Access::Write,
    );
    assert_eq!(
        arg_after(&command.args, "--allowedTools"),
        format!("{},Read(/pkg/synapse/**)", note_tools())
    );
}

#[test]
fn the_tools_are_the_skills_the_synapse_program_and_reading_the_lists_and_no_shell() {
    let tools = note_tools();
    let tools: Vec<&str> = tools.split(',').collect();
    assert!(tools.contains(&"Skill") && tools.contains(&"Bash(synapse *)"));
    assert!(tools.contains(&"Read(~/.config/synapse/**)"));
    assert!(!tools.iter().any(|t| *t == "Bash" || *t == "Write"));
}

#[test]
fn a_session_may_add_to_the_tag_vocabulary_and_to_no_other_list_and_edit_the_files_of_its_own_folder(
) {
    let tools = note_tools();
    let edits: Vec<&str> = tools
        .split(',')
        .filter(|t| t.starts_with("Edit("))
        .collect();
    assert_eq!(
        edits,
        [
            "Edit(~/.config/synapse/synapse-tag-vocabulary.conf)",
            "Edit(~/.claude/synapse-tag-vocabulary.conf)",
            // Relative to the session's folder, which is empty and its own.
            "Edit(./**)"
        ]
    );
    assert!(!edits.iter().any(|e| e.contains("projects")));
    // The only pattern that reaches files is the one inside the session's own folder.
    assert_eq!(
        edits.iter().filter(|e| e.contains("**")).count(),
        1,
        "{edits:?}"
    );
    let permission = opencode_permission();
    let allowed: Vec<&str> = permission["edit"]
        .as_object()
        .unwrap()
        .iter()
        .filter(|(_, v)| *v == "allow")
        .map(|(k, _)| k.as_str())
        .collect::<Vec<_>>()
        .into_iter()
        .collect();
    assert_eq!(
        allowed,
        [
            "~/.config/synapse/synapse-tag-vocabulary.conf",
            "~/.claude/synapse-tag-vocabulary.conf"
        ]
    );
}

#[test]
fn codex_gets_the_prompt_on_standard_input_its_sandbox_and_the_folders_it_may_write_in() {
    let command = note_command(
        Harness::Codex,
        &plan("codex", &[], &[]),
        "the prompt",
        &["/vault".into(), "/cfg".into()],
        None,
        None,
        false,
        Access::Write,
    );
    assert_eq!(command.stdin, "the prompt");
    assert_eq!(
        &command.args[..3],
        ["exec", "--ephemeral", "--skip-git-repo-check"]
    );
    assert!(command
        .args
        .windows(2)
        .any(|w| w == ["-s", "workspace-write"]));
    // The sandbox never asks: a request would have nobody to answer it.
    assert!(command
        .args
        .contains(&"approval_policy=\"never\"".to_string()));
    let added: Vec<&String> = command
        .args
        .windows(2)
        .filter(|w| w[0] == "--add-dir")
        .map(|w| &w[1])
        .collect();
    assert_eq!(added, ["/vault", "/cfg"]);
    assert_eq!(command.args.last().unwrap(), "-");
    assert!(!command.args.contains(&"danger-full-access".to_string()));
}

#[test]
fn opencode_gets_the_prompt_as_its_message_and_is_held_to_the_commands_that_are_allowed() {
    let command = note_command(
        Harness::Opencode,
        &plan("opencode", &[], &[]),
        "the prompt",
        &["/vault".into()],
        None,
        None,
        false,
        Access::Write,
    );
    assert_eq!(command.stdin, "");
    assert_eq!(
        command.args,
        ["run", "--standalone", "--auto", "--archived", "the prompt"]
    );
    let given: Value = serde_json::from_str(&command.env["OPENCODE_CONFIG_CONTENT"]).unwrap();
    let permission = &given["permission"];
    assert_eq!(permission["bash"]["*"], "deny");
    assert_eq!(permission["bash"]["synapse *"], "allow");
    assert_eq!(permission["bash"]["cat *"], "allow");
    assert_eq!(permission["edit"]["*"], "deny");
    assert_eq!(permission["webfetch"], "deny");
}

#[test]
fn the_model_of_a_note_session_is_given_by_the_flag_of_each_harness_before_what_ends_the_arguments()
{
    let claude = note_command(
        Harness::Claude,
        &claude_plan(),
        "p",
        &["/v".into()],
        Some("sonnet"),
        None,
        false,
        Access::Write,
    )
    .args;
    assert_eq!(&claude[claude.len() - 2..], ["--model", "sonnet"]);
    let codex = note_command(
        Harness::Codex,
        &plan("codex", &[], &[]),
        "p",
        &["/v".into()],
        Some("gpt-x"),
        None,
        false,
        Access::Write,
    )
    .args;
    assert_eq!(&codex[codex.len() - 3..], ["-m", "gpt-x", "-"]);
    let opencode = note_command(
        Harness::Opencode,
        &plan("opencode", &[], &[]),
        "the prompt",
        &["/v".into()],
        Some("prov/model"),
        None,
        false,
        Access::Write,
    )
    .args;
    assert_eq!(
        &opencode[opencode.len() - 3..],
        ["-m", "prov/model", "the prompt"]
    );
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        let args = note_command(
            harness,
            &claude_plan(),
            "p",
            &["/v".into()],
            None,
            None,
            false,
            Access::Write,
        )
        .args;
        assert!(!args.contains(&"--model".to_string()) && !args.contains(&"-m".to_string()));
    }
}

// ---------------------------------------------------------------------------------------------
// A read session, and the input of a run
// ---------------------------------------------------------------------------------------------

fn note_args(harness: Harness, model: Option<&str>, effort: Option<&str>) -> Vec<String> {
    note_command(
        harness,
        &plan("x", &[], &[]),
        "the prompt",
        &["/v".into()],
        model,
        effort,
        false,
        Access::Write,
    )
    .args
}

#[test]
fn claude_note_session_is_given_effort() {
    let args = note_args(Harness::Claude, Some("sonnet"), Some("max"));
    assert_eq!(
        &args[args.len() - 4..],
        ["--model", "sonnet", "--effort", "max"]
    );
}

#[test]
fn codex_note_session_is_given_model_reasoning_effort() {
    let args = note_args(Harness::Codex, Some("gpt-x"), Some("minimal"));
    assert_eq!(
        &args[args.len() - 5..],
        [
            "-m",
            "gpt-x",
            "-c",
            "model_reasoning_effort=\"minimal\"",
            "-"
        ]
    );
}

#[test]
fn opencode_note_session_is_given_model_hash_variant() {
    let args = note_args(Harness::Opencode, Some("prov/model"), Some("high"));
    assert_eq!(
        &args[args.len() - 3..],
        ["-m", "prov/model#high", "the prompt"]
    );
}

#[test]
fn no_effort_adds_no_argument_to_a_note_session() {
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        let args = note_args(harness, Some("m"), None);
        assert!(!args
            .iter()
            .any(|a| a == "--effort" || a.contains('#') || a.contains("model_reasoning_effort")));
    }
}
#[test]
fn a_read_session_of_claude_may_only_read_and_search_the_vault() {
    let loaded = plan("claude", &[], &[("SYNAPSE_CONTENT_ROOT", "/pkg/synapse")]);
    let command = note_command(
        Harness::Claude,
        &loaded,
        "p",
        &[],
        None,
        None,
        false,
        Access::Read,
    );
    assert_eq!(arg_after(&command.args, "--allowedTools"), read_tools());
    assert_eq!(
        read_tools().split(',').collect::<Vec<_>>(),
        [
            "Bash(synapse vault-search-text *)",
            "Bash(synapse vault-list)",
            "Bash(synapse vault-list *)",
            "Bash(synapse vault-read *)",
        ]
    );
    let joined = command.args.join(" ");
    assert!(
        !joined.contains("Skill") && !joined.contains("Read(") && !joined.contains("Edit("),
        "{joined}"
    );
    assert!(command
        .args
        .windows(2)
        .any(|w| w == ["--permission-mode", "dontAsk"]));
}

#[test]
fn a_read_session_of_codex_is_read_only_with_no_added_folders() {
    let command = note_command(
        Harness::Codex,
        &plan("codex", &[], &[]),
        "p",
        &["/vault".into()],
        None,
        None,
        false,
        Access::Read,
    );
    assert!(command.args.windows(2).any(|w| w == ["-s", "read-only"]));
    assert!(!command.args.contains(&"workspace-write".to_string()));
    assert!(!command.args.contains(&"--add-dir".to_string()));
}

#[test]
fn a_read_session_of_opencode_denies_edits_and_all_other_commands() {
    let command = note_command(
        Harness::Opencode,
        &plan("opencode", &[], &[]),
        "p",
        &[],
        None,
        None,
        false,
        Access::Read,
    );
    let given: Value = serde_json::from_str(&command.env["OPENCODE_CONFIG_CONTENT"]).unwrap();
    assert_eq!(given["permission"], opencode_read_permission());
    assert_eq!(
        given["permission"]["bash"],
        json!({
            "*": "deny",
            "synapse vault-search-text *": "allow",
            "synapse vault-list*": "allow",
            "synapse vault-read *": "allow",
        })
    );
    assert_eq!(given["permission"]["edit"], json!({ "*": "deny" }));
    assert_eq!(given["permission"]["webfetch"], "deny");
}

#[test]
fn a_write_session_is_the_note_session_it_always_was() {
    let claude = note_command(
        Harness::Claude,
        &claude_plan(),
        "p",
        &["/v".into()],
        Some("m"),
        None,
        false,
        Access::Write,
    );
    assert_eq!(arg_after(&claude.args, "--allowedTools"), note_tools());
    let codex = note_command(
        Harness::Codex,
        &plan("codex", &[], &[]),
        "p",
        &["/v".into()],
        Some("m"),
        None,
        false,
        Access::Write,
    );
    assert!(codex
        .args
        .windows(2)
        .any(|w| w == ["-s", "workspace-write"]));
    assert!(codex.args.windows(2).any(|w| w == ["--add-dir", "/v"]));
    let opencode = note_command(
        Harness::Opencode,
        &plan("opencode", &[], &[]),
        "p",
        &["/v".into()],
        Some("m"),
        None,
        false,
        Access::Write,
    );
    let given: Value = serde_json::from_str(&opencode.env["OPENCODE_CONFIG_CONTENT"]).unwrap();
    assert_eq!(given["permission"], opencode_permission());
}

fn declaration() -> Value {
    json!({
        "fields": [{ "name": "task_id", "type": "string", "required": true, "description": "The task" }],
        "single_text_field": "task_id",
    })
}

#[test]
fn the_prompt_holds_the_declaration_the_description_and_the_closing_instruction() {
    let text = run_input_prompt(
        "Implement",
        &declaration(),
        "  the note about cloning  ",
        None,
        Harness::Claude,
        &[],
    );
    assert!(text.starts_with("Fill in the input of the pipeline Implement"));
    assert!(text.contains(&serde_json::to_string_pretty(&declaration()).unwrap()));
    // The declaration keeps its order, as the program wrote it.
    assert!(text.contains("{\n  \"fields\": [\n    {\n      \"name\": \"task_id\","));
    assert!(text.contains("Description:\nthe note about cloning"));
    assert!(text.contains("`synapse vault-search-text <words>`"));
    assert!(text.contains("`synapse vault-read <path>`. Write nothing."));
    assert!(text.ends_with(
        "Answer with one JSON object that satisfies the declaration, and nothing else: no prose, no code fence."
    ));
}

#[test]
fn the_current_json_is_given_only_when_it_says_something() {
    let keep = "add to this; keep what the description does not change";
    let said = "{\n  \"task_id\": \"synapse-1\"\n}";
    assert!(
        run_input_prompt("P", &declaration(), "d", Some(said), Harness::Claude, &[])
            .contains(&format!("{keep}.\n{said}"))
    );
    for empty in [
        None,
        Some("{}"),
        Some("{\n  \"task_id\": \"\"\n}"),
        Some(r#"{"n": 0, "l": [], "b": false}"#),
    ] {
        assert!(
            !run_input_prompt("P", &declaration(), "d", empty, Harness::Claude, &[]).contains(keep),
            "{empty:?}"
        );
    }
}

#[test]
fn codex_gets_no_command_rules_in_the_prompt_for_the_input_of_a_run() {
    let rule = "Run one command in each Bash call";
    let prompt = |harness| run_input_prompt("P", &declaration(), "d", None, harness, &[]);
    assert!(prompt(Harness::Claude).contains(rule));
    assert!(prompt(Harness::Opencode).contains(rule));
    assert!(!prompt(Harness::Codex).contains(rule));
}

#[test]
fn the_problems_of_an_earlier_answer_come_before_the_closing_instruction() {
    let text = run_input_prompt(
        "P",
        &declaration(),
        "d",
        None,
        Harness::Claude,
        &["error: task_id is required".to_string()],
    );
    assert!(text.ends_with(
        "These problems were found in your answer:\nerror: task_id is required\n\nAnswer with one JSON object that satisfies the declaration, and nothing else: no prose, no code fence."
    ));
}

#[test]
fn the_json_in_an_answer_is_a_plain_object_pretty_printed() {
    assert_eq!(
        json_answer(r#" {"a":1,"b":[2]} "#).as_deref(),
        Some("{\n  \"a\": 1,\n  \"b\": [\n    2\n  ]\n}")
    );
}

#[test]
fn the_json_in_an_answer_is_the_object_inside_a_code_fence() {
    assert_eq!(
        json_answer("```json\n{\"a\": 1}\n```").as_deref(),
        Some("{\n  \"a\": 1\n}")
    );
}

#[test]
fn the_json_in_an_answer_is_the_object_after_prose() {
    assert_eq!(
        json_answer("Here is the input:\n{\"a\": \"x\"}").as_deref(),
        Some("{\n  \"a\": \"x\"\n}")
    );
}

#[test]
fn the_json_in_an_answer_is_nothing_for_an_array_prose_or_broken_json() {
    assert_eq!(json_answer(r#"[{"a": 1}]"#), None);
    assert_eq!(json_answer("I could not find that note."), None);
    assert_eq!(json_answer(r#"{"a": 1,}"#), None);
}

// ---------------------------------------------------------------------------------------------
// What the session left
// ---------------------------------------------------------------------------------------------

#[test]
fn the_vault_is_the_value_of_synapse_vault_dir_and_nothing_when_there_is_none_or_it_is_not_json() {
    let listing = json!({ "settings": [{ "key": "OTHER", "value": "x" }, { "key": "SYNAPSE_VAULT_DIR", "value": "/the/vault" }] });
    assert_eq!(
        vault_dir_of(&listing.to_string()).as_deref(),
        Some("/the/vault")
    );
    assert_eq!(
        vault_dir_of(
            &json!({ "settings": [{ "key": "SYNAPSE_VAULT_DIR", "value": "" }] }).to_string()
        ),
        None
    );
    assert_eq!(vault_dir_of(&json!({ "settings": [] }).to_string()), None);
    assert_eq!(vault_dir_of("not json"), None);
}

fn set(items: &[&str]) -> BTreeSet<String> {
    items.iter().map(|s| s.to_string()).collect()
}

fn list(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| s.to_string()).collect()
}

#[test]
fn the_note_the_agent_named_is_the_one_made_when_it_is_a_new_one_else_the_first_new_note() {
    let before = set(&["Index.md", "research/Old.md"]);
    let after = list(&[
        "Index.md",
        "research/Old.md",
        "research/Cache keys.md",
        "inbox/Other.md",
    ]);
    assert_eq!(
        created_path("done\nresearch/Cache keys.md\n", &before, &after).as_deref(),
        Some("research/Cache keys.md")
    );
    assert_eq!(
        created_path("done\n`research/Cache keys.md`", &before, &after).as_deref(),
        Some("research/Cache keys.md")
    );
    let after = list(&["Index.md", "research/Old.md", "inbox/Other.md"]);
    assert_eq!(
        created_path("all done", &before, &after).as_deref(),
        Some("inbox/Other.md")
    );
    assert_eq!(
        created_path("research/Old.md", &before, &after).as_deref(),
        Some("inbox/Other.md")
    );
}

#[test]
fn it_is_never_a_graph_node_and_nothing_when_nothing_is_new() {
    let before = set(&["Index.md", "research/Old.md"]);
    assert_eq!(
        created_path(
            "x",
            &before,
            &list(&["Index.md", "research/Old.md", "synapse/a@main/Node.md"])
        ),
        None
    );
    assert_eq!(
        created_path("x", &before, &list(&["Index.md", "research/Old.md"])),
        None
    );
}

#[test]
fn the_reason_is_what_the_agent_gave_whatever_the_harness_printed_besides() {
    assert_eq!(
        failure_of("thinking\nFAILED: no project prefix could be found\n").as_deref(),
        Some("no project prefix could be found")
    );
    assert_eq!(failure_of("research/Cache keys.md"), None);
    // Codex prints its banner, the prompt and its hooks on standard error, and the reply on standard output.
    let banner =
        "\u{1b}[1mworkdir:\u{1b}[0m /w\nuser\nChange one note...\nhello\ntokens used\n8,015\n";
    assert_eq!(reason_of("hello\n", banner), "hello");
    assert_eq!(
        reason_of("thinking\nFAILED: no such note\n", banner),
        "no such note"
    );
    // Nothing said: the end of standard error, without colours.
    assert_eq!(
        reason_of("", "\u{1b}[31mError:\u{1b}[0m the model refused\n"),
        "Error: the model refused"
    );
    assert_eq!(reason_of("  \n", ""), "");
    let long = format!("{}THE END", "x".repeat(1000));
    let reason = reason_of(&long, "");
    assert_eq!(reason.chars().count(), 300);
    assert!(reason.ends_with("THE END"));
    assert_eq!(
        paths_of("Index.md\n\nresearch/A.md\n"),
        ["Index.md", "research/A.md"]
    );
}

// ---------------------------------------------------------------------------------------------
// A note that may be changed
// ---------------------------------------------------------------------------------------------

#[test]
fn a_note_that_may_be_changed_is_named_by_its_path_is_a_md_file_and_is_no_graph_node() {
    for ok in ["research/A note.md", "Index.md", "synapse-notes/A.md"] {
        assert_eq!(note_path_problem(ok), None, "{ok}");
    }
    let says = |path: &str, text: &str| note_path_problem(path).unwrap_or("").contains(text);
    assert!(says("", "no such note"));
    assert!(says("/etc/passwd.md", "path in the vault"));
    assert!(says("C:/x.md", "path in the vault"));
    assert!(says("a/../../b.md", "path in the vault"));
    assert!(says("research/data.json", ".md file"));
    assert!(says("synapse/widget@main/Rendering.md", "code graph"));
}

#[test]
fn the_other_notes_that_moved_are_those_whose_date_changed_new_and_gone_and_never_the_note_itself()
{
    let seen = |stamps: &[(&str, &str)], paths: &[&str]| Seen {
        stamps: stamps
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect(),
        paths: set(paths),
    };
    let before = seen(
        &[("a.md", "1"), ("b.md", "1"), ("c.md", "1")],
        &["a.md", "b.md", "c.md", "old.md"],
    );
    let after = seen(
        &[("a.md", "2"), ("b.md", "1"), ("d.md", "9")],
        &["a.md", "b.md", "d.md", "new.md"],
    );
    assert_eq!(
        touched_elsewhere(&before, &after, "a.md"),
        ["c.md", "d.md", "new.md", "old.md"]
    );
    let before = seen(&[("a.md", "1"), ("b.md", "1")], &["a.md", "b.md"]);
    let after = seen(&[("a.md", "2"), ("b.md", "1")], &["a.md", "b.md"]);
    assert!(touched_elsewhere(&before, &after, "a.md").is_empty());
}

// ---------------------------------------------------------------------------------------------
// Through the host
// ---------------------------------------------------------------------------------------------

/// A vault of notes in memory, answering the programs the agent flows ask of it.
#[derive(Default)]
struct Vault {
    files: BTreeMap<String, String>,
    listings: VecDeque<String>,
    pairs: Vec<(String, String)>,
    vault: Option<String>,
    writes: Vec<String>,
    /// The fields set, as `path key value`.
    sets: Vec<String>,
    projects_down: bool,
    /// What `synapse-pipeline show <pipeline> --format json` answers; a pipeline nobody knows when
    /// unset.
    shown: Option<CliResult>,
    /// What each `synapse-pipeline check <pipeline> --input -` answers, in turn; a clean check when
    /// none is left.
    checks: VecDeque<CliResult>,
    /// The JSON each check was given on standard input.
    checked: Vec<String>,
    /// What each note session answers, in turn, before the rig's `session_answer`.
    session_answers: VecDeque<CliResult>,
}

/// What the fake agent does to the vault when it is run.
type Effect = Arc<Mutex<Option<Box<dyn Fn(&mut Vault) + Send>>>>;

struct Rig {
    dir: TempDir,
    client: ClientLink,
    next: u32,
    vault: Arc<Mutex<Vault>>,
    agent_runs: Arc<Mutex<Vec<AgentRun>>>,
    agent_answer: Arc<Mutex<CliResult>>,
    sessions: Arc<Mutex<Vec<NoteSessionRun>>>,
    session_answer: Arc<Mutex<CliResult>>,
    /// Run when the note session is, to change the vault as the agent would.
    session_effect: Effect,
    /// While set, a fake agent that was given a stop waits for it, and ends with code 143.
    hold: Arc<AtomicBool>,
    /// The lines a fake note session prints through `on_line`, when it was given one.
    session_lines: Arc<Mutex<Vec<String>>>,
    /// The lines a fake agent prints through `on_line`, when it was given one.
    agent_lines: Arc<Mutex<Vec<String>>>,
    /// The registry of the host's runs.
    runs: NoteRuns,
}

fn ok(stdout: &str) -> CliResult {
    CliResult {
        code: 0,
        stdout: stdout.into(),
        stderr: String::new(),
    }
}

fn stopped_result() -> CliResult {
    CliResult {
        code: 143,
        stdout: String::new(),
        stderr: String::new(),
    }
}

fn note(updated: &str, body: &str) -> String {
    format!("---\nupdated: {updated}\n---\n{body}\n")
}

impl Rig {
    async fn new(vault: Vault) -> Rig {
        Rig::with_path(vault, "").await
    }

    /// A rig whose host has this PATH, where the launcher of the pipeline program is looked for.
    async fn with_path(vault: Vault, path: &str) -> Rig {
        let dir = tempdir().unwrap();
        let vault = Arc::new(Mutex::new(vault));
        let cli_vault = vault.clone();
        let file = dir
            .path()
            .join("synapse/synapse-projects.conf")
            .to_string_lossy()
            .to_string();
        let cli = CliRunner::new(move |run: CliRun| {
            let mut v = cli_vault.lock().unwrap();
            let result = match run.args[0].as_str() {
                "config" => {
                    let settings: Vec<Value> = v.vault.iter().map(|d| json!({ "key": "SYNAPSE_VAULT_DIR", "value": d })).collect();
                    ok(&json!({ "settings": settings }).to_string())
                }
                "projects" if v.projects_down => CliResult { code: 1, stdout: String::new(), stderr: "synapse: unknown subcommand 'projects'\n".into() },
                "projects" => ok(&json!({ "format": "synapse-projects/v1", "file": file, "projects": v.pairs.iter().map(|(n, p)| json!({ "name": n, "prefix": p })).collect::<Vec<_>>() }).to_string()),
                "vault-list" => {
                    let next = v.listings.pop_front();
                    match next {
                        Some(listing) => ok(&listing),
                        None => ok(&(v.files.keys().cloned().collect::<Vec<_>>().join("\n") + "\n")),
                    }
                }
                "vault-read" => match v.files.get(&run.args[1]) {
                    Some(text) => ok(text),
                    None => CliResult { code: 1, stdout: String::new(), stderr: "no such note".into() },
                },
                "vault-search" => {
                    let rows: Vec<String> = v
                        .files
                        .iter()
                        .filter_map(|(path, text)| {
                            text.lines().find_map(|l| l.strip_prefix("updated: ")).map(|stamp| format!("{path}\t{stamp}"))
                        })
                        .collect();
                    ok(&(rows.join("\n") + "\n"))
                }
                "frontmatter" if run.args.len() == 5 && run.args[1] == "set" => {
                    let (path, key, value) = (&run.args[2], &run.args[3], &run.args[4]);
                    match v.files.get(path).cloned() {
                        Some(text) => {
                            v.sets.push(format!("{path} {key} {value}"));
                            let changed: Vec<String> = text
                                .lines()
                                .map(|l| {
                                    if l.starts_with(&format!("{key}: ")) {
                                        format!("{key}: {value}")
                                    } else {
                                        l.to_string()
                                    }
                                })
                                .collect();
                            v.files.insert(path.clone(), changed.join("\n") + "\n");
                            ok("")
                        }
                        None => CliResult {
                            code: 1,
                            stdout: String::new(),
                            stderr: "no such note".into(),
                        },
                    }
                }
                "now" => ok("2026-11-16T20:00:00+01:00\n"),
                "show" => v.shown.clone().unwrap_or_else(|| CliResult { code: 1, stdout: String::new(), stderr: format!("synapse-pipeline: there is no pipeline named {}\n", run.args[1]) }),
                "check" => {
                    v.checked.push(run.stdin.clone().unwrap_or_default());
                    v.checks.pop_front().unwrap_or_else(|| ok(""))
                }
                "vault-write" => {
                    v.writes.push(run.args[1].clone());
                    let text = run.stdin.clone().unwrap_or_default();
                    v.files.insert(run.args[1].clone(), text);
                    ok("")
                }
                _ => CliResult { code: 1, stdout: String::new(), stderr: format!("not expected: {:?}", run.args) },
            };
            async move { Ok(result) }
        });
        let agent_runs = Arc::new(Mutex::new(Vec::<AgentRun>::new()));
        let agent_answer = Arc::new(Mutex::new(ok("Agent A [Prompt => \"x\"];")));
        let (kept, answer) = (agent_runs.clone(), agent_answer.clone());
        let hold = Arc::new(AtomicBool::new(false));
        let agent_hold = hold.clone();
        let agent_lines = Arc::new(Mutex::new(Vec::<String>::new()));
        let agent_printed = agent_lines.clone();
        let agent = AgentRunner::new(move |mut run| {
            let stop = run.stop.take();
            if let Some(on_line) = &run.on_line {
                for line in agent_printed.lock().unwrap().iter() {
                    on_line(line.clone());
                }
            }
            kept.lock().unwrap().push(run);
            let answer = answer.lock().unwrap().clone();
            let held = agent_hold.load(Ordering::SeqCst);
            async move {
                match stop {
                    Some(stop) if held => {
                        let _ = stop.await;
                        Ok(stopped_result())
                    }
                    _ => Ok(answer),
                }
            }
        });
        let sessions = Arc::new(Mutex::new(Vec::<NoteSessionRun>::new()));
        let session_answer = Arc::new(Mutex::new(ok("EDITED")));
        let session_effect: Effect = Arc::new(Mutex::new(None));
        let (kept, answer, effect, session_vault) = (
            sessions.clone(),
            session_answer.clone(),
            session_effect.clone(),
            vault.clone(),
        );
        let session_lines = Arc::new(Mutex::new(Vec::<String>::new()));
        let (session_hold, printed) = (hold.clone(), session_lines.clone());
        let note_session = NoteSession::new(move |mut run| {
            let stop = run.stop.take();
            if let Some(on_line) = &run.on_line {
                for line in printed.lock().unwrap().iter() {
                    on_line(line.clone());
                }
            }
            kept.lock().unwrap().push(run);
            if let Some(effect) = effect.lock().unwrap().as_ref() {
                effect(&mut session_vault.lock().unwrap());
            }
            let queued = session_vault.lock().unwrap().session_answers.pop_front();
            let answer = queued.unwrap_or_else(|| answer.lock().unwrap().clone());
            let held = session_hold.load(Ordering::SeqCst);
            async move {
                match stop {
                    Some(stop) if held => {
                        let _ = stop.await;
                        Ok(stopped_result())
                    }
                    _ => Ok(answer),
                }
            }
        });
        let runs = NoteRuns::new();
        let env = environment(
            dir.path(),
            &[
                ("XDG_CONFIG_HOME", &dir.path().to_string_lossy()),
                ("MARK", "x"),
                ("PATH", path),
            ],
        );
        let context = Context {
            config_file: dir.path().join("config.json"),
            cli,
            cli_bytes: synapse_desktop_host::cli::CliBytesRunner::new(|_| async {
                Err("not used".to_string())
            }),
            open_file: synapse_desktop_host::open_file::Opener::new(|_| async {
                Err("not used".to_string())
            }),
            login_path: LoginPath::new(|| async { None }),
            version_of: VersionOf::new(|_| async { None }),
            models: ModelStore::new(dir.path().join("models.json"), Arc::new(|| 0), |_| async {
                synapse_desktop_host::messages::ModelCatalog {
                    models: vec![],
                    note: None,
                    read_at: None,
                }
            }),
            agent,
            note_session,
            note_runs: runs.clone(),
            runs: synapse_desktop_host::runs::RunStarter::new(
                "synapse-pipeline",
                Default::default(),
            ),
            code_indexes: synapse_desktop_host::code_index::CodeIndexes::new(),
            bundled_roots: vec![],
            usage: synapse_desktop_host::usage::Usage::none(),
            links: Default::default(),
            brain: synapse_desktop_host::brain::BrainFollower::none(),
            environment: env,
        };
        let context = Arc::new(context);
        let mut handlers = Handlers::new();
        first_families(&mut handlers, context.clone());
        next_families(&mut handlers, context.clone());
        agent_families(&mut handlers, context);
        let (mut client, host) = link_pair();
        serve(
            host,
            ServeOptions::new(
                handlers,
                Capabilities {
                    host: HostKind::Fake,
                    shell: true,
                    install_actions: true,
                },
            ),
        );
        client.incoming.recv().await.unwrap();
        Rig {
            dir,
            client,
            next: 0,
            vault,
            agent_runs,
            agent_answer,
            sessions,
            session_answer,
            session_effect,
            hold,
            session_lines,
            agent_lines,
            runs,
        }
    }

    /// Sends an `agent.run`, waits until `started` says the run is going, stops it, and gives the answer
    /// of the run.
    async fn ask_stopping(
        &mut self,
        params: Value,
        started: impl Fn(&Rig) -> bool,
    ) -> Result<Value, (ErrorCode, String)> {
        self.hold.store(true, Ordering::SeqCst);
        let run = params["run"].as_str().unwrap().to_string();
        self.client
            .outgoing
            .send(ClientMessage::Request {
                id: "run".into(),
                name: "agent.run".into(),
                params,
            })
            .unwrap();
        for _ in 0..200 {
            if started(self) {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
        assert!(started(self), "the run did not start");
        self.client
            .outgoing
            .send(ClientMessage::Request {
                id: "stop".into(),
                name: "agent.stop".into(),
                params: json!({ "run": run }),
            })
            .unwrap();
        let mut answer = None;
        let mut stopped = false;
        while answer.is_none() || !stopped {
            match self.client.incoming.recv().await.unwrap() {
                HostMessage::Reply { id, result, error } if id == "stop" => {
                    assert!(error.is_none());
                    assert_eq!(result, Some(Value::Null));
                    stopped = true;
                }
                HostMessage::Reply {
                    result: Some(result),
                    ..
                } => answer = Some(Ok(result)),
                HostMessage::Reply {
                    error: Some(error), ..
                } => answer = Some(Err((error.code, error.message))),
                other => panic!("not a reply: {other:?}"),
            }
        }
        answer.unwrap()
    }

    async fn ask(&mut self, name: &str, params: Value) -> Result<Value, (ErrorCode, String)> {
        self.next += 1;
        let id = format!("r{}", self.next);
        self.client
            .outgoing
            .send(ClientMessage::Request {
                id,
                name: name.into(),
                params,
            })
            .unwrap();
        match self.client.incoming.recv().await.unwrap() {
            HostMessage::Reply {
                result: Some(result),
                ..
            } => Ok(result),
            HostMessage::Reply {
                error: Some(error), ..
            } => Err((error.code, error.message)),
            other => panic!("not a reply: {other:?}"),
        }
    }
}

fn pipeline_path(dir: &Path) -> String {
    // A launcher on PATH with the skill beside it.
    let pkg = dir.join("pkg");
    fs::create_dir_all(pkg.join("bin")).unwrap();
    fs::create_dir_all(pkg.join("skills/synapse-pipeline")).unwrap();
    fs::write(pkg.join("bin/synapse-pipeline"), "").unwrap();
    fs::write(pkg.join("skills/synapse-pipeline/SKILL.md"), SKILL).unwrap();
    pkg.join("bin").to_string_lossy().to_string()
}

fn define(extra: Value) -> Value {
    let mut base = json!({
        "kind": "definition", "what": "pipeline", "prompt": "  Build, then review.  ",
        "definitions": [{ "name": "Reviewer", "kind": "agent" }],
    });
    for (k, v) in extra.as_object().unwrap() {
        base[k] = v.clone();
    }
    base
}

#[tokio::test]
async fn a_definition_is_written_by_the_harness_named_else_the_default_harness_else_claude() {
    let mut rig = Rig::new(Vault::default()).await;
    // The skill is found on the PATH the host has, which the rig set empty: it is not found here.
    let missing = rig.ask("agent.run", define(json!({}))).await.unwrap_err();
    assert_eq!(missing.0, ErrorCode::Conflict);
    assert!(rig.agent_runs.lock().unwrap().is_empty());
}

#[tokio::test]
async fn it_answers_with_the_text_the_agent_wrote_and_names_what_it_was_given() {
    let dir = tempdir().unwrap();
    let path = pipeline_path(dir.path());
    let mut rig = Rig::with_path(Vault::default(), &path).await;
    *rig.agent_answer.lock().unwrap() = ok("```\nPipeline P {}\n```");
    let answer = rig.ask("agent.run", define(json!({}))).await.unwrap();
    assert_eq!(
        answer,
        json!({ "kind": "definition", "text": "Pipeline P {}\n" })
    );
    {
        let runs = rig.agent_runs.lock().unwrap();
        assert!(runs[0].prompt.contains("Build, then review."));
        assert_eq!(runs[0].harness, Harness::Claude);
    }

    rig.ask("config.set", json!({ "patch": { "defaultHarness": "Codex", "defaultModels": { "Codex": "gpt-x" }, "env": { "OPENCODE_X": "y" } } })).await.unwrap();
    rig.ask("agent.run", define(json!({}))).await.unwrap();
    rig.ask("agent.run", define(json!({ "harness": "Opencode" })))
        .await
        .unwrap();
    rig.ask("agent.run", define(json!({ "model": "opus" })))
        .await
        .unwrap();
    let runs = rig.agent_runs.lock().unwrap();
    let seen: Vec<(Harness, Option<String>)> =
        runs.iter().map(|r| (r.harness, r.model.clone())).collect();
    assert_eq!(
        seen,
        vec![
            (Harness::Claude, None),
            (Harness::Codex, Some("gpt-x".into())),
            (Harness::Opencode, None),
            (Harness::Codex, Some("opus".into())),
        ]
    );
    // The variables set in the app are given to the agent.
    assert_eq!(
        runs[1].env,
        BTreeMap::from([("OPENCODE_X".to_string(), "y".to_string())])
    );
}

#[tokio::test]
async fn the_default_effort_is_used() {
    let dir = tempdir().unwrap();
    let path = pipeline_path(dir.path());
    let mut rig = Rig::with_path(Vault::default(), &path).await;
    rig.ask(
        "config.set",
        json!({ "patch": { "defaultEfforts": { "Claude": "high" } } }),
    )
    .await
    .unwrap();
    rig.ask("agent.run", define(json!({}))).await.unwrap();
    rig.ask("agent.run", define(json!({ "effort": "max" })))
        .await
        .unwrap();
    // A Codex run does not take Claude's default effort.
    rig.ask("agent.run", define(json!({ "harness": "Codex" })))
        .await
        .unwrap();
    let seen: Vec<Option<String>> = rig
        .agent_runs
        .lock()
        .unwrap()
        .iter()
        .map(|r| r.effort.clone())
        .collect();
    assert_eq!(seen, vec![Some("high".into()), Some("max".into()), None]);
}

#[tokio::test]
async fn an_opencode_variant_without_a_model_is_refused() {
    let dir = tempdir().unwrap();
    let mut rig = Rig::with_path(Vault::default(), &pipeline_path(dir.path())).await;
    let error = rig
        .ask(
            "agent.run",
            define(json!({ "harness": "Opencode", "effort": "high" })),
        )
        .await
        .unwrap_err();
    assert_eq!(error.0, ErrorCode::BadRequest);
    assert!(
        error.1.contains("an OpenCode variant needs a model"),
        "{}",
        error.1
    );
    // A default variant is dropped while OpenCode has no model.
    rig.ask(
        "config.set",
        json!({ "patch": { "defaultEfforts": { "Opencode": "high" } } }),
    )
    .await
    .unwrap();
    rig.ask("agent.run", define(json!({ "harness": "Opencode" })))
        .await
        .unwrap();
    assert_eq!(rig.agent_runs.lock().unwrap()[0].effort, None);
}

#[tokio::test]
async fn an_effort_the_harness_does_not_offer_is_refused() {
    let dir = tempdir().unwrap();
    let mut rig = Rig::with_path(Vault::default(), &pipeline_path(dir.path())).await;
    let error = rig
        .ask(
            "agent.run",
            define(json!({ "harness": "Claude", "effort": "minimal" })),
        )
        .await
        .unwrap_err();
    assert_eq!(error.0, ErrorCode::BadRequest);
    assert!(
        error.1.contains("Claude does not offer effort 'minimal'"),
        "{}",
        error.1
    );
}

#[tokio::test]
async fn it_answers_unavailable_when_the_agent_fails_or_says_nothing() {
    let dir = tempdir().unwrap();
    let mut rig = Rig::with_path(Vault::default(), &pipeline_path(dir.path())).await;
    for result in [
        CliResult {
            code: 1,
            stdout: String::new(),
            stderr: "quota\n".into(),
        },
        ok("  \n"),
    ] {
        *rig.agent_answer.lock().unwrap() = result;
        let error = rig.ask("agent.run", define(json!({}))).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::Unavailable);
    }
}

#[tokio::test]
async fn it_refuses_a_description_that_is_empty_a_name_that_is_not_one_and_a_model_that_is_a_flag()
{
    let mut rig = Rig::new(Vault::default()).await;
    for bad in [
        define(json!({ "prompt": "" })),
        define(json!({ "definitions": [{ "name": "../x", "kind": "agent" }] })),
        define(json!({ "model": "--dangerous" })),
    ] {
        let error = rig.ask("agent.run", bad).await.unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest);
    }
}

// A note --------------------------------------------------------------------------------------

fn vault_of(files: &[(&str, String)]) -> Vault {
    Vault {
        files: files
            .iter()
            .map(|(k, v)| (k.to_string(), v.clone()))
            .collect(),
        vault: Some("/the/vault".into()),
        ..Vault::default()
    }
}

#[tokio::test]
async fn a_note_is_written_with_the_prompt_of_its_kind_and_answered_with_the_note_that_is_new() {
    let vault = Vault {
        listings: VecDeque::from([
            "Index.md\n".to_string(),
            "Index.md\nresearch/Cache keys.md\n".to_string(),
        ]),
        vault: Some("/the/vault".into()),
        ..Vault::default()
    };
    let mut rig = Rig::new(vault).await;
    *rig.session_answer.lock().unwrap() = ok("written\nresearch/Cache keys.md\n");
    let answer = rig
        .ask(
            "agent.run",
            json!({ "kind": "note", "what": "design", "prompt": "Why keys are per branch" }),
        )
        .await
        .unwrap();
    assert_eq!(
        answer,
        json!({ "kind": "note", "path": "research/Cache keys.md" })
    );
    let sessions = rig.sessions.lock().unwrap();
    assert_eq!(sessions.len(), 1);
    assert_eq!(sessions[0].harness, Harness::Claude);
    assert!(!sessions[0].env.contains_key("SYNAPSE_VAULT_ONLY_NOTE"));
    assert!(sessions[0].prompt.contains("synapse-design-note skill"));
    assert!(sessions[0].prompt.contains("Why keys are per branch"));
    // The session gets the environment the app runs programs in.
    assert_eq!(sessions[0].env["MARK"], "x");
}

#[tokio::test]
async fn it_lets_the_session_write_in_the_vault_and_the_folders_that_exist_and_nowhere_else() {
    let dir = tempdir().unwrap();
    let vault_dir = dir.path().join("vault");
    fs::create_dir_all(&vault_dir).unwrap();
    let vault = Vault {
        listings: VecDeque::from([
            "Index.md\n".to_string(),
            "Index.md\nresearch/A.md\n".to_string(),
        ]),
        vault: Some(vault_dir.to_string_lossy().to_string()),
        ..Vault::default()
    };
    let mut rig = Rig::new(vault).await;
    // The rig's home has a configuration folder of Synapse's only when it is made.
    fs::create_dir_all(rig.dir.path().join(".config/synapse")).unwrap();
    *rig.session_answer.lock().unwrap() = ok("research/A.md");
    rig.ask(
        "agent.run",
        json!({ "kind": "note", "what": "note", "prompt": "x" }),
    )
    .await
    .unwrap();
    // The work folder does not exist here, so it is left out.
    let writable = rig.sessions.lock().unwrap()[0].writable.clone();
    assert_eq!(
        writable,
        [
            vault_dir.to_string_lossy().to_string(),
            rig.dir
                .path()
                .join(".config/synapse")
                .to_string_lossy()
                .to_string()
        ]
    );
}

#[tokio::test]
async fn a_task_note_is_told_the_projects_there_are_or_the_one_it_was_given_and_an_unknown_one_is_refused(
) {
    let vault = Vault {
        listings: VecDeque::from([
            "Index.md\n".into(),
            "Index.md\nresearch/A.md\n".into(),
            "Index.md\n".into(),
            "Index.md\nresearch/A.md\n".into(),
        ]),
        pairs: vec![
            ("synapse".into(), "sb".into()),
            ("eon".into(), "ecs".into()),
        ],
        vault: Some("/the/vault".into()),
        ..Vault::default()
    };
    let mut rig = Rig::new(vault).await;
    *rig.session_answer.lock().unwrap() = ok("research/A.md");
    rig.ask(
        "agent.run",
        json!({ "kind": "note", "what": "task", "prompt": "x" }),
    )
    .await
    .unwrap();
    rig.ask(
        "agent.run",
        json!({ "kind": "note", "what": "task", "prompt": "x", "project": "eon" }),
    )
    .await
    .unwrap();
    {
        let sessions = rig.sessions.lock().unwrap();
        assert!(sessions[0]
            .prompt
            .contains("as name=prefix: synapse=sb, eon=ecs"));
        assert!(sessions[1]
            .prompt
            .contains("The project of this note is eon, with the prefix ecs"));
    }
    let refused = rig
        .ask(
            "agent.run",
            json!({ "kind": "note", "what": "task", "prompt": "x", "project": "nope" }),
        )
        .await
        .unwrap_err();
    assert_eq!(refused.0, ErrorCode::Conflict);
    assert!(refused.1.contains("nope is not a project"));
    assert_eq!(rig.sessions.lock().unwrap().len(), 2);
}

#[tokio::test]
async fn it_is_refused_before_anything_is_run_when_no_vault_is_set_up() {
    let mut rig = Rig::new(Vault::default()).await;
    let refused = rig
        .ask(
            "agent.run",
            json!({ "kind": "note", "what": "note", "prompt": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(refused.0, ErrorCode::Conflict);
    assert!(refused.1.contains("no vault"));
    assert!(rig.sessions.lock().unwrap().is_empty());
}

#[tokio::test]
async fn it_says_why_no_note_was_written_with_what_the_agent_said() {
    let mut rig = Rig::new(Vault {
        listings: VecDeque::from(["Index.md\n".into(), "Index.md\n".into()]),
        ..vault_of(&[])
    })
    .await;
    *rig.session_answer.lock().unwrap() = ok("thinking\nFAILED: no project fits\n");
    let error = rig
        .ask(
            "agent.run",
            json!({ "kind": "note", "what": "task", "prompt": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(
        error,
        (
            ErrorCode::Unavailable,
            "No note was written. no project fits".to_string()
        )
    );
}

#[tokio::test]
async fn the_model_and_the_harness_of_a_note_session_are_the_one_named_else_the_default_else_none()
{
    let listings = || {
        VecDeque::from(vec![
            "Index.md\n".to_string(),
            "Index.md\na.md\n".to_string(),
        ])
    };
    let mut rig = Rig::new(Vault {
        listings: listings(),
        ..vault_of(&[])
    })
    .await;
    *rig.session_answer.lock().unwrap() = ok("a.md");
    rig.ask(
        "agent.run",
        json!({ "kind": "note", "what": "note", "prompt": "x", "model": "opus" }),
    )
    .await
    .unwrap();
    rig.ask(
        "config.set",
        json!({ "patch": { "defaultHarness": "Codex", "defaultModels": { "Codex": "gpt-x" } } }),
    )
    .await
    .unwrap();
    rig.vault.lock().unwrap().listings = listings();
    rig.ask(
        "agent.run",
        json!({ "kind": "note", "what": "note", "prompt": "x" }),
    )
    .await
    .unwrap();
    rig.vault.lock().unwrap().listings = listings();
    rig.ask(
        "agent.run",
        json!({ "kind": "note", "what": "note", "prompt": "x", "harness": "Opencode" }),
    )
    .await
    .unwrap();
    let seen: Vec<(Harness, Option<String>)> = rig
        .sessions
        .lock()
        .unwrap()
        .iter()
        .map(|s| (s.harness, s.model.clone()))
        .collect();
    assert_eq!(
        seen,
        vec![
            (Harness::Claude, Some("opus".into())),
            (Harness::Codex, Some("gpt-x".into())),
            (Harness::Opencode, None),
        ]
    );
}

// Changing a note -------------------------------------------------------------------------------

#[tokio::test]
async fn a_note_is_changed_and_given_back_as_it_was_and_as_it_is() {
    let mut rig = Rig::new(vault_of(&[
        ("a.md", note("1", "old")),
        ("b.md", note("1", "text")),
    ]))
    .await;
    *rig.session_effect.lock().unwrap() = Some(Box::new(|v: &mut Vault| {
        v.files.insert("a.md".into(), note("2", "new"));
    }));
    let edit = rig
        .ask(
            "agent.run",
            json!({ "kind": "note-edit", "path": "a.md", "prompt": "Say new instead of old" }),
        )
        .await
        .unwrap();
    assert_eq!(
        edit,
        json!({ "kind": "note-edit", "edit": { "before": note("1", "old"), "after": note("2", "new"), "touched": [] } })
    );
    let prompt = rig.sessions.lock().unwrap()[0].prompt.clone();
    assert!(prompt.contains("The note is `a.md`") && prompt.contains("Say new instead of old"));
    assert!(prompt.contains("change no other note"));
    assert_eq!(
        rig.sessions.lock().unwrap()[0].env["SYNAPSE_VAULT_ONLY_NOTE"],
        "a.md"
    );
}

#[tokio::test]
async fn the_other_notes_the_agent_moved_are_named() {
    let mut rig = Rig::new(vault_of(&[
        ("a.md", note("1", "text")),
        ("b.md", note("1", "text")),
    ]))
    .await;
    *rig.session_effect.lock().unwrap() = Some(Box::new(|v: &mut Vault| {
        v.files.insert("a.md".into(), note("2", "changed"));
        v.files.insert("b.md".into(), note("2", "also changed"));
        v.files.insert("new.md".into(), note("2", "x"));
    }));
    let edit = rig
        .ask(
            "agent.run",
            json!({ "kind": "note-edit", "path": "a.md", "prompt": "x" }),
        )
        .await
        .unwrap();
    assert_eq!(edit["edit"]["touched"], json!(["b.md", "new.md"]));
}

#[tokio::test]
async fn it_says_why_when_the_note_was_not_changed_and_does_not_start_for_a_graph_node_or_a_missing_note(
) {
    let mut rig = Rig::new(vault_of(&[("a.md", note("1", "text"))])).await;
    *rig.session_answer.lock().unwrap() = ok("FAILED: not allowed to do that");
    let refused = rig
        .ask(
            "agent.run",
            json!({ "kind": "note-edit", "path": "a.md", "prompt": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(
        refused,
        (
            ErrorCode::Unavailable,
            "The note was not changed. not allowed to do that".to_string()
        )
    );
    let started = rig.sessions.lock().unwrap().len();

    let node = rig
        .ask(
            "agent.run",
            json!({ "kind": "note-edit", "path": "synapse/w@main/N.md", "prompt": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(node.0, ErrorCode::BadRequest);
    let missing = rig
        .ask(
            "agent.run",
            json!({ "kind": "note-edit", "path": "nope.md", "prompt": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(missing.0, ErrorCode::NotFound);
    assert_eq!(rig.sessions.lock().unwrap().len(), started);
}

#[tokio::test]
async fn a_note_is_put_back_when_it_is_still_as_the_change_left_it_and_not_when_it_changed_again() {
    let mut rig = Rig::new(vault_of(&[("a.md", note("2", "new"))])).await;
    rig.ask(
        "note.restore",
        json!({ "path": "a.md", "before": note("1", "old"), "after": note("2", "new") }),
    )
    .await
    .unwrap();
    assert_eq!(rig.vault.lock().unwrap().files["a.md"], note("1", "old"));
    assert_eq!(rig.vault.lock().unwrap().writes, ["a.md"]);

    let mut again = Rig::new(vault_of(&[("a.md", note("3", "by hand"))])).await;
    let refused = again
        .ask(
            "note.restore",
            json!({ "path": "a.md", "before": note("1", "old"), "after": note("2", "new") }),
        )
        .await
        .unwrap_err();
    assert_eq!(refused.0, ErrorCode::Conflict);
    assert!(refused.1.contains("changed again"));
    assert!(again.vault.lock().unwrap().writes.is_empty());

    let node = again
        .ask(
            "note.restore",
            json!({ "path": "synapse/w@main/N.md", "before": "a", "after": "b" }),
        )
        .await
        .unwrap_err();
    assert_eq!(node.0, ErrorCode::BadRequest);
}

#[test]
fn a_session_is_told_where_its_folder_is_first_so_that_the_description_stays_last() {
    let prompt = note_prompt(
        NoteKind::Note,
        "Why the cache is keyed by branch",
        Harness::Claude,
        &[],
        None,
    );
    let given = session_prompt(&prompt, Path::new("/tmp/synapse-note-abc"));
    assert!(given.starts_with(&folder_sentence(Path::new("/tmp/synapse-note-abc"))));
    assert!(given.ends_with("Description:\nWhy the cache is keyed by branch"));
}

#[tokio::test]
async fn a_note_is_put_back_with_the_program_told_where_the_schemas_are() {
    let seen = Arc::new(Mutex::new(Vec::<Option<String>>::new()));
    let kept = seen.clone();
    let cli = CliRunner::new(move |run: CliRun| {
        let result = match run.args[0].as_str() {
            "vault-read" => ok(&note("2", "new")),
            _ => {
                kept.lock()
                    .unwrap()
                    .push(run.env.get("SYNAPSE_CONTENT_ROOT").cloned());
                ok("")
            }
        };
        async move { Ok(result) }
    });
    let config = AppConfig {
        work_dir: None,
        definition_paths: vec![],
        default_harness: None,
        default_models: BTreeMap::new(),
        default_efforts: BTreeMap::new(),
        env: BTreeMap::new(),
        recent_vaults: vec![],
        terminal_folder: None,
        home_cards: vec![],
        home_layout: HomeLayout {
            wide: vec![],
            left: vec![],
            right: vec![],
        },
        home_columns: HomeColumns::LeftWider,
        home_refresh_hours: 2,
        app_font: None,
        terminal_font: None,
        app_font_size: 18,
        terminal_font_size: 15,
        font_scale: 100,
        notify_when_waiting: true,
        brain_glow: true,
    };
    let (before, after) = (note("1", "old"), note("2", "new"));
    restore_note(
        &cli,
        &config,
        "a.md",
        &before,
        &after,
        Some(Path::new("/pkg/synapse")),
    )
    .await
    .unwrap();
    restore_note(&cli, &config, "a.md", &before, &after, None)
        .await
        .unwrap();
    assert_eq!(
        *seen.lock().unwrap(),
        [Some("/pkg/synapse".to_string()), None]
    );
}

#[tokio::test]
async fn it_says_so_when_synapse_has_no_projects_command_for_a_task_note() {
    let mut rig = Rig::new(Vault {
        projects_down: true,
        ..vault_of(&[])
    })
    .await;
    let error = rig
        .ask(
            "agent.run",
            json!({ "kind": "note", "what": "task", "prompt": "x" }),
        )
        .await
        .unwrap_err();
    assert_eq!(error.0, ErrorCode::Unavailable);
    assert!(error.1.contains("unknown subcommand 'projects'"));
}

const TASK_NOTE: &str = "---\nschema: vault-task-note/v1\ntask_id: sb-1\nstatus: REVIEW\nupdated: 2026-01-01T00:00:00+01:00\n---\n# A task\n";

#[tokio::test]
async fn a_person_sets_the_status_of_a_task_note_and_the_time_it_was_updated_and_nothing_else() {
    let mut rig = Rig::new(vault_of(&[("tasks/p/A task.md", TASK_NOTE.to_string())])).await;
    rig.ask(
        "note.status",
        json!({ "path": "tasks/p/A task.md", "status": "DONE" }),
    )
    .await
    .unwrap();
    let vault = rig.vault.lock().unwrap();
    assert_eq!(
        vault.sets,
        [
            "tasks/p/A task.md status DONE",
            "tasks/p/A task.md updated 2026-11-16T20:00:00+01:00"
        ]
    );
    assert_eq!(
        vault.files["tasks/p/A task.md"],
        TASK_NOTE
            .replace("status: REVIEW", "status: DONE")
            .replace("2026-01-01T00:00:00+01:00", "2026-11-16T20:00:00+01:00")
    );
    assert!(vault.writes.is_empty());
}

#[tokio::test]
async fn a_status_is_refused_for_a_note_that_is_not_a_task_a_path_that_is_not_a_note_and_a_status_that_is_not_one(
) {
    let plain = "---\nschema: vault-note/v1\ntitle: \"x\"\n---\n# x\n".to_string();
    let mut rig = Rig::new(vault_of(&[
        ("plain.md", plain),
        ("synapse/w@main/Node.md", TASK_NOTE.to_string()),
    ]))
    .await;
    for path in [
        "plain.md",
        "../x.md",
        "/etc/x.md",
        "a.txt",
        "synapse/w@main/Node.md",
    ] {
        let error = rig
            .ask("note.status", json!({ "path": path, "status": "DONE" }))
            .await
            .unwrap_err();
        assert_eq!(error.0, ErrorCode::BadRequest, "{path}");
    }
    let missing = rig
        .ask(
            "note.status",
            json!({ "path": "nope.md", "status": "DONE" }),
        )
        .await
        .unwrap_err();
    assert_eq!(missing.0, ErrorCode::NotFound);
    let wrong = rig
        .ask(
            "note.status",
            json!({ "path": "plain.md", "status": "FINISHED" }),
        )
        .await
        .unwrap_err();
    assert_eq!(wrong.0, ErrorCode::BadRequest);
    assert!(rig.vault.lock().unwrap().sets.is_empty());
}

// ---------------------------------------------------------------------------------------------
// Stopping and streaming
// ---------------------------------------------------------------------------------------------

#[test]
fn claude_streams_events_in_place_of_text_and_keeps_every_other_flag() {
    let plain = note_command(
        Harness::Claude,
        &claude_plan(),
        "p",
        &["/v".into()],
        None,
        None,
        false,
        Access::Write,
    );
    let streamed = note_command(
        Harness::Claude,
        &claude_plan(),
        "p",
        &["/v".into()],
        None,
        None,
        true,
        Access::Write,
    );
    assert_eq!(arg_after(&plain.args, "--output-format"), "text");
    assert_eq!(arg_after(&streamed.args, "--output-format"), "stream-json");
    assert!(streamed.args.contains(&"--verbose".to_string()));
    assert!(!streamed.args.contains(&"text".to_string()));
    assert!(streamed
        .args
        .contains(&"--no-session-persistence".to_string()));
    let without: Vec<String> = streamed
        .args
        .iter()
        .filter(|a| *a != "--verbose")
        .map(|a| {
            if a == "stream-json" {
                "text".to_string()
            } else {
                a.clone()
            }
        })
        .collect();
    assert_eq!(without, plain.args);
    assert!(!plain.args.contains(&"--verbose".to_string()));
}

#[test]
fn codex_and_opencode_print_json_events_only_when_streaming() {
    let command = |harness, program: &str, stream| {
        note_command(
            harness,
            &plan(program, &[], &[]),
            "p",
            &["/v".into()],
            None,
            None,
            stream,
            Access::Write,
        )
        .args
    };
    let plain = command(Harness::Codex, "codex", false);
    let streamed = command(Harness::Codex, "codex", true);
    assert_eq!(streamed[..2], ["exec", "--json"]);
    assert!(!plain.contains(&"--json".to_string()));
    let without: Vec<String> = streamed
        .iter()
        .filter(|a| *a != "--json")
        .cloned()
        .collect();
    assert_eq!(without, plain);

    let plain = command(Harness::Opencode, "opencode", false);
    let streamed = command(Harness::Opencode, "opencode", true);
    let at = streamed.iter().position(|a| a == "--format").unwrap();
    assert_eq!(streamed[at..at + 2], ["--format", "json"]);
    assert!(!plain.contains(&"--format".to_string()));
    let mut without = streamed.clone();
    without.drain(at..at + 2);
    assert_eq!(without, plain);
}

#[test]
fn an_agent_command_prints_json_events_only_with_a_line_handler() {
    for (harness, flag) in [(Harness::Codex, "--json"), (Harness::Opencode, "--format")] {
        let plain = agent_command(&run(harness, None)).args;
        assert!(!plain.contains(&flag.to_string()));
        let mut streaming = run(harness, None);
        streaming.on_line = Some(Arc::new(|_| {}));
        assert!(agent_command(&streaming).args.contains(&flag.to_string()));
    }
}

#[test]
fn the_text_of_a_stream_is_in_its_events() {
    let transcript = [
        r#"{"type":"system","subtype":"init"}"#,
        r#"{"type":"assistant","message":{"content":[{"type":"text","text":"hi"}]}}"#,
        r#"{"type":"result","subtype":"success","result":"EDITED"}"#,
    ]
    .join("\n");
    let claude = |text: &str| stream_text(Harness::Claude, text);
    assert_eq!(claude(&transcript), "EDITED");
    let none = r#"{"type":"assistant"}"#;
    assert_eq!(claude(none), "");
    let failed = r#"{"type":"result","result":"I tried.\nFAILED: why"}"#;
    assert_eq!(failure_of(&claude(failed)).as_deref(), Some("why"));
    assert_eq!(claude("not json\nstill not\n"), "");
    assert_eq!(claude(r#"{"type":"result","result":5}"#), "");
}

#[test]
fn the_text_of_a_codex_stream_is_its_last_completed_agent_message() {
    let transcript = [
        r#"{"type":"thread.started","thread_id":"t"}"#,
        r#"{"type":"item.completed","item":{"id":"i1","type":"agent_message","text":"first"}}"#,
        r#"{"type":"item.completed","item":{"id":"i2","type":"command_execution","command":"ls"}}"#,
        r#"{"type":"item.completed","item":{"id":"i3","type":"agent_message","text":"EDITED"}}"#,
        r#"{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}"#,
    ]
    .join("\n");
    assert_eq!(stream_text(Harness::Codex, &transcript), "EDITED");
    assert_eq!(
        stream_text(Harness::Codex, r#"{"type":"thread.started"}"#),
        ""
    );
}

#[test]
fn the_text_of_an_opencode_stream_is_the_text_parts_of_its_last_message() {
    let transcript = [
        r#"{"type":"text","sessionID":"s","part":{"messageID":"m1","text":"earlier"}}"#,
        r#"{"type":"tool_use","sessionID":"s","part":{"messageID":"m2","tool":"bash"}}"#,
        r#"{"type":"text","sessionID":"s","part":{"messageID":"m2","text":"EDI"}}"#,
        r#"{"type":"text","sessionID":"s","part":{"messageID":"m2","text":"TED"}}"#,
        r#"{"type":"step_finish","sessionID":"s","part":{"messageID":"m2"}}"#,
    ]
    .join("\n");
    assert_eq!(stream_text(Harness::Opencode, &transcript), "EDITED");
    assert_eq!(
        stream_text(Harness::Opencode, r#"{"type":"step_finish"}"#),
        ""
    );
}

fn plain_config() -> AppConfig {
    AppConfig {
        work_dir: None,
        definition_paths: vec![],
        default_harness: None,
        default_models: BTreeMap::new(),
        default_efforts: BTreeMap::new(),
        env: BTreeMap::new(),
        recent_vaults: vec![],
        terminal_folder: None,
        home_cards: vec![],
        home_layout: HomeLayout {
            wide: vec![],
            left: vec![],
            right: vec![],
        },
        home_columns: HomeColumns::LeftWider,
        home_refresh_hours: 2,
        app_font: None,
        terminal_font: None,
        app_font_size: 18,
        terminal_font_size: 15,
        font_scale: 100,
        notify_when_waiting: true,
        brain_glow: true,
    }
}

/// A note that reads as `texts` in turn, the last one for every read after.
fn edit_cli(texts: &[&str]) -> CliRunner {
    let texts: Vec<String> = texts.iter().map(|t| t.to_string()).collect();
    let reads = Arc::new(Mutex::new(0usize));
    CliRunner::new(move |run: CliRun| {
        let result = match run.args[0].as_str() {
            "vault-read" => {
                let mut n = reads.lock().unwrap();
                let text = texts[(*n).min(texts.len() - 1)].clone();
                *n += 1;
                ok(&text)
            }
            _ => ok(""),
        };
        async move { Ok(result) }
    })
}

fn session_of(
    result: CliResult,
) -> impl Fn(
    String,
) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<CliResult, String>> + Send>> {
    move |_| {
        let result = result.clone();
        Box::pin(async move { Ok(result) })
    }
}

#[tokio::test]
async fn a_stopped_edit_that_left_the_note_alone_says_it_was_stopped() {
    let cli = edit_cli(&["old\n"]);
    let stopped = CliResult {
        code: 143,
        stdout: String::new(),
        stderr: String::new(),
    };
    let error = edit_note(
        &cli,
        &plain_config(),
        Harness::Claude,
        session_of(stopped),
        "a.md",
        "x",
        || true,
    )
    .await
    .unwrap_err();
    assert_eq!(
        error.message,
        "The run was stopped and the note was not changed."
    );
}

#[tokio::test]
async fn a_stopped_edit_that_changed_the_note_gives_the_edit() {
    let cli = edit_cli(&["old\n", "new\n"]);
    let stopped = CliResult {
        code: 143,
        stdout: String::new(),
        stderr: String::new(),
    };
    let edit = edit_note(
        &cli,
        &plain_config(),
        Harness::Claude,
        session_of(stopped),
        "a.md",
        "x",
        || true,
    )
    .await
    .unwrap();
    assert_eq!(
        (edit.before.as_str(), edit.after.as_str()),
        ("old\n", "new\n")
    );
}

#[tokio::test]
async fn an_edit_that_was_not_stopped_and_left_the_note_alone_keeps_the_old_message() {
    let cli = edit_cli(&["old\n"]);
    let error = edit_note(
        &cli,
        &plain_config(),
        Harness::Claude,
        session_of(ok("EDITED")),
        "a.md",
        "x",
        || false,
    )
    .await
    .unwrap_err();
    assert!(
        error.message.starts_with("The note was not changed."),
        "{}",
        error.message
    );
}

#[tokio::test]
async fn a_definition_run_that_was_stopped_says_the_run_was_stopped() {
    let agent = AgentRunner::new(|_| async {
        Ok(CliResult {
            code: 143,
            stdout: String::new(),
            stderr: String::new(),
        })
    });
    let request = GenerateRequest {
        kind: DefinitionKind::Prompt,
        prompt: "x",
        current: None,
        definitions: &[],
    };
    let dir = tempdir().unwrap();
    let path = pipeline_path(dir.path());
    let env = environment(dir.path(), &[("PATH", &path)]);
    let call = |stopped: bool| {
        let (agent, env, request) = (&agent, &env, &request);
        async move {
            generate_text(
                request,
                env,
                &[],
                agent,
                AgentChoice {
                    harness: Harness::Claude,
                    model: None,
                    effort: None,
                    env: BTreeMap::new(),
                },
                None,
                None,
                move || stopped,
            )
            .await
        }
    };
    let error = call(true).await.unwrap_err();
    assert_eq!(error.message, "the run was stopped");
    let other = call(false).await.unwrap_err();
    assert!(
        other.message.starts_with("the agent failed"),
        "{}",
        other.message
    );
}

// Stopping and watching a run -------------------------------------------------------------------

fn sessions_started(rig: &Rig) -> bool {
    !rig.sessions.lock().unwrap().is_empty()
}

#[tokio::test]
async fn stopping_a_run_that_changed_nothing_says_it_was_stopped_and_the_note_was_not_changed() {
    let mut rig = Rig::new(vault_of(&[("a.md", note("1", "old"))])).await;
    let error = rig
        .ask_stopping(
            json!({ "kind": "note-edit", "path": "a.md", "prompt": "x", "run": "r-1" }),
            sessions_started,
        )
        .await
        .unwrap_err();
    assert_eq!(
        error,
        (
            ErrorCode::Unavailable,
            "The run was stopped and the note was not changed.".to_string()
        )
    );
}

#[tokio::test]
async fn stopping_a_run_after_the_note_changed_answers_the_change() {
    let mut rig = Rig::new(vault_of(&[("a.md", note("1", "old"))])).await;
    *rig.session_effect.lock().unwrap() = Some(Box::new(|v: &mut Vault| {
        v.files.insert("a.md".into(), note("2", "new"));
    }));
    let edit = rig
        .ask_stopping(
            json!({ "kind": "note-edit", "path": "a.md", "prompt": "x", "run": "r-2" }),
            sessions_started,
        )
        .await
        .unwrap();
    assert_eq!(edit["edit"]["after"], json!(note("2", "new")));
}

#[tokio::test]
async fn stopping_a_new_note_and_a_definition_says_so() {
    let mut rig = Rig::new(vault_of(&[])).await;
    let error = rig
        .ask_stopping(
            json!({ "kind": "note", "what": "note", "prompt": "x", "run": "r-3" }),
            sessions_started,
        )
        .await
        .unwrap_err();
    assert_eq!(
        error,
        (
            ErrorCode::Unavailable,
            "The run was stopped. No note was written.".to_string()
        )
    );

    let dir = tempdir().unwrap();
    let mut rig = Rig::with_path(Vault::default(), &pipeline_path(dir.path())).await;
    let error = rig
        .ask_stopping(define(json!({ "run": "r-4" })), |rig| {
            !rig.agent_runs.lock().unwrap().is_empty()
        })
        .await
        .unwrap_err();
    assert_eq!(
        error,
        (ErrorCode::Unavailable, "the run was stopped".to_string())
    );
}

#[tokio::test]
async fn an_edit_publishes_the_lines_it_prints_for_every_harness_and_a_run_without_an_id_none() {
    let mut rig = Rig::new(vault_of(&[("a.md", note("1", "old"))])).await;
    *rig.session_lines.lock().unwrap() = vec!["one".into(), "two".into()];
    *rig.session_effect.lock().unwrap() = Some(Box::new(|v: &mut Vault| {
        v.files.insert("a.md".into(), note("2", "new"));
    }));
    let edit = json!({ "kind": "note-edit", "path": "a.md", "prompt": "x" });
    let mut with_run = edit.clone();
    with_run["run"] = json!("r-5");
    rig.ask("agent.run", with_run).await.unwrap();
    {
        let sessions = rig.sessions.lock().unwrap();
        assert!(sessions[0].stream && sessions[0].on_line.is_some());
    }
    type Seen = Arc<Mutex<Vec<(Value, Option<u64>)>>>;
    let seen: Seen = Arc::new(Mutex::new(vec![]));
    let sink = seen.clone();
    let _unsubscribe = rig.runs.subscribe(
        "r-5",
        None,
        Arc::new(move |data, cursor| sink.lock().unwrap().push((data, cursor))),
    );
    assert_eq!(
        *seen.lock().unwrap(),
        vec![
            (json!({ "line": "one" }), Some(0)),
            (json!({ "line": "two" }), Some(1))
        ]
    );

    // Without an id nothing is streamed; with Codex it is.
    *rig.session_effect.lock().unwrap() = Some(Box::new(|v: &mut Vault| {
        v.files.insert("a.md".into(), note("3", "newer"));
    }));
    rig.ask("agent.run", edit.clone()).await.unwrap();
    let mut codex = edit;
    codex["run"] = json!("r-6");
    codex["harness"] = json!("Codex");
    *rig.session_effect.lock().unwrap() = Some(Box::new(|v: &mut Vault| {
        v.files.insert("a.md".into(), note("4", "newest"));
    }));
    rig.ask("agent.run", codex).await.unwrap();
    let sessions = rig.sessions.lock().unwrap();
    assert!(!sessions[1].stream && sessions[1].on_line.is_none());
    assert!(sessions[2].stream && sessions[2].on_line.is_some());
}

#[tokio::test]
async fn a_definition_publishes_the_lines_it_prints_for_every_harness_and_a_run_without_an_id_none()
{
    let dir = tempdir().unwrap();
    let mut rig = Rig::with_path(Vault::default(), &pipeline_path(dir.path())).await;
    *rig.agent_lines.lock().unwrap() = vec!["one".into(), "two".into()];
    *rig.agent_answer.lock().unwrap() = ok(&format!(
        "{}\n{}",
        json!({ "type": "assistant" }),
        json!({ "type": "result", "result": "Pipeline P {}" })
    ));
    let answer = rig
        .ask("agent.run", define(json!({ "run": "r-7" })))
        .await
        .unwrap();
    assert_eq!(
        answer,
        json!({ "kind": "definition", "text": "Pipeline P {}\n" })
    );
    type Seen = Arc<Mutex<Vec<(Value, Option<u64>)>>>;
    let seen: Seen = Arc::new(Mutex::new(vec![]));
    let sink = seen.clone();
    let _unsubscribe = rig.runs.subscribe(
        "r-7",
        None,
        Arc::new(move |data, cursor| sink.lock().unwrap().push((data, cursor))),
    );
    assert_eq!(
        *seen.lock().unwrap(),
        vec![
            (json!({ "line": "one" }), Some(0)),
            (json!({ "line": "two" }), Some(1))
        ]
    );

    // Without an id nothing is streamed; with Codex it is, and its text is in its events.
    *rig.agent_answer.lock().unwrap() = ok(
        r#"{"type":"item.completed","item":{"id":"i","type":"agent_message","text":"Pipeline P {}"}}"#,
    );
    rig.ask("agent.run", define(json!({}))).await.unwrap();
    rig.ask(
        "agent.run",
        define(json!({ "run": "r-8", "harness": "Codex" })),
    )
    .await
    .unwrap();
    let runs = rig.agent_runs.lock().unwrap();
    assert!(runs[0].on_line.is_some());
    assert!(runs[1].on_line.is_none());
    assert!(runs[2].on_line.is_some());
}

#[tokio::test]
async fn a_note_and_an_input_run_stream_their_session_for_every_harness_and_without_an_id_not() {
    let mut rig = Rig::new(vault_of(&[])).await;
    let note = json!({ "kind": "note", "what": "note", "prompt": "x" });
    let mut with_run = note.clone();
    with_run["run"] = json!("r-9");
    let mut codex = note.clone();
    codex["run"] = json!("r-10");
    codex["harness"] = json!("Codex");
    // No note is written, so each run ends with an error; the sessions are what is looked at.
    for request in [with_run, note, codex] {
        let _ = rig.ask("agent.run", request).await;
    }
    {
        let sessions = rig.sessions.lock().unwrap();
        assert!(sessions[0].stream && sessions[0].on_line.is_some());
        assert!(!sessions[1].stream && sessions[1].on_line.is_none());
        assert!(sessions[2].stream && sessions[2].on_line.is_some());
    }

    let valid = ok("{\"task_note\": \"tasks/a.md\"}");
    let mut rig = Rig::new(declaring(
        task_input(),
        &[valid.clone(), valid.clone(), valid],
    ))
    .await;
    rig.ask("agent.run", fill(json!({ "run": "r-11" })))
        .await
        .unwrap();
    rig.ask("agent.run", fill(json!({}))).await.unwrap();
    rig.ask(
        "agent.run",
        fill(json!({ "run": "r-12", "harness": "Codex" })),
    )
    .await
    .unwrap();
    let sessions = rig.sessions.lock().unwrap();
    assert!(sessions[0].stream && sessions[0].on_line.is_some());
    assert!(!sessions[1].stream && sessions[1].on_line.is_none());
    assert!(sessions[2].stream && sessions[2].on_line.is_some());
}

#[tokio::test]
async fn a_run_id_that_is_running_cannot_be_started_again_and_stopping_an_unknown_id_is_fine() {
    let mut rig = Rig::new(vault_of(&[("a.md", note("1", "old"))])).await;
    rig.ask("agent.stop", json!({ "run": "nobody" }))
        .await
        .unwrap();
    let _held = rig.runs.start("busy").unwrap();
    let error = rig
        .ask(
            "agent.run",
            json!({ "kind": "note-edit", "path": "a.md", "prompt": "x", "run": "busy" }),
        )
        .await
        .unwrap_err();
    assert_eq!(error.0, ErrorCode::Conflict);
}

// Filling in the input of a run ---------------------------------------------------------------

/// A vault whose pipeline `Implement` declares this input, with these session answers in turn.
fn declaring(input: Value, answers: &[CliResult]) -> Vault {
    Vault {
        shown: Some(ok(
            &json!({ "name": "Implement", "input": input }).to_string()
        )),
        session_answers: answers.iter().cloned().collect(),
        ..Vault::default()
    }
}

fn task_input() -> Value {
    json!({ "type": "object", "properties": { "task_note": { "type": "string" } } })
}

fn fill(extra: Value) -> Value {
    let mut base =
        json!({ "kind": "run-input", "pipeline": "Implement", "prompt": "the clone task" });
    for (k, v) in extra.as_object().unwrap() {
        base[k] = v.clone();
    }
    base
}

#[tokio::test]
async fn a_pipeline_without_input_is_refused_and_starts_no_session() {
    let mut rig = Rig::new(declaring(Value::Null, &[])).await;
    let error = rig.ask("agent.run", fill(json!({}))).await.unwrap_err();
    assert_eq!(
        error,
        (
            ErrorCode::Conflict,
            "Implement declares no input".to_string()
        )
    );
    assert!(rig.sessions.lock().unwrap().is_empty());

    // A pipeline the program does not know is not found, again with no session.
    let mut rig = Rig::new(Vault::default()).await;
    let error = rig.ask("agent.run", fill(json!({}))).await.unwrap_err();
    assert_eq!(error.0, ErrorCode::NotFound);
    assert!(rig.sessions.lock().unwrap().is_empty());
}

#[tokio::test]
async fn a_valid_answer_is_returned_pretty_printed_after_one_session() {
    let mut rig = Rig::new(declaring(
        task_input(),
        &[ok("```json\n{\"task_note\": \"tasks/a.md\"}\n```")],
    ))
    .await;
    let answer = rig.ask("agent.run", fill(json!({}))).await.unwrap();
    let pretty = "{\n  \"task_note\": \"tasks/a.md\"\n}";
    assert_eq!(answer, json!({ "kind": "run-input", "text": pretty }));
    assert_eq!(rig.sessions.lock().unwrap().len(), 1);
    let v = rig.vault.lock().unwrap();
    assert_eq!(v.checked, vec![pretty.to_string()]);
    let prompt = &rig.sessions.lock().unwrap()[0].prompt;
    assert!(prompt.starts_with("Fill in the input of the pipeline Implement"));
    assert!(prompt.contains("the clone task"));
    assert!(prompt.contains("\"task_note\""));
}

#[tokio::test]
async fn an_answer_with_problems_gets_one_more_session_with_the_problems_in_its_prompt() {
    let mut vault = declaring(
        task_input(),
        &[
            ok("{\"task_note\": 1}"),
            ok("{\"task_note\": \"tasks/a.md\"}"),
            ok("{\"task_note\": \"never asked\"}"),
        ],
    );
    vault.checks = VecDeque::from([
        CliResult {
            code: 2,
            stdout: String::new(),
            stderr: "error: input.task_note: not a string\n  note: as declared\nerror: input: one more\n"
                .into(),
        },
        CliResult {
            code: 2,
            stdout: String::new(),
            stderr: "error: still wrong\n".into(),
        },
    ]);
    let mut rig = Rig::new(vault).await;
    let answer = rig.ask("agent.run", fill(json!({}))).await.unwrap();
    // The second answer is returned as it is: the dialog checks it again.
    assert_eq!(
        answer["text"],
        json!("{\n  \"task_note\": \"tasks/a.md\"\n}")
    );
    {
        let sessions = rig.sessions.lock().unwrap();
        assert_eq!(sessions.len(), 2);
        let second = &sessions[1].prompt;
        assert!(second.contains(
            "These problems were found in your answer:\nerror: input.task_note: not a string\nerror: input: one more\n"
        ));
        assert!(!second.contains("note: as declared"));
        assert!(second.contains(
            "The input holds this JSON now: add to this; keep what the description does not change.\n{\n  \"task_note\": 1\n}"
        ));
    }
    assert_eq!(rig.vault.lock().unwrap().checked.len(), 1);

    // A second answer that is not JSON gives back the first.
    let mut vault = declaring(task_input(), &[ok("{\"task_note\": 1}"), ok("Sorry.")]);
    vault.checks = VecDeque::from([CliResult {
        code: 2,
        stdout: String::new(),
        stderr: "error: bad\n".into(),
    }]);
    let mut rig = Rig::new(vault).await;
    let answer = rig.ask("agent.run", fill(json!({}))).await.unwrap();
    assert_eq!(answer["text"], json!("{\n  \"task_note\": 1\n}"));
}

#[tokio::test]
async fn an_answer_that_is_not_json_is_refused_with_what_the_agent_said() {
    let mut rig = Rig::new(declaring(
        task_input(),
        &[ok("I could not find that note.")],
    ))
    .await;
    let error = rig.ask("agent.run", fill(json!({}))).await.unwrap_err();
    assert_eq!(
        error,
        (
            ErrorCode::Unavailable,
            "The agent did not answer with JSON: I could not find that note.".to_string()
        )
    );
    assert!(rig.vault.lock().unwrap().checked.is_empty());
}

#[tokio::test]
async fn the_session_is_a_read_session_with_no_writable_folders() {
    let mut rig = Rig::new(Vault {
        vault: Some("/vault".into()),
        ..declaring(task_input(), &[ok("{}")])
    })
    .await;
    rig.ask(
        "agent.run",
        fill(json!({ "current": "{\"task_note\": \"x\"}" })),
    )
    .await
    .unwrap();
    let sessions = rig.sessions.lock().unwrap();
    assert_eq!(sessions[0].access, Access::Read);
    assert!(sessions[0].writable.is_empty());
    assert!(!sessions[0].stream && sessions[0].on_line.is_none());
    assert_eq!(sessions[0].env.get("MARK").map(String::as_str), Some("x"));
    assert!(sessions[0].prompt.contains("{\"task_note\": \"x\"}"));
}

#[tokio::test]
async fn a_stopped_fill_says_it_was_stopped() {
    let mut rig = Rig::new(declaring(task_input(), &[])).await;
    let error = rig
        .ask_stopping(fill(json!({ "run": "r-fill" })), sessions_started)
        .await
        .unwrap_err();
    assert_eq!(
        error,
        (ErrorCode::Unavailable, "The run was stopped.".to_string())
    );
}

#[tokio::test]
async fn the_default_harness_and_model_fill_in_when_none_is_given() {
    let mut rig = Rig::new(declaring(task_input(), &[ok("{}"), ok("{}")])).await;
    rig.ask(
        "config.set",
        json!({ "patch": { "defaultHarness": "Codex", "defaultModels": { "Codex": "gpt-x" } } }),
    )
    .await
    .unwrap();
    rig.ask("agent.run", fill(json!({}))).await.unwrap();
    rig.ask(
        "agent.run",
        fill(json!({ "harness": "Claude", "model": "opus" })),
    )
    .await
    .unwrap();
    let sessions = rig.sessions.lock().unwrap();
    let chosen: Vec<(Harness, Option<String>)> = sessions
        .iter()
        .map(|s| (s.harness, s.model.clone()))
        .collect();
    assert_eq!(
        chosen,
        vec![
            (Harness::Codex, Some("gpt-x".to_string())),
            (Harness::Claude, Some("opus".to_string()))
        ]
    );
    assert!(!sessions[0]
        .prompt
        .contains("Run one command in each Bash call"));
}
