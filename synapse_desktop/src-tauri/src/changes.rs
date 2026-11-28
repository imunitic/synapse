//! The changes made in a working tree, from git, without touching the repository. A snapshot is the
//! tree object made from a temporary index, so nothing is committed, stashed or staged and the real
//! index is left alone; the changes are the difference between two snapshots.

use crate::dispatch::HostError;
use crate::messages::{
    is_commit_id, is_pin_ref, AddedFile, Commit, CommitLog, FolderChanges, Incoming,
};
use crate::protocol::ErrorCode;
use std::ffi::OsStr;
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::io::AsyncReadExt;
use tokio::process::Command;

/// The most a patch may hold: a change larger than this is refused, not cut.
pub const MAX_PATCH_BYTES: usize = 4 * 1024 * 1024;
const TIMEOUT: Duration = Duration::from_secs(60);

/// The words every git command of the host starts with: no pager, paths as they are, no
/// fsmonitor daemon started on the app's behalf, and no path read as a pattern.
pub const GIT_BASE_ARGS: [&str; 6] = [
    "--no-pager",
    "-c",
    "core.quotepath=off",
    "-c",
    "core.fsmonitor=false",
    "--literal-pathspecs",
];

struct Git {
    ok: bool,
    /// The exit status; None when a signal ended git.
    code: Option<i32>,
    stdout: String,
    stderr: String,
}

/// Runs git in `folder`, with `index` as its index file when one is given.
async fn git(folder: &Path, args: &[&str], index: Option<&Path>) -> Result<Git, HostError> {
    let index = index.map(|index| ("GIT_INDEX_FILE", index.as_os_str()));
    git_with(folder, args, index.as_slice()).await
}

/// Runs git in `folder` with the variables `env` added. A non-zero exit is a result. The variables
/// that point git at another repository, index or configuration file are not passed on, and the
/// user's configuration of external diff programs and text conversions is not used: the diff is
/// git's own.
async fn git_with(folder: &Path, args: &[&str], env: &[(&str, &OsStr)]) -> Result<Git, HostError> {
    let failed = |why: String| HostError::unavailable(format!("git could not be run: {why}"));
    let mut command = Command::new("git");
    command
        .args(GIT_BASE_ARGS)
        .args(args)
        .current_dir(folder)
        .env("GIT_OPTIONAL_LOCKS", "0")
        .env("GIT_TERMINAL_PROMPT", "0")
        .env_remove("GIT_DIR")
        .env_remove("GIT_WORK_TREE")
        .env_remove("GIT_INDEX_FILE")
        .env_remove("GIT_CONFIG")
        .envs(env.iter().copied())
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    let mut child = command.spawn().map_err(|e| failed(e.to_string()))?;
    let mut stdout = child
        .stdout
        .take()
        .ok_or_else(|| failed("no output".into()))?;
    let mut stderr = child
        .stderr
        .take()
        .ok_or_else(|| failed("no error output".into()))?;
    let errors = tokio::spawn(async move {
        let mut text = Vec::new();
        let _ = stderr.read_to_end(&mut text).await;
        text
    });
    let work = async {
        let mut out = Vec::new();
        (&mut stdout)
            .take(MAX_PATCH_BYTES as u64 + 1)
            .read_to_end(&mut out)
            .await
            .map_err(|e| failed(e.to_string()))?;
        if out.len() > MAX_PATCH_BYTES {
            let _ = child.kill().await;
            return Err(HostError::new(
                ErrorCode::TooLarge,
                "the changes are too large to show",
            ));
        }
        let status = child.wait().await.map_err(|e| failed(e.to_string()))?;
        Ok((out, status.code()))
    };
    let (out, code) = tokio::time::timeout(TIMEOUT, work)
        .await
        .map_err(|_| HostError::unavailable("git took too long"))??;
    let err = errors.await.unwrap_or_default();
    Ok(Git {
        ok: code == Some(0),
        code,
        stdout: String::from_utf8_lossy(&out).to_string(),
        stderr: String::from_utf8_lossy(&err).to_string(),
    })
}

