//! Running the Synapse programs: what is allowed, the environment they run in, and running them.

// Some cases need a Unix shell or socket; what only they use is unused on Windows.
#![cfg_attr(windows, allow(unused_imports, dead_code))]

mod support;

use std::collections::BTreeMap;
use synapse_desktop_host::cli::{cli_environment, refuse_cli, CliRun, CliRunner};
use synapse_desktop_host::messages::{
    AppConfig,
    CliBinary::{Synapse, SynapsePipeline},
    HomeColumns, HomeLayout,
};

fn args(list: &[&str]) -> Vec<String> {
    list.iter().map(|a| a.to_string()).collect()
}

fn refused(binary: synapse_desktop_host::messages::CliBinary, list: &[&str]) -> Option<String> {
    refuse_cli(binary, &args(list))
}

fn allowed(binary: synapse_desktop_host::messages::CliBinary, list: &[&str]) {
    assert_eq!(refused(binary, list), None, "{list:?}");
}

fn refuses(binary: synapse_desktop_host::messages::CliBinary, list: &[&str], about: &str) {
    let reason = refused(binary, list).unwrap_or_else(|| panic!("{list:?} was allowed"));
    assert!(
        reason.contains(about),
        "{list:?}: {reason} does not say {about}"
    );
}

fn empty_config() -> AppConfig {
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

#[test]
fn the_read_only_and_housekeeping_subcommands_of_synapse_pipeline_are_allowed() {
    for sub in [
        "check",
        "show",
        "definitions",
        "list",
        "info",
        "changes",
        "cleanup",
    ] {
        allowed(SynapsePipeline, &[sub, "x"]);
    }
    // A run is started through run.start.
    refuses(SynapsePipeline, &["run", "p"], "not allowed");
}

#[test]
fn synapse_pipeline_name_is_allowed() {
    allowed(SynapsePipeline, &["name", "synapse-001", "Fix login"]);
    allowed(SynapsePipeline, &["name", "synapse-001"]);
}

#[test]
fn export_takes_one_pipeline_name() {
    allowed(SynapsePipeline, &["export", "Develop_Feature"]);
    for rest in [
        &[][..],
        &["A", "B"],
        &["../a"],
        &["1a"],
        &["a-b"],
        &["A\n"],
        &[""],
        &["--out"],
    ] {
        refuses(
            SynapsePipeline,
            &[&["export"], rest].concat(),
            "one pipeline name",
        );
    }
    refuses(Synapse, &["export", "A"], "not allowed");
}

#[test]
fn export_writes_only_to_an_absolute_json_path() {
    let root = if cfg!(windows) { "C:\\" } else { "/" };
    let json = format!("{root}my files/A.json");
    allowed(SynapsePipeline, &["export", "A", "--out", &json]);
    let other = format!("{root}my files/A.synapse");
    for path in ["A.json", "../A.json", "", "--json", &other, root] {
        refuses(
            SynapsePipeline,
            &["export", "A", "--out", path],
            "an absolute path that ends in .json",
        );
    }
    for rest in [
        &["A", "--out"][..],
        &["--out", &json],
        &["--out", &json, "A"],
        &["../a", "--out", &json],
        &["A", "--to", &json],
        &["A", "--out", &json, "--out", &json],
    ] {
        refuses(
            SynapsePipeline,
            &[&["export"], rest].concat(),
            "one pipeline name",
        );
    }
}

#[test]
fn import_reads_standard_input_only() {
    for rest in [
        &["-", "--json"][..],
        &["-", "--json", "--dry-run"],
        &["-", "--json", "--replace", "Developer", "Reviewer"],
        &["-", "--json", "--dry-run", "--replace", "Developer"],
    ] {
        allowed(SynapsePipeline, &[&["import"], rest].concat());
    }
    for rest in [
        &[][..],
        &["/tmp/a.json", "--json"],
        &["a.json"],
        &["--json", "-"],
    ] {
        refuses(
            SynapsePipeline,
            &[&["import"], rest].concat(),
            "only standard input",
        );
    }
    for rest in [
        &[][..],
        &["--dry-run"],
        &["--json", "--force"],
        &["--json", "--dry-run", "--dry-run"],
        &["--json", "/tmp/a.json"],
        &["--json", "--replace"],
        &["--json", "--replace", "A", "--dry-run"],
        &["--json", "--replace", "../a"],
    ] {
        refuses(
            SynapsePipeline,
            &[&["import", "-"], rest].concat(),
            "import takes only",
        );
    }
}

#[test]
fn import_may_replace_more_than_32_definitions() {
    let replacing = |count: usize| {
        let mut list = vec!["import", "-", "--json", "--replace"];
        list.extend(std::iter::repeat_n("Developer", count));
        list
    };
    allowed(SynapsePipeline, &replacing(40));
    allowed(SynapsePipeline, &replacing(996));
    refuses(SynapsePipeline, &replacing(997), "too many");
}

#[test]
fn config_status_and_the_read_only_commands_of_the_vault_are_allowed() {
    refuses(Synapse, &["write-node"], "not allowed");
    refuses(Synapse, &["vault-delete", "a.md"], "not allowed");
    allowed(Synapse, &["vault-list"]);
    refuses(Synapse, &["vault-list", "x"], "no arguments");
    allowed(Synapse, &["vault-read", "designs/a.md"]);
    allowed(Synapse, &["vault-search-text", "two words"]);
    allowed(Synapse, &["vault-links", "a.md"]);
    allowed(Synapse, &["vault-backlinks", "a.md"]);
    allowed(Synapse, &["vault-doc-map", "a.md"]);
    refuses(Synapse, &["vault-doc-map", "--x"], "one argument");
    refuses(Synapse, &["vault-doc-map"], "one argument");
    allowed(
        Synapse,
        &[
            "vault-search",
            "--fields",
            "frontmatter.title,frontmatter.updated",
        ],
    );
    refuses(Synapse, &["vault-search"], "only --fields");
    refuses(Synapse, &["vault-search", "--fields"], "only --fields");
    refuses(
        Synapse,
        &["vault-search", "--fields", "a b"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--namespace", "x@y"],
        "only --fields",
    );
    refuses(Synapse, &["vault-read"], "one argument");
    refuses(Synapse, &["vault-read", "--help"], "one argument");
    refuses(Synapse, &["vault-read", "a.md", "b.md"], "one argument");
    refuses(Synapse, &["vault-write", "a.md"], "not allowed");
    refuses(Synapse, &["vault-patch", "a.md"], "not allowed");
    refuses(Synapse, &["status"], "not allowed");
    allowed(Synapse, &["config", "list"]);
    allowed(Synapse, &["config", "list", "--format", "json"]);
    allowed(Synapse, &["config", "set", "SYNAPSE_VAULT_DIR", "/a b"]);
    allowed(
        Synapse,
        &["config", "set", "SYNAPSE_VAULT_PUSH_EVERY", "--x"],
    );
    allowed(Synapse, &["config", "unset", "SYNAPSE_VAULT_DIR"]);
}

#[test]
fn the_views_and_reports_of_vault_search_and_vault_check_are_allowed() {
    allowed(
        Synapse,
        &[
            "vault-search",
            "--fields",
            "frontmatter.title",
            "--format",
            "json",
        ],
    );
    allowed(
        Synapse,
        &[
            "vault-search",
            "--format",
            "text",
            "--fields",
            "frontmatter.title",
        ],
    );
    allowed(Synapse, &["vault-search", "--view", "Open_Tasks"]);
    allowed(
        Synapse,
        &["vault-search", "--view", "Open_Tasks", "--format", "json"],
    );
    allowed(
        Synapse,
        &["vault-search", "--report", "Status", "--format", "json"],
    );
    allowed(
        Synapse,
        &[
            "vault-search",
            "--format",
            "json",
            "--report",
            "Status",
            "--source",
            "-",
        ],
    );
    allowed(
        Synapse,
        &[
            "vault-search",
            "--view",
            "Open_Tasks",
            "--source",
            "-",
            "--format",
            "text",
        ],
    );
    allowed(Synapse, &["vault-search", "--views"]);
    allowed(Synapse, &["vault-search", "--views", "--format", "json"]);
    allowed(Synapse, &["vault-search", "--format", "json", "--reports"]);
    allowed(Synapse, &["vault-check", "--format", "json"]);
    allowed(
        Synapse,
        &["vault-check", "--format", "json", "--source", "-"],
    );
    allowed(
        Synapse,
        &["vault-check", "--source", "-", "--format", "json"],
    );
    refuses(
        Synapse,
        &["vault-search", "--format", "json"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--fields", "a", "--format", "xml"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--fields", "a", "--fields", "b"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--fields", "a", "--source", "-"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--fields", "a", "--view", "Open_Tasks"],
        "only --fields",
    );
    refuses(Synapse, &["vault-search", "--view"], "only --fields");
    refuses(Synapse, &["vault-search", "--view", "1st"], "only --fields");
    refuses(
        Synapse,
        &["vault-search", "--view", "Open-Tasks"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--report", "../Status"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--view", "A", "--report", "B"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--views", "--reports"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--views", "--views"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--views", "--source", "-"],
        "only --fields",
    );
    refuses(
        Synapse,
        &["vault-search", "--view", "A", "--source", "file.synapse"],
        "only --fields",
    );
    refuses(
        Synapse,
        &[
            "vault-search",
            "--view",
            "A",
            "--source",
            "-",
            "--source",
            "-",
        ],
        "only --fields",
    );
    refuses(Synapse, &["vault-check"], "only --format json");
    refuses(
        Synapse,
        &["vault-check", "--format", "text"],
        "only --format json",
    );
    refuses(
        Synapse,
        &["vault-check", "--source", "-"],
        "only --format json",
    );
    refuses(
        Synapse,
        &["vault-check", "--format", "json", "--source", "a.synapse"],
        "only --format json",
    );
    refuses(
        Synapse,
        &["vault-check", "--format", "json", "--format", "json"],
        "only --format json",
    );
    refuses(
        Synapse,
        &["vault-check", "--format", "json", "--fix"],
        "only --format json",
    );
}

#[test]
fn projects_may_be_listed_and_one_added_and_nothing_else_of_it() {
    allowed(Synapse, &["projects"]);
    allowed(Synapse, &["projects", "list"]);
    allowed(Synapse, &["projects", "--format", "json"]);
    allowed(Synapse, &["projects", "list", "--format", "text"]);
    allowed(Synapse, &["projects", "add", "thing", "tg"]);
    refuses(Synapse, &["projects", "--format", "xml"], "list or add");
    refuses(Synapse, &["projects", "list", "extra"], "list or add");
    refuses(Synapse, &["projects", "remove", "thing"], "list or add");
    refuses(Synapse, &["projects", "add", "thing"], "name and a prefix");
    refuses(
        Synapse,
        &["projects", "add", "--x", "tg"],
        "name and a prefix",
    );
    refuses(
        Synapse,
        &["projects", "add", "thing", "tg", "more"],
        "name and a prefix",
    );
    refuses(SynapsePipeline, &["projects"], "not allowed");
}

#[test]
fn the_five_forms_of_brain_the_page_needs_are_allowed_and_nothing_else_of_it() {
    let forms: [&[&str]; 7] = [
        &["brain", "list", "--format", "json"],
        &[
            "brain",
            "log",
            "--since",
            "2026-01-31T09:00:00Z",
            "--format",
            "json",
        ],
        &["brain", "pin", "f-0a1b2c3d"],
        &["brain", "unpin", "f-0a1b2c3d"],
        &["brain", "forget", "f-0a1b2c3d"],
        &["brain", "forget", "e-0a1b2c3d"],
        &["brain", "forget", "i-0a1b2c3d"],
    ];
    for form in forms {
        allowed(Synapse, form);
    }
    let others: [&[&str]; 28] = [
        &["brain"],
        &["brain", "list"],
        &["brain", "list", "--format", "text"],
        &["brain", "list", "--format", "json", "x"],
        &["brain", "pin"],
        &["brain", "pin", "e-0a1b2c3d"],
        &["brain", "unpin", "e-0a1b2c3d"],
        &["brain", "pin", "f-0a1b2c3d", "x"],
        &["brain", "pin", "f-0A1B2C3D"],
        &["brain", "pin", "f-0a1b2c3"],
        &["brain", "forget"],
        &["brain", "forget", "--help"],
        &["brain", "forget", "f-0a1b2c3d4"],
        &["brain", "forget", "f-0a1b2c3g"],
        &["brain", "forget", "x-0a1b2c3d"],
        &["brain", "forget", "f-0a1b2c3d\n"],
        &["brain", "forget", "e-0a1b2c3d", "f-0a1b2c3d"],
        &["brain", "log"],
        &["brain", "log", "--follow", "--format", "json"],
        &[
            "brain",
            "log",
            "--since",
            "2026-01-31T09:00:00Z",
            "--format",
            "json",
            "--follow",
        ],
        &[
            "brain",
            "log",
            "--since",
            "2026-01-31T09:00:00Z",
            "--format",
            "text",
        ],
        &["brain", "log", "--since", "2026-01-31", "--format", "json"],
        &[
            "brain",
            "log",
            "--since",
            "2026-01-31T09:00:00+01:00",
            "--format",
            "json",
        ],
        &[
            "brain",
            "log",
            "--since",
            "2026-01-31T09:00:00Z\n",
            "--format",
            "json",
        ],
        &[
            "brain",
            "log",
            "--since",
            "2026-01-31T09:00:00Z",
            "--format",
            "json",
            "x",
        ],
        &["brain", "learn", "x"],
        &["brain", "sleep"],
        &["brain", "ask", "x"],
    ];
    for other in others {
        refuses(Synapse, other, "brain takes only");
    }
    refuses(
        SynapsePipeline,
        &["brain", "list", "--format", "json"],
        "not allowed",
    );
}

#[test]
fn personality_may_be_shown_as_json_and_nothing_else_of_it() {
    let form = ["personality", "show", "--format", "json"];
    allowed(Synapse, &form);
    let others: [&[&str]; 10] = [
        &["personality"],
        &["personality", "show"],
        &["personality", "show", "--format", "text"],
        &["personality", "show", "--format", "json", "x"],
        &["personality", "seed", "x"],
        &["personality", "seed"],
        &["personality", "notice", "x", "--session", "claude:s1"],
        &["personality", "log"],
        &["personality", "reset"],
        &["personality", "--help"],
    ];
    for other in others {
        refuses(
            Synapse,
            other,
            "personality takes only show with --format json",
        );
    }
    refuses(SynapsePipeline, &form, "not allowed");
}

#[test]
fn the_four_schema_forms_the_app_needs_are_allowed_each_with_json_and_nothing_else() {
    let refusal = "schema takes list, show <id>, check - or new <kind>, each with --json";
    for list in [
        &["schema", "list", "--json"][..],
        &["schema", "show", "vault-task-note/v1", "--json"],
        &["schema", "show", "my_kind/v2", "--json"],
        &["schema", "show", "a/b/c", "--json"],
        &["schema", "check", "-", "--json"],
        &["schema", "new", "meeting-note", "--json"],
        &["schema", "new", "m2", "--json"],
    ] {
        allowed(Synapse, list);
    }
    for list in [
        &["schema"][..],
        &["schema", "list"],
        &["schema", "list", "--json", "--extra"],
        &["schema", "show", "meeting-note", "--json"],
        &["schema", "show", "../etc/v1", "--json"],
        &["schema", "show", "kind/", "--json"],
        &["schema", "show", "/v1", "--json"],
        &["schema", "show", "kind/v1"],
        &["schema", "check", "file.synapse", "--json"],
        &["schema", "check", "-"],
        &["schema", "new", "Meeting", "--json"],
        &["schema", "new", "-kind", "--json"],
        &["schema", "new", "kind/v1", "--json"],
        &["schema", "new", "meeting-note"],
        &["schema", "delete", "kind/v1", "--json"],
    ] {
        assert_eq!(refused(Synapse, list).as_deref(), Some(refusal), "{list:?}");
    }
    refuses(
        SynapsePipeline,
        &["schema", "list", "--json"],
        "not allowed",
    );
}

const NS: [&str; 2] = ["--namespace", "widget@main"];

/// The words before the namespace, and the namespace.
fn in_namespace<'a>(form: &[&'a str]) -> Vec<&'a str> {
    [form, &NS].concat()
}

