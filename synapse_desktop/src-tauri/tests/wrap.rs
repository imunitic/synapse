//! `synapse-wrap`, the program itself, run as the harness it stands for.

mod support;

#[cfg(unix)]
mod unix {
    use super::support::{environment, executable};
    use std::fs;
    use std::io::{BufRead, BufReader, Read, Write};
    use std::net::TcpListener;
    use std::os::unix::fs::symlink;
    use std::path::{Path, PathBuf};
    use std::process::{Command, Output, Stdio};
    use std::sync::mpsc::{channel, Receiver};
    use std::time::Duration;
    use synapse_desktop_host::inject::{plan_shell, InjectDeps};
    use synapse_desktop_host::wrap::{Tracking, WrapPlan};
    use tempfile::{tempdir, TempDir};

    const WRAP: &str = env!("CARGO_BIN_EXE_synapse-wrap");

    fn s(path: &Path) -> String {
        path.to_string_lossy().to_string()
    }

    fn out(o: &Output) -> String {
        String::from_utf8_lossy(&o.stdout).to_string()
    }

    fn plan(args: &[&str], env: &[(&str, &str)], tracking: Option<Tracking>) -> WrapPlan {
        WrapPlan {
            env: env
                .iter()
                .map(|(k, v)| (k.to_string(), v.to_string()))
                .collect(),
            args: args.iter().map(|a| a.to_string()).collect(),
            tracking,
        }
    }

    /// A folder of wrappers and one of the programs they stand for.
    struct World {
        _dir: TempDir,
        base: PathBuf,
        shims: PathBuf,
        real: PathBuf,
        sessions: PathBuf,
    }

    impl World {
        fn new() -> World {
            let dir = tempdir().unwrap();
            let base = dunce::canonicalize(dir.path()).unwrap();
            let shims = base.join("shims");
            let real = base.join("real");
            let sessions = base.join("sessions");
            fs::create_dir_all(&shims).unwrap();
            for name in ["claude", "codex", "opencode"] {
                executable(
                    &real.join(name),
                    &format!(
                        "#!/bin/sh\necho \"REAL {name} $*\"\necho \"env=$SYNAPSE_X agent=$SYNAPSE_DESKTOP_AGENT\" >&2\n"
                    ),
                );
            }
            World {
                _dir: dir,
                base,
                shims,
                real,
                sessions,
            }
        }

        /// Puts a link to the program, with its plan, in the wrappers folder.
        fn install(&self, name: &str, plan: &WrapPlan) {
            let file = self.shims.join(name);
            symlink(WRAP, &file).unwrap();
            self.write_plan(name, plan);
        }

        fn write_plan(&self, name: &str, plan: &WrapPlan) {
            fs::write(
                self.shims.join(format!("{name}.json")),
                serde_json::to_string(plan).unwrap(),
            )
            .unwrap();
        }

        fn path(&self) -> String {
            format!(
                "{}:{}:/usr/bin:/bin",
                self.shims.display(),
                self.real.display()
            )
        }

        fn command(&self, program: &Path, cwd: &Path) -> Command {
            let mut command = Command::new(program);
            command
                .current_dir(cwd)
                .env_clear()
                .env("PATH", self.path())
                .env("HOME", &self.base)
                .env("SYNAPSE_SESSIONS_DIR", &self.sessions);
            command
        }

        fn start_in(&self, name: &str, args: &[&str], cwd: &Path, env: &[(&str, &str)]) -> Output {
            self.command(&self.shims.join(name), cwd)
                .args(args)
                .envs(env.iter().copied())
                .output()
                .unwrap()
        }

        fn start(&self, name: &str, args: &[&str]) -> Output {
            self.start_in(name, args, &self.base, &[])
        }

        fn registrations(&self) -> Vec<serde_json::Value> {
            let Ok(read) = fs::read_dir(&self.sessions) else {
                return vec![];
            };
            read.flatten()
                .filter(|e| e.file_name().to_string_lossy().ends_with(".json"))
                .map(|e| serde_json::from_str(&fs::read_to_string(e.path()).unwrap()).unwrap())
                .collect()
        }

        fn files(&self) -> Vec<String> {
            fs::read_dir(&self.sessions)
                .map(|read| {
                    read.flatten()
                        .map(|e| e.file_name().to_string_lossy().to_string())
                        .collect()
                })
                .unwrap_or_default()
        }
    }

    fn session_id(text: &str) -> Option<String> {
        regex::Regex::new(
            r"--session-id ([0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})",
        )
        .unwrap()
        .captures(text)
        .map(|c| c[1].to_string())
    }