/// Copies the real index to `to`, which starts the temporary one, so that only what changed is read
/// again. The copy keeps the real index's time: git trusts an entry that has the size and the time of
/// its file only when the entry is older than the index, and a copy that looked newer would make it
/// trust an entry of a file that was written again, with the same size, in the second the index was.
/// With no index yet the temporary one starts empty.
async fn copy_index(from: &Path, to: &Path) {
    let Ok(modified) = tokio::fs::metadata(from).await.and_then(|m| m.modified()) else {
        return;
    };
    if tokio::fs::copy(from, to).await.is_err() {
        return;
    }
    if let Ok(file) = std::fs::OpenOptions::new().write(true).open(to) {
        let _ = file.set_modified(modified);
    }
}

/// The id of the tree the working tree is now, or None when the folder is not in a git repository.
/// `add -A` brings the temporary index to the working tree: new files in, deleted files out, ignored
/// files left out.
pub async fn snapshot_tree(folder: &Path) -> Result<Option<String>, HostError> {
    if !folder.is_dir() {
        return Err(HostError::not_found("the folder is not there"));
    }
    let inside = git(folder, &["rev-parse", "--is-inside-work-tree"], None).await?;
    if !inside.ok || inside.stdout.trim() != "true" {
        return Ok(None);
    }
    let git_dir = git(folder, &["rev-parse", "--absolute-git-dir"], None).await?;
    if !git_dir.ok {
        return Ok(None);
    }
    let scratch = tempfile::Builder::new()
        .prefix("synapse-changes-")
        .tempdir()
        .map_err(|e| HostError::internal(e.to_string()))?;
    let index = scratch.path().join("index");
    copy_index(&Path::new(git_dir.stdout.trim()).join("index"), &index).await;
    let added = git(folder, &["add", "-A"], Some(&index)).await?;
    if !added.ok {
        return Err(HostError::unavailable(format!(
            "git add failed: {}",
            added.stderr.trim()
        )));
    }
    let tree = git(folder, &["write-tree"], Some(&index)).await?;
    if !tree.ok {
        return Err(HostError::unavailable(format!(
            "git write-tree failed: {}",
            tree.stderr.trim()
        )));
    }
    Ok(Some(tree.stdout.trim().to_string()))
}

/// The tree of the last commit, the empty tree when there is none, or None when the folder is not in
/// a git repository: what everything that is not committed is a change against.
pub async fn head_tree(folder: &Path) -> Result<Option<String>, HostError> {
    if !folder.is_dir() {
        return Err(HostError::not_found("the folder is not there"));
    }
    let inside = git(folder, &["rev-parse", "--is-inside-work-tree"], None).await?;
    if !inside.ok || inside.stdout.trim() != "true" {
        return Ok(None);
    }
    let head = git(
        folder,
        &["rev-parse", "--verify", "--quiet", "HEAD^{tree}"],
        None,
    )
    .await?;
    if head.ok && !head.stdout.trim().is_empty() {
        return Ok(Some(head.stdout.trim().to_string()));
    }
    // No commit yet: git writes the empty tree, whatever hash the repository uses.
    let empty = git(folder, &["mktree"], None).await?;
    Ok(empty.ok.then(|| empty.stdout.trim().to_string()))
}

/// Where HEAD is: the name of the branch checked out, also before its first commit; the id of the
/// commit when HEAD is detached; None when the folder is not in a git repository or HEAD is neither.
pub async fn head_position(folder: &Path) -> Result<Option<String>, HostError> {
    let branch = git(
        folder,
        &["symbolic-ref", "--quiet", "--short", "HEAD"],
        None,
    )
    .await?;
    if branch.ok && !branch.stdout.trim().is_empty() {
        return Ok(Some(branch.stdout.trim().to_string()));
    }
    let commit = git(folder, &["rev-parse", "--verify", "--quiet", "HEAD"], None).await?;
    if commit.ok && !commit.stdout.trim().is_empty() {
        return Ok(Some(commit.stdout.trim().to_string()));
    }
    Ok(None)
}

