//! The changes made in a working tree, from git, on repositories made for each test.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use synapse_desktop_host::changes::{
    branch_list, changed_file, changes_since, commit_changes, commit_log, folder_position,
    head_position, head_tree, snapshot_tree, GIT_BASE_ARGS, MAX_FILE_BYTES,
};
use synapse_desktop_host::messages::{AddedFile, CommitLog, FolderPosition};
use synapse_desktop_host::open_file::{
    open_changed_file, open_command, run_opener, OpenCommand, Opener,
};
use synapse_desktop_host::protocol::ErrorCode;
use synapse_desktop_host::vault::base64;
use tempfile::{tempdir, TempDir};

fn git(dir: &Path, args: &[&str]) -> String {
    let out = Command::new("git")
        .args(["-c", "maintenance.auto=false", "-c", "gc.auto=0"])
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
    String::from_utf8_lossy(&out.stdout).to_string()
}

fn put(dir: &Path, name: &str, text: &str) {
    let path = dir.join(name);
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
}

/// A repository with one commit: a file, one to delete and an ignore file.
fn repository() -> TempDir {
    let dir = tempdir().unwrap();
    git(dir.path(), &["init", "-q"]);
    put(dir.path(), "a.txt", "one\ntwo\nthree\n");
    put(dir.path(), "gone.txt", "bye\n");
    put(dir.path(), ".gitignore", "ignored.log\n");
    git(dir.path(), &["add", "-A"]);
    git(dir.path(), &["commit", "-q", "-m", "first"]);
    dir
}

fn is_tree_id(id: &str) -> bool {
    id.len() == 40 && id.bytes().all(|b| b.is_ascii_hexdigit())
}

#[test]
fn git_never_starts_an_fsmonitor_daemon() {
    assert!(
        GIT_BASE_ARGS
            .windows(2)
            .any(|pair| pair == ["-c", "core.fsmonitor=false"]),
        "every git command carries -c core.fsmonitor=false: {GIT_BASE_ARGS:?}"
    );
}

#[tokio::test]
async fn a_snapshot_is_the_id_of_a_tree_and_the_same_while_nothing_changes() {
    let dir = repository();
    let first = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert!(is_tree_id(&first));
    assert_eq!(snapshot_tree(dir.path()).await.unwrap().unwrap(), first);
    put(dir.path(), "a.txt", "changed\n");
    assert_ne!(snapshot_tree(dir.path()).await.unwrap().unwrap(), first);
}

#[tokio::test]
async fn a_file_written_again_with_the_same_size_in_the_second_of_the_last_commit_is_seen() {
    // The file is rewritten at once, in the second the index was written, and the snapshot is taken
    // after that second: the copy of the index must not look newer than the index it is a copy of.
    let dir = repository();
    put(dir.path(), "a.txt", "one\nTWO\nthree\n");
    tokio::time::sleep(std::time::Duration::from_millis(1200)).await;
    let tree = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(
        git(dir.path(), &["show", &format!("{tree}:a.txt")]),
        "one\nTWO\nthree\n"
    );
}

#[tokio::test]
async fn a_snapshot_leaves_the_repository_as_it_was() {
    let dir = repository();
    put(dir.path(), "a.txt", "changed\n");
    put(dir.path(), "new.txt", "new\n");
    let head = git(dir.path(), &["rev-parse", "HEAD"]);
    let status = git(dir.path(), &["status", "--porcelain=v1"]);
    let index = fs::read(dir.path().join(".git").join("index")).unwrap();
    snapshot_tree(dir.path()).await.unwrap();
    assert_eq!(git(dir.path(), &["rev-parse", "HEAD"]), head);
    assert_eq!(git(dir.path(), &["status", "--porcelain=v1"]), status);
    assert_eq!(git(dir.path(), &["stash", "list"]), "");
    assert_eq!(
        fs::read(dir.path().join(".git").join("index")).unwrap(),
        index
    );
}

#[tokio::test]
async fn a_folder_that_is_not_in_a_repository_has_no_snapshot_and_one_that_is_not_there_is_refused()
{
    let plain = tempdir().unwrap();
    assert_eq!(snapshot_tree(plain.path()).await.unwrap(), None);
    let missing = snapshot_tree(&plain.path().join("nope")).await.unwrap_err();
    assert_eq!(missing.code, ErrorCode::NotFound);
}

#[tokio::test]
async fn a_repository_with_no_commit_yet_has_a_snapshot() {
    let fresh = tempdir().unwrap();
    git(fresh.path(), &["init", "-q"]);
    put(fresh.path(), "x.txt", "x\n");
    assert!(is_tree_id(
        &snapshot_tree(fresh.path()).await.unwrap().unwrap()
    ));
}

#[tokio::test]
async fn a_changed_file_is_in_the_patch_and_nothing_changed_is_empty() {
    let dir = repository();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let none = changes_since(dir.path(), &before, None).await.unwrap();
    assert!(none.repository && none.patch.is_empty() && none.added.is_empty());

    put(dir.path(), "a.txt", "one\nTWO\nthree\n");
    let changes = changes_since(dir.path(), &before, None).await.unwrap();
    assert!(changes.patch.contains("diff --git a/a.txt b/a.txt"));
    assert!(changes.patch.contains("-two") && changes.patch.contains("+TWO"));
    assert!(changes.added.is_empty());
}

#[tokio::test]
async fn a_new_file_is_listed_by_path_and_lines_and_has_its_content_only_when_asked_for() {
    let dir = repository();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    put(dir.path(), "src/new.txt", "a\nb\nc\nd\n");
    let changes = changes_since(dir.path(), &before, None).await.unwrap();
    assert_eq!(
        changes.added,
        [AddedFile {
            path: "src/new.txt".into(),
            lines: Some(4)
        }]
    );
    assert!(!changes.patch.contains("new.txt"));

    let one = changes_since(dir.path(), &before, Some("src/new.txt"))
        .await
        .unwrap();
    assert!(one.patch.contains("new file mode") && one.patch.contains("+a"));
    assert!(one.added.is_empty());

    fs::write(dir.path().join("blob.bin"), [0u8, 1, 2, 0, 255, 0]).unwrap();
    let binary = changes_since(dir.path(), &before, None).await.unwrap();
    assert!(binary.added.contains(&AddedFile {
        path: "blob.bin".into(),
        lines: None
    }));
}

#[tokio::test]
async fn a_new_file_has_the_same_patch_from_the_root_and_from_a_folder_below_it() {
    let dir = repository();
    let root = dir.path();
    let below = root.join("src");
    let before = snapshot_tree(root).await.unwrap().unwrap();
    // Windows has no file with a `*` in its name.
    let odd = if cfg!(windows) {
        "src/[x].txt"
    } else {
        "src/[x]*.txt"
    };
    let names = ["new.txt", "src/new.txt", odd, "src/x.txt"];
    for name in names {
        put(root, name, &format!("in {name}\n"));
    }
    for name in names {
        let from_root = changes_since(root, &before, Some(name)).await.unwrap();
        assert!(from_root.patch.contains(&format!("+in {name}")), "{name}");
        assert_eq!(from_root.patch.matches("diff --git").count(), 1, "{name}");
        let from_below = changes_since(&below, &before, Some(name)).await.unwrap();
        assert_eq!(from_below.patch, from_root.patch, "{name}");
    }
    let hash = commit_all(root);
    let from_root = commit_changes(root, &hash, Some(odd)).await.unwrap();
    assert!(from_root.patch.contains(&format!("+in {odd}")));
    let from_below = commit_changes(&below, &hash, Some(odd)).await.unwrap();
    assert_eq!(from_below.patch, from_root.patch);
}