fn refuses_index(list: &[&str]) {
    refuses(Synapse, list, "of the code index only");
}

#[test]
fn each_form_that_reads_a_code_index_is_allowed() {
    for form in [
        &["index", "map", "--json"][..],
        &["index", "show", "src/app", "--json"],
        &["index", "show", "(root)", "--json"],
        &["index", "show", ".", "--cluster", "--json"],
        &["index", "find", "two words", "--limit", "50", "--json"],
        &["callers", "Resolve", "--json", "--limit", "200"],
        &["callers", "Resolve", "--defs", "--json", "--limit", "200"],
    ] {
        allowed(Synapse, &in_namespace(form));
    }
}

#[test]
fn the_other_commands_and_flags_of_the_code_index_are_refused() {
    refuses_index(&["index"]);
    refuses_index(&["index", "refresh"]);
    refuses_index(&in_namespace(&["index", "refresh"]));
    refuses_index(&["index", "refresh", "--repo", "/work/widget"]);
    refuses_index(&["index", "list", "--json"]);
    refuses_index(&in_namespace(&["index", "lookup", "src/a.adb"]));
    refuses_index(&in_namespace(&["index", "map", "--clusters", "--json"]));
    refuses_index(&in_namespace(&[
        "callers", "Resolve", "--all", "--json", "--limit", "200",
    ]));
    refuses_index(&[
        "callers",
        "Resolve",
        "--refs",
        "/x/_refs.tsv",
        "--json",
        "--limit",
        "200",
    ]);
}

