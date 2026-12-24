//! Runs of a pipeline: starting one with an id of the host's own drawing, stopping it and what it
//! started, and asking it about itself over its socket. The same cases as the Node host's `runs.test.ts`
//! and `run-socket.test.ts`.

// Some cases need a Unix shell or socket; what only they use is unused on Windows.
#![cfg_attr(windows, allow(unused_imports, dead_code))]

mod support;

use serde_json::json;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use synapse_desktop_host::messages::{AppConfig, HomeColumns, HomeLayout, RunRequest};
#[cfg(unix)]
use synapse_desktop_host::runs::is_private_folder;
use synapse_desktop_host::runs::{
    ask_run, fnv1a_64_hex, runs_folders, socket_endpoint, socket_path, stop_child_run, AskError,
    NotStartedHere, RunNotStarted, RunStarter, MAX_SOCKET_PATH,
};
use synapse_desktop_host::status::LoginEnvironment;
use tempfile::tempdir;

fn config(work: Option<&Path>) -> AppConfig {
    AppConfig {
        work_dir: work.map(|w| w.to_string_lossy().to_string()),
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
fn the_socket_is_execution_sock_in_the_record_folder_or_a_named_pipe_on_windows() {
    assert_eq!(
        socket_path(Path::new("/w/pipelines"), "exec-1", false),
        PathBuf::from("/w/pipelines/exec-1/execution.sock")
    );
    assert_eq!(
        socket_path(Path::new("/w/pipelines"), "exec-1", true),
        PathBuf::from("\\\\.\\pipe\\synapse-pipeline-exec-1")
    );
}

// The same values as `synapse-pipeline`'s Socket_Paths tests and the Node host's: the first two are
// the published FNV-1a 64 test values, the third the example the three share.
#[test]
fn the_hash_is_fnv1a_64() {
    assert_eq!(fnv1a_64_hex(b""), "cbf29ce484222325");
    assert_eq!(fnv1a_64_hex(b"a"), "af63dc4c8601ec8c");
    assert_eq!(
        fnv1a_64_hex(b"/Users/example/.cache/synapse/work/pipelines/probe1"),
        "04096b4c0fbf6a6c"
    );
}

#[test]
fn a_socket_path_that_fits_stays_in_the_record_folder_and_a_longer_one_goes_to_the_short_folder() {
    // With "/execution.sock", exactly MAX_SOCKET_PATH bytes.
    let longest = format!(
        "/{}",
        "r".repeat(MAX_SOCKET_PATH - 1 - "execution.sock".len() - 1)
    );
    assert_eq!(
        socket_endpoint(Path::new(&longest), 501),
        PathBuf::from(format!("{longest}/execution.sock"))
    );
    let over = format!(
        "/{}",
        "r".repeat(MAX_SOCKET_PATH - "execution.sock".len() - 1)
    );
    let got = socket_endpoint(Path::new(&over), 501);
    assert_eq!(
        got,
        PathBuf::from(format!(
            "/tmp/synapse-pipeline-501/{}.sock",
            fnv1a_64_hex(over.as_bytes())
        ))
    );
    assert!(got.as_os_str().len() <= MAX_SOCKET_PATH);
}

#[cfg(unix)]
mod socket_folders {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    fn uid() -> u32 {
        unsafe { libc::getuid() }
    }

    #[test]
    fn the_record_folder_is_hashed_as_it_is_on_disk() {
        let dir = tempdir().unwrap();
        let base = std::fs::canonicalize(dir.path()).unwrap();
        let deep = base.join("d".repeat(90)).join("pipelines");
        std::fs::create_dir_all(deep.join("Exec-Case")).unwrap();
        let expected = socket_endpoint(&deep.join("Exec-Case"), uid());
        assert_eq!(socket_path(&deep, "Exec-Case", false), expected);
        // On a file system that ignores case, another spelling is the same folder and the same socket.
        if deep.join("exec-case").exists() {
            assert_eq!(socket_path(&deep, "exec-case", false), expected);
        }
        // A link to the records folder gives the socket of the folder it points to.
        std::os::unix::fs::symlink(&deep, base.join("link")).unwrap();
        assert_eq!(
            socket_path(&base.join("link"), "Exec-Case", false),
            expected
        );
    }

    #[test]
    fn only_a_folder_of_this_users_own_with_no_access_for_others_is_private() {
        let dir = tempdir().unwrap();
        let own = dir.path().join("own");
        std::fs::create_dir(&own).unwrap();
        std::fs::set_permissions(&own, std::fs::Permissions::from_mode(0o700)).unwrap();
        assert!(is_private_folder(&own, uid()));
        assert!(!is_private_folder(&own, uid() + 1), "another user's");
        std::fs::set_permissions(&own, std::fs::Permissions::from_mode(0o755)).unwrap();
        assert!(!is_private_folder(&own, uid()), "others may enter it");
        std::fs::set_permissions(&own, std::fs::Permissions::from_mode(0o700)).unwrap();
        let link = dir.path().join("link");
        std::os::unix::fs::symlink(&own, &link).unwrap();
        assert!(!is_private_folder(&link, uid()), "a symbolic link");
        let file = dir.path().join("file");
        std::fs::write(&file, "").unwrap();
        assert!(!is_private_folder(&file, uid()), "a file");
        assert!(!is_private_folder(&dir.path().join("missing"), uid()));
    }
}

#[cfg(unix)]
mod unix {
    use super::*;
    use std::time::Duration;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::UnixListener;

    /// A stand-in for the synapse-pipeline of an npm install: a shim that runs the real thing as its
    /// child. It does what `run --id` does: makes the record folder named by the id, or refuses an id
    /// that is taken, and then goes on and waits.
    const STUB: &str = r#"#!/bin/sh
input=$(cat)
pipeline="$2"
args="$*"
id=""
while [ $# -gt 0 ]; do
  if [ "$1" = "--id" ]; then id="$2"; fi
  shift
done
dir="${SYNAPSE_PIPELINE_WORK_DIR:-$SYNAPSE_WORK_DIR}/pipelines/$id"
if [ -d "$dir" ]; then
  echo "error: execution $id already exists" >&2
  exit 1
fi
mkdir -p "$dir"
echo "$pipeline $input" > "$dir/started-with"
echo "$args" > "$dir/args"
pwd -P > "$dir/folder"
echo $$ > "$dir/pid"
sleep 30 &
echo $! > "$dir/child.pid"
wait
"#;

    const FAILING_STUB: &str =
        "#!/bin/sh\ncat > /dev/null\necho \"error: step Develop has no harness\" >&2\nexit 1\n";

    fn script(dir: &Path, name: &str, text: &str) -> String {
        let path = dir.join(name);
        support::executable(&path, text);
        path.to_string_lossy().to_string()
    }

    fn alive(pid: i32) -> bool {
        // SAFETY: signal 0 only asks whether the process is there.
        unsafe { libc::kill(pid, 0) == 0 }
    }

    /// `start` returns when the record folder exists, as the real program makes it first; the stub
    /// writes what else it keeps a moment after.
    async fn read_when_written(path: &Path) -> String {
        for _ in 0..200 {
            if let Ok(text) = std::fs::read_to_string(path) {
                if text.ends_with('\n') {
                    return text;
                }
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        panic!("{} was never written", path.display());
    }

    async fn pids_of(work: &Path, id: &str) -> (i32, i32) {
        let record = work.join("pipelines").join(id);
        let pid = read_when_written(&record.join("pid"))
            .await
            .trim()
            .parse()
            .unwrap();
        let child = read_when_written(&record.join("child.pid"))
            .await
            .trim()
            .parse()
            .unwrap();
        (pid, child)
    }

    fn setup() -> (tempfile::TempDir, PathBuf) {
        let dir = tempdir().unwrap();
        let work = dir.path().join("work");
        std::fs::create_dir_all(work.join("pipelines")).unwrap();
        (dir, work)
    }

    #[tokio::test]
    async fn the_program_is_given_the_id_it_returns_in_the_form_the_program_draws_its_own() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        let id = starter
            .start(
                "P",
                &json!({ "task": "x" }),
                &config(Some(&work)),
                None,
                None,
                None,
            )
            .await
            .unwrap();
        assert!(
            regex::Regex::new(r"^exec-[0-9a-f]{8}$")
                .unwrap()
                .is_match(&id),
            "{id}"
        );
        let started =
            read_when_written(&work.join("pipelines").join(&id).join("started-with")).await;
        assert_eq!(started.trim(), "P {\"task\":\"x\"}");
        starter.stop(&id).unwrap();
    }

    #[tokio::test]
    async fn a_run_given_a_name_is_started_with_name_and_one_without_has_none() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        let named = starter
            .start(
                "P",
                &json!({}),
                &config(Some(&work)),
                None,
                Some("Fix login"),
                None,
            )
            .await
            .unwrap();
        let unnamed = starter
            .start("P", &json!({}), &config(Some(&work)), None, None, None)
            .await
            .unwrap();
        let args = |id: &str| work.join("pipelines").join(id).join("args");
        let named_args = read_when_written(&args(&named)).await;
        assert!(
            named_args.trim_end().ends_with("--name Fix login"),
            "{named_args}"
        );
        let unnamed_args = read_when_written(&args(&unnamed)).await;
        assert!(!unnamed_args.contains("--name"), "{unnamed_args}");
        starter.stop(&named).unwrap();
        starter.stop(&unnamed).unwrap();
    }

    #[tokio::test]
    async fn a_run_given_a_card_records_folder_is_recorded_there_with_the_variable_set_and_one_without_is_not(
    ) {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        let records = work.join("home-records").join("card-1");
        std::fs::create_dir_all(&records).unwrap();
        let cfg = config(Some(&work));
        let card = starter
            .start(
                "P",
                &json!({}),
                &cfg,
                None,
                None,
                Some(&records.to_string_lossy()),
            )
            .await
            .unwrap();
        assert!(records.join("pipelines").join(&card).is_dir());
        assert!(!work.join("pipelines").join(&card).exists());
        let card_args =
            read_when_written(&records.join("pipelines").join(&card).join("args")).await;
        assert!(card_args.contains("--unattended"), "{card_args}");
        let plain = starter
            .start("P", &json!({}), &cfg, None, None, None)
            .await
            .unwrap();
        assert!(work.join("pipelines").join(&plain).is_dir());
        assert!(!records.join("pipelines").join(&plain).exists());
        let plain_args = read_when_written(&work.join("pipelines").join(&plain).join("args")).await;
        assert!(!plain_args.contains("--unattended"), "{plain_args}");
        starter.stop(&card).unwrap();
        starter.stop(&plain).unwrap();
    }

    #[tokio::test]
    async fn each_run_is_given_what_the_login_shell_exports_and_is_recorded_where_the_app_looks() {
        let (dir, work) = setup();
        let token = std::sync::Arc::new(std::sync::Mutex::new("first".to_string()));
        let (now, elsewhere) = (token.clone(), dir.path().join("elsewhere"));
        let stub = STUB.replace("echo $$ >", "echo \"$TOKEN\" > \"$dir/token\"\necho $$ >");
        let starter = RunStarter::new(
            &script(dir.path(), "stub", &stub),
            std::env::vars().collect(),
        )
        .with_login_environment(LoginEnvironment::new(move || {
            let captured = BTreeMap::from([
                ("TOKEN".to_string(), now.lock().unwrap().clone()),
                (
                    "SYNAPSE_PIPELINE_WORK_DIR".to_string(),
                    elsewhere.to_string_lossy().to_string(),
                ),
            ]);
            async move { Some(captured) }
        }));
        // The shell's environment replaces this process's, so the folder to work in is given.
        let folder = dir.path().to_string_lossy().to_string();
        for expected in ["first", "second"] {
            *token.lock().unwrap() = expected.into();
            let id = starter
                .start(
                    "P",
                    &json!({}),
                    &config(Some(&work)),
                    Some(&folder),
                    None,
                    None,
                )
                .await
                .unwrap();
            let given = read_when_written(&work.join("pipelines").join(&id).join("token")).await;
            assert_eq!(given.trim(), expected);
            starter.stop(&id).unwrap();
        }
    }

    /// The stub, ending with `status` as soon as it has made the record.
    fn ending(status: i32) -> String {
        STUB.replace(
            "sleep 30 &\necho $! > \"$dir/child.pid\"\nwait\n",
            &format!("exit {status}\n"),
        )
    }

    fn names(dir: &Path) -> Vec<String> {
        let mut names: Vec<String> = std::fs::read_dir(dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        names
    }

    fn old_run(records: &Path) {
        record_of(records, "old-run", "completed");
    }

    fn record_of(records: &Path, id: &str, status: &str) {
        let dir = records.join("pipelines").join(id);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(
            dir.join("execution.json"),
            format!("{{\"status\":\"{status}\"}}"),
        )
        .unwrap();
    }

    #[tokio::test]
    async fn a_completed_card_run_removes_the_other_runs_of_the_card_and_nothing_outside_it() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", &ending(0)),
            std::env::vars().collect(),
        );
        let records = work.join("home-records").join("card-1");
        let other = work.join("home-records").join("card-2");
        old_run(&records);
        std::fs::create_dir_all(&other).unwrap();
        std::fs::write(other.join("keep"), "x").unwrap();
        std::fs::create_dir_all(work.join("pipelines").join("default-run")).unwrap();
        let card = starter
            .start(
                "P",
                &json!({}),
                &config(Some(&work)),
                None,
                None,
                Some(&records.to_string_lossy()),
            )
            .await
            .unwrap();
        for _ in 0..250 {
            if names(&records.join("pipelines")) == std::slice::from_ref(&card) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(
            names(&records.join("pipelines")),
            std::slice::from_ref(&card)
        );
        assert_eq!(names(&other), ["keep"]);
        assert_eq!(names(&work.join("pipelines")), ["default-run"]);
    }

    #[tokio::test]
    async fn a_completed_card_run_keeps_its_child_runs_and_removes_those_of_the_other_runs() {
        // Before it ends, the run records a child and the child a grandchild, as a run with a
        // pipeline step does in the card's folder.
        fn child_of(id: &str, parent: &str) -> String {
            format!(
                "mkdir -p \"$dir/../{id}\"\necho \"{{\\\"status\\\":\\\"completed\\\",\\\"parent\\\":{{\\\"execution\\\":\\\"{parent}\\\",\\\"step\\\":\\\"Build\\\",\\\"visit\\\":1}}}}\" > \"$dir/../{id}/execution.json\"\n"
            )
        }
        let (dir, work) = setup();
        let stub = ending(0).replace(
            "exit 0\n",
            &format!(
                "{}{}exit 0\n",
                child_of("exec-child", "$id"),
                child_of("exec-grandchild", "exec-child")
            ),
        );
        let starter = RunStarter::new(
            &script(dir.path(), "stub", &stub),
            std::env::vars().collect(),
        );
        let records = work.join("home-records").join("card-1");
        old_run(&records);
        let old_child = records.join("pipelines").join("old-child");
        std::fs::create_dir_all(&old_child).unwrap();
        std::fs::write(
            old_child.join("execution.json"),
            r#"{"status":"completed","parent":{"execution":"old-run","step":"B","visit":1}}"#,
        )
        .unwrap();
        let card = starter
            .start(
                "P",
                &json!({}),
                &config(Some(&work)),
                None,
                None,
                Some(&records.to_string_lossy()),
            )
            .await
            .unwrap();
        let mut expected = vec![
            card.clone(),
            "exec-child".to_string(),
            "exec-grandchild".to_string(),
        ];
        expected.sort();
        for _ in 0..250 {
            if names(&records.join("pipelines")) == expected {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(names(&records.join("pipelines")), expected);
    }

    #[tokio::test]
    async fn a_completed_card_run_leaves_a_run_of_the_card_that_is_still_going() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", &ending(0)),
            std::env::vars().collect(),
        );
        let records = work.join("home-records").join("card-1");
        old_run(&records);
        record_of(&records, "going-run", "running");
        let card = starter
            .start(
                "P",
                &json!({}),
                &config(Some(&work)),
                None,
                None,
                Some(&records.to_string_lossy()),
            )
            .await
            .unwrap();
        let mut expected = vec!["going-run".to_string(), card.clone()];
        expected.sort();
        for _ in 0..250 {
            if names(&records.join("pipelines")) == expected {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(names(&records.join("pipelines")), expected);
    }

    #[tokio::test]
    async fn a_card_keeps_its_last_completed_run_while_the_new_one_goes_and_when_it_fails() {
        let (dir, work) = setup();
        let records = work.join("home-records").join("card-1");
        old_run(&records);
        let going = RunStarter::new(
            &script(dir.path(), "going", STUB),
            std::env::vars().collect(),
        );
        let run = going
            .start(
                "P",
                &json!({}),
                &config(Some(&work)),
                None,
                None,
                Some(&records.to_string_lossy()),
            )
            .await
            .unwrap();
        assert!(names(&records.join("pipelines")).contains(&"old-run".to_string()));
        going.stop(&run).unwrap();
        let failing = RunStarter::new(
            &script(dir.path(), "failing", &ending(1)),
            std::env::vars().collect(),
        );
        let failed = failing
            .start(
                "P",
                &json!({}),
                &config(Some(&work)),
                None,
                None,
                Some(&records.to_string_lossy()),
            )
            .await
            .unwrap();
        tokio::time::sleep(Duration::from_millis(300)).await;
        let kept = names(&records.join("pipelines"));
        assert!(kept.contains(&"old-run".to_string()));
        assert!(kept.contains(&failed));
    }

    #[tokio::test]
    async fn a_records_folder_that_is_not_a_card_of_the_work_directory_is_refused() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        let cfg = config(Some(&work));
        let elsewhere = dir.path().join("elsewhere");
        let outside = work.join("home-records").join("..").join("x");
        let nested = work.join("home-records").join("a").join("b");
        let pipelines = work.join("pipelines");
        for records in [&elsewhere, &outside, &nested, &pipelines] {
            let error = starter
                .start(
                    "P",
                    &json!({}),
                    &cfg,
                    None,
                    None,
                    Some(&records.to_string_lossy()),
                )
                .await
                .unwrap_err();
            assert!(error.0.contains("records folder"), "{}", error.0);
        }
        assert_eq!(
            std::fs::read_dir(work.join("pipelines")).unwrap().count(),
            0
        );
    }

    #[tokio::test]
    async fn stopping_a_run_stops_what_it_started() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        let id = starter
            .start("P", &json!({}), &config(Some(&work)), None, None, None)
            .await
            .unwrap();
        let (pid, child) = pids_of(&work, &id).await;
        assert!(alive(pid) && alive(child));

        starter.stop(&id).unwrap();
        for _ in 0..40 {
            if !alive(pid) && !alive(child) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert!(!alive(pid));
        // The process the first one started goes with it.
        assert!(!alive(child));
    }

    #[tokio::test]
    async fn stopping_all_runs_stops_every_run_this_app_started() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        let cfg = config(Some(&work));
        let first = starter
            .start("P", &json!({ "task": "one" }), &cfg, None, None, None)
            .await
            .unwrap();
        let second = starter
            .start("P", &json!({ "task": "two" }), &cfg, None, None, None)
            .await
            .unwrap();
        let a = pids_of(&work, &first).await;
        let b = pids_of(&work, &second).await;
        let pids = [a.0, a.1, b.0, b.1];
        assert!(pids.iter().all(|&pid| alive(pid)));

        starter.stop_all();
        for _ in 0..40 {
            if pids.iter().all(|&pid| !alive(pid)) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        // Neither run nor what it started is left.
        for pid in pids {
            assert!(!alive(pid), "process {pid} is still running");
        }
    }

    #[tokio::test]
    async fn two_runs_of_the_same_pipeline_and_input_have_an_id_each_and_stopping_one_leaves_the_other(
    ) {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        let cfg = config(Some(&work));
        let input = json!({ "task": "same" });
        let (first, second) = tokio::join!(
            starter.start("P", &input, &cfg, None, None, None),
            starter.start("P", &input, &cfg, None, None, None)
        );
        let (first, second) = (first.unwrap(), second.unwrap());
        assert_ne!(first, second);
        let a = pids_of(&work, &first).await;
        let b = pids_of(&work, &second).await;
        starter.stop(&first).unwrap();
        for _ in 0..40 {
            if !alive(a.0) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert!(!alive(a.0));
        assert!(alive(b.0));
        starter.stop(&second).unwrap();
    }

    #[tokio::test]
    async fn a_run_that_was_not_started_here_cannot_be_stopped() {
        let (dir, _) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        assert_eq!(starter.stop("exec-unknown"), Err(NotStartedHere));
    }

    /// A stand-in for `synapse-pipeline run --continue <id>`: it refuses the run exec-done, and for any
    /// other does what the real one does: ends the cut last line of the events, adds `run.continued`
    /// and goes on, as a shim that waits for what it started.
    const CONTINUE_STUB: &str = r#"#!/bin/sh
dir="$SYNAPSE_PIPELINE_WORK_DIR/pipelines/$3"
if [ "$3" = "exec-done" ]; then
  echo "error: exec-done has completed" >&2
  exit 1
fi
echo "$*" > "$dir/args"
echo "$TOKEN" > "$dir/token"
sleep 30 &
echo $! > "$dir/child.pid"
echo $$ > "$dir/pid"
sleep 0.3
printf '\n{"sequence":8,"kind":"run.continued","step":"Build","detail":{}}\n' >> "$dir/events.jsonl"
wait
"#;

    /// A run that was continued once before and whose program was then killed as it wrote an event.
    fn interrupted_run(work: &Path, id: &str) -> PathBuf {
        let record = work.join("pipelines").join(id);
        std::fs::create_dir_all(&record).unwrap();
        std::fs::write(
            record.join("events.jsonl"),
            "{\"sequence\":6,\"kind\":\"run.continued\",\"step\":\"Build\",\"detail\":{}}\n{\"sequence\":7,\"ki",
        )
        .unwrap();
        record
    }

    #[tokio::test]
    async fn a_continued_run_is_answered_when_its_events_say_so_and_can_then_be_stopped() {
        let (dir, work) = setup();
        let elsewhere = dir.path().join("elsewhere").to_string_lossy().to_string();
        let home = dir.path().to_string_lossy().to_string();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", CONTINUE_STUB),
            std::env::vars().collect(),
        )
        .with_login_environment(LoginEnvironment::new(move || {
            let captured = BTreeMap::from([
                ("HOME".to_string(), home.clone()),
                ("TOKEN".to_string(), "from-login".to_string()),
                ("SYNAPSE_PIPELINE_WORK_DIR".to_string(), elsewhere.clone()),
            ]);
            async move { Some(captured) }
        }));
        let record = interrupted_run(&work, "exec-1");
        starter
            .continue_run("exec-1", &config(Some(&work)))
            .await
            .unwrap();
        // The `run.continued` of the time before is not taken for this one.
        let events = std::fs::read_to_string(record.join("events.jsonl")).unwrap();
        assert_eq!(events.matches("run.continued").count(), 2);
        let args = read_when_written(&record.join("args")).await;
        assert_eq!(args.trim(), "run --continue exec-1");
        let token = read_when_written(&record.join("token")).await;
        assert_eq!(token.trim(), "from-login");

        let (pid, child) = pids_of(&work, "exec-1").await;
        assert!(alive(pid) && alive(child));
        starter.stop("exec-1").unwrap();
        for _ in 0..40 {
            if !alive(pid) && !alive(child) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert!(!alive(pid) && !alive(child));
    }

    #[tokio::test]
    async fn a_run_that_is_continued_and_ends_at_once_is_not_one_to_stop() {
        let (dir, work) = setup();
        let stub = CONTINUE_STUB
            .replace("sleep 30 &\n", "true &\n")
            .replace("sleep 0.3\n", "");
        let starter = RunStarter::new(
            &script(dir.path(), "stub", &stub),
            std::env::vars().collect(),
        );
        interrupted_run(&work, "exec-1");
        starter
            .continue_run("exec-1", &config(Some(&work)))
            .await
            .unwrap();
        for _ in 0..40 {
            if starter.stop("exec-1").is_err() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert_eq!(starter.stop("exec-1"), Err(NotStartedHere));
    }

    #[tokio::test]
    async fn a_run_that_cannot_be_continued_is_an_error_with_what_the_program_said() {
        use synapse_desktop_host::runs::CommandError;
        let (dir, work) = setup();
        let env: BTreeMap<String, String> = std::env::vars().collect();
        let starter = RunStarter::new(&script(dir.path(), "stub", CONTINUE_STUB), env.clone());
        interrupted_run(&work, "exec-done");
        assert_eq!(
            starter
                .continue_run("exec-done", &config(Some(&work)))
                .await,
            Err(CommandError::Refused(
                "error: exec-done has completed".into()
            ))
        );
        assert_eq!(starter.stop("exec-done"), Err(NotStartedHere));
        let no_work = starter.continue_run("exec-done", &config(None)).await;
        assert!(matches!(no_work, Err(CommandError::NotRun(_))));
        let missing = RunStarter::new(&dir.path().join("missing").to_string_lossy(), env);
        assert!(matches!(
            missing
                .continue_run("exec-done", &config(Some(&work)))
                .await,
            Err(CommandError::NotRun(_))
        ));
    }

    fn parent() -> serde_json::Value {
        json!({ "execution": "exec-parent", "step": "Build", "visit": 1 })
    }

    /// The record of a run another run started, in the folder of runs' records `folder`.
    fn child_record(folder: &Path, id: &str, json: serde_json::Value) {
        let record = folder.join(id);
        std::fs::create_dir_all(&record).unwrap();
        std::fs::write(record.join("execution.json"), json.to_string()).unwrap();
    }

    /// A process of the test's own standing in for a child run, with a process of its own below it
    /// standing in for the child's agent: the run, its id and the agent's id.
    fn spawn_run() -> (std::process::Child, u32, i32) {
        use std::io::BufRead;
        let mut run = std::process::Command::new("sh")
            .args(["-c", "sleep 30 & echo $!; wait"])
            .stdout(std::process::Stdio::piped())
            .spawn()
            .unwrap();
        let mut line = String::new();
        std::io::BufReader::new(run.stdout.take().unwrap())
            .read_line(&mut line)
            .unwrap();
        let pid = run.id();
        (run, pid, line.trim().parse().unwrap())
    }

    fn end(mut run: std::process::Child, agent: i32) {
        let _ = run.kill();
        let _ = run.wait();
        // SAFETY: `kill` takes no pointers.
        unsafe {
            libc::kill(agent, libc::SIGKILL);
        }
    }

    /// Whether the run has ended, reaped here as it is the test's own child, and the agent with it.
    async fn gone(run: &mut std::process::Child, agent: i32) -> bool {
        for _ in 0..40 {
            if matches!(run.try_wait(), Ok(Some(_))) && !alive(agent) {
                return true;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        false
    }

    /// Answers on the run's socket as a run that is going does, with `ok`; counts the requests.
    fn answering(
        folder: &Path,
        id: &str,
        ok: bool,
    ) -> std::sync::Arc<std::sync::atomic::AtomicUsize> {
        use std::os::unix::fs::DirBuilderExt;
        let path = socket_path(folder, id, false);
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(path.parent().unwrap())
            .unwrap();
        let listener = UnixListener::bind(&path).unwrap();
        let asked = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let counted = asked.clone();
        tokio::spawn(async move {
            while let Ok((mut stream, _)) = listener.accept().await {
                counted.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                let mut chunk = [0u8; 1024];
                let _ = stream.read(&mut chunk).await;
                let answer = json!({ "ok": ok, "result": {} }).to_string();
                let _ = stream.write_all(answer.as_bytes()).await;
            }
        });
        asked
    }

    #[tokio::test]
    async fn a_child_run_not_started_here_is_stopped_with_what_is_below_it_while_it_says_running_and_answers(
    ) {
        let (_dir, work) = setup();
        let (mut run, pid, agent) = spawn_run();
        let pipelines = work.join("pipelines");
        child_record(
            &pipelines,
            "exec-child",
            json!({ "status": "running", "pid": pid, "parent": parent() }),
        );
        let _asked = answering(&pipelines, "exec-child", true);
        stop_child_run("exec-child", &[pipelines]).await.unwrap();
        // The agent goes with it, although the run leads no process group of its own.
        let stopped = gone(&mut run, agent).await;
        end(run, agent);
        assert!(stopped);
    }

    #[tokio::test]
    async fn a_child_run_of_a_home_card_is_found_in_the_cards_records_folder() {
        let (_dir, work) = setup();
        let (mut run, pid, agent) = spawn_run();
        let card = work.join("home-records").join("card-1").join("pipelines");
        std::fs::create_dir_all(work.join("home-records").join("not a card")).unwrap();
        child_record(
            &card,
            "exec-child",
            json!({ "status": "running", "pid": pid, "parent": parent() }),
        );
        assert_eq!(
            runs_folders(&work),
            vec![work.join("pipelines"), card.clone()]
        );
        let _asked = answering(&card, "exec-child", true);
        stop_child_run("exec-child", &runs_folders(&work))
            .await
            .unwrap();
        let stopped = gone(&mut run, agent).await;
        end(run, agent);
        assert!(stopped);
    }

    #[tokio::test]
    async fn a_child_run_that_does_not_answer_on_its_socket_is_not_stopped() {
        let (_dir, work) = setup();
        let (run, pid, agent) = spawn_run();
        let pipelines = work.join("pipelines");
        for id in ["exec-stale", "exec-refused"] {
            child_record(
                &pipelines,
                id,
                json!({ "status": "running", "pid": pid, "parent": parent() }),
            );
        }
        let _asked = answering(&pipelines, "exec-refused", false);
        let folders = [pipelines];
        assert_eq!(
            stop_child_run("exec-stale", &folders).await,
            Err(NotStartedHere)
        );
        assert_eq!(
            stop_child_run("exec-refused", &folders).await,
            Err(NotStartedHere)
        );
        let left = alive(pid as i32) && alive(agent);
        end(run, agent);
        assert!(left);
    }

    #[tokio::test]
    async fn a_run_without_a_parent_object_a_process_id_above_1_or_the_status_running_is_not_stopped(
    ) {
        let (_dir, work) = setup();
        let (run, pid, agent) = spawn_run();
        let pipelines = work.join("pipelines");
        let records = [
            (
                "exec-top",
                json!({ "status": "running", "pid": pid, "parent": null }),
            ),
            (
                "exec-array",
                json!({ "status": "running", "pid": pid, "parent": ["exec-parent"] }),
            ),
            (
                "exec-ended",
                json!({ "status": "completed", "pid": pid, "parent": parent() }),
            ),
            (
                "exec-zero",
                json!({ "status": "running", "pid": 0, "parent": parent() }),
            ),
            (
                "exec-one",
                json!({ "status": "running", "pid": 1, "parent": parent() }),
            ),
            (
                "exec-negative",
                json!({ "status": "running", "pid": -(pid as i64), "parent": parent() }),
            ),
        ];
        // Each answers, though refusing, so that a record let through would be seen asking.
        let mut asked = Vec::new();
        for (id, json) in &records {
            child_record(&pipelines, id, json.clone());
            asked.push(answering(&pipelines, id, false));
        }
        let folders = [pipelines];
        for (id, _) in &records {
            assert_eq!(
                stop_child_run(id, &folders).await,
                Err(NotStartedHere),
                "{id}"
            );
        }
        assert_eq!(
            stop_child_run("exec-missing", &folders).await,
            Err(NotStartedHere)
        );
        assert_eq!(stop_child_run("exec-top", &[]).await, Err(NotStartedHere));
        let counts: Vec<usize> = asked
            .iter()
            .map(|a| a.load(std::sync::atomic::Ordering::SeqCst))
            .collect();
        let left = alive(pid as i32) && alive(agent);
        end(run, agent);
        assert_eq!(counts, vec![0; 6]);
        assert!(left);
    }

    #[tokio::test]
    async fn what_the_binary_printed_is_reported_when_the_run_is_refused() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "failing", FAILING_STUB),
            std::env::vars().collect(),
        );
        let error = starter
            .start("P", &json!({}), &config(Some(&work)), None, None, None)
            .await
            .unwrap_err();
        assert!(
            error.0.contains("step Develop has no harness"),
            "{}",
            error.0
        );
    }

    #[tokio::test]
    async fn a_run_does_not_start_without_a_work_directory_or_with_a_binary_that_cannot_be_run() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        assert_eq!(
            starter
                .start("P", &json!({}), &config(None), None, None, None)
                .await,
            Err(RunNotStarted("no work directory is set".into()))
        );
        let missing = RunStarter::new(
            &dir.path().join("missing").to_string_lossy(),
            std::env::vars().collect(),
        );
        let error = missing
            .start("P", &json!({}), &config(Some(&work)), None, None, None)
            .await
            .unwrap_err();
        assert!(error.0.contains("could not be run"));
    }

    fn real(path: &Path) -> String {
        std::fs::canonicalize(path)
            .unwrap()
            .to_string_lossy()
            .to_string()
    }

    #[tokio::test]
    async fn a_run_works_in_the_folder_it_is_given() {
        let (dir, work) = setup();
        let folder = dir.path().join("repo");
        std::fs::create_dir(&folder).unwrap();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        let id = starter
            .start(
                "P",
                &json!({}),
                &config(Some(&work)),
                Some(&folder.to_string_lossy()),
                None,
                None,
            )
            .await
            .unwrap();
        let ran = read_when_written(&work.join("pipelines").join(&id).join("folder")).await;
        assert_eq!(ran.trim(), real(&folder));
        starter.stop(&id).unwrap();
    }

    #[tokio::test]
    async fn a_run_given_no_folder_or_a_blank_one_works_in_the_home_folder() {
        let (dir, work) = setup();
        let home = dir.path().join("home");
        std::fs::create_dir(&home).unwrap();
        let mut env: BTreeMap<String, String> = std::env::vars().collect();
        env.insert("HOME".into(), home.to_string_lossy().to_string());
        let starter = RunStarter::new(&script(dir.path(), "stub", STUB), env);
        for folder in [None, Some("  ")] {
            let id = starter
                .start("P", &json!({}), &config(Some(&work)), folder, None, None)
                .await
                .unwrap();
            let ran = read_when_written(&work.join("pipelines").join(&id).join("folder")).await;
            assert_eq!(ran.trim(), real(&home), "{folder:?}");
            starter.stop(&id).unwrap();
        }
    }

    #[tokio::test]
    async fn a_relative_folder_is_refused_with_its_name_and_leaves_no_record() {
        let (dir, work) = setup();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        for folder in ["project", "."] {
            assert_eq!(
                starter
                    .start(
                        "P",
                        &json!({}),
                        &config(Some(&work)),
                        Some(folder),
                        None,
                        None
                    )
                    .await,
                Err(RunNotStarted(format!(
                    "the folder {folder} is not an absolute path"
                )))
            );
        }
        assert_eq!(
            std::fs::read_dir(work.join("pipelines")).unwrap().count(),
            0
        );
    }

    #[tokio::test]
    async fn a_folder_that_does_not_exist_is_refused_with_its_name_and_leaves_no_record() {
        let (dir, work) = setup();
        let missing = dir.path().join("missing").to_string_lossy().to_string();
        let starter = RunStarter::new(
            &script(dir.path(), "stub", STUB),
            std::env::vars().collect(),
        );
        assert_eq!(
            starter
                .start(
                    "P",
                    &json!({}),
                    &config(Some(&work)),
                    Some(&missing),
                    None,
                    None
                )
                .await,
            Err(RunNotStarted(format!(
                "the folder {missing} does not exist"
            )))
        );
        assert_eq!(
            std::fs::read_dir(work.join("pipelines")).unwrap().count(),
            0
        );
    }

    // The socket ----------------------------------------------------------------------------

    /// A Unix socket path is limited to about 100 characters, which the system temporary folder of
    /// macOS can use up on its own.
    fn short_dir() -> tempfile::TempDir {
        tempfile::Builder::new()
            .prefix("sd-")
            .tempdir_in("/tmp")
            .unwrap()
    }

    /// Listens on a socket and answers each request line with what `reply` says, or not at all.
    async fn listen(
        dir: &Path,
        reply: impl Fn(String) -> Option<String> + Send + Sync + 'static,
    ) -> (PathBuf, std::sync::Arc<std::sync::Mutex<String>>) {
        let path = dir.join("run.sock");
        let listener = UnixListener::bind(&path).unwrap();
        let seen = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
        let kept = seen.clone();
        let reply = std::sync::Arc::new(reply);
        tokio::spawn(async move {
            while let Ok((mut stream, _)) = listener.accept().await {
                let (kept, reply) = (kept.clone(), reply.clone());
                tokio::spawn(async move {
                    let mut text = String::new();
                    let mut chunk = [0u8; 1024];
                    while !text.contains('\n') {
                        let n = stream.read(&mut chunk).await.unwrap_or(0);
                        if n == 0 {
                            return;
                        }
                        text.push_str(&String::from_utf8_lossy(&chunk[..n]));
                    }
                    *kept.lock().unwrap() = text.trim().to_string();
                    if let Some(answer) = reply(text.trim().to_string()) {
                        let _ = stream.write_all(answer.as_bytes()).await;
                    }
                });
            }
        });
        (path, seen)
    }

    #[tokio::test]
    async fn the_request_is_sent_as_one_json_line_and_the_answer_is_returned() {
        let dir = short_dir();
        let (path, seen) = listen(dir.path(), |_| {
            Some(json!({ "ok": true, "result": { "status": "running" } }).to_string())
        })
        .await;
        let answer = ask_run(&path, &RunRequest::Info).await.unwrap();
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&seen.lock().unwrap()).unwrap(),
            json!({ "command": "info" })
        );
        assert!(answer.ok);
        assert_eq!(answer.result, Some(json!({ "status": "running" })));

        // The other requests are as the program reads them.
        ask_run(&path, &RunRequest::Events { after: Some(12) })
            .await
            .unwrap();
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&seen.lock().unwrap()).unwrap(),
            json!({ "command": "events", "after": 12 })
        );
        ask_run(
            &path,
            &RunRequest::Query {
                expression: json!({ "var": "state" }),
            },
        )
        .await
        .unwrap();
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&seen.lock().unwrap()).unwrap(),
            json!({ "command": "query", "expression": { "var": "state" } })
        );
    }

    #[tokio::test]
    async fn an_error_answer_is_returned_as_it_is() {
        let dir = short_dir();
        let (path, _) = listen(dir.path(), |_| {
            Some(json!({ "ok": false, "error": "unknown command" }).to_string())
        })
        .await;
        let answer = ask_run(&path, &RunRequest::Info).await.unwrap();
        assert!(!answer.ok);
        assert_eq!(answer.error.as_deref(), Some("unknown command"));
    }

    #[tokio::test]
    async fn nothing_listening_is_not_listening_and_an_answer_that_is_not_json_is_not() {
        let dir = short_dir();
        assert!(matches!(
            ask_run(&dir.path().join("gone.sock"), &RunRequest::Info).await,
            Err(AskError::NotListening(_))
        ));
        let (path, _) = listen(dir.path(), |_| Some("not json".into())).await;
        assert!(matches!(
            ask_run(&path, &RunRequest::Info).await,
            Err(AskError::Unreadable(_))
        ));
    }
}