#[tokio::test]
async fn a_deleted_file_is_in_the_patch_and_a_rename_is_one_file() {
    let dir = repository();
    let big: String = (0..30).map(|i| format!("line {i}\n")).collect();
    put(dir.path(), "big.txt", &big);
    git(dir.path(), &["add", "-A"]);
    git(dir.path(), &["commit", "-q", "-m", "second"]);
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    fs::remove_file(dir.path().join("gone.txt")).unwrap();
    fs::remove_file(dir.path().join("big.txt")).unwrap();
    put(dir.path(), "moved.txt", &big);
    let changes = changes_since(dir.path(), &before, None).await.unwrap();
    assert!(changes.patch.contains("deleted file mode"));
    assert!(changes.patch.contains("rename from big.txt"));
    assert!(changes.patch.contains("rename to moved.txt"));
    assert!(changes.added.is_empty());
}

#[tokio::test]
async fn what_was_already_changed_when_the_snapshot_was_taken_is_not_shown() {
    let dir = repository();
    put(dir.path(), "a.txt", "dirty before the agent\n");
    put(dir.path(), "untracked.txt", "was here\n");
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    put(
        dir.path(),
        "a.txt",
        "dirty before the agent\nand then the agent\n",
    );
    let changes = changes_since(dir.path(), &before, None).await.unwrap();
    assert!(changes.patch.contains("+and then the agent"));
    assert!(!changes.patch.contains("-three"));
    assert!(changes.added.is_empty());
}

#[tokio::test]
async fn an_ignored_file_is_never_shown() {
    let dir = repository();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    put(dir.path(), "ignored.log", "noise\n");
    let changes = changes_since(dir.path(), &before, None).await.unwrap();
    assert!(changes.patch.is_empty() && changes.added.is_empty());
}

#[tokio::test]
async fn a_folder_outside_a_repository_has_no_changes_to_show() {
    let dir = repository();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let plain = tempdir().unwrap();
    let changes = changes_since(plain.path(), &before, None).await.unwrap();
    assert!(!changes.repository && changes.patch.is_empty());
}

#[tokio::test]
async fn a_snapshot_that_is_not_there_and_a_path_with_a_nul_are_refused() {
    let dir = repository();
    put(dir.path(), "a.txt", "changed\n");
    let unknown = changes_since(dir.path(), &"a".repeat(40), None)
        .await
        .unwrap_err();
    assert_eq!(unknown.code, ErrorCode::NotFound);
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    put(dir.path(), "a.txt", "changed again\n");
    let nul = changes_since(dir.path(), &before, Some("a\0b"))
        .await
        .unwrap_err();
    assert_eq!(nul.code, ErrorCode::BadRequest);
}

#[tokio::test]
async fn a_path_is_taken_as_a_name_and_not_as_an_option_or_a_pattern() {
    let dir = repository();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    put(dir.path(), "a.txt", "changed\n");
    for odd in ["--stat", "*.txt"] {
        let none = changes_since(dir.path(), &before, Some(odd)).await.unwrap();
        assert!(none.patch.is_empty(), "{odd}");
    }
    let one = changes_since(dir.path(), &before, Some("a.txt"))
        .await
        .unwrap();
    assert!(one.patch.contains("+changed"));
}

#[tokio::test]
async fn the_head_tree_is_the_last_commit_and_changes_against_it_are_everything_not_committed() {
    let dir = repository();
    let head = head_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(head, git(dir.path(), &["rev-parse", "HEAD^{tree}"]).trim());
    put(dir.path(), "a.txt", "one\nTWO\nthree\n");
    put(dir.path(), "src/new.txt", "fresh\n");
    let changes = changes_since(dir.path(), &head, None).await.unwrap();
    assert!(changes.patch.contains("+TWO"));
    assert_eq!(
        changes.added,
        [AddedFile {
            path: "src/new.txt".into(),
            lines: Some(1)
        }]
    );
}

#[tokio::test]
async fn the_head_tree_of_a_repository_with_no_commit_is_the_empty_tree() {
    let fresh = tempdir().unwrap();
    git(fresh.path(), &["init", "-q"]);
    put(fresh.path(), "x.txt", "x\n");
    let empty = head_tree(fresh.path()).await.unwrap().unwrap();
    assert!(is_tree_id(&empty));
    let changes = changes_since(fresh.path(), &empty, None).await.unwrap();
    assert_eq!(
        changes.added,
        [AddedFile {
            path: "x.txt".into(),
            lines: Some(1)
        }]
    );
}

#[tokio::test]
async fn there_is_no_head_tree_outside_a_repository_and_a_missing_folder_is_refused() {
    let plain = tempdir().unwrap();
    assert_eq!(head_tree(plain.path()).await.unwrap(), None);
    let missing = head_tree(&plain.path().join("nope")).await.unwrap_err();
    assert_eq!(missing.code, ErrorCode::NotFound);
}

/// The branch `git init` checked out, which the user's configuration may name.
fn branch(dir: &Path) -> String {
    git(dir, &["symbolic-ref", "--short", "HEAD"])
        .trim()
        .to_string()
}

#[tokio::test]
async fn head_is_the_branch_checked_out_and_follows_a_switch() {
    let dir = repository();
    let first = branch(dir.path());
    assert_eq!(head_position(dir.path()).await.unwrap(), Some(first));
    git(dir.path(), &["checkout", "-q", "-b", "other"]);
    assert_eq!(
        head_position(dir.path()).await.unwrap(),
        Some("other".to_string())
    );
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let changes = changes_since(dir.path(), &before, None).await.unwrap();
    assert_eq!(changes.head, Some("other".to_string()));
}

#[tokio::test]
async fn head_is_the_commit_when_detached() {
    let dir = repository();
    let commit = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    git(dir.path(), &["checkout", "-q", "--detach"]);
    assert_eq!(head_position(dir.path()).await.unwrap(), Some(commit));
}

#[tokio::test]
async fn head_is_the_branch_before_its_first_commit_and_none_outside_a_repository() {
    let fresh = tempdir().unwrap();
    git(fresh.path(), &["init", "-q", "-b", "start"]);
    assert_eq!(
        head_position(fresh.path()).await.unwrap(),
        Some("start".to_string())
    );
    let plain = tempdir().unwrap();
    assert_eq!(head_position(plain.path()).await.unwrap(), None);
    let changes = changes_since(
        plain.path(),
        "4b825dc642cb6eb9a060e54bf8d69288fbee4904",
        None,
    )
    .await
    .unwrap();
    assert_eq!(changes.head, None);
}

/// The name of a folder's last part.
fn name_of(dir: &Path) -> String {
    dir.file_name().unwrap().to_string_lossy().to_string()
}