/// The commit where HEAD meets the default branch of the remote `origin`, which
/// `refs/remotes/origin/HEAD` points at; None when git names none, as outside a repository, without
/// that ref, before the first commit or when the two histories share no commit.
pub async fn merge_base(folder: &Path) -> Result<Option<String>, HostError> {
    let base = git(
        folder,
        &["merge-base", "HEAD", "refs/remotes/origin/HEAD"],
        None,
    )
    .await?;
    Ok((base.ok && !base.stdout.trim().is_empty()).then(|| base.stdout.trim().to_string()))
}

/// The files of `git diff --numstat -z`, each as `added<TAB>removed<TAB>path` ending in a NUL.
fn added_files(numstat: &str) -> Vec<AddedFile> {
    numstat
        .split('\0')
        .filter(|record| !record.is_empty())
        .map(|record| {
            let mut parts = record.splitn(3, '\t');
            let lines = parts.next().unwrap_or("");
            let _removed = parts.next();
            AddedFile {
                path: parts.next().unwrap_or("").to_string(),
                lines: lines.parse().ok(),
            }
        })
        .collect()
}

const DIFF: [&str; 5] = [
    "diff",
    "--no-color",
    "--no-ext-diff",
    "--no-textconv",
    "--find-renames",
];

fn diff_args<'a>(extra: &[&'a str], before: &'a str, after: &'a str) -> Vec<&'a str> {
    let mut args = DIFF.to_vec();
    args.extend_from_slice(extra);
    args.push(before);
    args.push(after);
    args
}

/// What changed in the folder's working tree since the snapshot `before`. Without a path: the patch
/// of the files that already existed, and the new files by path and number of lines. With a path:
/// that file's patch, a new file's whole content included.
pub async fn changes_since(
    folder: &Path,
    before: &str,
    path: Option<&str>,
) -> Result<FolderChanges, HostError> {
    if path.is_some_and(|p| p.contains('\0')) {
        return Err(HostError::bad_request("the path holds a NUL"));
    }
    let Some(after) = snapshot_tree(folder).await? else {
        return Ok(FolderChanges {
            repository: false,
            patch: String::new(),
            added: vec![],
            head: None,
        });
    };
    let head = head_position(folder).await?;
    let nothing = || FolderChanges {
        repository: true,
        patch: String::new(),
        added: vec![],
        head: head.clone(),
    };
    if after == before {
        return Ok(nothing());
    }
    check_snapshot(folder, before).await?;
    let (patch, added) = diff_trees(folder, before, &after, path).await?;
    Ok(FolderChanges {
        repository: true,
        patch,
        added,
        head,
    })
}

/// What changed from the snapshot `before` to the snapshot `after`, without reading the working
/// tree; otherwise as `changes_since`.
pub async fn changes_between(
    folder: &Path,
    before: &str,
    after: &str,
    path: Option<&str>,
) -> Result<FolderChanges, HostError> {
    if path.is_some_and(|p| p.contains('\0')) {
        return Err(HostError::bad_request("the path holds a NUL"));
    }
    if !in_repository(folder).await? {
        return Ok(FolderChanges {
            repository: false,
            patch: String::new(),
            added: vec![],
            head: None,
        });
    }
    check_snapshot(folder, after).await?;
    let head = head_position(folder).await?;
    if after == before {
        return Ok(FolderChanges {
            repository: true,
            patch: String::new(),
            added: vec![],
            head,
        });
    }
    check_snapshot(folder, before).await?;
    let (patch, added) = diff_trees(folder, before, after, path).await?;
    Ok(FolderChanges {
        repository: true,
        patch,
        added,
        head,
    })
}

/// Refused as not found when the tree is not in the folder's repository, as after a `git gc` that
/// removed a snapshot nothing kept.
async fn check_snapshot(folder: &Path, tree: &str) -> Result<(), HostError> {
    let known = git(
        folder,
        &["cat-file", "-e", &format!("{tree}^{{tree}}")],
        None,
    )
    .await?;
    if known.ok {
        Ok(())
    } else {
        Err(HostError::not_found(
            "the snapshot is not in this repository any more",
        ))
    }
}

/// The full name of the ref the app pins a snapshot as, checked again here, so that nothing else is
/// ever written.
fn pinned_ref(reference: &str) -> Result<String, HostError> {
    if is_pin_ref(reference) {
        Ok(format!("refs/synapse/{reference}"))
    } else {
        Err(HostError::bad_request(format!(
            "'{reference}' is not a snapshot ref"
        )))
    }
}