#[tokio::test]
async fn through_the_host_a_run_that_cannot_start_is_unavailable_and_one_not_started_here_is_not_found(
) {
    use support::{environment, Host};
    use synapse_desktop_host::protocol::ErrorCode;
    let dir = tempdir().unwrap();
    let mut host = Host::new(
        environment(
            dir.path(),
            &[("XDG_CONFIG_HOME", &dir.path().join("xdg").to_string_lossy())],
        ),
        &dir.path().join("config.json"),
    )
    .await;
    // A folder that is not there is the caller's mistake.
    let missing = dir.path().join("missing").to_string_lossy().to_string();
    let refused = host
        .ask(
            "run.start",
            json!({ "pipeline": "Develop", "input": {}, "folder": missing }),
        )
        .await
        .unwrap_err();
    assert_eq!(
        refused,
        (
            ErrorCode::BadRequest,
            format!("the folder {missing} does not exist")
        )
    );
    // Nor is a relative folder, which would resolve against the app's own folder.
    let relative = host
        .ask(
            "run.start",
            json!({ "pipeline": "Develop", "input": {}, "folder": "project" }),
        )
        .await
        .unwrap_err();
    assert_eq!(
        relative,
        (
            ErrorCode::BadRequest,
            "the folder project is not an absolute path".to_string()
        )
    );
    // There is no synapse-pipeline here to start, in a folder that is there.
    let start = host
        .ask(
            "run.start",
            json!({ "pipeline": "Develop", "input": { "task": "x" }, "folder": dir.path() }),
        )
        .await
        .unwrap_err();
    assert_eq!(start.0, ErrorCode::Unavailable);
    let stop = host
        .ask("run.stop", json!({ "executionId": "exec-0a1b2c3d" }))
        .await
        .unwrap_err();
    assert_eq!(
        stop,
        (
            ErrorCode::NotFound,
            "this run was not started by this app".to_string()
        )
    );
    // Nothing listens for the run, in the work folder there is by default.
    let ask = host
        .ask(
            "run.ask",
            json!({ "executionId": "exec-0a1b2c3d", "request": { "command": "info" } }),
        )
        .await
        .unwrap_err();
    assert_eq!(
        ask,
        (ErrorCode::NotFound, "the run is not listening".to_string())
    );
    let bad = host
        .ask(
            "run.ask",
            json!({ "executionId": "../x", "request": { "command": "info" } }),
        )
        .await
        .unwrap_err();
    assert_eq!(bad.0, ErrorCode::BadRequest);
}