/// The folder as git names it, with every link resolved.
/// The folder as git names a repository's root: its real path, which on Windows is written with
/// forward slashes and without the `\\?\` prefix that `canonicalize` gives.
fn real(dir: &Path) -> String {
    let path = fs::canonicalize(dir).unwrap().to_string_lossy().to_string();
    if cfg!(windows) {
        path.trim_start_matches(r"\\?\").replace('\\', "/")
    } else {
        path
    }
}

#[tokio::test]
async fn a_position_is_the_root_its_name_the_branch_and_the_lines_changed_against_head() {
    let dir = repository();
    put(dir.path(), "a.txt", "one\nTWO\nthree\nfour\n");
    assert_eq!(
        folder_position(dir.path()).await.unwrap(),
        FolderPosition {
            repository: true,
            name: name_of(dir.path()),
            root: Some(real(dir.path())),
            head: Some(branch(dir.path())),
            added: 2,
            removed: 1,
        }
    );
}

#[tokio::test]
async fn a_folder_inside_a_repository_has_its_root_and_name() {
    let dir = repository();
    put(dir.path(), "src/deep/b.txt", "b\n");
    let position = folder_position(&dir.path().join("src").join("deep"))
        .await
        .unwrap();
    assert_eq!(position.name, name_of(dir.path()));
    assert_eq!(position.root, Some(real(dir.path())));
}

#[tokio::test]
async fn a_staged_change_counts_and_an_untracked_file_does_not() {
    let dir = repository();
    put(dir.path(), "a.txt", "one\ntwo\nthree\nmore\n");
    git(dir.path(), &["add", "a.txt"]);
    put(dir.path(), "loose.txt", "not counted\n");
    let position = folder_position(dir.path()).await.unwrap();
    assert_eq!((position.added, position.removed), (1, 0));
}

#[tokio::test]
async fn a_repository_with_no_commit_counts_its_staged_lines() {
    let fresh = tempdir().unwrap();
    git(fresh.path(), &["init", "-q", "-b", "start"]);
    put(fresh.path(), "x.txt", "x\ny\n");
    git(fresh.path(), &["add", "x.txt"]);
    let position = folder_position(fresh.path()).await.unwrap();
    assert!(position.repository);
    assert_eq!(position.head, Some("start".to_string()));
    assert_eq!((position.added, position.removed), (2, 0));
}

#[tokio::test]
async fn a_folder_outside_a_repository_is_only_its_own_name() {
    let plain = tempdir().unwrap();
    assert_eq!(
        folder_position(plain.path()).await.unwrap(),
        FolderPosition {
            repository: false,
            name: name_of(plain.path()),
            root: None,
            head: None,
            added: 0,
            removed: 0,
        }
    );
}

#[tokio::test]
async fn a_position_leaves_the_repository_as_it_was() {
    let dir = repository();
    put(dir.path(), "a.txt", "one\nTWO\nthree\n");
    let commit = git(dir.path(), &["rev-parse", "HEAD"]);
    let index = fs::read(dir.path().join(".git").join("index")).unwrap();
    let staged = git(dir.path(), &["diff", "--cached", "--name-only"]);
    folder_position(dir.path()).await.unwrap();
    assert_eq!(git(dir.path(), &["rev-parse", "HEAD"]), commit);
    assert_eq!(
        fs::read(dir.path().join(".git").join("index")).unwrap(),
        index
    );
    assert_eq!(
        git(dir.path(), &["diff", "--cached", "--name-only"]),
        staged
    );
}

/// Commits the files it is given with the message it is given, and says the commit's hash.
fn commit_of(dir: &Path, message: &str, files: &[(&str, &str)]) -> String {
    for (name, text) in files {
        put(dir, name, text);
    }
    git(dir, &["add", "-A"]);
    git(dir, &["commit", "-q", "-m", message]);
    git(dir, &["rev-parse", "HEAD"]).trim().to_string()
}

fn subjects(log: &CommitLog) -> Vec<&str> {
    log.commits.iter().map(|c| c.subject.as_str()).collect()
}

#[tokio::test]
async fn the_log_is_the_commits_of_head_newest_first_with_who_made_them_and_when() {
    let dir = repository();
    commit_of(dir.path(), "second", &[("b.txt", "b\n")]);
    commit_of(dir.path(), "third", &[("c.txt", "c\n")]);
    let log = commit_log(dir.path(), 10, None, None).await.unwrap();
    assert!(log.repository);
    assert!(!log.more);
    assert_eq!(subjects(&log), vec!["third", "second", "first"]);
    assert_eq!(
        log.commits[0].hash,
        git(dir.path(), &["rev-parse", "HEAD"]).trim()
    );
    assert_eq!(log.commits[0].author, "A");
    assert!(log.commits[0].time.contains('T'));
}

#[tokio::test]
async fn the_log_counts_the_lines_of_each_commit_a_merge_against_its_first_parent() {
    let dir = repository();
    commit_of(dir.path(), "add a line", &[("b.txt", "b\n")]);
    commit_of(
        dir.path(),
        "change a line",
        &[("a.txt", "one\nTWO\nthree\n")],
    );
    let main = git(dir.path(), &["symbolic-ref", "--short", "HEAD"])
        .trim()
        .to_string();
    git(dir.path(), &["checkout", "-q", "-b", "side"]);
    commit_of(dir.path(), "on side", &[("s.txt", "s1\ns2\n")]);
    git(dir.path(), &["checkout", "-q", &main]);
    git(
        dir.path(),
        &["merge", "-q", "--no-ff", "-m", "merge side", "side"],
    );
    let log = commit_log(dir.path(), 10, None, None).await.unwrap();
    let counts: Vec<(&str, u64, u64)> = log
        .commits
        .iter()
        .map(|c| (c.subject.as_str(), c.added, c.removed))
        .collect();
    assert_eq!(
        counts,
        vec![
            ("merge side", 2, 0),
            ("change a line", 1, 1),
            ("add a line", 1, 0),
            ("first", 5, 0),
        ]
    );
}

#[tokio::test]
async fn the_log_is_given_a_page_at_a_time_from_the_one_after_the_last_listed() {
    let dir = repository();
    commit_of(dir.path(), "second", &[("b.txt", "b\n")]);
    commit_of(dir.path(), "third", &[("c.txt", "c\n")]);
    let first = commit_log(dir.path(), 2, None, None).await.unwrap();
    assert_eq!(subjects(&first), vec!["third", "second"]);
    assert!(first.more);
    let next = commit_log(dir.path(), 2, Some(&first.commits[1].hash), None)
        .await
        .unwrap();
    assert_eq!(subjects(&next), vec!["first"]);
    assert!(!next.more);
}

#[tokio::test]
async fn the_log_follows_the_first_parent_so_a_merge_is_one_commit() {
    let dir = repository();
    let main = git(dir.path(), &["symbolic-ref", "--short", "HEAD"])
        .trim()
        .to_string();
    git(dir.path(), &["checkout", "-q", "-b", "side"]);
    commit_of(dir.path(), "on side", &[("s.txt", "s\n")]);
    git(dir.path(), &["checkout", "-q", &main]);
    git(
        dir.path(),
        &["merge", "-q", "--no-ff", "-m", "merge side", "side"],
    );
    let log = commit_log(dir.path(), 10, None, None).await.unwrap();
    assert_eq!(subjects(&log), vec!["merge side", "first"]);
    // And the merge is shown against the branch it was merged into.
    let merge = commit_changes(dir.path(), &log.commits[0].hash, None)
        .await
        .unwrap();
    assert_eq!(
        merge.added,
        vec![AddedFile {
            path: "s.txt".into(),
            lines: Some(1)
        }]
    );
}

#[tokio::test]
async fn a_subject_with_a_tab_is_kept_and_one_of_two_lines_is_given_as_one() {
    let dir = repository();
    commit_of(dir.path(), "a\tb", &[("b.txt", "b\n")]);
    commit_of(dir.path(), "line one\nline two", &[("c.txt", "c\n")]);
    let log = commit_log(dir.path(), 10, None, None).await.unwrap();
    assert_eq!(subjects(&log), vec!["line one line two", "a\tb", "first"]);
}

#[tokio::test]
async fn there_are_no_commits_before_the_first_and_no_repository_outside_one() {
    let fresh = tempdir().unwrap();
    git(fresh.path(), &["init", "-q"]);
    let log = commit_log(fresh.path(), 10, None, None).await.unwrap();
    assert!(log.repository && log.commits.is_empty() && !log.more);
    let plain = tempdir().unwrap();
    let outside = commit_log(plain.path(), 10, None, None).await.unwrap();
    assert!(!outside.repository && outside.commits.is_empty());
}

#[tokio::test]
async fn a_cursor_or_commit_that_is_not_a_hash_or_not_there_is_refused() {
    let dir = repository();
    for bad in ["--all", "HEAD"] {
        let refused = commit_log(dir.path(), 10, Some(bad), None)
            .await
            .unwrap_err();
        assert_eq!(refused.code, ErrorCode::BadRequest);
        let refused = commit_changes(dir.path(), bad, None).await.unwrap_err();
        assert_eq!(refused.code, ErrorCode::BadRequest);
    }
    let missing = commit_log(dir.path(), 10, Some("abcdef0"), None)
        .await
        .unwrap_err();
    assert_eq!(missing.code, ErrorCode::NotFound);
    let missing = commit_changes(dir.path(), "abcdef0", None)
        .await
        .unwrap_err();
    assert_eq!(missing.code, ErrorCode::NotFound);
    let head = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    let nul = commit_changes(dir.path(), &head, Some("a\0b"))
        .await
        .unwrap_err();
    assert_eq!(nul.code, ErrorCode::BadRequest);
}

async fn search(dir: &Path, query: &str) -> CommitLog {
    commit_log(dir, 10, None, Some(query)).await.unwrap()
}

async fn found(dir: &Path, query: &str) -> Vec<String> {
    let log = search(dir, query).await;
    log.commits.into_iter().map(|c| c.subject).collect()
}

/// Commits nothing under a message, as the author given.
fn commit_as(dir: &Path, author: &str, message: &str) {
    let author = format!("--author={author} <p@example.org>");
    git(
        dir,
        &["commit", "-q", "--allow-empty", &author, "-m", message],
    );
}

fn nothing_found(repository: bool) -> CommitLog {
    CommitLog {
        repository,
        commits: vec![],
        more: false,
        named: None,
    }
}

#[tokio::test]
async fn a_search_finds_a_commit_by_its_message_its_author_or_the_path_of_a_file_it_changed() {
    let dir = repository();
    commit_of(dir.path(), "Mend the socket", &[("b.txt", "b\n")]);
    commit_as(dir.path(), "Wilma Quill", "second");
    let files = [("src/deep/gadget.txt", "x\ny\n"), ("c.txt", "c\n")];
    commit_of(dir.path(), "third", &files);
    assert_eq!(found(dir.path(), "socket").await, ["Mend the socket"]);
    assert_eq!(found(dir.path(), "Quill").await, ["second"]);
    assert_eq!(found(dir.path(), "p@example.org").await, ["second"]);
    assert_eq!(found(dir.path(), "deep/gad").await, ["third"]);
    let log = search(dir.path(), "gadget").await;
    // The lines are those of the whole commit.
    assert_eq!(subjects(&log), ["third"]);
    assert_eq!((log.commits[0].added, log.commits[0].removed), (3, 0));
    assert!(log.repository && !log.more && log.named.is_none());
}

#[tokio::test]
async fn a_search_reads_the_message_below_the_subject_and_a_path_a_commit_renamed() {
    let dir = repository();
    commit_of(
        dir.path(),
        "subject\n\nbody says marmalade",
        &[("b.txt", "b\n")],
    );
    git(dir.path(), &["mv", "gone.txt", "kept.txt"]);
    git(dir.path(), &["commit", "-q", "-m", "rename"]);
    assert_eq!(found(dir.path(), "marmalade").await, ["subject"]);
    assert_eq!(found(dir.path(), "gone.txt").await, ["rename", "first"]);
}

#[tokio::test]
async fn a_commit_that_matches_in_more_than_one_way_is_listed_once_in_the_order_of_the_branch() {
    let dir = repository();
    commit_of(dir.path(), "widget one", &[("widget.txt", "1\n")]);
    commit_as(dir.path(), "Widget Maker", "two");
    // A time before that of its parent does not move it down the list.
    let old = Command::new("git")
        .args(["commit", "-q", "--allow-empty", "-m", "widget three"])
        .current_dir(dir.path())
        .env("GIT_AUTHOR_NAME", "A")
        .env("GIT_AUTHOR_EMAIL", "a@example.com")
        .env("GIT_COMMITTER_NAME", "A")
        .env("GIT_COMMITTER_EMAIL", "a@example.com")
        .env("GIT_COMMITTER_DATE", "2001-01-01T00:00:00Z")
        .status()
        .unwrap();
    assert!(old.success());
    assert_eq!(
        found(dir.path(), "widget").await,
        ["widget three", "two", "widget one"]
    );
}

#[tokio::test]
async fn a_search_ignores_case_outside_ascii_too_in_a_message_and_an_author() {
    let dir = repository();
    commit_as(dir.path(), "Zoë Ünger", "Écrire the Manual");
    commit_of(dir.path(), "other", &[("Docs/ReadMe.md", "r\n")]);
    for query in ["MANUAL", "écrire", "ZOË ünger"] {
        assert_eq!(
            found(dir.path(), query).await,
            ["Écrire the Manual"],
            "{query}"
        );
    }
    assert_eq!(found(dir.path(), "docs/readme").await, ["other"]);
}

#[tokio::test]
async fn pattern_characters_are_taken_literally_in_a_message_an_author_and_a_path() {
    let dir = repository();
    commit_of(dir.path(), "plain", &[("abc.txt", "x\n")]);
    for (i, text) in ["a*c", "a?c", "a[b]c", "a\\c", "a.c"].iter().enumerate() {
        let file = format!("m{i}");
        commit_of(dir.path(), &format!("message {text}"), &[(&file, "x\n")]);
        commit_as(dir.path(), &format!("author {text}"), &format!("by {text}"));
        let mut expected = vec![format!("by {text}"), format!("message {text}")];
        // Windows has no file with `*`, `?` or a backslash in its name.
        if !(cfg!(windows) && text.contains(['*', '?', '\\'])) {
            let path = format!("p/{text}");
            commit_of(dir.path(), &format!("path {i}"), &[(&path, "x\n")]);
            expected.insert(0, format!("path {i}"));
        }
        assert_eq!(found(dir.path(), text).await, expected, "{text}");
    }
}

#[tokio::test]
async fn a_query_that_starts_with_a_dash_and_a_pattern_of_paths_are_text() {
    let dir = repository();
    commit_of(dir.path(), "add --all and -n", &[("b.txt", "b\n")]);
    assert_eq!(found(dir.path(), "--all").await, ["add --all and -n"]);
    assert_eq!(found(dir.path(), "-n").await, ["add --all and -n"]);
    for query in ["--output=made", ":(exclude)b", "nowhere/../b.txt"] {
        assert!(found(dir.path(), query).await.is_empty(), "{query}");
    }
    assert!(!dir.path().join("made").exists());
}

#[tokio::test]
async fn a_search_from_a_folder_inside_the_repository_is_of_the_whole_repository() {
    let dir = repository();
    commit_of(dir.path(), "deep", &[("src/inner.txt", "x\n")]);
    commit_of(dir.path(), "outer", &[("outer.txt", "x\n")]);
    assert_eq!(found(&dir.path().join("src"), "outer.txt").await, ["outer"]);
}

#[tokio::test]
async fn the_commit_a_commit_ish_stands_for_is_named_and_listed_only_there() {
    let dir = repository();
    let second = commit_of(dir.path(), "second", &[("b.txt", "b\n")]);
    git(dir.path(), &["tag", "-a", "-m", "a tag", "v1"]);
    commit_of(dir.path(), "third", &[("c.txt", "c\n")]);
    let main = branch(dir.path());
    git(dir.path(), &["checkout", "-q", "-b", "side", &second]);
    let side = commit_of(dir.path(), "on side", &[("s.txt", "s1\ns2\n")]);
    git(dir.path(), &["checkout", "-q", &main]);
    let parent = format!("{main}^");
    for query in [&second, &second[..7], "v1", "HEAD~1", &parent] {
        let log = search(dir.path(), query).await;
        assert_eq!(log.named.unwrap().hash, second, "{query}");
        assert!(log.commits.is_empty(), "{query}");
    }
    // One off the branch, with its own lines.
    for query in [side.as_str(), &side[..10]] {
        let log = search(dir.path(), query).await;
        let named = log.named.unwrap();
        assert_eq!(
            (&named.hash, named.subject.as_str(), named.added),
            (&side, "on side", 2),
            "{query}"
        );
        assert!(log.commits.is_empty(), "{query}");
    }
}

#[tokio::test]
async fn a_name_of_a_branch_lists_its_commits_in_place_of_those_of_head() {
    let dir = repository();
    let main = branch(dir.path());
    git(dir.path(), &["checkout", "-q", "-b", "release"]);
    commit_of(dir.path(), "one", &[("b.txt", "1\n")]);
    commit_of(dir.path(), "two", &[("b.txt", "2\n")]);
    git(dir.path(), &["checkout", "-q", &main]);
    commit_of(dir.path(), "release notes", &[("c.txt", "c\n")]);
    let first = commit_log(dir.path(), 2, None, Some("release"))
        .await
        .unwrap();
    assert_eq!(subjects(&first), ["two", "one"]);
    assert!(first.more && first.named.is_none());
    let last = &first.commits[1].hash;
    let next = commit_log(dir.path(), 2, Some(last), Some("release"))
        .await
        .unwrap();
    assert_eq!(next.commits.len(), 1);
    assert_eq!(branch(dir.path()), main);
}

#[tokio::test]
async fn the_branches_are_the_local_ones_with_the_one_checked_out_marked() {
    let dir = repository();
    let main = branch(dir.path());
    git(dir.path(), &["branch", "feature/old"]);
    let mut branches: Vec<(String, bool)> = branch_list(dir.path())
        .await
        .unwrap()
        .branches
        .into_iter()
        .map(|b| (b.name, b.current))
        .collect();
    branches.sort();
    let mut expected = vec![("feature/old".to_string(), false), (main, true)];
    expected.sort();
    assert_eq!(branches, expected);
}

#[tokio::test]
async fn a_range_an_excluded_revision_and_a_search_by_pattern_are_no_commit_ish() {
    let dir = repository();
    commit_of(dir.path(), "second", &[("b.txt", "b\n")]);
    for query in [
        "HEAD~1..HEAD",
        "HEAD...HEAD~1",
        "^HEAD",
        "HEAD^!",
        "HEAD^@",
        ":/sec.nd",
        "HEAD^{/sec.nd}",
        "HEAD:b.txt",
    ] {
        assert_eq!(
            search(dir.path(), query).await,
            nothing_found(true),
            "{query}"
        );
    }
}

#[tokio::test]
async fn matches_are_paged_and_the_named_commit_is_on_the_first_page_only_and_in_none() {
    let dir = repository();
    commit_of(dir.path(), "page one", &[("b.txt", "1\n")]);
    let two = commit_of(dir.path(), "page two", &[("b.txt", "2\n")]);
    commit_of(dir.path(), "between", &[("c.txt", "c\n")]);
    commit_of(dir.path(), "page three", &[("b.txt", "3\n")]);
    commit_of(dir.path(), "page four", &[("b.txt", "4\n")]);
    commit_of(dir.path(), "page five", &[("b.txt", "5\n")]);
    git(dir.path(), &["tag", "page", &two]);
    let first = commit_log(dir.path(), 2, None, Some("page")).await.unwrap();
    assert_eq!(subjects(&first), ["page five", "page four"]);
    assert!(first.more);
    assert_eq!(first.named.as_ref().unwrap().hash, two);
    let last = &first.commits[1].hash[..12];
    let next = commit_log(dir.path(), 2, Some(last), Some("page"))
        .await
        .unwrap();
    assert_eq!(subjects(&next), ["page three", "page one"]);
    assert!(!next.more && next.named.is_none());
    let exact = commit_log(dir.path(), 4, None, Some("page")).await.unwrap();
    assert_eq!(exact.commits.len(), 4);
    assert!(!exact.more);
}

#[tokio::test]
async fn a_search_follows_the_first_parent_so_what_a_merge_brought_in_is_found_only_by_name() {
    let dir = repository();
    let main = branch(dir.path());
    git(dir.path(), &["checkout", "-q", "-b", "side"]);
    let side = commit_of(dir.path(), "on side", &[("brought.txt", "s\n")]);
    git(dir.path(), &["checkout", "-q", &main]);
    git(
        dir.path(),
        &["merge", "-q", "--no-ff", "-m", "merge", "side"],
    );
    assert_eq!(found(dir.path(), "brought").await, ["merge"]);
    assert!(found(dir.path(), "on side").await.is_empty());
    let log = search(dir.path(), &side).await;
    assert_eq!(log.named.unwrap().subject, "on side");
}

#[tokio::test]
async fn a_commit_is_named_before_the_first_of_a_branch_and_nothing_outside_a_repository() {
    let dir = repository();
    let first = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    git(dir.path(), &["checkout", "-q", "--orphan", "empty"]);
    let log = search(dir.path(), &first).await;
    assert!(log.repository && log.commits.is_empty() && !log.more);
    assert_eq!(log.named.unwrap().hash, first);
    let plain = tempdir().unwrap();
    assert_eq!(search(plain.path(), "x").await, nothing_found(false));
}

#[tokio::test]
async fn a_query_of_two_lines_or_with_a_nul_and_a_cursor_that_is_not_there_are_refused() {
    let dir = repository();
    for query in ["a\nfirst", "a\rb", "a\0b"] {
        let refused = commit_log(dir.path(), 10, None, Some(query))
            .await
            .unwrap_err();
        assert_eq!(refused.code, ErrorCode::BadRequest, "{query:?}");
        assert_eq!(refused.message, "the query holds a NUL or a line break");
    }
    let missing = commit_log(dir.path(), 10, Some("abcdef0"), Some("x"))
        .await
        .unwrap_err();
    assert_eq!(missing.code, ErrorCode::NotFound);
}

#[tokio::test]
async fn a_search_leaves_the_repository_as_it_was() {
    let dir = repository();
    put(dir.path(), "a.txt", "changed\n");
    let before = git_directory(dir.path());
    search(dir.path(), "first").await;
    search(dir.path(), "HEAD").await;
    assert_eq!(git_directory(dir.path()), before);
    assert_eq!(
        fs::read_to_string(dir.path().join("a.txt")).unwrap(),
        "changed\n"
    );
}

#[tokio::test]
async fn a_commit_is_what_it_changed_against_its_parent() {
    let dir = repository();
    let hash = commit_of(
        dir.path(),
        "change",
        &[("a.txt", "one\nTWO\nthree\n"), ("src/new.txt", "x\ny\n")],
    );
    let changes = commit_changes(dir.path(), &hash, None).await.unwrap();
    assert!(changes.repository);
    assert!(changes.patch.contains("-two") && changes.patch.contains("+TWO"));
    assert!(!changes.patch.contains("src/new.txt"));
    assert_eq!(
        changes.added,
        vec![AddedFile {
            path: "src/new.txt".into(),
            lines: Some(2)
        }]
    );
    let one = commit_changes(dir.path(), &hash, Some("src/new.txt"))
        .await
        .unwrap();
    assert!(one.patch.contains("+y"));
}

#[tokio::test]
async fn the_first_commit_is_compared_with_nothing_and_a_rename_is_one_file() {
    let dir = repository();
    let first = git(dir.path(), &["rev-list", "--max-parents=0", "HEAD"])
        .trim()
        .to_string();
    let changes = commit_changes(dir.path(), &first, None).await.unwrap();
    let mut paths: Vec<&str> = changes.added.iter().map(|f| f.path.as_str()).collect();
    paths.sort();
    assert_eq!(paths, vec![".gitignore", "a.txt", "gone.txt"]);
    git(dir.path(), &["mv", "gone.txt", "kept.txt"]);
    git(dir.path(), &["commit", "-q", "-m", "rename"]);
    let head = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    let renamed = commit_changes(dir.path(), &head, None).await.unwrap();
    assert!(renamed.patch.contains("rename from gone.txt"));
    assert!(renamed.patch.contains("rename to kept.txt"));
}

/// Every byte value, the NUL and what is no UTF-8 among them.
fn bytes(first: u8) -> Vec<u8> {
    (0..512).map(|i| (i as u8).wrapping_add(first)).collect()
}

fn put_bytes(dir: &Path, name: &str, content: &[u8]) {
    let path = dir.join(name);
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, content).unwrap();
}

