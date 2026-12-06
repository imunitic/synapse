//! The changes made in a working tree, from git, on repositories made for each test.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use synapse_desktop_host::changes::{
    changed_file, changes_since, commit_changes, commit_log, head_position, head_tree,
    snapshot_tree, GIT_BASE_ARGS, MAX_FILE_BYTES,
};
use synapse_desktop_host::messages::AddedFile;
use synapse_desktop_host::open_file::{
    open_changed_file, open_command, run_opener, OpenCommand, Opener,
};
use synapse_desktop_host::protocol::ErrorCode;
use synapse_desktop_host::vault::base64;
use tempfile::{tempdir, TempDir};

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

/// Commits the files it is given with the message it is given, and says the commit's hash.
fn commit_of(dir: &Path, message: &str, files: &[(&str, &str)]) -> String {
    for (name, text) in files {
        put(dir, name, text);
    }
    git(dir, &["add", "-A"]);
    git(dir, &["commit", "-q", "-m", message]);
    git(dir, &["rev-parse", "HEAD"]).trim().to_string()
}

fn subjects(log: &synapse_desktop_host::messages::CommitLog) -> Vec<&str> {
    log.commits.iter().map(|c| c.subject.as_str()).collect()
}

#[tokio::test]
async fn the_log_is_the_commits_of_head_newest_first_with_who_made_them_and_when() {
    let dir = repository();
    commit_of(dir.path(), "second", &[("b.txt", "b\n")]);
    commit_of(dir.path(), "third", &[("c.txt", "c\n")]);
    let log = commit_log(dir.path(), 10, None).await.unwrap();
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
    let log = commit_log(dir.path(), 10, None).await.unwrap();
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
    let first = commit_log(dir.path(), 2, None).await.unwrap();
    assert_eq!(subjects(&first), vec!["third", "second"]);
    assert!(first.more);
    let next = commit_log(dir.path(), 2, Some(&first.commits[1].hash))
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
    let log = commit_log(dir.path(), 10, None).await.unwrap();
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
    let log = commit_log(dir.path(), 10, None).await.unwrap();
    assert_eq!(subjects(&log), vec!["line one line two", "a\tb", "first"]);
}

#[tokio::test]
async fn there_are_no_commits_before_the_first_and_no_repository_outside_one() {
    let fresh = tempdir().unwrap();
    git(fresh.path(), &["init", "-q"]);
    let log = commit_log(fresh.path(), 10, None).await.unwrap();
    assert!(log.repository && log.commits.is_empty() && !log.more);
    let plain = tempdir().unwrap();
    let outside = commit_log(plain.path(), 10, None).await.unwrap();
    assert!(!outside.repository && outside.commits.is_empty());
}

#[tokio::test]
async fn a_cursor_or_commit_that_is_not_a_hash_or_not_there_is_refused() {
    let dir = repository();
    for bad in ["--all", "HEAD"] {
        let refused = commit_log(dir.path(), 10, Some(bad)).await.unwrap_err();
        assert_eq!(refused.code, ErrorCode::BadRequest);
        let refused = commit_changes(dir.path(), bad, None).await.unwrap_err();
        assert_eq!(refused.code, ErrorCode::BadRequest);
    }
    let missing = commit_log(dir.path(), 10, Some("abcdef0"))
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
        ("a.txt", None, false),
        ("a.bmp", None, false),
        ("png", None, false),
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
async fn a_symbolic_link_on_disk_and_a_folder_that_leads_out_of_the_repository_are_refused() {
    use std::os::unix::fs::symlink;
    let dir = repository();
    let outside = tempdir().unwrap();
    put_bytes(outside.path(), "secret.png", &bytes(0));
    put_bytes(dir.path(), "real.png", &bytes(0));
    symlink(dir.path().join("real.png"), dir.path().join("link.png")).unwrap();
    symlink(outside.path(), dir.path().join("out")).unwrap();
    for path in ["link.png", "out/secret.png"] {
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
