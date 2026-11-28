//! The changes made in a working tree, from git, on repositories made for each test.

use std::fs;
use std::io::Write;
use std::path::Path;
use std::process::{Command, Stdio};
use synapse_desktop_host::changes::{
    changes_between, changes_since, commit_changes, commit_log, head_position, head_tree,
    incoming_snapshot, merge_base, pin_snapshot, snapshot_tree, unpin_snapshot, GIT_BASE_ARGS,
};
use synapse_desktop_host::messages::{AddedFile, Incoming};
use synapse_desktop_host::protocol::ErrorCode;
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

/// Names `commit` as what the default branch of the remote `origin` holds, with no remote to fetch
/// from.
fn set_origin_head(dir: &Path, commit: &str) {
    git(dir, &["update-ref", "refs/remotes/origin/main", commit]);
    git(
        dir,
        &[
            "symbolic-ref",
            "refs/remotes/origin/HEAD",
            "refs/remotes/origin/main",
        ],
    );
}

#[tokio::test]
async fn the_merge_base_is_the_commit_where_head_meets_the_default_branch_of_origin() {
    let dir = repository();
    let shared = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    git(dir.path(), &["checkout", "-q", "-b", "other"]);
    let incoming = commit_of(dir.path(), "incoming", &[("in.txt", "in\n")]);
    set_origin_head(dir.path(), &incoming);
    git(dir.path(), &["checkout", "-q", "-"]);
    commit_of(dir.path(), "own", &[("own.txt", "own\n")]);
    assert_eq!(merge_base(dir.path()).await.unwrap(), Some(shared));
    git(dir.path(), &["merge", "-q", "--no-edit", "other"]);
    assert_eq!(merge_base(dir.path()).await.unwrap(), Some(incoming));
}

#[tokio::test]
async fn there_is_no_merge_base_without_origin_head_also_with_a_branch_of_origin() {
    let dir = repository();
    assert_eq!(merge_base(dir.path()).await.unwrap(), None);
    git(
        dir.path(),
        &["update-ref", "refs/remotes/origin/main", "HEAD"],
    );
    assert_eq!(merge_base(dir.path()).await.unwrap(), None);
}

#[tokio::test]
async fn there_is_no_merge_base_when_the_two_histories_share_no_commit() {
    let dir = repository();
    let apart = git(dir.path(), &["commit-tree", "-m", "apart", "HEAD^{tree}"])
        .trim()
        .to_string();
    set_origin_head(dir.path(), &apart);
    assert_eq!(merge_base(dir.path()).await.unwrap(), None);
}

#[tokio::test]
async fn there_is_no_merge_base_before_the_first_commit_or_outside_a_repository() {
    let fresh = tempdir().unwrap();
    git(fresh.path(), &["init", "-q"]);
    git(
        fresh.path(),
        &[
            "symbolic-ref",
            "refs/remotes/origin/HEAD",
            "refs/remotes/origin/main",
        ],
    );
    assert_eq!(merge_base(fresh.path()).await.unwrap(), None);
    let plain = tempdir().unwrap();
    assert_eq!(merge_base(plain.path()).await.unwrap(), None);
}

/// More new files than the names of their objects fit in the output the host reads from git.
const MANY_FILES: usize = 110_000;
/// More files in conflict than a merge names in that output, where each name is `LONG_NAME` long: a
/// merge writes an object for each file in conflict, so long names keep their number and the time
/// the merge takes down.
const MANY_CONFLICTS: usize = 6_000;
const LONG_NAME: usize = 150;

/// Commits on top of `onto`, as the branch `name`, `count` files in `folder` that each hold `text`
/// and their number, without putting them in the working tree.
fn bulk_commit(
    dir: &Path,
    name: &str,
    onto: &str,
    folder: &str,
    count: usize,
    text: &str,
) -> String {
    let onto = git(dir, &["rev-parse", onto]);
    let mut stream = format!(
        "commit refs/heads/{name}\ncommitter A <a@example.com> 0 +0000\ndata 4\nbulk\nfrom {}\n",
        onto.trim()
    );
    for n in 0..count {
        let contents = format!("{text} {n}\n");
        stream.push_str(&format!(
            "M 100644 inline {folder}/{n}.txt\ndata {}\n{contents}\n",
            contents.len()
        ));
    }
    let mut import = Command::new("git")
        .args(["fast-import", "--quiet", "--force"])
        .current_dir(dir)
        .stdin(Stdio::piped())
        .spawn()
        .unwrap();
    import
        .stdin
        .take()
        .unwrap()
        .write_all(stream.as_bytes())
        .unwrap();
    assert!(import.wait().unwrap().success());
    git(dir, &["rev-parse", &format!("refs/heads/{name}")])
        .trim()
        .to_string()
}

/// A file with room for two edits far enough apart that git merges them.
fn long_file(first: &str, last: &str) -> String {
    format!("{first}\n1\n2\n3\n4\n5\n6\n7\n8\n{last}\n")
}

/// Makes a commit on HEAD, which is the default branch of origin, and two commits after it that HEAD
/// does not have: the first id is where HEAD stays, the last where origin gets to.
fn with_incoming(dir: &Path) -> (String, String, String) {
    let base = commit_of(dir, "base", &[("shared.txt", &long_file("top", "bottom"))]);
    set_origin_head(dir, &base);
    let own = branch(dir);
    git(dir, &["checkout", "-q", "-b", "upstream"]);
    let first = commit_of(dir, "incoming one", &[("in.txt", "in\n")]);
    let tip = commit_of(
        dir,
        "incoming two",
        &[("shared.txt", &long_file("TOP", "bottom"))],
    );
    git(dir, &["checkout", "-q", &own]);
    (base, first, tip)
}