fn commit_all(dir: &Path) -> String {
    commit_of(dir, "image", &[])
}

/// The bytes of a version that is given whole, as base64.
async fn read(dir: &Path, path: &str, at: Option<&str>, parent: bool) -> String {
    let file = changed_file(dir, path, at, parent).await.unwrap();
    let text = file.base64.expect("the version is given whole");
    let padding = text.bytes().rev().take_while(|b| *b == b'=').count();
    assert_eq!(file.size as usize, text.len() / 4 * 3 - padding);
    text
}

/// Every file of the git directory with its content.
fn git_directory(dir: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
    let mut found = BTreeMap::new();
    let mut folders = vec![dir.join(".git")];
    while let Some(folder) = folders.pop() {
        for entry in fs::read_dir(folder).unwrap() {
            let entry = entry.unwrap();
            if entry.file_type().unwrap().is_dir() {
                folders.push(entry.path());
            } else {
                found.insert(entry.path(), fs::read(entry.path()).unwrap());
            }
        }
    }
    found
}

#[tokio::test]
async fn a_file_is_given_from_the_disk_a_commit_its_tree_and_its_first_parent() {
    let dir = repository();
    let root = dir.path();
    let (old, new, on_disk) = (bytes(0), bytes(7), bytes(99));
    put_bytes(root, "pictures/a.png", &old);
    let first = commit_all(root);
    put_bytes(root, "pictures/a.png", &new);
    let second = commit_all(root);
    put_bytes(root, "pictures/a.png", &on_disk);
    let tree = git(root, &["rev-parse", &format!("{first}^{{tree}}")]);
    let path = "pictures/a.png";
    assert_eq!(read(root, path, None, false).await, base64(&on_disk));
    assert_eq!(read(root, path, Some(&second), false).await, base64(&new));
    assert_eq!(
        read(root, path, Some(&second[..7]), false).await,
        base64(&new)
    );
    assert_eq!(
        read(root, path, Some(tree.trim()), false).await,
        base64(&old)
    );
    assert_eq!(read(root, path, Some(&second), true).await, base64(&old));
}