/// Pins the snapshot `tree` as `refs/synapse/<reference>`, which keeps it through `git gc`. A ref
/// outside `refs/heads/` and `refs/tags/` is not a branch or a tag, and a normal push does not send
/// it. The folder must be the root of its repository.
pub async fn pin_snapshot(folder: &Path, reference: &str, tree: &str) -> Result<(), HostError> {
    let name = pinned_ref(reference)?;
    if !in_repository(folder).await? {
        return Err(HostError::bad_request(
            "the folder is not in a git repository",
        ));
    }
    let prefix = git(folder, &["rev-parse", "--show-prefix"], None).await?;
    if !prefix.ok || !prefix.stdout.trim().is_empty() {
        return Err(HostError::bad_request(
            "the folder is not the root of a git repository",
        ));
    }
    check_snapshot(folder, tree).await?;
    let pinned = git(folder, &["update-ref", &name, tree], None).await?;
    if !pinned.ok {
        return Err(HostError::unavailable(format!(
            "git update-ref failed: {}",
            pinned.stderr.trim()
        )));
    }
    Ok(())
}

/// Deletes the ref a snapshot was pinned as; a ref that is not there is not an error.
pub async fn unpin_snapshot(folder: &Path, reference: &str) -> Result<(), HostError> {
    let name = pinned_ref(reference)?;
    if !in_repository(folder).await? {
        return Ok(());
    }
    let there = git(folder, &["rev-parse", "--verify", "--quiet", &name], None).await?;
    if !there.ok {
        return Ok(());
    }
    let unpinned = git(folder, &["update-ref", "-d", &name], None).await?;
    if !unpinned.ok {
        return Err(HostError::unavailable(format!(
            "git update-ref -d failed: {}",
            unpinned.stderr.trim()
        )));
    }
    Ok(())
}

/// What changed from the tree `before` to the tree `after`. Without a path: the patch of the files
/// that already existed, and the new files by path and number of lines. With a path: that file's
/// patch, a new file's whole content included.
async fn diff_trees(
    folder: &Path,
    before: &str,
    after: &str,
    path: Option<&str>,
) -> Result<(String, Vec<AddedFile>), HostError> {
    if let Some(path) = path {
        let mut args = diff_args(&[], before, after);
        args.push("--");
        args.push(path);
        let one = git(folder, &args, None).await?;
        if !one.ok {
            return Err(HostError::unavailable(format!(
                "git diff failed: {}",
                one.stderr.trim()
            )));
        }
        return Ok((one.stdout, vec![]));
    }
    let patch_args = diff_args(&["--diff-filter=a"], before, after);
    let numstat_args = diff_args(&["--numstat", "-z", "--diff-filter=A"], before, after);
    let (patch, numstat) = tokio::join!(
        git(folder, &patch_args, None),
        git(folder, &numstat_args, None)
    );
    let (patch, numstat) = (patch?, numstat?);
    if !patch.ok || !numstat.ok {
        let why = if patch.ok {
            &numstat.stderr
        } else {
            &patch.stderr
        };
        return Err(HostError::unavailable(format!(
            "git diff failed: {}",
            why.trim()
        )));
    }
    Ok((patch.stdout, added_files(&numstat.stdout)))
}

fn check_commit_id(id: &str) -> Result<(), HostError> {
    if is_commit_id(id) {
        Ok(())
    } else {
        Err(HostError::bad_request(format!("'{id}' is not a commit")))
    }
}

/// Whether the folder is in a git repository; refused when the folder is not there.
async fn in_repository(folder: &Path) -> Result<bool, HostError> {
    if !folder.is_dir() {
        return Err(HostError::not_found("the folder is not there"));
    }
    let inside = git(folder, &["rev-parse", "--is-inside-work-tree"], None).await?;
    Ok(inside.ok && inside.stdout.trim() == "true")
}

/// The fields of a commit in `git log`, after a record separator and separated by unit separators,
/// which a one-line subject does not hold; with `--shortstat`, that line follows them.
const LOG_FORMAT: &str = "--format=%x1e%H%x1f%s%x1f%an%x1f%cI";