/// A starting snapshot with a file that is not committed yet, and where HEAD then met the default
/// branch.
async fn starting_point(dir: &Path) -> (String, String) {
    put(dir, "draft.txt", "not committed at the start\n");
    (
        snapshot_tree(dir).await.unwrap().unwrap(),
        merge_base(dir).await.unwrap().unwrap(),
    )
}

fn unmoved(before: &str) -> Incoming {
    Incoming {
        before: before.to_string(),
        from: None,
        count: 0,
        commits: vec![],
    }
}

fn incoming_subjects(moved: &Incoming) -> Vec<&str> {
    moved.commits.iter().map(|c| c.subject.as_str()).collect()
}

async fn incoming(dir: &Path, before: &str, since: &str, until: Option<&str>) -> Incoming {
    incoming_snapshot(dir, before, since, until, None)
        .await
        .unwrap()
}

/// The same for a comparison with the tree `after` instead of the working tree.
async fn incoming_for(dir: &Path, before: &str, since: &str, until: &str, after: &str) -> Incoming {
    incoming_snapshot(dir, before, since, Some(until), Some(after))
        .await
        .unwrap()
}

/// What is left after HEAD took the incoming commits with the git command `take`, after a commit of
/// its own when `commits` says so.
async fn own_changes_after(take: &[&str], commits: bool) {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    let (before, since) = starting_point(dir.path()).await;
    assert_eq!(since, base);
    if commits {
        put(dir.path(), "committed.txt", "committed\n");
        git(dir.path(), &["add", "--", "committed.txt"]);
        git(dir.path(), &["commit", "-q", "-m", "own commit"]);
    }
    set_origin_head(dir.path(), &tip);
    let mut args = take.to_vec();
    args.push(&tip);
    git(dir.path(), &args);
    put(dir.path(), "shared.txt", &long_file("TOP", "BOTTOM"));
    put(dir.path(), "own.txt", "own\n");

    let moved = incoming(dir.path(), &before, &since, None).await;
    assert_eq!(moved.from.as_deref(), Some("origin/main"));
    assert_eq!(moved.count, 2);
    assert_eq!(incoming_subjects(&moved), ["incoming two", "incoming one"]);
    let changes = changes_since(dir.path(), &moved.before, None)
        .await
        .unwrap();
    assert!(changes.patch.contains("-bottom\n+BOTTOM"));
    assert!(!changes.patch.contains("-top"));
    let mut added: Vec<&str> = changes.added.iter().map(|f| f.path.as_str()).collect();
    added.sort_unstable();
    let expected: &[&str] = if commits {
        &["committed.txt", "own.txt"]
    } else {
        &["own.txt"]
    };
    assert_eq!(added, expected);
}

#[tokio::test]
async fn only_own_edits_are_left_after_a_fast_forward() {
    own_changes_after(&["merge", "-q", "--ff-only"], false).await;
}

#[tokio::test]
async fn only_own_commits_and_edits_are_left_after_a_merge() {
    own_changes_after(&["merge", "-q", "--no-edit"], true).await;
}

#[tokio::test]
async fn only_own_commits_and_edits_are_left_after_a_rebase() {
    own_changes_after(&["rebase", "-q"], true).await;
}

#[tokio::test]
async fn only_own_edits_are_left_after_a_reset_to_an_earlier_commit_of_the_default_branch() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    git(dir.path(), &["merge", "-q", "--ff-only", &tip]);
    set_origin_head(dir.path(), &tip);
    let (before, since) = starting_point(dir.path()).await;
    assert_eq!(since, tip);
    git(dir.path(), &["reset", "-q", "--hard", &base]);
    put(dir.path(), "own.txt", "own\n");

    let moved = incoming(dir.path(), &before, &since, None).await;
    assert_eq!(moved.from.as_deref(), Some("origin/main"));
    assert_eq!(moved.count, 2);
    assert_eq!(incoming_subjects(&moved), ["incoming two", "incoming one"]);
    let changes = changes_since(dir.path(), &moved.before, None)
        .await
        .unwrap();
    assert_eq!(changes.patch, "");
    assert_eq!(
        changes.added,
        vec![AddedFile {
            path: "own.txt".into(),
            lines: Some(1)
        }]
    );
}

/// A file that no incoming commit has.
const OTHER_FILE: &[(&str, &str)] = &[("other.txt", "other\n")];

/// Force-pushes the default branch of origin: its last commit is replaced by one that has the files
/// `files` as given and otherwise what the commit `onto` holds. Nothing but the refs changes.
fn rewrite_origin_head(dir: &Path, onto: &str, files: &[(&str, &str)]) -> String {
    let branch = branch(dir);
    git(dir, &["checkout", "-q", "-b", "rewrite", onto]);
    let tip = commit_of(dir, "rewritten", files);
    git(dir, &["checkout", "-q", &branch]);
    set_origin_head(dir, &tip);
    tip
}

/// A repository whose HEAD and default branch of origin are both at the second incoming commit when
/// the starting snapshot is taken: the commits of `with_incoming` and that snapshot.
async fn start_at_tip() -> (TempDir, String, String, String, String) {
    let dir = repository();
    let (base, first, tip) = with_incoming(dir.path());
    git(dir.path(), &["merge", "-q", "--ff-only", &tip]);
    set_origin_head(dir.path(), &tip);
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    (dir, base, first, tip, before)
}