    #[test]
    fn it_starts_the_next_program_of_the_name_on_path_with_the_plan_first_and_the_typed_arguments_after(
    ) {
        let w = World::new();
        w.install(
            "claude",
            &plan(&["--add-dir", "/a b/it's"], &[("SYNAPSE_X", "v' 1")], None),
        );
        let o = w.start("claude", &["typed", "two words"]);
        assert!(o.status.success());
        assert_eq!(out(&o), "REAL claude --add-dir /a b/it's typed two words\n");
        assert_eq!(String::from_utf8_lossy(&o.stderr), "env=v' 1 agent=1\n");
    }

    #[test]
    fn a_copy_of_it_called_by_its_name_alone_works_and_skips_its_folder_however_path_spells_it() {
        let w = World::new();
        let file = w.shims.join("codex");
        // Copied by another process, so that this one never holds the program open for writing.
        assert!(Command::new("cp")
            .arg(WRAP)
            .arg(&file)
            .status()
            .unwrap()
            .success());
        w.write_plan("codex", &plan(&["--injected"], &[], None));
        let again = w.base.join("again");
        symlink(&w.shims, &again).unwrap();
        let path = format!("{}:{}", again.display(), w.path());
        let o = w
            .command(Path::new("/bin/sh"), &w.base)
            .args(["-c", "codex typed"])
            .env("PATH", path)
            .output()
            .unwrap();
        assert_eq!(out(&o), "REAL codex --injected typed\n", "{o:?}");
    }

    #[test]
    fn a_link_to_it_called_by_its_name_alone_finds_the_plan_next_to_the_link() {
        let w = World::new();
        w.install("claude", &plan(&["--injected"], &[], None));
        let o = w
            .command(Path::new("/bin/sh"), &w.base)
            .args(["-c", "claude typed"])
            .output()
            .unwrap();
        assert_eq!(out(&o), "REAL claude --injected typed\n", "{o:?}");
    }

    #[test]
    fn it_says_so_and_does_not_start_itself_again_when_there_is_no_other_program_of_the_name() {
        let w = World::new();
        w.install("codex", &plan(&[], &[], Some(Tracking::Codex)));
        // A folder and a file that cannot be run are not the program.
        let other = w.base.join("other");
        fs::create_dir_all(other.join("codex")).unwrap();
        let plain = w.base.join("plain");
        fs::create_dir_all(&plain).unwrap();
        fs::write(plain.join("codex"), "#!/bin/sh\n").unwrap();
        let path = format!(
            "{}:{}:{}",
            w.shims.display(),
            other.display(),
            plain.display()
        );
        let o = w.start_in("codex", &[], &w.base, &[("PATH", &path)]);
        assert_eq!(o.status.code(), Some(127));
        assert!(String::from_utf8_lossy(&o.stderr).contains("codex: command not found"));
        assert!(w.registrations().is_empty());
    }

    #[test]
    fn it_says_what_it_could_not_read_when_its_plan_is_not_there() {
        let w = World::new();
        symlink(WRAP, w.shims.join("claude")).unwrap();
        let o = w.start("claude", &[]);
        assert_eq!(o.status.code(), Some(126));
        assert!(String::from_utf8_lossy(&o.stderr).contains("claude.json"));
    }

    #[test]
    fn the_harness_keeps_the_process_id_which_names_a_registration_without_a_session_id() {
        let w = World::new();
        executable(&w.real.join("claude"), "#!/bin/sh\necho $$\n");
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        let child = w
            .command(&w.shims.join("claude"), &w.base)
            .arg("-c")
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let pid = child.id();
        let o = child.wait_with_output().unwrap();
        assert_eq!(out(&o).trim(), pid.to_string());
        assert_eq!(w.files(), [format!("claude-{pid}.json")]);
    }

    #[test]
    fn a_new_claude_session_is_given_an_id_and_says_where_and_when_it_started() {
        let w = World::new();
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        let o = w.start("claude", &["fix it"]);
        let text = out(&o);
        let id = session_id(&text).expect(&text);
        assert_eq!(text, format!("REAL claude --session-id {id} fix it\n"));
        assert_eq!(w.files(), [format!("claude-{id}.json")]);
        let written = fs::read_to_string(w.sessions.join(format!("claude-{id}.json"))).unwrap();
        let started = w.registrations()[0]["startedAt"].as_i64().unwrap();
        assert_eq!(
            written,
            format!(
                "{{\"harness\":\"claude\",\"sessionId\":\"{id}\",\"cwd\":\"{}\",\"configDir\":\"{}\",\"startedAt\":{started}}}\n",
                s(&w.base),
                s(&w.base.join(".claude"))
            )
        );
        let now = synapse_desktop_host::time::millis(std::time::SystemTime::now());
        assert!((started - now).abs() < 10_000);
    }