#[tokio::test]
async fn a_file_is_named_from_the_root_of_the_repository_also_from_a_folder_inside_it() {
    let dir = repository();
    let old = bytes(0);
    put_bytes(dir.path(), "pictures/a.PNG", &old);
    let first = commit_all(dir.path());
    put(dir.path(), "sub/inner.txt", "x\n");
    let inside = dir.path().join("sub");
    for at in [None, Some(first.as_str())] {
        assert_eq!(
            read(&inside, "pictures/a.PNG", at, false).await,
            base64(&old)
        );
    }
}

#[tokio::test]
async fn the_name_of_a_file_to_read_is_a_name_and_not_a_pattern() {
    let dir = repository();
    put_bytes(dir.path(), "a1.png", &bytes(0));
    let first = commit_all(dir.path());
    let pattern = changed_file(dir.path(), "a*.png", Some(&first), false)
        .await
        .unwrap_err();
    assert_eq!(pattern.code, ErrorCode::NotFound);
    let new = bytes(7);
    put_bytes(dir.path(), "[x] é.png", &new);
    let hash = commit_all(dir.path());
    assert_eq!(
        read(dir.path(), "[x] é.png", Some(&hash), false).await,
        base64(&new)
    );
}

#[tokio::test]
async fn a_version_of_exactly_5_mb_is_given_and_of_one_byte_more_only_the_size() {
    let dir = repository();
    put_bytes(dir.path(), "full.png", &vec![1; MAX_FILE_BYTES]);
    put_bytes(dir.path(), "over.png", &vec![2; MAX_FILE_BYTES + 1]);
    let hash = commit_all(dir.path());
    for at in [None, Some(hash.as_str())] {
        let full = changed_file(dir.path(), "full.png", at, false)
            .await
            .unwrap();
        assert_eq!(full.size, 5 * 1024 * 1024);
        assert_eq!(full.base64, Some(base64(&vec![1; MAX_FILE_BYTES])));
        let over = changed_file(dir.path(), "over.png", at, false)
            .await
            .unwrap();
        assert_eq!((over.size, over.base64), (5 * 1024 * 1024 + 1, None));
    }
}