/// A log whose commits `listed_commits` reads, without their lines: it reads no file's contents.
const LOG: [&str; 3] = ["log", "--no-color", LOG_FORMAT];

/// A log that counts each commit's lines too, a merge's against its first parent.
const COUNTED_LOG: [&str; 5] = [
    "log",
    "--no-color",
    LOG_FORMAT,
    "--diff-merges=first-parent",
    "--shortstat",
];

/// The lines a `--shortstat` line counts: ` 3 files changed, 290 insertions(+), 93 deletions(-)`,
/// either count left out when it is none.
fn shortstat(text: &str) -> (u64, u64) {
    let mut added = 0;
    let mut removed = 0;
    for part in text.trim().split(", ") {
        let number = part
            .split_whitespace()
            .next()
            .and_then(|n| n.parse().ok())
            .unwrap_or(0);
        if part.contains("insertion") {
            added = number;
        } else if part.contains("deletion") {
            removed = number;
        }
    }
    (added, removed)
}

/// The commits a `LOG` or `COUNTED_LOG` command printed.
fn listed_commits(stdout: &str) -> Vec<Commit> {
    stdout
        .split('\u{1e}')
        .filter(|record| !record.trim().is_empty())
        .map(|record| {
            let (fields, stat) = record.split_once('\n').unwrap_or((record, ""));
            let mut fields = fields.split('\u{1f}');
            let mut next = || fields.next().unwrap_or("").to_string();
            let (hash, subject, author, time) = (next(), next(), next(), next());
            let (added, removed) = shortstat(stat);
            Commit {
                hash,
                subject,
                author,
                time,
                added,
                removed,
            }
        })
        .collect()
}

/// The commits of HEAD, newest first along the first parent, at most `limit`; with `before`, those
/// after that one. A merge is one commit of the branch; what it brought in is not listed, and its
/// lines are counted against its first parent.
pub async fn commit_log(
    folder: &Path,
    limit: usize,
    before: Option<&str>,
) -> Result<CommitLog, HostError> {
    if let Some(before) = before {
        check_commit_id(before)?;
    }
    let none = |repository| CommitLog {
        repository,
        commits: vec![],
        more: false,
    };
    if !in_repository(folder).await? {
        return Ok(none(false));
    }
    let head = git(folder, &["rev-parse", "--verify", "--quiet", "HEAD"], None).await?;
    if !head.ok {
        return Ok(none(true));
    }
    // One more than asked for says whether there are more; `before` itself comes first and is dropped.
    let count = (limit + 1 + usize::from(before.is_some())).to_string();
    let from = before.unwrap_or("HEAD");
    let mut args = COUNTED_LOG.to_vec();
    args.extend(["--first-parent", "-n", &count, from, "--"]);
    let log = git(folder, &args, None).await?;
    if !log.ok {
        return Err(HostError::not_found(format!(
            "there is no commit {from} in this repository"
        )));
    }
    let mut commits = listed_commits(&log.stdout);
    if before.is_some() && !commits.is_empty() {
        commits.remove(0);
    }
    let more = commits.len() > limit;
    commits.truncate(limit);
    Ok(CommitLog {
        repository: true,
        commits,
        more,
    })
}

/// What a commit changed against its first parent, or against the empty tree for the first commit of
/// a repository. Without a path: the patch of the files that already existed, and the new files by
/// path and number of lines; with a path, that file's whole patch.
pub async fn commit_changes(
    folder: &Path,
    commit: &str,
    path: Option<&str>,
) -> Result<FolderChanges, HostError> {
    check_commit_id(commit)?;
    if path.is_some_and(|p| p.contains('\0')) {
        return Err(HostError::bad_request("the path holds a NUL"));
    }
    if !in_repository(folder).await? {
        return Ok(FolderChanges {
            repository: false,
            patch: String::new(),
            added: vec![],
            head: None,
        });
    }
    let tree = git(
        folder,
        &[
            "rev-parse",
            "--verify",
            "--quiet",
            &format!("{commit}^{{commit}}^{{tree}}"),
        ],
        None,
    )
    .await?;
    if !tree.ok {
        return Err(HostError::not_found(format!(
            "there is no commit {commit} in this repository"
        )));
    }
    let parent = git(
        folder,
        &[
            "rev-parse",
            "--verify",
            "--quiet",
            &format!("{commit}^1^{{tree}}"),
        ],
        None,
    )
    .await?;
    let mut before = parent.stdout.trim().to_string();
    if !parent.ok || before.is_empty() {
        // The first commit: git writes the empty tree, whatever hash the repository uses.
        let empty = git(folder, &["mktree"], None).await?;
        if !empty.ok {
            return Err(HostError::unavailable("git could not make the empty tree"));
        }
        before = empty.stdout.trim().to_string();
    }
    let (patch, added) = diff_trees(folder, &before, tree.stdout.trim(), path).await?;
    Ok(FolderChanges {
        repository: true,
        patch,
        added,
        head: head_position(folder).await?,
    })
}

