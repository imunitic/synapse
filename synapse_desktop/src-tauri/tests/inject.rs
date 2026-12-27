//! Starting a harness with the bundled Synapse loaded for that session only, and the login shell that
//! does the same for the harnesses typed in it. The same cases as the Node host's `inject.test.ts`.

// Some cases need a Unix shell or socket; what only they use is unused on Windows.
#![cfg_attr(windows, allow(unused_imports, dead_code))]

mod support;

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use support::environment;
use synapse_desktop_host::environment::spell_variables;
use synapse_desktop_host::inject::{
    is_installed, plan_harness_tab, plan_session, plan_shell, render_hooks, shell_word, InjectDeps,
};
use synapse_desktop_host::messages::Harness;
use synapse_desktop_host::status::{find_content_root, find_executable, with_content_root};
use synapse_desktop_host::wrap::{Tracking, WrapPlan};
use tempfile::{tempdir, TempDir};

fn put(path: &Path, text: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
}

const HOOKS: &str = r#"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"synapse-hook session-start"}]},{"hooks":[{"type":"command","command":"echo not-ours"}]}]}}"#;

/// A package like the `synapse` one: skills and a file for each harness, with a command and a Codex
/// skill that no session is given.
fn make_package(root: &Path) {
    put(
        &root.join("skills/query/SKILL.md"),
        "---\nname: query\n---\n",
    );
    put(
        &root.join("skills/vault/SKILL.md"),
        "---\nname: vault\n---\n",
    );
    put(&root.join("commands/note.md"), "note command\n");
    put(&root.join("harness/claude/hooks.json"), HOOKS);
    put(&root.join("harness/codex/hooks.json"), HOOKS);
    put(
        &root.join("harness/codex/skills/codex-only/SKILL.md"),
        "codex skill\n",
    );
    put(
        &root.join("harness/opencode/plugin/synapse.js"),
        "const bin = \"__SYNAPSE_HOOK_BIN__\"\n",
    );
}

struct World {
    /// Holds the temporary folder until the test ends.
    _dir: TempDir,
    base: PathBuf,
    pkg: PathBuf,
    hook: PathBuf,
    home: PathBuf,
    data: PathBuf,
}

impl World {
    fn new() -> World {
        let dir = tempdir().unwrap();
        // The host names a folder by its real path, which is not the temporary folder's own where
        // that is a link (macOS).
        let base = dunce::canonicalize(dir.path()).unwrap();
        let pkg = base.join("pkg");
        make_package(&pkg);
        let hook = base.join("bin/synapse-hook");
        put(&hook, "#!/bin/sh\n");
        let home = base.join("home");
        fs::create_dir_all(&home).unwrap();
        let data = base.join("data");
        World {
            _dir: dir,
            base,
            pkg,
            hook,
            home,
            data,
        }
    }

    fn deps(&self, path: &str, extra: &[(&str, &str)]) -> InjectDeps {
        let mut vars = vec![
            (
                "SYNAPSE_CONTENT_ROOT".to_string(),
                self.pkg.to_string_lossy().to_string(),
            ),
            ("PATH".to_string(), path.to_string()),
        ];
        vars.extend(extra.iter().map(|(k, v)| (k.to_string(), v.to_string())));
        let refs: Vec<(&str, &str)> = vars.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect();
        InjectDeps {
            environment: environment(&self.home, &refs),
            data_dir: self.data.clone(),
            bundled_roots: vec![],
        }
    }

    fn bin(&self) -> String {
        self.base.join("bin").to_string_lossy().to_string()
    }
}

fn names(dir: &Path) -> Vec<String> {
    let mut found: Vec<String> = fs::read_dir(dir)
        .unwrap()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().to_string())
        .collect();
    found.sort();
    found
}

/// A path as the host writes it into a command: with forward slashes on every platform.
fn forward(path: &Path) -> String {
    path.to_string_lossy().replace('\\', "/")
}

fn s(path: &Path) -> String {
    path.to_string_lossy().to_string()
}

// ---------------------------------------------------------------------------------------------
// Finding the content and the hook
// ---------------------------------------------------------------------------------------------

#[test]
fn the_content_is_the_folder_synapse_content_root_names_and_the_package_of_the_launcher_on_path() {
    let w = World::new();
    let named = environment(&w.home, &[("SYNAPSE_CONTENT_ROOT", &s(&w.pkg))]);
    assert_eq!(
        find_content_root(&named, &[]),
        Some(dunce::canonicalize(&w.pkg).unwrap())
    );
    // A launcher in `<package>/bin`, as npm makes it.
    put(&w.pkg.join("bin/synapse"), "#!/bin/sh\n");
    let by_path = environment(&w.home, &[("PATH", &s(&w.pkg.join("bin")))]);
    assert_eq!(
        find_content_root(&by_path, &[]),
        Some(dunce::canonicalize(&w.pkg).unwrap())
    );
    // The folders the app is bundled with, when nothing else says.
    let none = environment(&w.home, &[]);
    assert_eq!(find_content_root(&none, &[]), None);
    assert!(find_content_root(&none, std::slice::from_ref(&w.pkg)).is_some());
}