/// The snapshot `moved` has nothing of its own between it and the working tree.
async fn assert_no_changes(dir: &Path, moved: &Incoming) {
    let changes = changes_since(dir, &moved.before, None).await.unwrap();
    assert_eq!(changes.patch, "");
    assert_eq!(changes.added, vec![]);
}

#[tokio::test]
async fn nothing_is_moved_when_the_default_branch_is_rewritten_and_head_stays() {
    let (dir, _, first, tip, before) = start_at_tip().await;
    rewrite_origin_head(dir.path(), &first, OTHER_FILE);
    assert_eq!(merge_base(dir.path()).await.unwrap(), Some(first.clone()));
    assert_eq!(
        incoming(dir.path(), &before, &tip, None).await,
        unmoved(&before)
    );
    // A run that ended: the merge base and the tree taken at its end.
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(
        incoming_for(dir.path(), &before, &tip, &first, &after).await,
        unmoved(&before)
    );
}

#[tokio::test]
async fn nothing_is_moved_when_the_default_branch_goes_back_and_head_stays_with_own_work() {
    let (dir, base, _, tip, before) = start_at_tip().await;
    set_origin_head(dir.path(), &base);
    commit_of(
        dir.path(),
        "own commit",
        &[("committed.txt", "committed\n")],
    );
    put(dir.path(), "shared.txt", &long_file("TOP", "BOTTOM"));
    assert_eq!(
        incoming(dir.path(), &before, &tip, None).await,
        unmoved(&before)
    );
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(
        incoming_for(dir.path(), &before, &tip, &base, &after).await,
        unmoved(&before)
    );
}

#[tokio::test]
async fn a_reset_a_run_ended_with_is_moved_back_over_wherever_head_is_later() {
    let (dir, base, _, tip, before) = start_at_tip().await;
    git(dir.path(), &["reset", "-q", "--hard", &base]);
    put(dir.path(), "own.txt", "own\n");
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    git(dir.path(), &["stash", "-q", "--include-untracked"]);
    git(dir.path(), &["merge", "-q", "--ff-only", &tip]);
    let moved = incoming_for(dir.path(), &before, &tip, &base, &after).await;
    assert_eq!(moved.from.as_deref(), Some("origin/main"));
    assert_eq!(moved.count, 2);
    let changes = changes_between(dir.path(), &moved.before, &after, None)
        .await
        .unwrap();
    assert_eq!(changes.patch, "");
    assert_eq!(
        changes.added,
        vec![AddedFile {
            path: "own.txt".into(),
            lines: Some(1)
        }]
    );
}

/// Whether a run's end held the commits cannot be told when its own edits are on their lines.
#[tokio::test]
async fn nothing_is_moved_when_the_end_of_a_run_changed_the_lines_of_the_commits_gone_back_over() {
    let (dir, base, _, tip, before) = start_at_tip().await;
    set_origin_head(dir.path(), &base);
    put(dir.path(), "shared.txt", &long_file("mine", "bottom"));
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(
        incoming_for(dir.path(), &before, &tip, &base, &after).await,
        unmoved(&before)
    );
}

#[tokio::test]
async fn a_snapshot_is_moved_back_only_over_the_commits_head_let_go_of() {
    let (dir, base, first, tip, before) = start_at_tip().await;
    set_origin_head(dir.path(), &base);
    git(dir.path(), &["reset", "-q", "--hard", &first]);
    let moved = incoming(dir.path(), &before, &tip, None).await;
    assert_eq!(moved.count, 1);
    assert_eq!(incoming_subjects(&moved), ["incoming two"]);
    assert_no_changes(dir.path(), &moved).await;
}

#[tokio::test]
async fn a_rewritten_default_branch_that_head_merged_is_taken_in_and_what_head_held_stays() {
    let (dir, _, first, tip, before) = start_at_tip().await;
    let rewritten = rewrite_origin_head(dir.path(), &first, OTHER_FILE);
    git(dir.path(), &["merge", "-q", "--no-edit", &rewritten]);
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    for moved in [
        incoming(dir.path(), &before, &tip, None).await,
        incoming_for(dir.path(), &before, &tip, &rewritten, &after).await,
    ] {
        assert_eq!(moved.count, 1);
        assert_eq!(incoming_subjects(&moved), ["rewritten"]);
        assert_no_changes(dir.path(), &moved).await;
    }
}

#[tokio::test]
async fn a_snapshot_is_moved_onto_a_rewritten_default_branch_that_head_went_over_to() {
    let (dir, _, first, tip, before) = start_at_tip().await;
    let rewritten = rewrite_origin_head(dir.path(), &first, OTHER_FILE);
    git(dir.path(), &["reset", "-q", "--hard", &rewritten]);
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    for moved in [
        incoming(dir.path(), &before, &tip, None).await,
        incoming_for(dir.path(), &before, &tip, &rewritten, &after).await,
    ] {
        assert_eq!(moved.count, 2);
        assert_no_changes(dir.path(), &moved).await;
    }
}

/// The contents of `shared.txt` with the line that the last incoming commit changed, changed in
/// another way.
fn same_lines() -> String {
    long_file("Top", "bottom")
}