#[test]
fn a_form_of_the_code_index_without_json_a_limit_or_a_namespace_is_refused() {
    refuses_index(&in_namespace(&["index", "map"]));
    refuses_index(&["index", "map", "--json"]);
    refuses_index(&in_namespace(&["index", "show", "src"]));
    refuses_index(&in_namespace(&["index", "find", "a", "--json"]));
    refuses_index(&in_namespace(&["callers", "Resolve"]));
    refuses_index(&in_namespace(&["callers", "Resolve", "--json"]));
}

#[test]
fn a_flag_nothing_or_too_much_is_refused_as_what_is_looked_for_in_the_code_index() {
    let find = |text: &str| {
        refused(
            Synapse,
            &in_namespace(&["index", "find", text, "--limit", "50", "--json"]),
        )
    };
    assert!(find("--help").is_some());
    assert!(find("").is_some());
    assert!(find(&"a".repeat(1025)).is_some());
    assert!(find(&"é".repeat(1024)).is_none());
    refuses_index(&in_namespace(&["index", "show", "--cluster", "--json"]));
    refuses_index(&in_namespace(&[
        "callers", "--refs", "--json", "--limit", "200",
    ]));
}

#[test]
fn a_namespace_with_a_space_is_taken_as_of_a_folder_without_a_remote() {
    let args = ["index", "map", "--json", "--namespace", "my repo@main"];
    allowed(Synapse, &args);
}