#[test]
fn the_apps_programs_get_the_content_root_unless_one_is_set() {
    let w = World::new();
    let root = |e: &synapse_desktop_host::environment::Environment| {
        e.var("SYNAPSE_CONTENT_ROOT").map(str::to_string)
    };
    // The bundled folders are the only content: the bundled `synapse` has no launcher to name it.
    let bundled = with_content_root(environment(&w.home, &[]), std::slice::from_ref(&w.pkg));
    assert_eq!(
        root(&bundled),
        Some(s(&dunce::canonicalize(&w.pkg).unwrap()))
    );
    // A root that is set stays as it is.
    let named = with_content_root(
        environment(&w.home, &[("SYNAPSE_CONTENT_ROOT", "/elsewhere")]),
        std::slice::from_ref(&w.pkg),
    );
    assert_eq!(root(&named).as_deref(), Some("/elsewhere"));
    // No content found: nothing is set.
    assert_eq!(
        root(&with_content_root(environment(&w.home, &[]), &[])),
        None
    );
}

#[test]
fn a_program_is_found_on_path_and_nothing_when_it_is_not_there() {
    let w = World::new();
    assert_eq!(
        find_executable("synapse-hook", &w.bin()),
        Some(w.hook.clone())
    );
    assert_eq!(
        find_executable("synapse-hook", &s(&w.base.join("nowhere"))),
        None
    );
}

#[test]
fn where_the_hook_is_goes_in_front_of_the_commands_that_name_it() {
    let w = World::new();
    let rendered = render_hooks(&w.pkg.join("harness/claude/hooks.json"), &s(&w.hook)).unwrap();
    let text = rendered.to_string();
    assert!(text.contains(&format!("{} session-start", forward(&w.hook))));
    assert!(text.contains("echo not-ours"));
}

#[test]
fn a_hook_path_with_a_blank_is_quoted_as_one_word_and_other_paths_are_left_as_they_are() {
    let w = World::new();
    let spaced = w.pkg.join("Synapse Desktop.app/synapse-hook");
    let rendered = render_hooks(&w.pkg.join("harness/claude/hooks.json"), &s(&spaced)).unwrap();
    let escaped =
        serde_json::to_string(&format!("\"{}\" session-start", forward(&spaced))).unwrap();
    assert!(rendered
        .to_string()
        .contains(&escaped[1..escaped.len() - 1]));
    assert_eq!(
        shell_word("/usr/local/bin/synapse-hook"),
        "/usr/local/bin/synapse-hook"
    );
    // A short Windows name has a `~` in it, which a shell reads only at the start.
    assert_eq!(
        shell_word("C:/Users/RUNNER~1/AppData/synapse-hook.exe"),
        "C:/Users/RUNNER~1/AppData/synapse-hook.exe"
    );
    assert_eq!(
        shell_word("C:/Program Files/Synapse/synapse-hook.exe"),
        "\"C:/Program Files/Synapse/synapse-hook.exe\""
    );
    assert_eq!(shell_word("/a/it\"s $HOME/h"), "\"/a/it\\\"s \\$HOME/h\"");
}

#[test]
fn synapse_is_known_by_its_hook_in_the_file_that_configure_writes_and_by_the_plugin() {
    let w = World::new();
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        assert!(!is_installed(harness, &w.home));
    }
    put(
        &w.home.join(".claude/settings.json"),
        r#"{"hooks":{"x":"/bin/synapse-hook start"}}"#,
    );
    put(&w.home.join(".codex/hooks.json"), r#"{"hooks":{}}"#);
    put(&w.home.join(".config/opencode/plugin/synapse.js"), "");
    assert!(is_installed(Harness::Claude, &w.home));
    assert!(!is_installed(Harness::Codex, &w.home));
    assert!(is_installed(Harness::Opencode, &w.home));
}

#[test]
fn a_harness_that_has_synapse_installed_is_started_as_it_is_and_nothing_is_made() {
    let w = World::new();
    put(
        &w.home.join(".claude/settings.json"),
        r#"{"hooks":{"x":"synapse-hook start"}}"#,
    );
    let plan = plan_session(Harness::Claude, &w.deps(&w.bin(), &[])).unwrap();
    assert_eq!((plan.command.as_str(), plan.loaded), ("claude", false));
    assert!(plan.args.is_empty() && plan.env.is_empty());
    assert_eq!(plan.note, "");
    assert!(!w.data.exists());
}