#[tokio::test]
async fn a_snapshot_is_moved_onto_a_rewrite_of_the_same_lines_that_head_went_over_to() {
    let (dir, _, first, tip, before) = start_at_tip().await;
    let rewritten = rewrite_origin_head(dir.path(), &first, &[("shared.txt", &same_lines())]);
    git(dir.path(), &["reset", "-q", "--hard", &rewritten]);
    put(dir.path(), "own.txt", "own\n");
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let own = vec![AddedFile {
        path: "own.txt".into(),
        lines: Some(1),
    }];

    let live = incoming(dir.path(), &before, &tip, None).await;
    assert_eq!(live.from.as_deref(), Some("origin/main"));
    assert_eq!(live.count, 2);
    let changes = changes_since(dir.path(), &live.before, None).await.unwrap();
    assert_eq!((changes.patch.as_str(), &changes.added), ("", &own));

    let ended = incoming_for(dir.path(), &before, &tip, &rewritten, &after).await;
    assert_eq!(ended.from.as_deref(), Some("origin/main"));
    assert_eq!(ended.count, 2);
    let changes = changes_between(dir.path(), &ended.before, &after, None)
        .await
        .unwrap();
    assert_eq!((changes.patch.as_str(), &changes.added), ("", &own));
}

#[tokio::test]
async fn nothing_is_moved_when_the_end_of_a_run_has_the_rewritten_lines_in_a_third_way() {
    let (dir, _, first, tip, before) = start_at_tip().await;
    let rewritten = rewrite_origin_head(dir.path(), &first, &[("shared.txt", &same_lines())]);
    git(dir.path(), &["reset", "-q", "--hard", &rewritten]);
    put(dir.path(), "shared.txt", &long_file("mine", "bottom"));
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(
        incoming_for(dir.path(), &before, &tip, &rewritten, &after).await,
        unmoved(&before)
    );
}

#[tokio::test]
async fn a_snapshot_is_moved_over_more_new_files_than_git_can_name_in_what_the_host_reads() {
    let dir = repository();
    let base = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let tip = bulk_commit(dir.path(), "upstream", &base, "bulk", MANY_FILES, "file");
    set_origin_head(dir.path(), &tip);
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    assert_eq!(moved.from.as_deref(), Some("origin/main"));
    assert_eq!(moved.count, 1);
    let tree = git(dir.path(), &["rev-parse", &format!("{tip}^{{tree}}")]);
    assert_eq!(moved.before, tree.trim());
}

#[tokio::test]
async fn a_snapshot_is_unchanged_when_the_conflicts_are_too_many_to_read() {
    let dir = repository();
    let folder = "c".repeat(LONG_NAME);
    let many = |name: &str, onto: &str, text: &str| {
        bulk_commit(dir.path(), name, onto, &folder, MANY_CONFLICTS, text)
    };
    let base = many("upstream", "HEAD", "file");
    set_origin_head(dir.path(), &base);
    let tip = many("upstream", &base, "theirs");
    let own = many("own", &base, "mine");
    let before = git(dir.path(), &["rev-parse", &format!("{own}^{{tree}}")]);
    let before = before.trim();
    assert_eq!(
        incoming(dir.path(), before, &base, Some(&tip)).await,
        unmoved(before)
    );
}

/// The URL git takes for a repository in a folder of this machine.
fn file_url(path: &Path) -> String {
    let path = path.to_string_lossy().replace('\\', "/");
    format!("file:///{}", path.trim_start_matches('/'))
}

/// A clone without file contents, and the repository it was made from.
struct Partial {
    origin: TempDir,
    clone: TempDir,
    /// The commit of origin that changes `x.txt` and adds a file, after the clone was made.
    incoming: String,
}

impl Partial {
    /// The clone is made when the default branch of origin has `x.txt`; origin then gets a commit
    /// that changes it and adds a file, and a branch `feature` that changes it once more.
    fn new() -> Self {
        let origin = repository();
        let dir = origin.path();
        git(dir, &["config", "uploadpack.allowfilter", "true"]);
        git(dir, &["config", "uploadpack.allowanysha1inwant", "true"]);
        git(dir, &["checkout", "-q", "-B", "main"]);
        commit_of(dir, "base", &[("x.txt", "x one\n")]);
        let clone = tempdir().unwrap();
        git(
            clone.path(),
            &["clone", "-q", "--filter=blob:none", &file_url(dir), "."],
        );
        let incoming = commit_of(
            dir,
            "incoming one",
            &[("x.txt", "x two\n"), ("y.txt", "y\n")],
        );
        git(dir, &["checkout", "-q", "-b", "feature"]);
        commit_of(dir, "on the feature", &[("x.txt", "x three\n")]);
        git(dir, &["checkout", "-q", "main"]);
        Partial {
            origin,
            clone,
            incoming,
        }
    }

    fn path(&self) -> &Path {
        self.clone.path()
    }

    fn git(&self, args: &[&str]) -> String {
        git(self.path(), args)
    }

    /// Whether the clone holds the contents of `x.txt` as the incoming commit left it, which a
    /// checkout of `feature` never needs.
    fn holds_incoming_contents(&self) -> bool {
        let blob = git(
            self.origin.path(),
            &["rev-parse", &format!("{}:x.txt", self.incoming)],
        );
        let listed = self.git(&["rev-list", "--objects", "--missing=print", "--all"]);
        !listed.contains(&format!("?{}", blob.trim()))
    }

    fn cut_off(&self) {
        let nowhere = file_url(&self.path().join("nowhere"));
        self.git(&["remote", "set-url", "origin", &nowhere]);
    }
}