#[test]
fn a_bad_limit_a_bad_namespace_and_an_extra_argument_are_refused_for_the_code_index() {
    for limit in ["-1", "x"] {
        refuses_index(&in_namespace(&[
            "index", "find", "a", "--limit", limit, "--json",
        ]));
    }
    for bad in [
        "widget", "@main", "widget@", "../x@y", "-a@b", "a\tb@c", "a@b\n", "a\\b@c", "",
    ] {
        refuses_index(&["index", "map", "--json", "--namespace", bad]);
    }
    refuses_index(&["index", "map", "--json", NS[0], NS[1], "extra"]);
    refuses_index(&in_namespace(&["index", "show", "a", "b", "--json"]));
}

#[test]
fn the_commands_that_build_an_index_and_those_of_the_work_directory_are_not_allowed() {
    refuses(Synapse, &["work-dir", "--list"], "not allowed");
    refuses(Synapse, &["work-dir", "--root"], "not allowed");
    refuses(Synapse, &["tags-cache", "--dump", "x"], "not allowed");
    refuses(Synapse, &["build-refs"], "not allowed");
}

#[test]
fn the_rest_of_config_is_refused_other_actions_bad_names_wrong_counts() {
    refuses(Synapse, &["config"], "list, set or unset");
    refuses(Synapse, &["config", "frob"], "list, set or unset");
    refuses(
        Synapse,
        &["config", "list", "--format", "xml"],
        "only --format",
    );
    refuses(Synapse, &["config", "list", "extra"], "only --format");
    refuses(
        Synapse,
        &["config", "set", "lower_case", "v"],
        "name and a value",
    );
    refuses(
        Synapse,
        &["config", "set", "--help", "v"],
        "name and a value",
    );
    refuses(Synapse, &["config", "set", "SYNAPSE_X"], "name and a value");
    refuses(Synapse, &["config", "unset"], "setting name");
}

