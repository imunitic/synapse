//! The states of the code indexes and their refreshes, with a stand-in for `synapse`.
#![cfg(unix)]

mod support;

use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;
use synapse_desktop_host::cli::CliRunner;
use synapse_desktop_host::code_index::CodeIndexes;
use synapse_desktop_host::config::load_config;
use synapse_desktop_host::messages::{check_params, AppConfig, CodeIndexState, CodeIndexStatus};
use synapse_desktop_host::protocol::ErrorCode;
use tempfile::{tempdir, TempDir};

/// Lists what `list.json` says. Its refresh writes its arguments to `started`, waits for the file
/// `go` and ends as the file `fail` says, if it is there.
const STAND_IN: &str = r#"#!/bin/sh
here=$(dirname "$0")
if [ "$2" = list ]; then echo list >> "$here/listed"; cat "$here/list.json"; exit; fi
echo "$* $MARK" >> "$here/started"
while [ ! -e "$here/go" ]; do sleep 0.02; done
if [ -e "$here/fail" ]; then echo first >&2; cat "$here/fail" >&2; exit 3; fi
"#;

const STAMP: &str = "2026-12-15 10:26 abc123";

struct World {
    _dir: TempDir,
    dir: PathBuf,
    bin: PathBuf,
    repo: PathBuf,
    env: BTreeMap<String, String>,
    config: AppConfig,
    indexes: CodeIndexes,
}

impl Drop for World {
    fn drop(&mut self) {
        self.indexes.stop_all();
    }
}

fn world() -> World {
    let temp = tempdir().unwrap();
    let dir = dunce::canonicalize(temp.path()).unwrap();
    let (bin, repo) = (dir.join("bin"), dir.join("widget"));
    fs::create_dir_all(repo.join("src")).unwrap();
    let init = Command::new("git")
        .args(["init", "-q"])
        .current_dir(&repo)
        .status();
    assert!(init.unwrap().success());
    support::executable(&bin.join("synapse"), STAND_IN);
    let path = format!("{}:/usr/bin:/bin", bin.display());
    let environment = support::environment(&dir, &[("PATH", &path), ("MARK", "marked")]);
    let world = World {
        config: load_config(&dir.join("config.json"), &environment).unwrap(),
        env: environment.env,
        indexes: CodeIndexes::new(),
        _dir: temp,
        dir,
        bin,
        repo,
    };
    world.list(json!([]));
    world
}

impl World {
    /// Writes the list. An entry that does not say when it was built, or of which commit, has those
    /// of `STAMP`.
    fn list(&self, mut entries: Value) {
        for entry in entries.as_array_mut().unwrap() {
            let entry = entry.as_object_mut().unwrap();
            for (key, value) in [("built", "2026-12-15 10:26"), ("head", "abc123")] {
                entry.entry(key).or_insert(json!(value));
            }
        }
        fs::write(self.bin.join("list.json"), entries.to_string()).unwrap();
    }

    fn list_one(&self, state: &str) {
        self.list(json!([{ "namespace": "widget@main", "root": self.repo, "state": state }]));
    }

    fn put(&self, name: &str, text: &str) {
        fs::write(self.bin.join(name), text).unwrap();
    }

    fn lines(&self, name: &str) -> Vec<String> {
        fs::read_to_string(self.bin.join(name))
            .unwrap_or_default()
            .lines()
            .map(String::from)
            .collect()
    }

    async fn states(&self, folders: &[&Path]) -> Vec<CodeIndexState> {
        let folders: Vec<String> = folders.iter().map(|f| text(f)).collect();
        let cli = CliRunner::system(self.env.clone());
        self.indexes
            .states(&folders, &cli, self.config.clone())
            .await
            .unwrap()
    }

    async fn state(&self) -> CodeIndexState {
        self.states(&[&self.repo]).await.remove(0)
    }

    async fn refresh(&self, folder: &Path) -> Result<(), ErrorCode> {
        self.indexes
            .refresh(folder, self.env.clone())
            .await
            .map_err(|e| e.code)
    }