// Windows would write the whole file out.
#[cfg(unix)]
#[tokio::test]
async fn a_file_over_the_limit_is_not_read_into_memory() {
    let dir = repository();
    // A sparse file far larger than what could be read into memory.
    let size = 1u64 << 40;
    fs::File::create(dir.path().join("huge.png"))
        .unwrap()
        .set_len(size)
        .unwrap();
    let huge = changed_file(dir.path(), "huge.png", None, false)
        .await
        .unwrap();
    assert_eq!((huge.size, huge.base64), (size, None));
}

#[tokio::test]
async fn each_image_extension_is_read_in_any_case() {
    let dir = repository();
    for end in ["png", "jpg", "jpeg", "gif", "webp", "svg"] {
        for name in [format!("a.{end}"), format!("b.{}", end.to_uppercase())] {
            put_bytes(dir.path(), &name, &bytes(3));
            assert_eq!(
                read(dir.path(), &name, None, false).await,
                base64(&bytes(3)),
                "{name}"
            );
        }
    }
}

#[tokio::test]
async fn a_file_of_any_kind_is_read_also_with_a_name_that_only_looks_like_gits() {
    let dir = repository();
    let names = ["notes.txt", "a.bmp", "png", ".gitignore", "a.git/config"];
    for name in names {
        put_bytes(dir.path(), name, &bytes(0));
    }
    let hash = commit_all(dir.path());
    for name in names {
        put_bytes(dir.path(), name, &bytes(3));
        assert_eq!(
            read(dir.path(), name, None, false).await,
            base64(&bytes(3)),
            "{name}"
        );
        assert_eq!(
            read(dir.path(), name, Some(&hash), false).await,
            base64(&bytes(0)),
            "{name}"
        );
    }
}