#[test]
fn a_call_with_no_subcommand_and_one_that_starts_with_a_flag_are_refused() {
    refuses(SynapsePipeline, &[], "subcommand is required");
    refuses(SynapsePipeline, &["--help"], "not allowed");
}

#[test]
fn too_many_arguments_a_long_one_and_a_nul_are_refused() {
    let many: Vec<&str> = std::iter::once("show")
        .chain(std::iter::repeat_n("a", 32))
        .collect();
    refuses(SynapsePipeline, &many, "too many");
    let long = "a".repeat(5000);
    refuses(SynapsePipeline, &["show", &long], "too long");
    refuses(
        SynapsePipeline,
        &["show", "a\0b"],
        "too long or holds a NUL",
    );
}

fn map(pairs: &[(&str, &str)]) -> BTreeMap<String, String> {
    pairs
        .iter()
        .map(|(k, v)| (k.to_string(), v.to_string()))
        .collect()
}

#[test]
fn the_environment_is_as_it_is_when_the_app_sets_nothing() {
    assert_eq!(
        cli_environment(&map(&[("A", "1")]), &empty_config()),
        map(&[("A", "1")])
    );
}

#[test]
fn the_work_directory_and_the_definition_folders_of_the_app_are_set_before_the_inherited() {
    let config = AppConfig {
        work_dir: Some("/w".into()),
        ..empty_config()
    };
    assert_eq!(
        cli_environment(&map(&[]), &config)["SYNAPSE_WORK_DIR"],
        "/w"
    );

    let separator = if cfg!(windows) { ";" } else { ":" };
    let inherited = ["/x", "/y"].join(separator);
    let base = map(&[("SYNAPSE_PIPELINE_PATH", inherited.as_str())]);
    let config = AppConfig {
        definition_paths: vec!["/mine".into()],
        ..empty_config()
    };
    let env = cli_environment(&base, &config);
    assert_eq!(
        env["SYNAPSE_PIPELINE_PATH"],
        ["/mine", "/x", "/y"].join(separator)
    );
    // What it was given is as it was.
    assert_eq!(base["SYNAPSE_PIPELINE_PATH"], inherited);
}