#[tokio::test]
async fn incoming_commits_are_listed_in_a_partial_clone_with_the_remote_out_of_reach() {
    let partial = Partial::new();
    commit_of(
        partial.origin.path(),
        "incoming two",
        &[("x.txt", "x four\n")],
    );
    let before = snapshot_tree(partial.path()).await.unwrap().unwrap();
    let since = merge_base(partial.path()).await.unwrap().unwrap();
    partial.git(&["fetch", "-q"]);
    partial.git(&["merge", "-q", "--ff-only", "origin/main"]);
    partial.cut_off();
    let moved = incoming(partial.path(), &before, &since, None).await;
    assert_eq!(moved.count, 2);
    assert_eq!(incoming_subjects(&moved), ["incoming two", "incoming one"]);
    assert_no_changes(partial.path(), &moved).await;
}

#[tokio::test]
async fn nothing_is_moved_when_the_result_would_need_contents_a_partial_clone_lacks() {
    let partial = Partial::new();
    let before = snapshot_tree(partial.path()).await.unwrap().unwrap();
    let since = merge_base(partial.path()).await.unwrap().unwrap();
    partial.git(&["fetch", "-q"]);
    partial.git(&["merge", "-q", "--ff-only", "origin/feature"]);
    partial.cut_off();
    assert!(!partial.holds_incoming_contents());
    assert_eq!(
        incoming(partial.path(), &before, &since, None).await,
        unmoved(&before)
    );
    let changes = changes_since(partial.path(), &before, None).await.unwrap();
    assert!(changes.patch.contains("+x three"));
}

#[tokio::test]
async fn nothing_is_moved_when_the_contents_a_partial_clone_lacks_are_too_many_to_list() {
    let partial = Partial::new();
    let before = snapshot_tree(partial.path()).await.unwrap().unwrap();
    let since = merge_base(partial.path()).await.unwrap().unwrap();
    let tip = bulk_commit(
        partial.origin.path(),
        "main",
        "main",
        "bulk",
        MANY_FILES,
        "file",
    );
    partial.git(&["fetch", "-q"]);
    partial.cut_off();
    assert_eq!(
        incoming(partial.path(), &before, &since, Some(&tip)).await,
        unmoved(&before)
    );
}

#[tokio::test]
async fn merging_in_a_partial_clone_fetches_nothing_from_the_remote() {
    let partial = Partial::new();
    let since = merge_base(partial.path()).await.unwrap().unwrap();
    // A starting snapshot with its own edit of the file, so that merging it reads the contents.
    put(partial.path(), "x.txt", "x mine\n");
    let before = snapshot_tree(partial.path()).await.unwrap().unwrap();
    partial.git(&["checkout", "-q", "--", "x.txt"]);
    partial.git(&["fetch", "-q"]);
    partial.git(&["merge", "-q", "--ff-only", "origin/feature"]);
    assert_eq!(
        incoming(partial.path(), &before, &since, None).await,
        unmoved(&before)
    );
    assert!(!partial.holds_incoming_contents());
}

/// The packs a repository holds; what is fetched from a remote arrives as one.
fn packs(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(dir.join(".git/objects/pack"))
        .unwrap()
        .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

#[tokio::test]
async fn making_the_commits_of_a_merge_fetches_no_tree_from_the_remote() {
    let origin = repository();
    let dir = origin.path();
    git(dir, &["config", "uploadpack.allowfilter", "true"]);
    git(dir, &["config", "uploadpack.allowanysha1inwant", "true"]);
    git(dir, &["checkout", "-q", "-B", "main"]);
    commit_of(dir, "base", &[("x.txt", "x\n")]);
    git(dir, &["checkout", "-q", "-b", "feature"]);
    commit_of(dir, "on the feature", &[("f.txt", "f\n")]);
    git(dir, &["checkout", "-q", "main"]);
    commit_of(dir, "incoming", &[("y.txt", "y\n")]);
    // A clone without trees holds those of what it has checked out, so not the fork point's.
    let clone = tempdir().unwrap();
    let url = file_url(dir);
    git(
        clone.path(),
        &[
            "clone",
            "-q",
            "--filter=tree:0",
            "--branch",
            "feature",
            &url,
            ".",
        ],
    );
    let before = snapshot_tree(clone.path()).await.unwrap().unwrap();
    let since = merge_base(clone.path()).await.unwrap().unwrap();
    git(clone.path(), &["reset", "-q", "--hard", "origin/main"]);
    let held = packs(clone.path());
    assert_eq!(
        incoming(clone.path(), &before, &since, None).await,
        unmoved(&before)
    );
    assert_eq!(packs(clone.path()), held);
}

#[tokio::test]
async fn an_incoming_commit_says_who_made_it_and_when_and_its_lines_are_not_counted() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    let commit = &moved.commits[0];
    assert_eq!(commit.hash, tip);
    assert_eq!(commit.author, "A");
    assert!(commit.time.contains('T'), "{}", commit.time);
    assert_eq!((commit.added, commit.removed), (0, 0));
}

#[tokio::test]
async fn the_commits_a_merge_brought_into_the_default_branch_are_counted_and_listed() {
    let dir = repository();
    let base = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    set_origin_head(dir.path(), &base);
    let own = branch(dir.path());
    git(dir.path(), &["checkout", "-q", "-b", "feature"]);
    commit_of(dir.path(), "on the feature", &[("f.txt", "f\n")]);
    git(dir.path(), &["checkout", "-q", "-b", "upstream", &base]);
    git(
        dir.path(),
        &[
            "merge",
            "-q",
            "--no-ff",
            "-m",
            "merge the feature",
            "feature",
        ],
    );
    let tip = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    git(dir.path(), &["checkout", "-q", &own]);
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    assert_eq!(moved.count, 2);
    assert_eq!(
        incoming_subjects(&moved),
        ["merge the feature", "on the feature"]
    );
}