#[tokio::test]
async fn a_version_that_may_not_be_read_is_refused_before_anything_is_read() {
    // The folder is not there, so a refusal that came after looking would be another one.
    let dir = tempdir().unwrap();
    let nowhere = dir.path().join("nope");
    for (path, at, parent) in [
        ("", None, false),
        ("/etc/a.png", None, false),
        ("C:/a.png", None, false),
        ("../a.png", None, false),
        ("pictures/../a.png", None, false),
        ("pictures\\a.png", None, false),
        ("a\0.png", None, false),
        (".git/config", None, false),
        ("sub/.GIT/config", None, false),
        (".git", Some("abcdef0"), false),
        ("a.png", None, true),
        ("a.png", Some("HEAD"), false),
        ("a.png", Some("--all"), false),
    ] {
        let refused = changed_file(&nowhere, path, at, parent).await.unwrap_err();
        assert_eq!(
            refused.code,
            ErrorCode::BadRequest,
            "{path:?} {at:?} {parent}"
        );
    }
}

// Making a symbolic link needs a privilege on Windows.
#[cfg(unix)]
#[tokio::test]
async fn a_symbolic_link_and_a_folder_that_leads_out_of_the_repository_or_into_git_are_refused() {
    use std::os::unix::fs::symlink;
    let dir = repository();
    let outside = tempdir().unwrap();
    put_bytes(outside.path(), "secret.png", &bytes(0));
    put_bytes(dir.path(), "real.png", &bytes(0));
    symlink(dir.path().join("real.png"), dir.path().join("link.png")).unwrap();
    symlink(outside.path(), dir.path().join("out")).unwrap();
    symlink(dir.path().join(".git"), dir.path().join("inner")).unwrap();
    for path in ["link.png", "out/secret.png", "inner/config"] {
        let refused = changed_file(dir.path(), path, None, false)
            .await
            .unwrap_err();
        assert_eq!(refused.code, ErrorCode::Forbidden, "{path}");
    }
}

#[tokio::test]
async fn a_missing_file_object_parent_or_repository_is_not_found() {
    let dir = repository();
    let root = dir.path();
    put_bytes(root, "folder.png/inner.png", &bytes(0));
    let hash = commit_all(root);
    let first = git(root, &["rev-list", "--max-parents=0", "HEAD"]);
    let first = first.trim();
    let plain = tempdir().unwrap();
    put_bytes(plain.path(), "a.png", &bytes(0));
    let nowhere = root.join("nope");
    let inner = "folder.png/inner.png";
    for (folder, path, at, parent) in [
        (root, "nope.png", None, false),
        (root, "a.txt/nope.png", None, false),
        (root, "folder.png", None, false),
        (root, "nope.png", Some(hash.as_str()), false),
        (root, "folder.png", Some(hash.as_str()), false),
        (root, inner, Some("abcdef0"), false),
        (root, inner, Some(hash.as_str()), true),
        (root, inner, Some(first), true),
        (nowhere.as_path(), "a.png", None, false),
        (plain.path(), "a.png", None, false),
    ] {
        let missing = changed_file(folder, path, at, parent).await.unwrap_err();
        assert_eq!(missing.code, ErrorCode::NotFound, "{path} {at:?} {parent}");
    }
}

#[tokio::test]
async fn reading_a_file_leaves_the_index_the_refs_and_the_objects_as_they_were() {
    let dir = repository();
    let root = dir.path();
    put_bytes(root, "a.png", &bytes(0));
    let hash = commit_all(root);
    put_bytes(root, "a.png", &bytes(7));
    put_bytes(root, "new.png", &bytes(7));
    let before = git_directory(root);
    read(root, "a.png", None, false).await;
    read(root, "new.png", None, false).await;
    read(root, "a.png", Some(&hash), false).await;
    changed_file(root, "new.png", Some(&hash), true)
        .await
        .unwrap_err();
    assert_eq!(git_directory(root), before);
}

/// An opener that starts nothing and keeps the paths it was given. With a reason it fails.
fn recording(fails: Option<&'static str>) -> (Opener, Arc<Mutex<Vec<PathBuf>>>) {
    let opened = Arc::new(Mutex::new(Vec::new()));
    let kept = opened.clone();
    let opener = Opener::new(move |path| {
        kept.lock().unwrap().push(path);
        async move { fails.map_or(Ok(()), |why| Err(why.to_string())) }
    });
    (opener, opened)
}

fn taken(opened: &Mutex<Vec<PathBuf>>) -> Vec<PathBuf> {
    std::mem::take(&mut *opened.lock().unwrap())
}

/// Removes the temporary folder of a file that was opened.
fn discard(copy: &Path) {
    fs::remove_dir_all(copy.parent().unwrap()).unwrap();
}

#[tokio::test]
async fn the_file_of_the_working_tree_is_opened_also_from_a_folder_inside_the_repository() {
    let dir = repository();
    put_bytes(dir.path(), "pictures/a.png", &bytes(0));
    put(dir.path(), "sub/inner.txt", "x\n");
    let (opener, opened) = recording(None);
    for folder in [dir.path().to_path_buf(), dir.path().join("sub")] {
        open_changed_file(&opener, &folder, "pictures/a.png", None, false)
            .await
            .unwrap();
    }
    let file = dunce::canonicalize(dir.path())
        .unwrap()
        .join("pictures")
        .join("a.png");
    assert_eq!(taken(&opened), [file.clone(), file]);
}

