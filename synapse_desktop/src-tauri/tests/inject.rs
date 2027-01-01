//! Starting a harness with the bundled Synapse loaded for that session only, and the login shell that
//! does the same for the harnesses typed in it. The same cases as the Node host's `inject.test.ts`.

// Some cases need a Unix shell or socket; what only they use is unused on Windows.
#![cfg_attr(windows, allow(unused_imports, dead_code))]

mod support;

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;
use support::{environment, session_answer};
use synapse_desktop_host::environment::spell_variables;
use synapse_desktop_host::harness::Synapse;
use synapse_desktop_host::inject::{plan_harness_tab, plan_session, plan_shell, InjectDeps};
use synapse_desktop_host::messages::{CliResult, Harness};
use synapse_desktop_host::status::{find_content_root, find_executable, with_content_root};
use synapse_desktop_host::wrap::{Tracking, WrapPlan};
use tempfile::{tempdir, TempDir};

fn put(path: &Path, text: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
}

/// A package like the `synapse` one, as far as finding it goes.
fn make_package(root: &Path) {
    fs::create_dir_all(root.join("skills")).unwrap();
    fs::create_dir_all(root.join("harness")).unwrap();
}

type Installed = Arc<Mutex<Vec<Harness>>>;

struct World {
    _dir: TempDir,
    base: PathBuf,
    pkg: PathBuf,
    hook: PathBuf,
    home: PathBuf,
    data: PathBuf,
    /// The harnesses the stand-in for `synapse` says have it installed.
    installed: Installed,
}