#[test]
fn the_variables_the_user_set_are_over_the_environment_and_over_what_the_app_sets() {
    let config = AppConfig {
        work_dir: Some("/w".into()),
        env: map(&[
            ("SYNAPSE_VAULT_DIR", "/mine"),
            ("SYNAPSE_WORK_DIR", "/elsewhere"),
        ]),
        ..empty_config()
    };
    let env = cli_environment(
        &map(&[("SYNAPSE_VAULT_DIR", "/inherited"), ("KEEP", "k")]),
        &config,
    );
    assert_eq!(env["SYNAPSE_VAULT_DIR"], "/mine");
    assert_eq!(env["SYNAPSE_WORK_DIR"], "/elsewhere");
    assert_eq!(env["KEEP"], "k");
}

#[cfg(unix)]
mod running {
    use super::*;

    /// A `synapse` that is this script, on a PATH of its own.
    fn fake(dir: &std::path::Path, script: &str) -> BTreeMap<String, String> {
        let path = dir.join("synapse");
        support::executable(&path, &format!("#!/bin/sh\n{script}\n"));
        map(&[("PATH", &format!("{}:/usr/bin:/bin", dir.display()))])
    }

    #[tokio::test]
    async fn runs_the_program_on_the_path_it_is_given_and_says_what_it_printed() {
        let dir = tempfile::tempdir().unwrap();
        let base = fake(
            dir.path(),
            r#"echo "out $1 $SYNAPSE_WORK_DIR"; echo err >&2"#,
        );
        let config = AppConfig {
            work_dir: Some("/w".into()),
            ..empty_config()
        };
        let run = CliRun::new(Synapse, &["now"], config);
        let result = CliRunner::system(base).run(run).await.unwrap();
        assert_eq!(result.code, 0);
        assert_eq!(result.stdout, "out now /w\n");
        assert_eq!(result.stderr, "err\n");
    }