#[tokio::test]
async fn a_commits_version_and_its_parents_are_opened_from_files_outside_the_repository() {
    let dir = repository();
    let root = dir.path();
    let (old, new) = (bytes(0), bytes(7));
    put_bytes(root, "pictures/a.png", &old);
    commit_all(root);
    put_bytes(root, "pictures/a.png", &new);
    let second = commit_all(root);
    put_bytes(root, "pictures/a.png", &bytes(99));
    let before = git_directory(root);
    let (opener, opened) = recording(None);
    for parent in [false, true] {
        open_changed_file(&opener, root, "pictures/a.png", Some(&second), parent)
            .await
            .unwrap();
    }
    assert_eq!(git_directory(root), before);
    assert_eq!(fs::read(root.join("pictures/a.png")).unwrap(), bytes(99));
    assert_eq!(git(root, &["status", "--porcelain"]), " M pictures/a.png\n");
    let copies = taken(&opened);
    for (copy, content) in copies.iter().zip([new, old]) {
        assert_eq!(copy.file_name().unwrap(), "a.png");
        assert!(!copy.starts_with(root));
        assert!(!copy.starts_with(dunce::canonicalize(root).unwrap()));
        let folder = copy.parent().unwrap();
        assert_eq!(folder.parent().unwrap(), std::env::temp_dir());
        let name = folder.file_name().unwrap().to_string_lossy().to_string();
        assert!(name.starts_with("synapse-open-"), "{name}");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(folder).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o700);
        }
        assert_eq!(fs::read(copy).unwrap(), content);
    }
    assert_ne!(copies[0].parent(), copies[1].parent());
    copies.iter().for_each(|copy| discard(copy));
}

#[tokio::test]
async fn a_version_over_the_limit_is_written_whole_to_be_opened() {
    let dir = repository();
    let big = vec![3; MAX_FILE_BYTES + 1];
    put_bytes(dir.path(), "big.png", &big);
    let hash = commit_all(dir.path());
    let (opener, opened) = recording(None);
    open_changed_file(&opener, dir.path(), "big.png", Some(&hash), false)
        .await
        .unwrap();
    let copies = taken(&opened);
    assert!(fs::read(&copies[0]).unwrap() == big);
    discard(&copies[0]);
}

#[tokio::test]
async fn each_raster_extension_is_opened_in_any_case() {
    let dir = repository();
    let (opener, opened) = recording(None);
    for end in ["png", "jpg", "jpeg", "gif", "webp"] {
        for name in [format!("a.{end}"), format!("b.{}", end.to_uppercase())] {
            put_bytes(dir.path(), &name, &bytes(3));
            open_changed_file(&opener, dir.path(), &name, None, false)
                .await
                .unwrap();
        }
    }
    assert_eq!(taken(&opened).len(), 10);
}

#[tokio::test]
async fn an_svg_another_extension_and_a_path_that_leaves_the_repository_are_not_opened() {
    let dir = repository();
    for name in ["a.svg", "b.SVG", "a.txt", "a.bmp", "a.png", "sub/x"] {
        put_bytes(dir.path(), name, &bytes(0));
    }
    let hash = commit_all(dir.path());
    let (opener, opened) = recording(None);
    for path in ["a.svg", "b.SVG", "a.txt", "a.bmp", "sub/../a.png"] {
        for at in [None, Some(hash.as_str())] {
            let refused = open_changed_file(&opener, dir.path(), path, at, false)
                .await
                .unwrap_err();
            assert_eq!(refused.code, ErrorCode::BadRequest, "{path} {at:?}");
        }
    }
    assert!(taken(&opened).is_empty());
}

// Making a symbolic link needs a privilege on Windows.
#[cfg(unix)]
#[tokio::test]
async fn a_symbolic_link_on_disk_is_not_opened() {
    let dir = repository();
    put_bytes(dir.path(), "real.png", &bytes(0));
    std::os::unix::fs::symlink(dir.path().join("real.png"), dir.path().join("link.png")).unwrap();
    let (opener, opened) = recording(None);
    let refused = open_changed_file(&opener, dir.path(), "link.png", None, false)
        .await
        .unwrap_err();
    assert_eq!(refused.code, ErrorCode::Forbidden);
    assert!(taken(&opened).is_empty());
}

#[tokio::test]
async fn nothing_is_opened_for_a_file_or_a_version_that_is_not_there() {
    let dir = repository();
    put_bytes(dir.path(), "a.png", &bytes(0));
    let hash = git(dir.path(), &["rev-parse", "HEAD"]);
    let (opener, opened) = recording(None);
    for (path, at, parent) in [
        ("nope.png", None, false),
        ("a.png", Some(hash.trim()), false),
        ("a.png", Some(hash.trim()), true),
    ] {
        let missing = open_changed_file(&opener, dir.path(), path, at, parent)
            .await
            .unwrap_err();
        assert_eq!(missing.code, ErrorCode::NotFound, "{path} {at:?} {parent}");
    }
    assert!(taken(&opened).is_empty());
}

#[tokio::test]
async fn an_opener_that_fails_is_unavailable_and_no_temporary_file_is_kept() {
    let dir = repository();
    put_bytes(dir.path(), "a.png", &bytes(0));
    let hash = commit_all(dir.path());
    let (opener, opened) = recording(Some("no opener"));
    for at in [None, Some(hash.as_str())] {
        let failed = open_changed_file(&opener, dir.path(), "a.png", at, false)
            .await
            .unwrap_err();
        assert_eq!(failed.code, ErrorCode::Unavailable);
        assert_eq!(failed.message, "the file could not be opened: no opener");
    }
    let given = taken(&opened);
    assert!(given[0].exists());
    assert!(!given[1].parent().unwrap().exists());
}

#[test]
fn the_systems_opener_is_started_with_the_path_as_one_argument() {
    let none = BTreeMap::new();
    for (os, file) in [("macos", "open"), ("linux", "xdg-open")] {
        let command = open_command(os, Path::new("/t/a b.png"), &none);
        assert_eq!(command.file, file);
        assert_eq!(command.args, ["/t/a b.png"]);
        assert!(!command.verbatim && command.exit_tells);
    }
    let windows =
        |env: &BTreeMap<String, String>| open_command("windows", Path::new("C:\\t\\a,b.png"), env);
    let env = BTreeMap::from([("SYSTEMROOT".to_string(), "D:\\Win".to_string())]);
    assert_eq!(
        windows(&env),
        OpenCommand {
            file: "D:\\Win\\explorer.exe".to_string(),
            args: vec!["\"C:\\t\\a,b.png\"".into()],
            verbatim: true,
            exit_tells: false,
        }
    );
    assert_eq!(windows(&none).file, "C:\\Windows\\explorer.exe");
}

#[tokio::test]
async fn an_opener_that_is_not_there_cannot_be_run() {
    let dir = tempdir().unwrap();
    let absent = OpenCommand {
        file: dir.path().join("no-opener").to_string_lossy().to_string(),
        args: vec![],
        verbatim: false,
        exit_tells: false,
    };
    let why = run_opener(absent, BTreeMap::new(), Duration::from_secs(5))
        .await
        .unwrap_err();
    assert!(why.contains("could not be run"), "{why}");
}

#[cfg(unix)]
#[tokio::test]
async fn an_opener_fails_when_its_exit_says_so_and_not_while_it_keeps_running() {
    let shell = |script: &str, exit_tells| {
        let command = OpenCommand {
            file: "/bin/sh".to_string(),
            args: vec!["-c".into(), script.into()],
            verbatim: false,
            exit_tells,
        };
        run_opener(command, BTreeMap::new(), Duration::from_secs(1))
    };
    assert_eq!(
        shell("exit 3", true).await,
        Err("/bin/sh ended with 3".into())
    );
    assert_eq!(shell("exit 0", true).await, Ok(()));
    assert_eq!(shell("exit 1", false).await, Ok(()));
    assert_eq!(shell("exec sleep 3", true).await, Ok(()));
}