    #[test]
    fn the_folder_is_written_as_the_shell_names_it_and_as_valid_json() {
        let w = World::new();
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        let odd = w.base.join("a\"b\\c d");
        fs::create_dir(&odd).unwrap();
        w.start_in("claude", &[], &odd, &[]);
        assert_eq!(w.registrations()[0]["cwd"], s(&odd));

        let _ = fs::remove_dir_all(&w.sessions);
        let link = w.base.join("link");
        symlink(&odd, &link).unwrap();
        w.start_in("claude", &[], &link, &[("PWD", &s(&link))]);
        assert_eq!(w.registrations()[0]["cwd"], s(&link));

        // A PWD that names another folder is not believed.
        let _ = fs::remove_dir_all(&w.sessions);
        w.start_in("claude", &[], &odd, &[("PWD", "/")]);
        assert_eq!(w.registrations()[0]["cwd"], s(&odd));
    }

    #[test]
    fn the_effort_and_model_of_a_claude_session_are_noted_from_their_flags_or_else_the_variables() {
        let w = World::new();
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        for (flag, variable, field) in [
            ("--effort", "CLAUDE_CODE_EFFORT_LEVEL", "effort"),
            ("--model", "ANTHROPIC_MODEL", "model"),
        ] {
            let joined = format!("{flag}=max[1m]");
            let low = [(variable, "low")];
            for (args, env, value) in [
                (vec![flag, "high"], &[][..], Some("high")),
                (vec![joined.as_str()], &low[..], Some("max[1m]")),
                (vec![], &low[..], Some("low")),
                (vec![], &[][..], None),
            ] {
                let _ = fs::remove_dir_all(&w.sessions);
                let o = w.start_in("claude", &args, &w.base, env);
                assert!(session_id(&out(&o)).is_some(), "{args:?}");
                let registrations = w.registrations();
                assert_eq!(registrations.len(), 1, "{args:?}");
                assert_eq!(
                    registrations[0].get(field).and_then(|e| e.as_str()),
                    value,
                    "{args:?}"
                );
            }
        }
    }

    #[test]
    fn a_run_that_is_not_a_session_is_not_followed_and_its_arguments_are_as_they_were() {
        let w = World::new();
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        for args in [
            vec!["-p", "hi"],
            vec!["--print=x"],
            vec!["mcp", "list"],
            vec!["doctor"],
            vec!["--version"],
            vec!["-v"],
            vec!["-h"],
            vec!["x", "--help"],
        ] {
            let o = w.start("claude", &args);
            assert_eq!(out(&o), format!("REAL claude {}\n", args.join(" ")));
        }
        assert!(w.registrations().is_empty());
    }

    const RESUMED: &str = "0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0";

    #[test]
    fn a_session_resumed_by_its_id_or_given_one_is_followed_by_that_id() {
        let w = World::new();
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        let lower = RESUMED.to_lowercase();
        let resume_eq = format!("--resume={RESUMED}");
        for (args, id) in [
            (vec!["--resume", RESUMED, "--add-dir", "/x"], lower.as_str()),
            (vec!["-r", RESUMED], lower.as_str()),
            (vec![resume_eq.as_str()], lower.as_str()),
            (vec!["--session-id", "abc"], "abc"),
            (vec!["--session-id=a.b/c"], "a.b/c"),
        ] {
            let _ = fs::remove_dir_all(&w.sessions);
            let o = w.start("claude", &args);
            assert_eq!(out(&o), format!("REAL claude {}\n", args.join(" ")));
            let registrations = w.registrations();
            assert_eq!(registrations.len(), 1, "{args:?}");
            assert_eq!(registrations[0]["sessionId"], id);
            let name: String = id.replace(['.', '/'], "_");
            assert_eq!(w.files(), [format!("claude-{name}.json")]);
        }
    }

    #[test]
    fn a_session_resumed_without_its_id_is_noted_with_no_id() {
        let w = World::new();
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        for args in [
            vec!["--resume"],
            vec!["-r", "my session"],
            vec!["-c"],
            vec!["--continue", "--add-dir", "/x"],
            vec!["--from-pr=3"],
        ] {
            let _ = fs::remove_dir_all(&w.sessions);
            let o = w.start("claude", &args);
            assert_eq!(out(&o), format!("REAL claude {}\n", args.join(" ")));
            let registrations = w.registrations();
            assert_eq!(registrations.len(), 1, "{args:?}");
            assert!(registrations[0].get("sessionId").is_none(), "{args:?}");
        }
    }

    #[test]
    fn a_resumed_session_that_is_forked_is_given_an_id_of_its_own() {
        let w = World::new();
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        let text = out(&w.start("claude", &["--resume", RESUMED, "--fork-session"]));
        let id = session_id(&text).expect(&text);
        assert!(text.ends_with(&format!("--resume {RESUMED} --fork-session\n")));
        assert_eq!(w.registrations()[0]["sessionId"], id);
    }