    /// The state once no refresh runs any more.
    async fn ended(&self) -> CodeIndexState {
        for _ in 0..200 {
            let state = self.state().await;
            if state.state != CodeIndexStatus::Running {
                return state;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        panic!("the refresh did not end");
    }

    fn expected(
        &self,
        folder: &Path,
        state: CodeIndexStatus,
        namespace: Option<&str>,
        error: Option<&str>,
    ) -> CodeIndexState {
        CodeIndexState {
            folder: text(folder),
            state,
            namespace: namespace.map(String::from),
            stamp: namespace.map(|_| STAMP.to_string()),
            root: (state != CodeIndexStatus::None).then(|| text(&self.repo)),
            error: error.map(String::from),
        }
    }
}

fn text(path: &Path) -> String {
    path.to_string_lossy().to_string()
}

#[tokio::test]
async fn is_none_outside_a_repository_and_for_a_folder_that_is_not_there() {
    let w = world();
    let gone = w.dir.join("gone");
    assert_eq!(
        w.states(&[&w.dir, &gone]).await,
        [
            w.expected(&w.dir, CodeIndexStatus::None, None, None),
            w.expected(&gone, CodeIndexStatus::None, None, None),
        ]
    );
    // The list is not asked for when no folder is in a repository.
    assert!(w.lines("listed").is_empty());
}

#[tokio::test]
async fn is_missing_without_an_index_and_with_one_that_is_gone_or_unknown() {
    let w = world();
    let missing = w.expected(&w.repo, CodeIndexStatus::Missing, None, None);
    assert_eq!(w.state().await, missing);
    w.list(json!([
        { "namespace": "widget@old", "root": w.repo, "state": "gone" },
        { "namespace": "widget@older", "root": "", "state": "unknown" },
    ]));
    assert_eq!(w.state().await, missing);
}

#[tokio::test]
async fn is_current_or_behind_as_the_list_says_for_each_folder_of_the_repository() {
    let w = world();
    let src = w.repo.join("src");
    for (said, state) in [
        ("current", CodeIndexStatus::Current),
        ("behind", CodeIndexStatus::Behind),
    ] {
        w.list(json!([
            { "namespace": "widget@old", "root": w.repo, "state": "gone" },
            { "namespace": "widget@main", "root": src.join(".."), "state": said },
        ]));
        assert_eq!(
            w.states(&[&src, &w.dir, &w.repo]).await,
            [
                w.expected(&src, state, Some("widget@main"), None),
                w.expected(&w.dir, CodeIndexStatus::None, None, None),
                w.expected(&w.repo, state, Some("widget@main"), None),
            ]
        );
    }
    // Once for each request, whatever the number of folders.
    assert_eq!(w.lines("listed").len(), 2);
}

#[tokio::test]
async fn has_another_stamp_once_the_index_is_built_again_or_of_another_commit() {
    let w = world();
    for (built, head) in [
        ("2026-12-15 10:26", "abc"),
        ("2026-12-15 10:27", "abc"),
        ("2026-12-15 10:27", "def"),
    ] {
        w.list(json!([{
            "namespace": "widget@main",
            "root": w.repo,
            "built": built,
            "head": head,
            "state": "current",
        }]));
        let state = w.state().await;
        assert_eq!(state.state, CodeIndexStatus::Current);
        assert_eq!(state.stamp, Some(format!("{built} {head}")));
    }
}

#[tokio::test]
async fn cannot_be_said_when_the_list_cannot_be_read_or_a_folder_is_relative() {
    let w = world();
    w.put("list.json", "not json");
    let cli = CliRunner::system(w.env.clone());
    for (folder, code) in [
        (text(&w.repo), ErrorCode::Unavailable),
        ("widget".to_string(), ErrorCode::BadRequest),
    ] {
        let error = w
            .indexes
            .states(&[folder], &cli, w.config.clone())
            .await
            .unwrap_err();
        assert_eq!(error.code, code);
    }
}

#[tokio::test]
async fn a_refresh_answers_at_once_runs_for_the_top_folder_and_is_followed() {
    let w = world();
    w.refresh(&w.repo.join("src")).await.unwrap();
    assert_eq!(
        w.state().await,
        w.expected(&w.repo, CodeIndexStatus::Running, None, None)
    );
    w.list_one("behind");
    assert_eq!(
        w.state().await,
        w.expected(&w.repo, CodeIndexStatus::Running, Some("widget@main"), None)
    );
    w.list_one("current");
    w.put("go", "");
    assert_eq!(
        w.ended().await,
        w.expected(&w.repo, CodeIndexStatus::Current, Some("widget@main"), None)
    );
    assert_eq!(
        w.lines("started"),
        [format!("index refresh --repo {} marked", w.repo.display())]
    );
}

#[tokio::test]
async fn one_refresh_runs_at_a_time_for_a_repository() {
    let w = world();
    let src = w.repo.join("src");
    let (first, second) = tokio::join!(w.refresh(&w.repo), w.refresh(&src));
    first.unwrap();
    second.unwrap();
    w.refresh(&w.repo).await.unwrap();
    w.put("go", "");
    w.ended().await;
    assert_eq!(w.lines("started").len(), 1);
    w.refresh(&w.repo).await.unwrap();
    w.ended().await;
    assert_eq!(w.lines("started").len(), 2);
}

#[tokio::test]
async fn a_refresh_that_fails_says_why_until_the_index_is_there_or_another_one_starts() {
    let w = world();
    let why = Some("no files to index");
    w.put("go", "");
    w.put("fail", "no files to index\n");
    w.refresh(&w.repo).await.unwrap();
    assert_eq!(
        w.ended().await,
        w.expected(&w.repo, CodeIndexStatus::Failed, None, why)
    );
    // With an index that can be read, the failure is beside its state.
    w.list_one("behind");
    assert_eq!(
        w.state().await,
        w.expected(&w.repo, CodeIndexStatus::Behind, Some("widget@main"), why)
    );
    w.list_one("current");
    assert_eq!(w.state().await.error, None);

    w.list(json!([]));
    w.refresh(&w.repo).await.unwrap();
    assert_eq!(w.ended().await.state, CodeIndexStatus::Failed);
    fs::remove_file(w.bin.join("fail")).unwrap();
    w.refresh(&w.repo).await.unwrap();
    assert_eq!(
        w.ended().await,
        w.expected(&w.repo, CodeIndexStatus::Missing, None, None)
    );
}

#[tokio::test]
async fn a_refresh_that_cannot_be_started_is_a_failure_too() {
    let w = world();
    let env = BTreeMap::from([("PATH".to_string(), text(&w.dir.join("empty")))]);
    w.indexes.refresh(&w.repo, env).await.unwrap();
    let error = w.ended().await.error.unwrap();
    assert!(error.contains("synapse could not be run"), "{error}");
}

#[tokio::test]
async fn a_refresh_is_refused_outside_a_repository() {
    let w = world();
    for folder in [w.dir.clone(), w.dir.join("gone")] {
        assert_eq!(w.refresh(&folder).await, Err(ErrorCode::BadRequest));
    }
    assert!(w.lines("started").is_empty());
}

#[tokio::test]
async fn a_refresh_ends_with_the_host() {
    let w = world();
    w.refresh(&w.repo).await.unwrap();
    w.indexes.stop_all();
    assert_eq!(
        w.ended().await,
        w.expected(
            &w.repo,
            CodeIndexStatus::Failed,
            None,
            Some("synapse index refresh ended with a signal")
        )
    );
}

#[test]
fn one_to_32_folders_are_asked_for() {
    let check = |count: usize| {
        check_params(
            "code.states",
            &json!({ "folders": vec!["/work/widget"; count] }),
        )
    };
    assert!(check(0).is_err());
    assert!(check(1).is_ok());
    assert!(check(32).is_ok());
    assert!(check(33).is_err());
    assert!(check_params("code.states", &json!({ "folders": [""] })).is_err());
    assert!(check_params("code.refresh", &json!({ "folder": "" })).is_err());
}