#[tokio::test]
async fn at_most_200_incoming_commits_are_listed_and_all_are_counted() {
    let dir = repository();
    let base = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    let mut tip = base.clone();
    for n in 1..=201 {
        let message = format!("incoming {n}");
        tip = git(
            dir.path(),
            &["commit-tree", "-p", &tip, "-m", &message, "HEAD^{tree}"],
        )
        .trim()
        .to_string();
    }
    set_origin_head(dir.path(), &tip);
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    assert_eq!(moved.count, 201);
    assert_eq!(moved.commits.len(), 200);
    assert_eq!(moved.commits[0].subject, "incoming 201");
    assert_eq!(moved.commits[199].subject, "incoming 2");
}

#[tokio::test]
async fn a_snapshot_is_moved_only_up_to_until_when_the_default_branch_has_moved_on() {
    let dir = repository();
    let (base, first, tip) = with_incoming(dir.path());
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    set_origin_head(dir.path(), &tip);
    git(dir.path(), &["merge", "-q", "--ff-only", &tip]);
    let moved = incoming(dir.path(), &before, &base, Some(&first)).await;
    assert_eq!(moved.count, 1);
    assert_eq!(incoming_subjects(&moved), ["incoming one"]);
    let changes = changes_since(dir.path(), &moved.before, None)
        .await
        .unwrap();
    assert!(changes.added.is_empty());
    assert!(changes.patch.contains("-top\n+TOP"));
}

#[tokio::test]
async fn an_own_commit_that_is_not_on_the_default_branch_stays() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    set_origin_head(dir.path(), &tip);
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    commit_of(
        dir.path(),
        "own commit",
        &[("committed.txt", "committed\n")],
    );
    assert_eq!(
        incoming(dir.path(), &before, &base, None).await,
        unmoved(&before)
    );
}

#[tokio::test]
async fn a_snapshot_is_unchanged_when_since_and_until_are_the_same_commit() {
    let dir = repository();
    let (base, _, _) = with_incoming(dir.path());
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    for since in [base.as_str(), &base[..12]] {
        assert_eq!(
            incoming(dir.path(), &before, since, Some(&base)).await,
            unmoved(&before)
        );
    }
}

#[tokio::test]
async fn a_snapshot_is_unchanged_when_the_merge_conflicts_or_fails() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    put(dir.path(), "shared.txt", &long_file("mine", "bottom"));
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(
        incoming(dir.path(), &before, &base, Some(&tip)).await,
        unmoved(&before)
    );
    // A snapshot that is gone.
    let gone = "a".repeat(40);
    assert_eq!(
        incoming(dir.path(), &gone, &base, Some(&tip)).await,
        unmoved(&gone)
    );
}

#[tokio::test]
async fn a_snapshot_is_unchanged_when_a_commit_is_missing() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let gone = "a".repeat(40);
    // The last: a tree is not a commit.
    for (since, until) in [(&gone, &tip), (&base, &gone), (&before, &tip)] {
        assert_eq!(
            incoming(dir.path(), &before, since, Some(until)).await,
            unmoved(&before)
        );
    }
}

#[tokio::test]
async fn a_snapshot_is_unchanged_without_origin_head_also_with_a_branch_of_origin() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    git(
        dir.path(),
        &["update-ref", "refs/remotes/origin/main", &tip],
    );
    git(
        dir.path(),
        &["symbolic-ref", "--delete", "refs/remotes/origin/HEAD"],
    );
    for until in [Some(tip.as_str()), None] {
        assert_eq!(
            incoming(dir.path(), &before, &base, until).await,
            unmoved(&before)
        );
    }
}

#[tokio::test]
async fn a_snapshot_is_unchanged_when_head_and_the_default_branch_share_no_commit() {
    let dir = repository();
    let base = git(dir.path(), &["rev-parse", "HEAD"]).trim().to_string();
    let apart = git(dir.path(), &["commit-tree", "-m", "apart", "HEAD^{tree}"])
        .trim()
        .to_string();
    set_origin_head(dir.path(), &apart);
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(
        incoming(dir.path(), &before, &base, None).await,
        unmoved(&before)
    );
}

/// The index, the refs, where HEAD points and the files that moving a snapshot could touch.
fn repository_state(dir: &Path) -> (Vec<u8>, String, String, String, String) {
    (
        fs::read(dir.join(".git").join("index")).unwrap(),
        git(dir, &["for-each-ref"]),
        git(dir, &["symbolic-ref", "HEAD"]),
        fs::read_to_string(dir.join("shared.txt")).unwrap(),
        fs::read_to_string(dir.join("draft.txt")).unwrap(),
    )
}

#[tokio::test]
async fn moving_a_snapshot_leaves_the_refs_the_index_and_the_working_tree_as_they_were() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    put(dir.path(), "draft.txt", "not committed\n");
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    set_origin_head(dir.path(), &tip);
    let status = git(dir.path(), &["status", "--porcelain=v1"]);
    let was = repository_state(dir.path());
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    assert_ne!(moved.before, before);
    assert_eq!(repository_state(dir.path()), was);

    put(dir.path(), "shared.txt", &long_file("mine", "bottom"));
    let conflicting = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let dirty = repository_state(dir.path());
    let left = incoming(dir.path(), &conflicting, &base, Some(&tip)).await;
    assert_eq!(left.count, 0);
    assert_eq!(repository_state(dir.path()), dirty);
    put(dir.path(), "shared.txt", &was.3);
    assert_eq!(git(dir.path(), &["status", "--porcelain=v1"]), status);
}