    #[test]
    fn nothing_is_followed_when_it_is_not_asked_to_and_the_program_still_starts() {
        let w = World::new();
        w.install("claude", &plan(&[], &[], Some(Tracking::Claude)));
        let o = w.start_in("claude", &["x"], &w.base, &[("SYNAPSE_SESSIONS_DIR", "")]);
        assert_eq!(out(&o), "REAL claude x\n");
        assert!(w.registrations().is_empty());
    }

    #[test]
    fn a_codex_session_notes_where_and_when_it_started_and_where_it_keeps_its_sessions() {
        let w = World::new();
        w.install(
            "codex",
            &plan(&[], &[("CODEX_HOME", "/the/home")], Some(Tracking::Codex)),
        );
        let o = w.start("codex", &["fix it"]);
        assert_eq!(out(&o), "REAL codex fix it\n");
        let registration = &w.registrations()[0];
        assert_eq!(registration["harness"], "codex");
        assert_eq!(registration["cwd"], s(&w.base));
        assert_eq!(registration["home"], "/the/home");
        assert!(registration["startedAt"].is_number());
    }

    #[test]
    fn a_codex_run_that_is_a_command_and_not_a_session_is_not_noted() {
        let w = World::new();
        w.install("codex", &plan(&[], &[], Some(Tracking::Codex)));
        for args in [
            vec!["exec", "x"],
            vec!["login"],
            vec!["mcp", "list"],
            vec!["review"],
        ] {
            assert!(w.start("codex", &args).status.success());
        }
        assert!(w.registrations().is_empty());
    }

    #[test]
    fn a_new_opencode_session_is_given_an_id_of_our_own_and_says_where_and_when_it_started() {
        let w = World::new();
        w.install("opencode", &plan(&[], &[], Some(Tracking::Opencode)));
        let text = out(&w.start("opencode", &["--prompt", "fix it"]));
        let id = regex::Regex::new(r"--session (ses_[0-9a-f]{20}) ")
            .unwrap()
            .captures(&text)
            .map(|c| c[1].to_string())
            .expect(&text);
        assert_eq!(
            text,
            format!("REAL opencode --session {id} --prompt fix it\n")
        );
        let registration = &w.registrations()[0];
        assert_eq!(registration["harness"], "opencode");
        assert_eq!(registration["sessionId"], id);
        assert_eq!(registration["cwd"], s(&w.base));
        assert!(registration["startedAt"].is_number());
    }

    #[test]
    fn an_opencode_run_that_is_a_command_a_folder_or_a_session_of_its_own_is_not_followed() {
        let w = World::new();
        w.install("opencode", &plan(&[], &[], Some(Tracking::Opencode)));
        for args in [
            vec!["run", "hi"],
            vec!["session", "list"],
            vec!["upgrade"],
            vec!["some/folder"],
            vec!["--continue"],
            vec!["-c"],
            vec!["--session", "ses_abc"],
            vec!["-s", "ses_abc"],
            vec!["--session=ses_abc"],
            vec!["--version"],
            vec!["--server", "http://localhost:1"],
        ] {
            let o = w.start("opencode", &args);
            assert_eq!(out(&o), format!("REAL opencode {}\n", args.join(" ")));
        }
        assert!(w.registrations().is_empty());
    }

    #[test]
    fn synapse_pipeline_is_passed_on_with_its_arguments_streams_and_exit_code_as_they_were() {
        let w = World::new();
        executable(
            &w.real.join("synapse-pipeline"),
            "#!/bin/sh\nprintf '[%s]' \"$@\"\ncat\necho \"agent=${SYNAPSE_DESKTOP_AGENT-unset}\" >&2\nexit 3\n",
        );
        w.install("synapse-pipeline", &plan(&[], &[], None));
        let mut child = w
            .command(&w.shims.join("synapse-pipeline"), &w.base)
            .args(["run", "a b", "--interactive", "--input", "-"])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        child.stdin.take().unwrap().write_all(b"piped").unwrap();
        let o = child.wait_with_output().unwrap();
        assert_eq!(out(&o), "[run][a b][--interactive][--input][-]piped");
        assert_eq!(String::from_utf8_lossy(&o.stderr), "agent=unset\n");
        assert_eq!(o.status.code(), Some(3));
        assert!(w.registrations().is_empty());

        // The mark of an agent reaches the program when the caller has it.
        let o = w.start_in(
            "synapse-pipeline",
            &[],
            &w.base,
            &[("SYNAPSE_DESKTOP_AGENT", "1")],
        );
        assert_eq!(String::from_utf8_lossy(&o.stderr), "agent=1\n");
    }