#[test]
fn the_content_not_being_found_is_said_and_the_harness_is_started_as_it_is() {
    let w = World::new();
    let mut deps = w.deps(&w.bin(), &[]);
    deps.environment.env.remove("SYNAPSE_CONTENT_ROOT");
    let plan = plan_session(Harness::Codex, &deps).unwrap();
    assert!(!plan.loaded);
    assert!(plan
        .note
        .contains("The Synapse content was not found, so this is Codex as it is."));
}

#[test]
fn the_variables_the_host_reads_are_spelled_one_way_however_windows_spells_them() {
    let mut env = BTreeMap::from([
        ("Path".to_string(), "a".to_string()),
        ("ComSpec".to_string(), "cmd".to_string()),
        ("Other".to_string(), "kept".to_string()),
    ]);
    spell_variables(&mut env);
    let names: Vec<&str> = env.keys().map(String::as_str).collect();
    assert_eq!(names, ["COMSPEC", "Other", "PATH"]);
    assert_eq!(env["PATH"], "a");
}

// ---------------------------------------------------------------------------------------------
// Claude Code, Codex, OpenCode
// ---------------------------------------------------------------------------------------------

#[test]
fn claude_gets_skills_as_an_added_folder_and_hooks_as_a_settings_file() {
    let w = World::new();
    let plan = plan_session(Harness::Claude, &w.deps(&w.bin(), &[])).unwrap();
    let overlay = w.data.join("claude").join("overlay");
    let settings = w.data.join("claude").join("settings.json");
    assert_eq!(plan.command, "claude");
    assert_eq!(
        plan.args,
        ["--add-dir", &s(&overlay), "--settings", &s(&settings)]
    );
    assert!(plan.loaded);
    assert_eq!(
        plan.env,
        BTreeMap::from([("SYNAPSE_CONTENT_ROOT".to_string(), s(&w.pkg))])
    );
    assert_eq!(names(&overlay.join(".claude/skills")), ["query", "vault"]);
    assert_eq!(names(&overlay.join(".claude")), ["skills"]);
    let written: serde_json::Value =
        serde_json::from_str(&fs::read_to_string(&settings).unwrap()).unwrap();
    assert_eq!(written["env"]["SYNAPSE_CONTENT_ROOT"], s(&w.pkg));
    assert!(written["hooks"]
        .to_string()
        .contains(&format!("{} session-start", forward(&w.hook))));
}

#[test]
fn a_skill_that_has_gone_leaves_nothing_behind_and_no_hook_program_loads_no_hooks_and_says_so() {
    let w = World::new();
    plan_session(Harness::Claude, &w.deps(&w.bin(), &[])).unwrap();
    fs::remove_dir_all(w.pkg.join("skills/vault")).unwrap();
    plan_session(Harness::Claude, &w.deps(&w.bin(), &[])).unwrap();
    assert_eq!(
        names(&w.data.join("claude/overlay/.claude/skills")),
        ["query"]
    );

    let plan = plan_session(Harness::Claude, &w.deps("", &[])).unwrap();
    assert!(plan.loaded);
    assert!(plan.note.contains("hooks are not loaded"));
    let written: serde_json::Value =
        serde_json::from_str(&fs::read_to_string(w.data.join("claude/settings.json")).unwrap())
            .unwrap();
    assert!(written.get("hooks").is_none());
}

fn trusted(home: &Path) -> String {
    format!(
        "[hooks.state.\"{}:session_start:0:0\"]\ntrusted_hash = \"sha256:abc\"\n",
        home.join("hooks.json").display()
    )
}

