//! What the host's git is not told by the environment the host runs in. The test sets variables of
//! its process, so it has a file, and with that a process, of its own.

use std::fs;
use std::path::Path;
use std::process::Command;
use synapse_desktop_host::changes::{incoming_snapshot, snapshot_tree};
use tempfile::tempdir;

fn git(dir: &Path, args: &[&str]) -> String {
    let out = Command::new("git")
        .args(args)
        .current_dir(dir)
        .env("GIT_AUTHOR_NAME", "A")
        .env("GIT_AUTHOR_EMAIL", "a@example.com")
        .env("GIT_COMMITTER_NAME", "A")
        .env("GIT_COMMITTER_EMAIL", "a@example.com")
        .output()
        .unwrap();
    assert!(
        out.status.success(),
        "git {args:?}: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    String::from_utf8_lossy(&out.stdout).trim().to_string()
}

/// `GIT_CONFIG` is read by `git config` alone, so a merge driver that the merge would run is missed
/// when the variable is passed on.
#[tokio::test]
async fn a_merge_driver_is_looked_for_in_the_configuration_the_merge_reads() {
    let dir = tempdir().unwrap();
    let dir = dir.path();
    git(dir, &["init", "-q"]);
    fs::write(dir.join("a.txt"), "one\n").unwrap();
    git(dir, &["add", "-A"]);
    git(dir, &["commit", "-q", "-m", "first"]);
    let base = git(dir, &["rev-parse", "HEAD"]);
    let before = snapshot_tree(dir).await.unwrap().unwrap();
    fs::write(dir.join("in.txt"), "in\n").unwrap();
    git(dir, &["add", "-A"]);
    git(dir, &["commit", "-q", "-m", "incoming"]);
    let tip = git(dir, &["rev-parse", "HEAD"]);
    git(dir, &["update-ref", "refs/remotes/origin/main", &tip]);
    git(
        dir,
        &[
            "symbolic-ref",
            "refs/remotes/origin/HEAD",
            "refs/remotes/origin/main",
        ],
    );
    git(dir, &["config", "merge.probe.driver", "true"]);
    let other = dir.join(".git").join("other");
    fs::write(&other, "").unwrap();
    std::env::set_var("GIT_CONFIG", &other);

    let moved = incoming_snapshot(dir, &before, &base, Some(&tip), None)
        .await
        .unwrap();
    assert_eq!((moved.count, moved.before), (0, before));
}