    #[test]
    fn a_wrapper_of_the_name_in_another_folder_is_not_started() {
        let w = World::new();
        executable(&w.real.join("synapse-pipeline"), "#!/bin/sh\necho REAL\n");
        w.install("synapse-pipeline", &plan(&[], &[], None));
        // A second folder of wrappers, as of an app started from a tab of another one. It and the
        // first one are each other's next program.
        let second = w.base.join("second");
        fs::create_dir_all(&second).unwrap();
        symlink(WRAP, second.join("synapse-pipeline")).unwrap();
        fs::copy(
            w.shims.join("synapse-pipeline.json"),
            second.join("synapse-pipeline.json"),
        )
        .unwrap();
        let path = format!(
            "{}:{}:{}",
            w.shims.display(),
            second.display(),
            w.real.display()
        );
        let o = w.start_in("synapse-pipeline", &[], &w.base, &[("PATH", &path)]);
        assert_eq!(out(&o), "REAL\n", "{o:?}");

        let o = w.start_in(
            "synapse-pipeline",
            &[],
            &w.base,
            &[(
                "PATH",
                &format!("{}:{}", w.shims.display(), second.display()),
            )],
        );
        assert_eq!(o.status.code(), Some(127));
    }

    /// What the stand-in app does with the request it gets.
    enum Reply {
        /// A whole response: the status and the body, chunked as both hosts send it.
        Whole(u16, String),
        /// The headers of an accepted run, part of the body, and the end of the connection.
        Lost,
        /// The end of the connection with nothing said.
        Silence,
    }

    struct Request {
        head: String,
        body: serde_json::Value,
    }