/// The most commits a moved snapshot lists; the count is of all of them.
const MAX_INCOMING_COMMITS: usize = 200;

/// Keeps a git command in a partial clone from fetching what the repository lacks: the command fails
/// instead. A git that does not know the variable fetches.
const NO_FETCH: (&str, &str) = ("GIT_NO_LAZY_FETCH", "1");

/// Runs git with `NO_FETCH`.
async fn git_without_fetching(folder: &Path, args: &[&str]) -> Result<Git, HostError> {
    git_with(folder, args, &[(NO_FETCH.0, OsStr::new(NO_FETCH.1))]).await
}

/// The full id of the commit `id` names, or None when the repository holds no such commit.
async fn held_commit(folder: &Path, id: &str) -> Result<Option<String>, HostError> {
    let commit = format!("{id}^{{commit}}");
    let held = git_without_fetching(folder, &["rev-parse", "--verify", "--quiet", &commit]).await?;
    Ok((held.ok && !held.stdout.trim().is_empty()).then(|| held.stdout.trim().to_string()))
}

/// The newest commit both histories hold; None when they share none.
async fn common_commit(folder: &Path, one: &str, other: &str) -> Result<Option<String>, HostError> {
    let base = git(folder, &["merge-base", one, other], None).await?;
    Ok((base.ok && !base.stdout.trim().is_empty()).then(|| base.stdout.trim().to_string()))
}

/// Whether git's configuration, in any of its files, defines a merge driver. A merge would run it in
/// the working tree, with temporary files there. An answer other than "none" counts as one.
async fn may_run_merge_driver(folder: &Path) -> Result<bool, HostError> {
    let drivers = git(
        folder,
        &["config", "--get-regexp", r"^merge\..+\.driver$"],
        None,
    )
    .await?;
    Ok(drivers.code != Some(1))
}

/// What a git command gave, for one whose output outgrows what is read only when the answer is no,
/// as with the conflicts of a merge or the objects a repository lacks: None then.
fn unless_too_large(run: Result<Git, HostError>) -> Result<Option<Git>, HostError> {
    match run {
        Err(error) if error.code == ErrorCode::TooLarge => Ok(None),
        run => run.map(Some),
    }
}

/// The author, committer and time of the commits a merge is made from. They are fixed, so that the
/// same trees give the same objects each time, and no identity of the user is needed.
const MERGE_COMMIT_ENV: [(&str, &str); 6] = [
    ("GIT_AUTHOR_NAME", "Synapse"),
    ("GIT_AUTHOR_EMAIL", "synapse@localhost"),
    ("GIT_AUTHOR_DATE", "@0 +0000"),
    ("GIT_COMMITTER_NAME", "Synapse"),
    ("GIT_COMMITTER_EMAIL", "synapse@localhost"),
    ("GIT_COMMITTER_DATE", "@0 +0000"),
];

/// A commit of `tree` that no ref points at; None when git cannot make it.
async fn loose_commit(
    folder: &Path,
    tree: &str,
    parent: Option<&str>,
) -> Result<Option<String>, HostError> {
    let mut args = vec!["commit-tree", tree];
    if let Some(parent) = parent {
        args.extend(["-p", parent]);
    }
    args.extend(["-m", "merge"]);
    let env: Vec<_> = MERGE_COMMIT_ENV
        .into_iter()
        .chain([NO_FETCH])
        .map(|(name, value)| (name, OsStr::new(value)))
        .collect();
    let made = git_with(folder, &args, &env).await?;
    Ok(made.ok.then(|| made.stdout.trim().to_string()))
}