/// What the stand-in for `synapse` answers for a session of the harness.
fn session(args: &[&str], installed: &[Harness], pkg: &str) -> CliResult {
    let harness: Harness = serde_json::from_value(args[2].into()).unwrap();
    let command = args[2].to_lowercase();
    if installed.contains(&harness) {
        return session_answer(&command, &[], &BTreeMap::new(), false, "");
    }
    let folder = Path::new(args[4]).join(&command);
    let added = match harness {
        Harness::Claude => vec!["--add-dir".to_string(), s(&folder.join("overlay"))],
        _ => vec![],
    };
    let env = match harness {
        Harness::Codex => BTreeMap::from([("CODEX_HOME".to_string(), s(&folder))]),
        _ => BTreeMap::from([("SYNAPSE_CONTENT_ROOT".to_string(), pkg.to_string())]),
    };
    session_answer(
        &command,
        &added,
        &env,
        true,
        &format!("A note of {}.", args[2]),
    )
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
            installed: Arc::default(),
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
            synapse: self.synapse(),
        }
    }

    fn synapse(&self) -> Synapse {
        let (installed, pkg) = (self.installed.clone(), s(&self.pkg));
        Synapse::new(move |args| Ok(session(args, &installed.lock().unwrap(), &pkg)))
    }

    fn install(&self, harness: Harness) {
        self.installed.lock().unwrap().push(harness);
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

// ---------------------------------------------------------------------------------------------
// A session
// ---------------------------------------------------------------------------------------------

#[test]
fn a_session_is_what_synapse_sets_up_in_the_data_directory() {
    let w = World::new();
    let args = vec!["--one".to_string(), "a b".to_string()];
    let env = BTreeMap::from([("CODEX_HOME".to_string(), "/data/codex".to_string())]);
    let note = "Codex asks you to trust the hooks the first time.";
    let answer = session_answer("codex", &args, &env, true, note);
    let asked = Arc::new(Mutex::new(Vec::<Vec<String>>::new()));
    let kept = asked.clone();
    let mut deps = w.deps(&w.bin(), &[]);
    deps.synapse = Synapse::new(move |args| {
        kept.lock()
            .unwrap()
            .push(args.iter().map(|a| a.to_string()).collect());
        Ok(answer.clone())
    });
    let plan = plan_session(Harness::Codex, &deps).unwrap();
    assert_eq!(
        (plan.command.as_str(), plan.loaded, plan.note.as_str()),
        ("codex", true, note)
    );
    assert_eq!((plan.args, plan.env), (args, env));
    assert_eq!(
        *asked.lock().unwrap(),
        [[
            "harness",
            "session",
            "Codex",
            "--dir",
            &s(&w.data),
            "--json"
        ]]
    );
}

#[test]
fn a_synapse_that_cannot_set_a_session_up_is_said_and_the_harness_is_started_as_it_is() {
    let w = World::new();
    let ended = |code: i32, stdout: &str, stderr: &str| {
        Ok(CliResult {
            code,
            stdout: stdout.into(),
            stderr: stderr.into(),
        })
    };
    let answers = [
        (
            Err("synapse could not be run: not found".to_string()),
            "synapse could not be run: not found",
        ),
        (
            ended(1, "", "synapse-harness: no home\nusage: ...\n"),
            "synapse-harness: no home",
        ),
        (ended(2, "", ""), "it ended with 2"),
        (
            ended(0, r#"{"format":"other"}"#, ""),
            "its answer is not synapse-harness-session/v1",
        ),
    ];
    for (answer, why) in answers {
        let mut deps = w.deps(&w.bin(), &[]);
        deps.synapse = Synapse::new(move |_| answer.clone());
        let plan = plan_session(Harness::Opencode, &deps).unwrap();
        assert_eq!(plan.command, "opencode");
        assert!(!plan.loaded && plan.args.is_empty() && plan.env.is_empty());
        assert_eq!(
            plan.note,
            format!("Synapse could not set OpenCode up, so this is OpenCode as it is: {why}")
        );
    }
    assert!(!w.data.exists());
}

#[cfg(unix)]
#[test]
fn the_synapse_on_path_is_run_with_the_home_given_to_it() {
    let w = World::new();
    support::executable(
        &w.base.join("bin/synapse"),
        "#!/bin/sh\nprintf '%s|%s' \"$*\" \"$HOME\"\n",
    );
    let env = BTreeMap::from([("PATH".to_string(), w.bin())]);
    let said = Synapse::system(env, w.home.clone())
        .run(&["harness", "list"])
        .unwrap();
    assert_eq!(said.code, 0);
    assert_eq!(said.stdout, format!("harness list|{}", s(&w.home)));
    let nowhere = Synapse::system(BTreeMap::from([("PATH".to_string(), s(&w.pkg))]), w.home);
    assert!(nowhere.run(&[]).unwrap_err().contains("could not be run"));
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
        w.install(Harness::Claude);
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
        for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
            w.install(harness);
        }
        let plan = plan_shell(&w.deps(&w.bin(), &[])).unwrap();
        assert!(!plan.plan.loaded && plan.wrapped.is_empty());
        assert_eq!(names(&w.data.join("shims")), FILES);
        assert_eq!(plan.plan.note, "");
    }

    #[test]
    fn the_sessions_of_all_the_harnesses_are_asked_for_at_once() {
        let w = world();
        let gate = Arc::new((Mutex::new(0), Condvar::new()));
        let (synapse, pkg) = (w.synapse(), s(&w.pkg));
        let mut deps = w.deps(&w.bin(), &[]);
        deps.synapse = Synapse::new(move |args| {
            let (asked, all) = &*gate;
            let mut count = asked.lock().unwrap();
            *count += 1;
            all.notify_all();
            // Not answered before all are asked for, which one after the other would never be.
            let (_count, waited) = all
                .wait_timeout_while(count, Duration::from_secs(5), |n| *n < 3)
                .unwrap();
            if waited.timed_out() {
                return Err(format!("{pkg} was asked one harness at a time"));
            }
            synapse.run(args)
        });
        let plan = plan_shell(&deps).unwrap();
        assert_eq!(plan.wrapped, ["claude", "codex", "opencode"]);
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
        w.install(Harness::Codex);
        let plan = plan_harness_tab(Harness::Codex, &w.deps(&w.bin(), &[])).unwrap();
        assert!(!plan.loaded);
        assert_eq!(
            plan.env["SYNAPSE_SHIM_DIR"],
            s(&w.data.join("pipeline-shim"))
        );

        let w = World::new();
        w.install(Harness::Codex);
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