    /// Stands in for the app: answers each request that comes, after `delay`, and gives what it
    /// was asked. A connection that sends nothing is no request.
    fn app(reply: Reply, delay: Duration) -> (String, Receiver<Request>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("http://{}/agent-runs", listener.local_addr().unwrap());
        let (asked, requests) = channel();
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let mut reader = BufReader::new(stream.unwrap());
                let mut head = String::new();
                while !head.ends_with("\r\n\r\n") {
                    if reader.read_line(&mut head).unwrap() == 0 {
                        break;
                    }
                }
                if head.is_empty() {
                    continue;
                }
                let length = head
                    .lines()
                    .find_map(|l| l.strip_prefix("content-length: "))
                    .and_then(|n| n.parse().ok())
                    .unwrap();
                let mut body = vec![0; length];
                reader.read_exact(&mut body).unwrap();
                let body = serde_json::from_slice(&body).unwrap();
                asked.send(Request { head, body }).unwrap();
                std::thread::sleep(delay);
                let mut stream = reader.into_inner();
                let chunked = |status: u16| {
                    format!("HTTP/1.1 {status} X\r\ntransfer-encoding: chunked\r\n\r\n")
                };
                let said = match &reply {
                    Reply::Whole(status, body) => {
                        // In two chunks, as a body may come.
                        let (first, rest) = body.split_at(body.len() / 2);
                        format!(
                            "{}{:x}\r\n{first}\r\n{:x}\r\n{rest}\r\n0\r\n\r\n",
                            chunked(*status),
                            first.len(),
                            rest.len()
                        )
                    }
                    Reply::Lost => format!("{}40\r\n{{\"code\":0,", chunked(200)),
                    Reply::Silence => String::new(),
                };
                stream.write_all(said.as_bytes()).unwrap();
            }
        });
        (address, requests)
    }

    /// A `synapse-pipeline` wrapper and a CLI behind it that says it ran and what it could read.
    fn pipeline_world() -> World {
        let w = World::new();
        executable(
            &w.real.join("synapse-pipeline"),
            "#!/bin/sh\nprintf 'CLI'\nprintf '[%s]' \"$@\"\ncat\nexit 3\n",
        );
        w.install("synapse-pipeline", &plan(&[], &[], None));
        w
    }

    const INPUT: &str = "piped \"text\"\nsecond line \u{e9}";

    /// An agent's call of the wrapper, with `INPUT` piped to it; `env` adds to or, with an empty
    /// value, takes from the variables of a tab.
    fn call(w: &World, args: &[&str], address: &str, env: &[(&str, &str)]) -> Output {
        let mut child = w
            .command(&w.shims.join("synapse-pipeline"), &w.base)
            .args(args)
            .env("SYNAPSE_DESKTOP_AGENT", "1")
            .env("SYNAPSE_DESKTOP_RUNS", address)
            .env("SYNAPSE_DESKTOP_RUNS_TOKEN", "secret")
            .envs(env.iter().copied())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        // A wrapper that does not read its input may have ended.
        let _ = child.stdin.take().unwrap().write_all(INPUT.as_bytes());
        child.wait_with_output().unwrap()
    }

    fn err(o: &Output) -> String {
        String::from_utf8_lossy(&o.stderr).to_string()
    }

    fn done(code: i32, stdout: &str, stderr: &str) -> Reply {
        let body = serde_json::json!({ "code": code, "stdout": stdout, "stderr": stderr });
        Reply::Whole(200, body.to_string())
    }

    #[test]
    fn an_agents_interactive_run_is_handed_to_the_app_which_gives_its_output_and_exit_code() {
        let w = pipeline_world();
        let (address, requests) = app(
            done(4, "{\"n\":1.50}\n", "error: it failed\n"),
            Duration::from_millis(200),
        );
        let args = ["run", "a b", "--interactive", "--name", "n"];
        let o = call(&w, &args, &address, &[]);
        assert_eq!(out(&o), "{\"n\":1.50}\n", "{o:?}");
        assert_eq!(err(&o), "error: it failed\n");
        assert_eq!(o.status.code(), Some(4));
        let request = requests.try_recv().unwrap();
        assert!(request.head.starts_with("POST /agent-runs HTTP/1.1\r\n"));
        assert!(request
            .head
            .contains("\r\nauthorization: Bearer secret\r\n"));
        assert_eq!(
            request.body,
            serde_json::json!({ "args": args, "cwd": s(&w.base) })
        );
        assert!(requests.try_recv().is_err(), "one request");
    }

    #[test]
    fn the_app_is_sent_what_standard_input_says_when_the_run_reads_it() {
        let w = pipeline_world();
        for option in ["--input", "--data"] {
            let (address, requests) = app(done(0, "null\n", ""), Duration::ZERO);
            let o = call(
                &w,
                &["run", "p", option, "-", "--interactive"],
                &address,
                &[],
            );
            assert_eq!(out(&o), "null\n", "{o:?}");
            assert!(o.status.success());
            assert_eq!(requests.recv().unwrap().body["input"], INPUT);
        }
        // A `-` that is another option's value is no input.
        let (address, requests) = app(done(0, "", ""), Duration::ZERO);
        call(
            &w,
            &["run", "p", "--name", "-", "--interactive"],
            &address,
            &[],
        );
        assert!(requests.recv().unwrap().body.get("input").is_none());
    }

    /// The arguments of a call and the variables it changes.
    type Call<'a> = (&'a [&'a str], &'a [(&'a str, &'a str)]);

    #[test]
    fn every_other_call_goes_to_the_cli_as_it_is() {
        let w = pipeline_world();
        let (address, requests) = app(done(0, "APP", ""), Duration::ZERO);
        let run: &[&str] = &["run", "p", "--interactive", "--input", "-"];
        let cases: [Call; 7] = [
            (&["run", "p", "--input", "-"], &[]),
            (&["run", "p", "--name", "--interactive"], &[]),
            (&["attach", "p", "--interactive"], &[]),
            (&[], &[]),
            (run, &[("SYNAPSE_DESKTOP_AGENT", "")]),
            (run, &[("SYNAPSE_DESKTOP_RUNS", "")]),
            (run, &[("SYNAPSE_DESKTOP_RUNS_TOKEN", "")]),
        ];
        for (args, env) in cases {
            let o = call(&w, args, &address, env);
            let typed = if args.is_empty() {
                "[]".to_string()
            } else {
                args.iter().map(|a| format!("[{a}]")).collect()
            };
            assert_eq!(out(&o), format!("CLI{typed}{INPUT}"), "{args:?} {env:?}");
            assert_eq!(o.status.code(), Some(3), "{args:?} {env:?}");
        }
        assert!(requests.try_recv().is_err(), "the app was not asked");
    }

    #[test]
    fn the_cli_runs_it_with_its_input_still_to_read_when_the_app_cannot_be_reached() {
        let w = pipeline_world();
        // A port nothing listens on any more, and an address that is none.
        let gone = TcpListener::bind("127.0.0.1:0").unwrap();
        let closed = format!("http://{}/agent-runs", gone.local_addr().unwrap());
        drop(gone);
        for address in [closed.as_str(), "nonsense"] {
            let o = call(
                &w,
                &["run", "p", "--interactive", "--input", "-"],
                address,
                &[],
            );
            assert_eq!(
                out(&o),
                format!("CLI[run][p][--interactive][--input][-]{INPUT}"),
                "{o:?}"
            );
            assert_eq!(err(&o), "");
            assert_eq!(o.status.code(), Some(3));
        }
    }

    #[test]
    fn a_codex_sandbox_without_network_is_said_and_the_cli_is_not_started() {
        let w = pipeline_world();
        let gone = TcpListener::bind("127.0.0.1:0").unwrap();
        let closed = format!("http://{}/agent-runs", gone.local_addr().unwrap());
        drop(gone);
        let o = call(
            &w,
            &["run", "p", "--interactive"],
            &closed,
            &[("CODEX_SANDBOX_NETWORK_DISABLED", "1")],
        );
        assert_eq!(out(&o), "", "{o:?}");
        assert!(
            err(&o).starts_with("synapse-pipeline: Codex's sandbox"),
            "{o:?}"
        );
        assert!(err(&o).contains("network_access = true"), "{o:?}");
        assert_eq!(o.status.code(), Some(1));
    }

    #[test]
    fn a_refusal_or_a_lost_answer_is_said_and_no_second_run_is_started() {
        let w = pipeline_world();
        for (reply, said) in [
            (
                Reply::Whole(409, "{\"error\":\"too many terminals\"}".into()),
                "the app refused the run: too many terminals",
            ),
            (
                Reply::Whole(401, "not json".into()),
                "the app refused the run: it answered 401",
            ),
            (Reply::Lost, "the connection to the app was lost"),
            (Reply::Silence, "the app did not answer"),
        ] {
            let (address, requests) = app(reply, Duration::ZERO);
            let o = call(&w, &["run", "p", "--interactive"], &address, &[]);
            assert_eq!(out(&o), "", "{o:?}");
            assert!(err(&o).starts_with("synapse-pipeline: "), "{o:?}");
            assert!(err(&o).contains(said), "{o:?}");
            assert_eq!(o.status.code(), Some(1));
            assert!(requests.recv().is_ok());
            assert!(requests.try_recv().is_err(), "one request");
        }
    }

    #[test]
    fn the_folder_the_host_writes_starts_the_harness_with_what_loads_synapse() {
        let w = World::new();
        // A blank and a quote in the folders reach the harness as they are.
        let content = w.base.join("the app's content");
        let data = w.base.join("data folder");
        fs::create_dir_all(content.join("skills")).unwrap();
        fs::create_dir_all(content.join("commands")).unwrap();
        fs::create_dir_all(content.join("harness")).unwrap();
        let programs = s(Path::new(WRAP).parent().unwrap());
        let deps = InjectDeps {
            environment: environment(
                &w.base,
                &[
                    ("PATH", &programs),
                    ("SYNAPSE_CONTENT_ROOT", &s(&content)),
                    ("SHELL", "/bin/bash"),
                ],
            ),
            data_dir: data.clone(),
            bundled_roots: vec![],
        };
        plan_shell(&deps).unwrap();

        let shims = data.join("shims");
        let o = w
            .command(&shims.join("claude"), &w.base)
            .env(
                "PATH",
                format!("{}:{}:/usr/bin:/bin", shims.display(), w.real.display()),
            )
            .arg("fix it")
            .output()
            .unwrap();
        assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
        let text = out(&o);
        let added = format!("REAL claude --add-dir {}", s(&data.join("claude/overlay")));
        assert!(text.starts_with(&added), "{text}");
        assert!(session_id(&text).is_some(), "{text}");
        assert!(text.trim().ends_with("fix it"), "{text}");
        assert_eq!(w.registrations()[0]["harness"], "claude");
    }
}