/// The tree `ours` with what changed from the tree `base` to the tree `theirs` merged into it; None
/// when that conflicts or fails. `git merge-tree` merges commits and finds their common ancestor
/// itself, so each tree gets a commit, those of `ours` and `theirs` as children of that of `base`.
async fn merged_tree(
    folder: &Path,
    base: &str,
    ours: &str,
    theirs: &str,
) -> Result<Option<String>, HostError> {
    let Some(root) = loose_commit(folder, base, None).await? else {
        return Ok(None);
    };
    let (left, right) = tokio::join!(
        loose_commit(folder, ours, Some(&root)),
        loose_commit(folder, theirs, Some(&root))
    );
    let (Some(left), Some(right)) = (left?, right?) else {
        return Ok(None);
    };
    // Renormalizing would run the content filters git is configured with, in the working tree. A
    // merge that conflicts prints a tree too: only the exit status says whether there is one to use.
    let args = [
        "-c",
        "merge.renormalize=false",
        "merge-tree",
        "--write-tree",
        &left,
        &right,
    ];
    let merged = unless_too_large(git_without_fetching(folder, &args).await)?;
    Ok(merged
        .filter(|merged| merged.ok)
        .map(|merged| merged.stdout.trim().to_string()))
}

/// Whether the repository holds the contents of every file that `tree` has and `other` has not, as a
/// partial clone may not: a merge takes a file changed on one side only without reading it. Only
/// what is missing is printed, and listing it fetches nothing.
async fn holds_contents(folder: &Path, tree: &str, other: &str) -> Result<bool, HostError> {
    let without = format!("^{other}");
    let args = [
        "rev-list",
        "--objects",
        "--quiet",
        "--missing=print",
        tree,
        &without,
        "--",
    ];
    let missing = unless_too_large(git(folder, &args, None).await)?;
    Ok(missing.is_some_and(|missing| {
        missing.ok && !missing.stdout.lines().any(|line| line.starts_with('?'))
    }))
}

/// The part of the default branch's history that a starting snapshot is moved over: what changed from
/// the commit `base` to the commit `to`. `range` names the commits that are left out, for git.
struct Span {
    base: String,
    to: String,
    range: String,
}

/// The span from `start`, where the default branch met HEAD at the start, to `end`, where it meets it
/// at the point compared with; None when there is nothing to move over, or no telling.
///
/// Where `end` does not follow `start`, the branch has gone back or been rewritten, and the snapshot
/// is moved back only over commits that what is compared no longer holds: over those it holds, the
/// diff would show them as its own changes. With `tree`, the working tree a run ended with, that tree
/// says what is held; without it HEAD does. A tree that has the lines of the commits up to `start`
/// another way lets go of them when it holds what the branch added up to `end`.
async fn incoming_span(
    folder: &Path,
    start: &str,
    end: &str,
    tree: Option<&str>,
) -> Result<Option<Span>, HostError> {
    let moved = |to: &str| {
        Some(Span {
            base: start.to_string(),
            to: to.to_string(),
            range: format!("{start}...{to}"),
        })
    };
    let common = common_commit(folder, start, end).await?;
    if common.as_deref() == Some(start) {
        return Ok(moved(end));
    }
    let mut to = end.to_string();
    match tree {
        None => {
            // The newest commit of the start's history that HEAD holds: nothing before it is gone
            // back over.
            let kept = common_commit(folder, start, "HEAD").await?;
            if let Some(kept) = &kept {
                if common_commit(folder, end, kept).await?.as_deref() == Some(end) {
                    to = kept.clone();
                }
            }
            if kept.as_deref() != Some(start) {
                return Ok(moved(&to));
            }
        }
        Some(tree) => {
            let Some(common) = common else {
                return Ok(moved(end));
            };
            // The tree holds what the commits up to `commit` changed when merging that into it
            // changes nothing.
            let base = format!("{common}^{{tree}}");
            let with_changes_of = |commit: &str| {
                let theirs = format!("{commit}^{{tree}}");
                let base = &base;
                async move { merged_tree(folder, base, tree, &theirs).await }
            };
            let Some(merged) = with_changes_of(start).await? else {
                // With nothing added up to `end` there is no telling.
                let took = common != end && with_changes_of(end).await?.as_deref() == Some(tree);
                return Ok(if took { moved(end) } else { None });
            };
            if merged != tree {
                return Ok(moved(end));
            }
        }
    }
    // What is compared holds the start's commits: only what `to` adds to them is left out.
    let base = common_commit(folder, start, &to).await?;
    Ok(base.filter(|base| *base != to).map(|base| Span {
        base,
        range: format!("{start}..{to}"),
        to,
    }))
}