#[cfg(unix)]
#[tokio::test]
async fn through_the_host_a_run_is_asked_in_the_records_folder_of_its_card_and_only_there() {
    use support::{environment, Host};
    use synapse_desktop_host::protocol::ErrorCode;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::UnixListener;
    // A Unix socket path is limited to about 100 characters.
    let dir = tempfile::Builder::new()
        .prefix("sd-")
        .tempdir_in("/tmp")
        .unwrap();
    let mut host = Host::new(
        environment(
            dir.path(),
            &[("XDG_CONFIG_HOME", &dir.path().join("xdg").to_string_lossy())],
        ),
        &dir.path().join("config.json"),
    )
    .await;
    let work = dir.path().join("work");
    host.ask("config.set", json!({ "patch": { "workDir": work } }))
        .await
        .unwrap();
    let records = work.join("home-records/card-1");
    let folder = records.join("pipelines/exec-1");
    std::fs::create_dir_all(&folder).unwrap();
    let listener = UnixListener::bind(folder.join("execution.sock")).unwrap();
    tokio::spawn(async move {
        while let Ok((mut stream, _)) = listener.accept().await {
            tokio::spawn(async move {
                let mut chunk = [0u8; 1024];
                let _ = stream.read(&mut chunk).await;
                let _ = stream
                    .write_all(
                        json!({ "ok": true, "result": "card" })
                            .to_string()
                            .as_bytes(),
                    )
                    .await;
            });
        }
    });
    let info = json!({ "command": "info" });
    let answer = host
        .ask(
            "run.ask",
            json!({ "executionId": "exec-1", "request": info, "records": records }),
        )
        .await
        .unwrap();
    assert_eq!(answer, json!({ "ok": true, "result": "card" }));
    // Without the card's folder, the default one has no such run.
    let default = host
        .ask(
            "run.ask",
            json!({ "executionId": "exec-1", "request": info }),
        )
        .await
        .unwrap_err();
    assert_eq!(default.0, ErrorCode::NotFound);
    for outside in [work.join("pipelines"), work.join("home-records")] {
        let refused = host
            .ask(
                "run.ask",
                json!({ "executionId": "exec-1", "request": info, "records": outside }),
            )
            .await
            .unwrap_err();
        assert_eq!(refused.0, ErrorCode::BadRequest);
    }
}