#[cfg(windows)]
mod windows {
    use std::fs;
    use std::path::PathBuf;
    use std::process::{Command, Output};
    use synapse_desktop_host::wrap::{Tracking, WrapPlan};
    use tempfile::{tempdir, TempDir};

    const WRAP: &str = env!("CARGO_BIN_EXE_synapse-wrap");

    /// A folder of wrappers and one of the `.cmd` files they stand for, as npm installs a harness.
    struct World {
        _dir: TempDir,
        base: PathBuf,
        shims: PathBuf,
        real: PathBuf,
        sessions: PathBuf,
    }

    impl World {
        fn new() -> World {
            let dir = tempdir().unwrap();
            let base = dunce::canonicalize(dir.path()).unwrap();
            let shims = base.join("wrappers folder");
            let real = base.join("real programs");
            let sessions = base.join("sessions");
            fs::create_dir_all(&shims).unwrap();
            fs::create_dir_all(&real).unwrap();
            for name in ["claude", "codex"] {
                fs::write(
                    real.join(format!("{name}.cmd")),
                    format!(
                        "@echo off\r\necho REAL {name} [%~1] [%~2] [%~3] [%~4] [%~5]\r\necho env=%SYNAPSE_X% agent=%SYNAPSE_DESKTOP_AGENT%\r\nexit /b 7\r\n"
                    ),
                )
                .unwrap();
            }
            World {
                _dir: dir,
                base,
                shims,
                real,
                sessions,
            }
        }

        fn install(&self, name: &str, plan: &WrapPlan) {
            fs::copy(WRAP, self.shims.join(format!("{name}.exe"))).unwrap();
            fs::write(
                self.shims.join(format!("{name}.json")),
                serde_json::to_string(plan).unwrap(),
            )
            .unwrap();
        }