/// Moves the snapshot `before` past the commits that came in from the default branch of the remote
/// `origin`: what changed from the commit `since` to the commit `until` is merged into it, so that a
/// diff against the result does not hold those changes. Without `until` it is where HEAD meets that
/// branch now. `after` is the tree compared with, when that is not the working tree. The commits are
/// the ones one of the two has and the other has not, so that going back to an earlier commit counts
/// too; where what is compared still holds the commits of `since`, only those added to them are moved
/// over and counted. Nothing is moved without `origin/HEAD`, when there is nothing to move over or no
/// telling, when a commit is missing, when a merge driver is configured, when the merge into `before`
/// conflicts or fails, as with a git older than 2.38, or when the result would need file contents a
/// partial clone has not fetched.
/// Only git objects are written. The commits are listed without their lines, which are 0.
pub async fn incoming_snapshot(
    folder: &Path,
    before: &str,
    since: &str,
    until: Option<&str>,
    after: Option<&str>,
) -> Result<Incoming, HostError> {
    check_commit_id(since)?;
    if let Some(until) = until {
        check_commit_id(until)?;
    }
    let unmoved = || Incoming {
        before: before.to_string(),
        from: None,
        count: 0,
        commits: vec![],
    };
    if !in_repository(folder).await? {
        return Ok(unmoved());
    }
    let branch = git(
        folder,
        &[
            "symbolic-ref",
            "--quiet",
            "--short",
            "refs/remotes/origin/HEAD",
        ],
        None,
    )
    .await?;
    if !branch.ok {
        return Ok(unmoved());
    }
    let to = match until {
        Some(until) => Some(until.to_string()),
        None => merge_base(folder).await?,
    };
    let Some(to) = to else {
        return Ok(unmoved());
    };
    let (start, end) = tokio::join!(held_commit(folder, since), held_commit(folder, &to));
    let (Some(start), Some(end)) = (start?, end?) else {
        return Ok(unmoved());
    };
    if start == end {
        return Ok(unmoved());
    }
    if may_run_merge_driver(folder).await? {
        return Ok(unmoved());
    }
    let Some(span) = incoming_span(folder, &start, &end, after).await? else {
        return Ok(unmoved());
    };
    let trees = (
        format!("{}^{{tree}}", span.base),
        format!("{}^{{tree}}", span.to),
    );
    let Some(moved) = merged_tree(folder, &trees.0, before, &trees.1).await? else {
        return Ok(unmoved());
    };
    if !holds_contents(folder, &moved, before).await? {
        return Ok(unmoved());
    }
    let limit = MAX_INCOMING_COMMITS.to_string();
    let count_args = ["rev-list", "--count", &span.range, "--"];
    let mut log_args = LOG.to_vec();
    log_args.extend(["-n", &limit, &span.range, "--"]);
    let (count, log) = tokio::join!(git(folder, &count_args, None), git(folder, &log_args, None));
    let (count, log) = (count?, log?);
    let failed = |why: &str| HostError::unavailable(format!("git log failed: {}", why.trim()));
    if !count.ok || !log.ok {
        return Err(failed(if count.ok { &log.stderr } else { &count.stderr }));
    }
    Ok(Incoming {
        before: moved,
        from: Some(branch.stdout.trim().to_string()),
        count: count
            .stdout
            .trim()
            .parse()
            .map_err(|_| failed(&count.stdout))?,
        commits: listed_commits(&log.stdout),
    })
}