/// Answering a run that waits without a terminal, pausing one and letting it go on:
/// `synapse-pipeline answer`, `pause` and `resume`, as the Node host's cases of the same.
#[cfg(unix)]
mod answering {
    use super::*;
    use synapse_desktop_host::runs::{CommandError, RunReply};

    /// A stand-in for `synapse-pipeline answer`: it notes its arguments, and refuses a run named
    /// exec-taken as the real command refuses one that already has an answer.
    const ANSWER_STUB: &str = r#"#!/bin/sh
echo "$*" > "$ANSWER_ARGS"
if [ "$2" = "exec-taken" ]; then
  echo "error: exec-taken already has an answer or is attached" >&2
  exit 1
fi
"#;

    fn starter(dir: &Path) -> RunStarter {
        let path = dir.join("stub");
        support::executable(&path, ANSWER_STUB);
        let mut env: BTreeMap<String, String> = std::env::vars().collect();
        env.insert(
            "ANSWER_ARGS".into(),
            dir.join("args").to_string_lossy().to_string(),
        );
        RunStarter::new(&path.to_string_lossy(), env)
    }

    fn said(dir: &Path) -> String {
        std::fs::read_to_string(dir.join("args"))
            .unwrap()
            .trim()
            .to_string()
    }

    #[tokio::test]
    async fn answer_runs_with_the_text_and_waits_for_it() {
        let dir = tempdir().unwrap();
        starter(dir.path())
            .answer_run(
                "exec-1",
                &RunReply::Text("hello".into()),
                &config(Some(dir.path())),
            )
            .await
            .unwrap();
        assert_eq!(said(dir.path()), "answer exec-1 -- hello");
    }