        /// Runs a command line of a shell, with the wrappers first on `PATH`.
        fn shell(&self, program: &str, args: &[&str]) -> Output {
            let system = PathBuf::from(std::env::var_os("SystemRoot").unwrap()).join("System32");
            let path = std::env::join_paths([
                &self.shims,
                &self.real,
                &system,
                &system.join("WindowsPowerShell\\v1.0"),
            ])
            .unwrap();
            Command::new(program)
                .args(args)
                .current_dir(&self.base)
                .env("PATH", path)
                .env("USERPROFILE", &self.base)
                .env_remove("HOME")
                .env_remove("SYNAPSE_DESKTOP_AGENT")
                .env_remove("CLAUDE_CONFIG_DIR")
                .env_remove("CODEX_HOME")
                .env("SYNAPSE_SESSIONS_DIR", &self.sessions)
                .output()
                .unwrap()
        }

        fn registration(&self) -> serde_json::Value {
            let files: Vec<PathBuf> = fs::read_dir(&self.sessions)
                .unwrap()
                .map(|e| e.unwrap().path())
                .collect();
            assert_eq!(files.len(), 1, "{files:?}");
            serde_json::from_str(&fs::read_to_string(&files[0]).unwrap()).unwrap()
        }
    }

    fn claude_plan() -> WrapPlan {
        WrapPlan {
            env: [("SYNAPSE_X".to_string(), "v 1".to_string())].into(),
            args: vec!["--add-dir".into(), "C:\\a b".into()],
            tracking: Some(Tracking::Claude),
        }
    }

    fn check_claude(w: &World, o: Output) {
        let text = String::from_utf8_lossy(&o.stdout).to_string();
        assert_eq!(o.status.code(), Some(7), "{o:?}");
        let registration = w.registration();
        let id = registration["sessionId"].as_str().unwrap();
        assert_eq!(
            text.lines().collect::<Vec<_>>(),
            [
                format!("REAL claude [--add-dir] [C:\\a b] [--session-id] [{id}] [two words]"),
                "env=v 1 agent=1".to_string(),
            ]
        );
        assert_eq!(registration["harness"], "claude");
        assert_eq!(registration["cwd"], w.base.to_string_lossy().as_ref());
        assert_eq!(
            registration["configDir"],
            w.base.join(".claude").to_string_lossy().as_ref()
        );
        assert!(registration["startedAt"].is_number());
    }

    #[test]
    fn cmd_starts_the_cmd_file_through_the_wrapper_with_arguments_exit_code_and_registration() {
        let w = World::new();
        w.install("claude", &claude_plan());
        let o = w.shell("cmd", &["/c", "claude", "two words"]);
        check_claude(&w, o);
    }

    #[test]
    fn powershell_starts_the_cmd_file_through_the_wrapper_with_arguments_exit_code_and_registration(
    ) {
        let w = World::new();
        w.install("claude", &claude_plan());
        let o = w.shell(
            "powershell",
            &[
                "-NoProfile",
                "-NonInteractive",
                "-Command",
                "claude 'two words'; exit $LASTEXITCODE",
            ],
        );
        check_claude(&w, o);
    }

    #[test]
    fn a_codex_session_is_noted_with_its_home_in_the_users_profile() {
        let w = World::new();
        w.install(
            "codex",
            &WrapPlan {
                env: Default::default(),
                args: vec![],
                tracking: Some(Tracking::Codex),
            },
        );
        let o = w.shell("cmd", &["/c", "codex", "fix it"]);
        assert_eq!(o.status.code(), Some(7), "{o:?}");
        let registration = w.registration();
        assert_eq!(registration["harness"], "codex");
        assert_eq!(
            registration["home"],
            w.base.join(".codex").to_string_lossy().as_ref()
        );
    }

    #[test]
    fn synapse_pipeline_is_passed_on_with_its_arguments_and_exit_code_and_without_a_mark() {
        let w = World::new();
        fs::write(
            w.real.join("synapse-pipeline.cmd"),
            "@echo off\r\necho REAL [%~1] [%~2] agent=[%SYNAPSE_DESKTOP_AGENT%]\r\nexit /b 3\r\n",
        )
        .unwrap();
        w.install(
            "synapse-pipeline",
            &WrapPlan {
                env: Default::default(),
                args: vec![],
                tracking: None,
            },
        );
        let o = w.shell("cmd", &["/c", "synapse-pipeline", "run", "a b"]);
        assert_eq!(o.status.code(), Some(3), "{o:?}");
        assert_eq!(
            String::from_utf8_lossy(&o.stdout).trim_end(),
            "REAL [run] [a b] agent=[]"
        );
    }

    #[test]
    fn it_says_so_when_there_is_no_other_program_of_the_name() {
        let w = World::new();
        w.install("opencode", &claude_plan());
        let o = w.shell("cmd", &["/c", "opencode"]);
        assert_eq!(o.status.code(), Some(127), "{o:?}");
        assert!(String::from_utf8_lossy(&o.stderr).contains("opencode: command not found"));
    }
}