/// A merge driver that leaves the file `driver-ran` where git runs it, and settles the file as it
/// was.
const DRIVER: &str = "echo ran >> driver-ran";

/// With the merge driver that `configure` sets up, nothing is run or moved; after the git command
/// `remove` has taken it away, the snapshot moves.
async fn no_merge_driver_is_run(configure: fn(&Path), remove: &[&str]) {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    put(dir.path(), "shared.txt", &long_file("top", "BOTTOM"));
    configure(dir.path());
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    assert_eq!(
        incoming(dir.path(), &before, &base, Some(&tip)).await,
        unmoved(&before)
    );
    assert!(!dir.path().join("driver-ran").exists());
    git(dir.path(), remove);
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    assert_eq!(moved.count, 2);
}

#[tokio::test]
async fn no_merge_driver_of_the_repository_named_by_gitattributes_is_run() {
    no_merge_driver_is_run(
        |dir| {
            put(dir, ".gitattributes", "shared.txt merge=probe\n");
            git(dir, &["config", "merge.probe.driver", DRIVER]);
        },
        &["config", "--unset", "merge.probe.driver"],
    )
    .await;
}

#[tokio::test]
async fn no_default_merge_driver_from_an_included_file_is_run() {
    no_merge_driver_is_run(
        |dir| {
            let text =
                format!("[merge]\n\tdefault = probe\n[merge \"probe\"]\n\tdriver = {DRIVER}\n");
            put(dir, ".git/drivers", &text);
            git(dir, &["config", "include.path", "drivers"]);
        },
        &["config", "--unset", "include.path"],
    )
    .await;
}

/// A content filter that leaves the file `filter-ran` where git runs it, and passes the contents
/// through.
const FILTER: &str = "echo ran >> filter-ran; cat";

#[tokio::test]
async fn no_content_filter_is_run_where_git_is_set_to_renormalize_merges() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    put(dir.path(), "shared.txt", &long_file("top", "BOTTOM"));
    put(dir.path(), ".gitattributes", "shared.txt filter=probe\n");
    git(dir.path(), &["config", "filter.probe.clean", FILTER]);
    git(dir.path(), &["config", "filter.probe.smudge", FILTER]);
    git(dir.path(), &["config", "merge.renormalize", "true"]);
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    // Taking the snapshot runs the clean filter.
    std::fs::remove_file(dir.path().join("filter-ran")).unwrap();
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    assert_eq!(moved.count, 2);
    assert!(!dir.path().join("filter-ran").exists());
}

#[tokio::test]
async fn a_snapshot_is_moved_in_a_repository_that_gives_git_no_identity() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    git(dir.path(), &["config", "user.name", ""]);
    git(dir.path(), &["config", "user.useConfigOnly", "true"]);
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    assert_eq!(moved.count, 2);
}

#[tokio::test]
async fn moving_the_same_snapshot_again_later_writes_no_new_object() {
    let dir = repository();
    let (base, _, tip) = with_incoming(dir.path());
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let moved = incoming(dir.path(), &before, &base, Some(&tip)).await;
    let objects = git(dir.path(), &["count-objects", "-v"]);
    // A commit says its time to the second.
    std::thread::sleep(std::time::Duration::from_millis(1100));
    assert_eq!(
        incoming(dir.path(), &before, &base, Some(&tip)).await,
        moved
    );
    assert_eq!(git(dir.path(), &["count-objects", "-v"]), objects);
}

#[tokio::test]
async fn a_snapshot_is_unchanged_outside_a_repository_and_a_missing_folder_is_refused() {
    let plain = tempdir().unwrap();
    let tree = "a".repeat(40);
    assert_eq!(
        incoming(plain.path(), &tree, "abcdef0", None).await,
        unmoved(&tree)
    );
    let missing = incoming_snapshot(&plain.path().join("nope"), &tree, "abcdef0", None, None)
        .await
        .unwrap_err();
    assert_eq!(missing.code, ErrorCode::NotFound);
}