    #[tokio::test]
    async fn gives_the_program_its_input_and_a_non_zero_exit_is_a_result() {
        let dir = tempfile::tempdir().unwrap();
        let base = fake(dir.path(), "cat; exit 3");
        let mut run = CliRun::new(Synapse, &["now"], empty_config());
        run.stdin = Some("typed in".into());
        let result = CliRunner::system(base).run(run).await.unwrap();
        assert_eq!((result.code, result.stdout.as_str()), (3, "typed in"));
    }

    #[tokio::test]
    async fn sets_what_the_run_names_over_the_rest_and_runs_in_the_folder_it_names() {
        let dir = tempfile::tempdir().unwrap();
        let base = fake(dir.path(), r#"echo "$PATH" | cut -c1-6; pwd"#);
        let mut run = CliRun::new(Synapse, &["now"], empty_config());
        run.env = map(&[("PATH", "/set/by:/usr/bin:/bin")]);
        run.cwd = Some(dir.path().to_string_lossy().to_string());
        // The program is looked for on the PATH the run sets, so it is not found where it was put.
        let missing = CliRunner::system(base.clone()).run(run.clone()).await;
        assert!(missing.is_err());

        run.env = map(&[("EXTRA", "1")]);
        let result = CliRunner::system(base).run(run).await.unwrap();
        assert!(result.stdout.lines().last().unwrap().ends_with(
            &dir.path()
                .file_name()
                .unwrap()
                .to_string_lossy()
                .to_string()
        ));
    }

    #[tokio::test]
    async fn is_an_error_when_the_program_is_not_there_or_ends_by_a_signal() {
        let dir = tempfile::tempdir().unwrap();
        let run = || CliRun::new(Synapse, &["now"], empty_config());
        let none = map(&[("PATH", &dir.path().to_string_lossy())]);
        let error = CliRunner::system(none).run(run()).await.unwrap_err();
        assert!(error.contains("could not be run"), "{error}");

        let base = fake(dir.path(), "kill -9 $$");
        let error = CliRunner::system(base).run(run()).await.unwrap_err();
        assert!(error.contains("signal"), "{error}");
    }
}