    #[tokio::test]
    async fn answer_runs_with_a_text_that_is_take_as_a_text() {
        let dir = tempdir().unwrap();
        starter(dir.path())
            .answer_run(
                "exec-1",
                &RunReply::Text("--take".into()),
                &config(Some(dir.path())),
            )
            .await
            .unwrap();
        assert_eq!(said(dir.path()), "answer exec-1 -- --take");
    }

    #[tokio::test]
    async fn answer_runs_with_take_to_take_the_edge() {
        let dir = tempdir().unwrap();
        starter(dir.path())
            .answer_run("exec-1", &RunReply::Take, &config(Some(dir.path())))
            .await
            .unwrap();
        assert_eq!(said(dir.path()), "answer exec-1 --take");
    }

    #[tokio::test]
    async fn a_refused_answer_is_an_error_with_what_the_command_said() {
        let dir = tempdir().unwrap();
        let error = starter(dir.path())
            .answer_run(
                "exec-taken",
                &RunReply::Text("hello".into()),
                &config(Some(dir.path())),
            )
            .await
            .unwrap_err();
        assert_eq!(
            error,
            CommandError::Refused("error: exec-taken already has an answer or is attached".into())
        );
    }

    #[tokio::test]
    async fn a_binary_that_cannot_be_run_is_an_error() {
        let dir = tempdir().unwrap();
        let starter = RunStarter::new(
            &dir.path().join("missing").to_string_lossy(),
            std::env::vars().collect(),
        );
        let error = starter
            .answer_run("exec-1", &RunReply::Take, &config(Some(dir.path())))
            .await
            .unwrap_err();
        assert!(matches!(error, CommandError::NotRun(_)));
    }

    #[tokio::test]
    async fn pause_and_resume_run_with_the_id_of_the_run() {
        let dir = tempdir().unwrap();
        let starter = starter(dir.path());
        let config = config(Some(dir.path()));
        starter.pause_run("exec-1", &config).await.unwrap();
        assert_eq!(said(dir.path()), "pause exec-1");
        starter.resume_run("exec-1", &config).await.unwrap();
        assert_eq!(said(dir.path()), "resume exec-1");
    }

    #[tokio::test]
    async fn a_refused_pause_or_resume_is_an_error_with_what_the_command_said() {
        let dir = tempdir().unwrap();
        let starter = starter(dir.path());
        let config = config(Some(dir.path()));
        let refused =
            CommandError::Refused("error: exec-taken already has an answer or is attached".into());
        let paused = starter.pause_run("exec-taken", &config).await;
        assert_eq!(paused.unwrap_err(), refused);
        let resumed = starter.resume_run("exec-taken", &config).await;
        assert_eq!(resumed.unwrap_err(), refused);
    }
}