#[tokio::test]
async fn a_since_or_an_until_that_is_not_a_commit_hash_is_refused() {
    let dir = repository();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    for (since, until) in [("HEAD", None), ("abcdef0", Some("--all"))] {
        let refused = incoming_snapshot(dir.path(), &before, since, until, None)
            .await
            .unwrap_err();
        assert_eq!(refused.code, ErrorCode::BadRequest);
    }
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

#[tokio::test]
async fn a_diff_between_two_snapshots_holds_what_changed_from_one_to_the_other_whatever_the_working_tree_is_now(
) {
    let dir = repository();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    put(dir.path(), "a.txt", "one\nTWO\nthree\n");
    put(dir.path(), "new.txt", "x\ny\n");
    let after = snapshot_tree(dir.path()).await.unwrap().unwrap();
    put(dir.path(), "a.txt", "changed again\n");
    put(dir.path(), "later.txt", "later\n");
    let changes = changes_between(dir.path(), &before, &after, None)
        .await
        .unwrap();
    assert!(changes.repository);
    assert!(changes.patch.contains("+TWO"), "{}", changes.patch);
    assert!(!changes.patch.contains("changed again"));
    assert_eq!(
        changes.added,
        vec![AddedFile {
            path: "new.txt".into(),
            lines: Some(2)
        }]
    );
    let one = changes_between(dir.path(), &before, &after, Some("new.txt"))
        .await
        .unwrap();
    assert!(one.patch.contains("+x"));
    assert_ne!(snapshot_tree(dir.path()).await.unwrap().unwrap(), after);
}

#[tokio::test]
async fn an_after_snapshot_that_is_not_there_is_not_found() {
    let dir = repository();
    let before = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let error = changes_between(dir.path(), &before, &"b".repeat(40), None)
        .await
        .unwrap_err();
    assert_eq!(error.code, ErrorCode::NotFound);
}

const REF: &str = "desktop/exec-1/key-1/start";

#[tokio::test]
async fn a_pinned_snapshot_survives_gc_under_refs_synapse_and_is_not_a_branch_or_a_tag() {
    let dir = repository();
    put(dir.path(), "pinned.txt", "only in the snapshot\n");
    let tree = snapshot_tree(dir.path()).await.unwrap().unwrap();
    fs::remove_file(dir.path().join("pinned.txt")).unwrap();
    pin_snapshot(dir.path(), REF, &tree).await.unwrap();
    assert_eq!(
        git(dir.path(), &["rev-parse", &format!("refs/synapse/{REF}")]).trim(),
        tree
    );
    git(dir.path(), &["gc", "-q", "--prune=now"]);
    git(dir.path(), &["cat-file", "-e", &tree]);
    let branch = git(dir.path(), &["symbolic-ref", "--short", "HEAD"]);
    assert_eq!(
        git(dir.path(), &["branch", "--list"]).trim(),
        format!("* {}", branch.trim())
    );
    assert_eq!(git(dir.path(), &["tag"]).trim(), "");
}

#[tokio::test]
async fn unpinning_removes_the_ref_and_unpinning_twice_is_not_an_error() {
    let dir = repository();
    let tree = snapshot_tree(dir.path()).await.unwrap().unwrap();
    pin_snapshot(dir.path(), REF, &tree).await.unwrap();
    unpin_snapshot(dir.path(), REF).await.unwrap();
    assert_eq!(
        git(dir.path(), &["for-each-ref", "refs/synapse/"]).trim(),
        ""
    );
    unpin_snapshot(dir.path(), REF).await.unwrap();
}

#[tokio::test]
async fn a_ref_that_is_not_one_of_the_apps_and_a_tree_that_is_not_there_are_refused() {
    let dir = repository();
    let tree = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let branch = pin_snapshot(dir.path(), "heads/main", &tree)
        .await
        .unwrap_err();
    assert_eq!(branch.code, ErrorCode::BadRequest);
    let climb = unpin_snapshot(dir.path(), "desktop/exec-1/../start")
        .await
        .unwrap_err();
    assert_eq!(climb.code, ErrorCode::BadRequest);
    let missing = pin_snapshot(dir.path(), REF, &"c".repeat(40))
        .await
        .unwrap_err();
    assert_eq!(missing.code, ErrorCode::NotFound);
}

#[tokio::test]
async fn pinning_from_a_linked_worktree_leaves_the_refs_of_the_run_unchanged_and_refuses_their_names(
) {
    let dir = repository();
    let tree = snapshot_tree(dir.path()).await.unwrap().unwrap();
    for end in ["start", "end"] {
        let name = format!("refs/synapse/runs/exec-1/{end}");
        git(dir.path(), &["update-ref", &name, &tree]);
    }
    let run_refs = || {
        git(
            dir.path(),
            &[
                "for-each-ref",
                "--format=%(refname) %(objectname)",
                "refs/synapse/runs/",
            ],
        )
    };
    let before = run_refs();
    let parent = tempdir().unwrap();
    let linked = parent.path().join("linked");
    git(
        dir.path(),
        &[
            "worktree",
            "add",
            "-q",
            "--detach",
            linked.to_str().unwrap(),
        ],
    );
    put(&linked, "a.txt", "changed in the worktree\n");
    let other = snapshot_tree(&linked).await.unwrap().unwrap();
    assert_ne!(other, tree);
    for end in ["start", "end"] {
        let own = format!("desktop/exec-1/key-1/{end}");
        pin_snapshot(&linked, &own, &other).await.unwrap();
        assert_eq!(
            git(dir.path(), &["rev-parse", &format!("refs/synapse/{own}")]).trim(),
            other
        );
        unpin_snapshot(&linked, &own).await.unwrap();
        let theirs = format!("runs/exec-1/{end}");
        let pinned = pin_snapshot(&linked, &theirs, &other).await.unwrap_err();
        assert_eq!(pinned.code, ErrorCode::BadRequest);
        let unpinned = unpin_snapshot(&linked, &theirs).await.unwrap_err();
        assert_eq!(unpinned.code, ErrorCode::BadRequest);
    }
    assert_eq!(run_refs(), before);
    assert_eq!(
        git(dir.path(), &["for-each-ref", "refs/synapse/desktop/"]).trim(),
        ""
    );
}

#[tokio::test]
async fn a_folder_inside_a_repository_that_is_not_its_root_is_refused_and_nothing_is_pinned() {
    let dir = repository();
    put(dir.path(), "sub/file.txt", "in a folder\n");
    let tree = snapshot_tree(dir.path()).await.unwrap().unwrap();
    let inside = pin_snapshot(&dir.path().join("sub"), REF, &tree)
        .await
        .unwrap_err();
    assert_eq!(inside.code, ErrorCode::BadRequest);
    assert_eq!(
        inside.message,
        "the folder is not the root of a git repository"
    );
    assert_eq!(
        git(dir.path(), &["for-each-ref", "refs/synapse/"]).trim(),
        ""
    );
}