#[cfg(unix)]
#[test]
fn codex_gets_a_home_of_its_own_with_the_login_linked_the_settings_copied_and_skills_and_hooks_added(
) {
    let w = World::new();
    put(&w.home.join(".codex/auth.json"), r#"{"token":"x"}"#);
    put(&w.home.join(".codex/config.toml"), "model = \"m\"\n");
    let plan = plan_session(Harness::Codex, &w.deps(&w.bin(), &[])).unwrap();
    let home = w.data.join("codex");
    assert!(plan.args.is_empty());
    assert_eq!(
        plan.env,
        BTreeMap::from([
            ("CODEX_HOME".to_string(), s(&home)),
            ("SYNAPSE_CONTENT_ROOT".to_string(), s(&w.pkg)),
        ])
    );
    assert_eq!(
        fs::read_link(home.join("auth.json")).unwrap(),
        w.home.join(".codex/auth.json")
    );
    assert_eq!(
        fs::read_to_string(home.join("config.toml")).unwrap(),
        "model = \"m\"\n"
    );
    assert_eq!(names(&home.join("skills")), ["query", "vault"]);
    assert!(fs::read_to_string(home.join("hooks.json"))
        .unwrap()
        .contains(&format!("{} session-start", forward(&w.hook))));
    // The user's own home is not touched.
    assert_eq!(names(&w.home.join(".codex")), ["auth.json", "config.toml"]);
    assert!(plan.note.contains("trust the hooks"));
}

#[test]
fn codex_keeps_the_trust_given_to_its_hooks_when_it_is_started_again_and_the_settings_follow_the_user(
) {
    let w = World::new();
    put(&w.home.join(".codex/config.toml"), "model = \"m\"\n");
    plan_session(Harness::Codex, &w.deps(&w.bin(), &[])).unwrap();
    let home = w.data.join("codex");
    let config = fs::read_to_string(home.join("config.toml")).unwrap();
    fs::write(
        home.join("config.toml"),
        format!("{config}\n{}", trusted(&home)),
    )
    .unwrap();
    put(&w.home.join(".codex/config.toml"), "model = \"changed\"\n");

    plan_session(Harness::Codex, &w.deps(&w.bin(), &[])).unwrap();
    let again = fs::read_to_string(home.join("config.toml")).unwrap();
    assert!(again.contains("model = \"changed\""));
    assert_eq!(again.matches(&trusted(&home)).count(), 1);
    plan_session(Harness::Codex, &w.deps(&w.bin(), &[])).unwrap();
    assert_eq!(
        fs::read_to_string(home.join("config.toml"))
            .unwrap()
            .matches(&trusted(&home))
            .count(),
        1
    );
}

#[test]
fn codex_works_for_a_user_with_no_codex_yet() {
    let w = World::new();
    let plan = plan_session(Harness::Codex, &w.deps(&w.bin(), &[])).unwrap();
    assert!(plan.loaded);
    assert!(!w.data.join("codex/auth.json").exists());
}

#[test]
fn opencode_gets_a_configuration_folder_with_skills_and_the_plugin_that_has_the_hook_in_it() {
    let w = World::new();
    let plan = plan_session(Harness::Opencode, &w.deps(&w.bin(), &[])).unwrap();
    let config = w.data.join("opencode");
    assert_eq!(
        plan.env,
        BTreeMap::from([
            ("OPENCODE_CONFIG_DIR".to_string(), s(&config)),
            ("SYNAPSE_CONTENT_ROOT".to_string(), s(&w.pkg)),
        ])
    );
    assert_eq!(names(&config.join("skill")), ["query", "vault"]);
    assert_eq!(names(&config), ["plugin", "skill"]);
    // The plugin is JavaScript, which takes forward slashes on every platform.
    let literal = serde_json::to_string(&s(&w.hook).replace('\\', "/")).unwrap();
    assert_eq!(
        fs::read_to_string(config.join("plugin/synapse.js")).unwrap(),
        format!("const bin = {literal}\n")
    );
}

#[test]
fn opencode_loses_the_command_folder_that_its_configuration_folder_has() {
    let w = World::new();
    let config = w.data.join("opencode");
    put(&config.join("command/note.md"), "note command\n");
    plan_session(Harness::Opencode, &w.deps(&w.bin(), &[])).unwrap();
    assert_eq!(names(&config), ["plugin", "skill"]);
}

#[test]
fn opencode_has_no_plugin_without_the_hook_program() {
    let w = World::new();
    plan_session(Harness::Opencode, &w.deps(&w.bin(), &[])).unwrap();
    plan_session(Harness::Opencode, &w.deps("", &[])).unwrap();
    assert!(names(&w.data.join("opencode/plugin")).is_empty());
}

// ---------------------------------------------------------------------------------------------
// The login shell, with the harnesses wrapped. `wrap.rs` runs the wrapper program itself.
// ---------------------------------------------------------------------------------------------

#[cfg(unix)]
mod wrappers {
    use super::*;
    use std::process::Command;
    use support::executable;

    /// A world whose `PATH` folder has a stand-in for `synapse-wrap`, which says what it was
    /// started as.
    fn world() -> World {
        let w = World::new();
        executable(
            &w.base.join("bin/synapse-wrap"),
            "#!/bin/sh\necho \"WRAPPED $(basename \"$0\") $*\"\n",
        );
        w
    }

    fn real_program(folder: &Path, name: &str) {
        executable(
            &folder.join(name),
            &format!("#!/bin/sh\necho \"REAL {name} $*\"\n"),
        );
    }

    fn out(o: &std::process::Output) -> String {
        String::from_utf8_lossy(&o.stdout).to_string()
    }

    fn plan_of(shims: &Path, name: &str) -> WrapPlan {
        let file = shims.join(format!("{name}.json"));
        serde_json::from_str(&fs::read_to_string(file).unwrap()).unwrap()
    }

    const FILES: [&str; 8] = [
        "claude",
        "claude.json",
        "codex",
        "codex.json",
        "opencode",
        "opencode.json",
        "synapse-pipeline",
        "synapse-pipeline.json",
    ];

    fn pipeline_plan() -> WrapPlan {
        WrapPlan {
            env: BTreeMap::new(),
            args: vec![],
            tracking: None,
        }
    }

    #[test]
    fn they_are_made_for_the_harnesses_and_put_first_on_the_path_of_a_login_shell() {
        let w = world();
        put(
            &w.home.join(".claude/settings.json"),
            r#"{"hooks":{"x":"synapse-hook start"}}"#,
        );
        let plan = plan_shell(&w.deps(&w.bin(), &[("SHELL", "/bin/bash")])).unwrap();
        let shims = w.data.join("shims");
        assert_eq!(plan.plan.command, "/bin/bash");
        assert_eq!(plan.plan.args, ["-l"]);
        assert!(plan.plan.loaded);
        // The ones that load Synapse; Claude is wrapped as well, to be followed.
        assert_eq!(plan.wrapped, ["codex", "opencode"]);
        assert_eq!(names(&shims), FILES);
        assert_eq!(plan_of(&shims, "synapse-pipeline"), pipeline_plan());
        assert!(!plan.plan.env.contains_key("SYNAPSE_DESKTOP_AGENT"));
        for name in ["claude", "codex", "opencode", "synapse-pipeline"] {
            assert_eq!(
                fs::read_link(shims.join(name)).unwrap(),
                w.base.join("bin/synapse-wrap")
            );
        }
        assert_eq!(
            plan_of(&shims, "claude"),
            WrapPlan {
                env: BTreeMap::new(),
                args: vec![],
                tracking: Some(Tracking::Claude),
            }
        );
        let codex = plan_of(&shims, "codex");
        assert_eq!(codex.tracking, Some(Tracking::Codex));
        assert_eq!(codex.env["CODEX_HOME"], s(&w.data.join("codex")));
        assert_eq!(
            plan_of(&shims, "opencode").tracking,
            Some(Tracking::Opencode)
        );
        assert_eq!(
            plan.plan.env["PATH"],
            format!("{}:{}", shims.display(), w.bin())
        );
        assert_eq!(plan.plan.env["SYNAPSE_SHIM_DIR"], s(&shims));
        assert!(!plan.plan.env.contains_key("ZDOTDIR"));
        assert_eq!(plan.plan.note, "");
    }

    #[test]
    fn the_plan_of_a_harness_without_synapse_has_the_arguments_that_load_it() {
        let w = world();
        let session = plan_session(Harness::Claude, &w.deps(&w.bin(), &[])).unwrap();
        plan_shell(&w.deps(&w.bin(), &[])).unwrap();
        let written = plan_of(&w.data.join("shims"), "claude");
        assert_eq!(written.args, session.args);
        assert_eq!(written.env, session.env);
    }

    #[test]
    fn nothing_is_loaded_when_every_harness_has_synapse_installed_but_every_conversation_is_still_followed(
    ) {
        let w = world();
        put(&w.home.join(".claude/settings.json"), "synapse-hook");
        put(&w.home.join(".codex/hooks.json"), "synapse-hook");
        put(&w.home.join(".config/opencode/plugin/synapse.js"), "");
        let plan = plan_shell(&w.deps(&w.bin(), &[])).unwrap();
        assert!(!plan.plan.loaded && plan.wrapped.is_empty());
        assert_eq!(names(&w.data.join("shims")), FILES);
        assert_eq!(plan.plan.note, "");
    }

    #[test]
    fn the_folder_is_written_again_over_what_was_there_and_the_program_is_left_as_it_was() {
        let w = world();
        let program = w.base.join("bin/synapse-wrap");
        let before = fs::read_to_string(&program).unwrap();
        plan_shell(&w.deps(&w.bin(), &[])).unwrap();
        plan_shell(&w.deps(&w.bin(), &[])).unwrap();
        assert_eq!(names(&w.data.join("shims")), FILES);
        assert_eq!(fs::read_to_string(&program).unwrap(), before);
    }

    #[test]
    fn they_are_made_for_several_shells_starting_at_once() {
        let w = world();
        let deps = w.deps(&w.bin(), &[]);
        std::thread::scope(|scope| {
            let shells: Vec<_> = (0..8)
                .map(|_| scope.spawn(|| plan_shell(&deps).map(|_| ())))
                .collect();
            let tabs: Vec<_> = [Harness::Codex, Harness::Opencode]
                .into_iter()
                .map(|h| {
                    let deps = &deps;
                    scope.spawn(move || plan_session(h, deps).map(|_| ()))
                })
                .collect();
            for started in shells.into_iter().chain(tabs) {
                started.join().unwrap().unwrap();
            }
        });
        assert_eq!(names(&w.data.join("shims")), FILES);
    }

    #[test]
    fn without_the_wrapper_program_the_shell_starts_unwrapped_and_says_so() {
        let w = World::new();
        let plan = plan_shell(&w.deps(&w.bin(), &[("SHELL", "/bin/zsh")])).unwrap();
        assert_eq!(plan.plan.command, "/bin/zsh");
        assert_eq!(plan.plan.args, ["-l"]);
        assert!(plan.plan.env.is_empty() && plan.wrapped.is_empty());
        assert!(!plan.plan.loaded);
        assert!(plan.plan.note.contains("synapse-wrap was not found"));
        assert!(!w.data.exists());
    }

    #[test]
    fn a_harness_tab_is_marked_as_an_agents_and_gets_a_folder_with_only_the_pipeline_wrapper() {
        let w = world();
        let deps = w.deps(&w.bin(), &[("SHELL", "/bin/bash")]);
        let session = plan_session(Harness::Claude, &deps).unwrap();
        // Written again over what is there, as for a second tab.
        plan_harness_tab(Harness::Claude, &deps).unwrap();
        let plan = plan_harness_tab(Harness::Claude, &deps).unwrap();
        let folder = w.data.join("pipeline-shim");
        assert_eq!(
            names(&folder),
            ["synapse-pipeline", "synapse-pipeline.json"]
        );
        assert_eq!(
            fs::read_link(folder.join("synapse-pipeline")).unwrap(),
            w.base.join("bin/synapse-wrap")
        );
        assert_eq!(plan_of(&folder, "synapse-pipeline"), pipeline_plan());
        assert_eq!(
            (plan.command, plan.args),
            (session.command, session.args),
            "the harness itself is started as before"
        );
        let mut expected = session.env;
        expected.insert("SYNAPSE_DESKTOP_AGENT".into(), "1".into());
        expected.insert("SYNAPSE_SHIM_DIR".into(), s(&folder));
        assert_eq!(plan.env, expected);
    }

    #[test]
    fn a_harness_tab_with_synapse_installed_has_the_wrapper_too_and_without_the_program_only_the_mark(
    ) {
        let w = world();
        put(&w.home.join(".codex/hooks.json"), "synapse-hook");
        let plan = plan_harness_tab(Harness::Codex, &w.deps(&w.bin(), &[])).unwrap();
        assert!(!plan.loaded);
        assert_eq!(
            plan.env["SYNAPSE_SHIM_DIR"],
            s(&w.data.join("pipeline-shim"))
        );

        let w = World::new();
        put(&w.home.join(".codex/hooks.json"), "synapse-hook");
        let plan = plan_harness_tab(Harness::Codex, &w.deps(&w.bin(), &[])).unwrap();
        assert_eq!(
            plan.env,
            BTreeMap::from([("SYNAPSE_DESKTOP_AGENT".to_string(), "1".to_string())])
        );
    }

    #[test]
    fn a_shell_that_a_harness_runs_keeps_the_wrapper_first_whether_or_not_it_is_interactive() {
        if !zsh_available() {
            return;
        }
        let w = world();
        let mine = w.base.join("mine");
        put(
            &w.home.join(".zshenv"),
            &format!("export PATH=\"{}:$PATH\"\n", mine.display()),
        );
        real_program(&mine, "synapse-pipeline");
        let plan =
            plan_harness_tab(Harness::Claude, &w.deps(&w.bin(), &[("SHELL", "/bin/zsh")])).unwrap();
        let folder = w.data.join("pipeline-shim");
        for flags in [&["-c"][..], &["-l", "-c"][..]] {
            let o = Command::new("zsh")
                .args(flags)
                .arg("command -v synapse-pipeline")
                .env_clear()
                .envs(&plan.env)
                .env("HOME", &w.home)
                .env("PATH", format!("{}:/usr/bin:/bin", folder.display()))
                .output()
                .unwrap();
            assert_eq!(
                out(&o).trim(),
                s(&folder.join("synapse-pipeline")),
                "{flags:?}"
            );
        }
    }

    fn zsh_available() -> bool {
        Command::new("zsh")
            .arg("--version")
            .output()
            .is_ok_and(|o| o.status.success())
    }

    #[test]
    fn the_commands_keep_first_place_in_zsh_whatever_the_user_files_do_to_path() {
        if !zsh_available() {
            return;
        }
        let w = world();
        // A user's .zshrc that puts a program of its own ahead of everything.
        let mine = w.base.join("mine");
        real_program(&mine, "claude");
        put(
            &w.home.join(".zshrc"),
            &format!("export PATH=\"{}:$PATH\"\n", mine.display()),
        );
        let path = format!("{}:/usr/bin:/bin", w.bin());
        let plan = plan_shell(&w.deps(&path, &[("SHELL", "/bin/zsh")])).unwrap();
        assert_eq!(plan.plan.env["ZDOTDIR"], s(&w.data.join("zdotdir")));
        let mut command = Command::new("zsh");
        command
            .args(["-l", "-i", "-c", "command -v claude; claude one"])
            .env_clear()
            .env("HOME", &w.home);
        for (k, v) in &plan.plan.env {
            command.env(k, v);
        }
        let o = command.output().unwrap();
        let text = out(&o);
        assert_eq!(
            text.lines().next().unwrap(),
            s(&w.data.join("shims").join("claude"))
        );
        assert_eq!(text.lines().nth(1), Some("WRAPPED claude one"), "{text}");
    }

    #[test]
    fn a_shell_started_from_a_shell_of_the_app_reads_the_users_own_zsh_files_once() {
        if !zsh_available() {
            return;
        }
        let w = world();
        put(&w.home.join(".zshrc"), "export FROM_USER_ZSHRC=yes\n");
        let path = format!("{}:/usr/bin:/bin", w.bin());
        let outer = plan_shell(&w.deps(&path, &[("SHELL", "/bin/zsh")])).unwrap();
        // The app started again from that shell: it has the shell's ZDOTDIR, the app's own folder.
        let inner = plan_shell(&w.deps(
            &path,
            &[
                ("SHELL", "/bin/zsh"),
                ("ZDOTDIR", &outer.plan.env["ZDOTDIR"]),
                (
                    "SYNAPSE_USER_ZDOTDIR",
                    &outer.plan.env["SYNAPSE_USER_ZDOTDIR"],
                ),
            ],
        ))
        .unwrap();
        assert_eq!(inner.plan.env["SYNAPSE_USER_ZDOTDIR"], s(&w.home));
        let mut command = Command::new("zsh");
        command
            .args(["-l", "-i", "-c", "echo \"user=$FROM_USER_ZSHRC\""])
            .env_clear()
            .env("HOME", &w.home);
        for (k, v) in &inner.plan.env {
            command.env(k, v);
        }
        let o = command.output().unwrap();
        let errors = String::from_utf8_lossy(&o.stderr);
        assert!(out(&o).contains("user=yes"), "{}", out(&o));
        assert!(!errors.contains("recursion"), "{errors}");
    }

    #[test]
    fn the_zshrc_reports_the_folder_as_osc_7_after_reading_the_users_own() {
        let w = world();
        let path = format!("{}:/usr/bin:/bin", w.bin());
        let plan = plan_shell(&w.deps(&path, &[("SHELL", "/bin/zsh")])).unwrap();
        let zshrc =
            fs::read_to_string(Path::new(&plan.plan.env["ZDOTDIR"]).join(".zshrc")).unwrap();
        let user = zshrc.find("\"$SYNAPSE_USER_ZDOTDIR/.zshrc\"").unwrap();
        let hook = zshrc.find("add-zsh-hook precmd _synapse_osc7").unwrap();
        assert!(hook > user, "{zshrc}");
    }

    #[test]
    fn the_zshrc_prints_the_folder_as_osc_7_when_precmd_runs() {
        if !zsh_available() {
            return;
        }
        let w = world();
        let path = format!("{}:/usr/bin:/bin", w.bin());
        let plan = plan_shell(&w.deps(&path, &[("SHELL", "/bin/zsh")])).unwrap();
        let folder = w.base.join("a folder");
        fs::create_dir_all(&folder).unwrap();
        let mut command = Command::new("zsh");
        command
            .args(["-i", "-c", "for f in $precmd_functions; do $f; done"])
            .current_dir(&folder)
            .env_clear()
            .env("HOME", &w.home);
        for (k, v) in &plan.plan.env {
            command.env(k, v);
        }
        let printed = out(&command.output().unwrap());
        let start = printed.find("\x1b]7;file://").expect(&printed) + "\x1b]7;file://".len();
        let url = &printed[start..];
        let end = url.find("\x1b\\").expect(&printed);
        let url = &url[..end];
        let folder = s(&fs::canonicalize(&folder).unwrap());
        assert!(url.ends_with(&folder), "{url}");
        assert!(url[..url.len() - folder.len()].find('/').is_none(), "{url}");
    }

    #[test]
    fn a_shell_reads_the_users_zsh_files_from_their_zdotdir_else_the_home_folder() {
        let w = world();
        let path = format!("{}:/usr/bin:/bin", w.bin());
        let mine =
            plan_shell(&w.deps(&path, &[("SHELL", "/bin/zsh"), ("ZDOTDIR", "/mine")])).unwrap();
        assert_eq!(mine.plan.env["SYNAPSE_USER_ZDOTDIR"], "/mine");
        let home = plan_shell(&w.deps(&path, &[("SHELL", "/bin/zsh")])).unwrap();
        assert_eq!(home.plan.env["SYNAPSE_USER_ZDOTDIR"], s(&w.home));
    }
}

#[cfg(windows)]
mod windows_wrappers {
    use super::*;

    const FILES: [&str; 8] = [
        "claude.exe",
        "claude.json",
        "codex.exe",
        "codex.json",
        "opencode.exe",
        "opencode.json",
        "synapse-pipeline.exe",
        "synapse-pipeline.json",
    ];

    fn world() -> World {
        let w = World::new();
        put(&w.base.join("bin/synapse-wrap.exe"), "stands in");
        w
    }

    #[test]
    fn a_harness_tab_gets_a_copy_of_the_pipeline_wrapper_alone() {
        let w = world();
        let deps = w.deps(&w.bin(), &[]);
        plan_harness_tab(Harness::Claude, &deps).unwrap();
        let plan = plan_harness_tab(Harness::Claude, &deps).unwrap();
        let folder = w.data.join("pipeline-shim");
        assert_eq!(plan.env["SYNAPSE_SHIM_DIR"], s(&folder));
        assert_eq!(
            names(&folder),
            ["synapse-pipeline.exe", "synapse-pipeline.json"]
        );
    }

    #[test]
    fn a_shell_gets_copies_of_the_wrapper_with_their_plans_first_on_its_path() {
        let w = world();
        let comspec = "C:\\Windows\\system32\\cmd.exe";
        let plan = plan_shell(&w.deps(&w.bin(), &[("COMSPEC", comspec)])).unwrap();
        let shims = w.data.join("shims");
        assert_eq!(plan.plan.command, comspec);
        assert!(plan.plan.args.is_empty());
        assert_eq!(
            plan.plan.env["PATH"],
            format!("{};{}", shims.display(), w.bin())
        );
        assert_eq!(plan.plan.env["SYNAPSE_SHIM_DIR"], s(&shims));
        assert!(!plan.plan.env.contains_key("ZDOTDIR"));
        assert_eq!(names(&shims), FILES);
        assert_eq!(
            fs::read_to_string(shims.join("claude.exe")).unwrap(),
            "stands in"
        );
        let claude: WrapPlan =
            serde_json::from_str(&fs::read_to_string(shims.join("claude.json")).unwrap()).unwrap();
        assert_eq!(claude.tracking, Some(Tracking::Claude));
    }

    #[test]
    fn a_shell_without_shell_or_comspec_is_cmd_and_one_with_shell_is_that_shell() {
        let w = world();
        let plan = plan_shell(&w.deps(&w.bin(), &[])).unwrap();
        assert_eq!(plan.plan.command, "cmd.exe");
        assert!(plan.plan.args.is_empty());
        let plan = plan_shell(&w.deps(&w.bin(), &[("SHELL", "C:\\bash.exe")])).unwrap();
        assert_eq!(plan.plan.command, "C:\\bash.exe");
        assert_eq!(plan.plan.args, ["-l"]);
    }

    #[test]
    fn the_folder_is_written_again_while_a_wrapper_runs() {
        let w = world();
        // A program that waits, so that its copy is running while the folder is written again.
        let ping = Path::new(&std::env::var("SystemRoot").unwrap()).join("System32/PING.EXE");
        fs::copy(ping, w.base.join("bin/synapse-wrap.exe")).unwrap();
        plan_shell(&w.deps(&w.bin(), &[])).unwrap();
        let shims = w.data.join("shims");
        let mut running = std::process::Command::new(shims.join("claude.exe"))
            .args(["-n", "30", "127.0.0.1"])
            .stdout(std::process::Stdio::null())
            .spawn()
            .unwrap();
        let again = plan_shell(&w.deps(&w.bin(), &[]));
        running.kill().unwrap();
        running.wait().unwrap();
        again.unwrap();
        assert!(shims.join("claude.exe").is_file());
    }
}
