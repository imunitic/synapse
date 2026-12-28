//! Which PATH the app works with: the login shell's, the one it gave last, or the usual places.

// The shells here are Unix ones, and on Windows there is no shell to ask.
#![cfg(unix)]

mod support;

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::time::Duration;
use support::{environment, executable};
use synapse_desktop_host::environment::{split_paths, Environment};
use synapse_desktop_host::login_path::{
    resolve_path, saved_path_file, starting_environment, Source,
};
use synapse_desktop_host::status::{find_executable, LoginPath};
use tempfile::tempdir;

const SHORT: &str = "/usr/bin:/bin";
/// Long enough for a shell that answers at once, on a busy machine too.
const ENOUGH: Duration = Duration::from_secs(20);
const BRIEF: Duration = Duration::from_millis(200);

/// An app with the short PATH, whose login shell runs `body` as its start-up files and then the
/// command it is given.
fn app(home: &Path, body: &str) -> (Environment, LoginPath) {
    let shell = home.join("shell");
    executable(&shell, &format!("#!/bin/sh\n{body}\nshift; eval \"$1\"\n"));
    let environment = environment(
        home,
        &[("PATH", SHORT), ("SHELL", &shell.to_string_lossy())],
    );
    let login = LoginPath::shell(&environment);
    (environment, login)
}

fn save(environment: &Environment, content: &[u8]) {
    let file = saved_path_file(environment);
    fs::create_dir_all(file.parent().unwrap()).unwrap();
    fs::write(file, content).unwrap();
}

#[tokio::test]
async fn the_path_of_a_shell_that_answers_comes_first_and_only_it_is_saved_for_the_user_alone() {
    let home = tempdir().unwrap();
    let (environment, login) = app(
        home.path(),
        "export TOKEN=secret; export PATH=/opt/mine:/usr/bin",
    );
    let resolved = resolve_path(&environment, &login, ENOUGH).await;
    assert_eq!(resolved.from, Source::Shell);
    assert_eq!(resolved.path, "/opt/mine:/usr/bin:/bin");
    let file = saved_path_file(&environment);
    assert_eq!(
        file,
        home.path().join(".local/share/synapse-desktop/login-path")
    );
    assert_eq!(fs::read_to_string(&file).unwrap(), "/opt/mine:/usr/bin");
    assert_eq!(
        fs::metadata(&file).unwrap().permissions().mode() & 0o777,
        0o600
    );
    // The temporary file is gone.
    assert_eq!(fs::read_dir(file.parent().unwrap()).unwrap().count(), 1);
}

#[tokio::test]
async fn without_an_answer_the_path_saved_last_is_used_and_kept() {
    let home = tempdir().unwrap();
    let (environment, login) = app(home.path(), "exec sleep 30");
    save(&environment, b"/opt/before:/bin");
    let resolved = resolve_path(&environment, &login, BRIEF).await;
    assert_eq!(resolved.from, Source::Saved);
    assert_eq!(resolved.path, "/opt/before:/bin:/usr/bin");
    assert_eq!(
        fs::read(saved_path_file(&environment)).unwrap(),
        b"/opt/before:/bin"
    );
}

#[tokio::test]
async fn without_an_answer_or_a_saved_one_it_is_the_usual_places_that_exist() {
    let home = tempdir().unwrap();
    let (environment, login) = app(home.path(), "exit 3");
    fs::create_dir_all(home.path().join(".local/bin")).unwrap();
    fs::create_dir_all(home.path().join(".cargo/bin")).unwrap();
    let resolved = resolve_path(&environment, &login, ENOUGH).await;
    assert_eq!(resolved.from, Source::Usual);
    let dirs = split_paths(&resolved.path);
    let of_home: Vec<&str> = dirs
        .iter()
        .filter_map(|dir| dir.strip_prefix(&*home.path().to_string_lossy()))
        .collect();
    assert_eq!(of_home, ["/.local/bin", "/.cargo/bin"]);
    let system = Path::new("/usr/local/bin");
    assert_eq!(
        dirs.iter().any(|dir| Path::new(dir) == system),
        system.is_dir(),
        "{dirs:?}"
    );
    assert!(dirs.iter().all(|dir| Path::new(dir).is_dir()), "{dirs:?}");
    assert!(resolved.path.ends_with(SHORT), "{}", resolved.path);
    assert!(!saved_path_file(&environment).exists());
}

#[tokio::test]
async fn a_login_path_a_test_makes_looks_nowhere_outside_the_home_folder() {
    let home = tempdir().unwrap();
    fs::create_dir_all(home.path().join(".local/bin")).unwrap();
    let environment = environment(home.path(), &[("PATH", SHORT)]);
    let login = LoginPath::new(|| async { None });
    let resolved = resolve_path(&environment, &login, ENOUGH).await;
    let own = home.path().join(".local/bin");
    let mut expected = vec![own.to_string_lossy().to_string()];
    expected.extend(SHORT.split(':').map(String::from));
    assert_eq!(split_paths(&resolved.path), expected);
}

#[tokio::test]
async fn a_saved_file_that_is_empty_or_not_utf_8_counts_as_none() {
    let home = tempdir().unwrap();
    let (environment, login) = app(home.path(), "exit 3");
    for broken in [&b""[..], b"\n", b"/opt/\xff\xfe"] {
        save(&environment, broken);
        let resolved = resolve_path(&environment, &login, ENOUGH).await;
        assert_eq!(resolved.from, Source::Usual, "{broken:?}");
    }
}

#[tokio::test]
async fn an_app_started_while_the_shell_is_slow_finds_a_program_on_the_saved_path() {
    let home = tempdir().unwrap();
    let tools = home.path().join("tools");
    fs::create_dir(&tools).unwrap();
    executable(&tools.join("only-here"), "#!/bin/sh\n");
    let (environment, login) = app(home.path(), "exec sleep 30");
    save(&environment, tools.to_string_lossy().as_bytes());
    assert_eq!(find_executable("only-here", SHORT), None);
    let started = starting_environment(environment, login, BRIEF, BRIEF).await;
    assert_eq!(
        find_executable("only-here", &started.env["PATH"]),
        Some(tools.join("only-here"))
    );
}

#[tokio::test]
async fn a_shell_that_was_too_slow_at_the_start_is_asked_again_for_the_next_one() {
    let home = tempdir().unwrap();
    let (environment, login) = app(home.path(), "sleep 1; PATH=/opt/late");
    let file = saved_path_file(&environment);
    let started = starting_environment(environment, login, BRIEF, ENOUGH).await;
    assert!(!started.env["PATH"].contains("/opt/late"));
    for _ in 0..400 {
        if file.exists() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!(fs::read_to_string(&file).unwrap(), "/opt/late");
}
