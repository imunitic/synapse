//! The changes made in a working tree, from git, without touching the repository. The working tree
//! is made into a tree object from a temporary index, so nothing is committed, stashed or staged and
//! the real index is left alone; the changes are the difference between a commit's tree and that one.

use crate::dispatch::HostError;
use crate::messages::{
    is_commit_id, AddedFile, Branch, BranchList, ChangedFileBytes, Commit, CommitLog,
    FolderChanges, FolderPosition,
};
use crate::protocol::ErrorCode;
use crate::vault::base64;
use std::collections::HashSet;
use std::io;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;
use tokio::io::AsyncReadExt;
use tokio::process::Command;

/// The most a patch may hold: a change larger than this is refused, not cut.
pub const MAX_PATCH_BYTES: usize = 4 * 1024 * 1024;
/// The most bytes of one version of a file that are sent to the page.
pub const MAX_FILE_BYTES: usize = 5 * 1024 * 1024;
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

struct Git<Out = String> {
    ok: bool,
    stdout: Out,
    stderr: String,
}

/// Runs git in `folder` for text, at most a patch's worth of it.
async fn git(folder: &Path, args: &[&str], index: Option<&Path>) -> Result<Git, HostError> {
    Ok(as_text(
        git_bytes(folder, args, index, MAX_PATCH_BYTES).await?,
    ))
}

fn as_text(out: Git<Vec<u8>>) -> Git {
    Git {
        ok: out.ok,
        stdout: String::from_utf8_lossy(&out.stdout).to_string(),
        stderr: out.stderr,
    }
}

/// A git command run in `folder`. The variables that point git at another repository are not passed
/// on.
fn git_command(folder: &Path, args: &[&str]) -> Command {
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
        .stdin(Stdio::null())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    command
}

/// Runs git in `folder`, refusing more than `limit` bytes of output. A non-zero exit is a result.
/// The user's configuration of external diff programs and text conversions is not used: the diff is
/// git's own.
async fn git_bytes(
    folder: &Path,
    args: &[&str],
    index: Option<&Path>,
    limit: usize,
) -> Result<Git<Vec<u8>>, HostError> {
    let mut command = git_command(folder, args);
    if let Some(index) = index {
        command.env("GIT_INDEX_FILE", index);
    }
    run(command, limit).await
}

/// Runs a git command made by `git_command`, as `git_bytes` does.
async fn run(mut command: Command, limit: usize) -> Result<Git<Vec<u8>>, HostError> {
    let failed = |why: String| HostError::unavailable(format!("git could not be run: {why}"));
    command.stdout(Stdio::piped());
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
            .take(limit as u64 + 1)
            .read_to_end(&mut out)
            .await
            .map_err(|e| failed(e.to_string()))?;
        if out.len() > limit {
            let _ = child.kill().await;
            return Err(HostError::new(
                ErrorCode::TooLarge,
                "the changes are too large to show",
            ));
        }
        let status = child.wait().await.map_err(|e| failed(e.to_string()))?;
        Ok((out, status.success()))
    };
    let (out, ok) = tokio::time::timeout(TIMEOUT, work)
        .await
        .map_err(|_| HostError::unavailable("git took too long"))??;
    let err = errors.await.unwrap_or_default();
    Ok(Git {
        ok,
        stdout: out,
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

/// Refused as not found when the tree is not in the folder's repository.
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
        // The list names a file from the root of the repository, which the folder may be below.
        let pathspec = format!(":(top,literal){path}");
        let mut args = vec!["--no-literal-pathspecs"];
        args.extend(diff_args(&[], before, after));
        args.extend(["--", &pathspec]);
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
/// which a one-line subject does not hold; its `--shortstat` line follows them.
const LOG_FORMAT: &str = "--format=%x1e%H%x1f%s%x1f%an%x1f%cI";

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

/// The commits in what `git log` printed with `LOG_FORMAT`.
fn parse_commits(output: &str) -> Vec<Commit> {
    output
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

fn no_commit(name: &str) -> HostError {
    HostError::not_found(format!("there is no commit {name} in this repository"))
}

/// The full id of the commit a name stands for, or None when it stands for none.
async fn resolve_commit(folder: &Path, name: &str) -> Result<Option<String>, HostError> {
    let found = git(
        folder,
        &[
            "rev-parse",
            "--verify",
            "--quiet",
            &format!("{name}^{{commit}}"),
        ],
        None,
    )
    .await?;
    let id = found.stdout.trim();
    let hex = !id.is_empty()
        && id
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b));
    Ok((found.ok && hex).then(|| id.to_string()))
}

/// The commit a query names as a commit-ish. What git would read as an option, an excluded revision
/// or a search of messages by pattern names none.
async fn named_commit(folder: &Path, query: &str) -> Result<Option<String>, HostError> {
    if query.starts_with(['-', '^', ':']) || query.contains("^{/") {
        return Ok(None);
    }
    resolve_commit(folder, query).await
}

/// A search of messages or authors. Git ignores the case of letters outside ASCII in them only in a
/// UTF-8 locale.
async fn search_text(folder: &Path, args: &[&str]) -> Result<Git, HostError> {
    let mut command = git_command(folder, args);
    command.env("LC_ALL", "C.UTF-8");
    Ok(as_text(run(command, MAX_PATCH_BYTES).await?))
}

/// The first parents of `start`, newest first, whose message, whose author, or a path they changed
/// contains the query: at most `count` of each of the three, in no order between them. git matches
/// all of `--grep` and `--author` given together, so each is a search of its own.
async fn matching_commits(
    folder: &Path,
    query: &str,
    start: &str,
    count: usize,
) -> Result<HashSet<String>, HostError> {
    let count = count.to_string();
    let walk = [
        "log",
        "--first-parent",
        "--no-follow",
        "--format=%H",
        "-n",
        &count,
    ];
    let text = [
        "--no-notes",
        "--no-mailmap",
        "--regexp-ignore-case",
        "--fixed-strings",
    ];
    let grep = format!("--grep={query}");
    let author = format!("--author={query}");
    // A path is searched by a pattern, so the query's own pattern characters are escaped. `top`
    // takes it from the root of the repository, and as it is written. Only ASCII letters match
    // in either case.
    let mut pattern = String::from(":(top,icase)*");
    for c in query.chars() {
        if matches!(c, '*' | '?' | '[' | '\\') {
            pattern.push('\\');
        }
        pattern.push(c);
    }
    pattern.push('*');
    let messages = [&walk[..], &text, &[&grep, start, "--"]].concat();
    let authors = [&walk[..], &text, &[&author, start, "--"]].concat();
    let paths = [
        &["--no-literal-pathspecs"][..],
        &walk,
        &[start, "--", &pattern],
    ]
    .concat();
    let (messages, authors, paths) = tokio::join!(
        search_text(folder, &messages),
        search_text(folder, &authors),
        git(folder, &paths, None)
    );
    let mut found = HashSet::new();
    for search in [messages?, authors?, paths?] {
        if !search.ok {
            return Err(HostError::unavailable(format!(
                "git log failed: {}",
                search.stderr.trim()
            )));
        }
        found.extend(search.stdout.lines().map(str::to_string));
    }
    Ok(found)
}

/// The most the list of the first parents of a branch may hold, a hash on each line.
const MAX_CHAIN_BYTES: usize = 128 * 1024 * 1024;

/// The commits of a set of first parents of `start`, newest first: their order along the branch,
/// which their times need not follow.
async fn along_branch(
    folder: &Path,
    start: &str,
    set: &HashSet<String>,
) -> Result<Vec<String>, HostError> {
    if set.is_empty() {
        return Ok(vec![]);
    }
    let args = ["rev-list", "--first-parent", start, "--"];
    let chain = as_text(git_bytes(folder, &args, None, MAX_CHAIN_BYTES).await?);
    if !chain.ok {
        return Err(HostError::unavailable(format!(
            "git rev-list failed: {}",
            chain.stderr.trim()
        )));
    }
    Ok(chain
        .stdout
        .lines()
        .filter(|id| set.contains(*id))
        .map(str::to_string)
        .collect())
}

/// The commits with these ids, in this order, each with the lines of the whole commit.
async fn read_commits(folder: &Path, ids: &[&str]) -> Result<Vec<Commit>, HostError> {
    if ids.is_empty() {
        return Ok(vec![]);
    }
    let options = [
        "log",
        "--no-walk=unsorted",
        "--first-parent",
        "--diff-merges=first-parent",
        "--shortstat",
        "--no-color",
        LOG_FORMAT,
    ];
    let args = [&options[..], ids, &["--"]].concat();
    let log = git(folder, &args, None).await?;
    if !log.ok {
        return Err(HostError::unavailable(format!(
            "git log failed: {}",
            log.stderr.trim()
        )));
    }
    Ok(parse_commits(&log.stdout))
}

/// A page of the commits of HEAD that match a query, as `commit_log` pages them, and on the first
/// page the commit the query names, which is not among the matches on any page.
async fn search_commits(
    folder: &Path,
    query: &str,
    limit: usize,
    before: Option<&str>,
) -> Result<CommitLog, HostError> {
    let named = named_commit(folder, query).await?;
    let start = resolve_commit(folder, before.unwrap_or("HEAD")).await?;
    let matches = match &start {
        Some(start) => {
            // One more than asked for says whether there are more, and two are for those left out.
            let mut found = matching_commits(folder, query, start, limit + 3).await?;
            if before.is_some() {
                found.remove(start);
            }
            if let Some(named) = &named {
                found.remove(named);
            }
            along_branch(folder, start, &found).await?
        }
        None => match before {
            Some(before) => return Err(no_commit(before)),
            None => vec![],
        },
    };
    let first = named.as_deref().filter(|_| before.is_none());
    let ids: Vec<&str> = first
        .into_iter()
        .chain(matches.iter().take(limit).map(String::as_str))
        .collect();
    let mut commits = read_commits(folder, &ids).await?;
    let named = (first.is_some() && !commits.is_empty()).then(|| commits.remove(0));
    Ok(CommitLog {
        repository: true,
        commits,
        more: matches.len() > limit,
        named,
    })
}

/// The most branches a list holds.
const MAX_BRANCHES: usize = 500;

/// The local branches of the repository `folder` is in, the one with the newest commit first and at
/// most `MAX_BRANCHES`; none outside a repository.
pub async fn branch_list(folder: &Path) -> Result<BranchList, HostError> {
    if !in_repository(folder).await? {
        return Ok(BranchList { branches: vec![] });
    }
    let count = format!("--count={MAX_BRANCHES}");
    let found = git(
        folder,
        &[
            "for-each-ref",
            "--sort=-committerdate",
            &count,
            "--format=%(HEAD)%00%(committerdate:iso-strict)%00%(refname:lstrip=2)",
            "refs/heads",
        ],
        None,
    )
    .await?;
    if !found.ok {
        return Err(HostError::unavailable(format!(
            "git for-each-ref failed: {}",
            found.stderr.trim()
        )));
    }
    let branches = found
        .stdout
        .lines()
        .filter_map(|line| {
            let mut parts = line.split('\0');
            let (head, time, name) = (parts.next()?, parts.next()?, parts.next()?);
            Some(Branch {
                name: name.to_string(),
                time: time.to_string(),
                current: head == "*",
            })
        })
        .collect();
    Ok(BranchList { branches })
}

/// Whether a query is the whole name of a local branch.
async fn is_branch(folder: &Path, query: &str) -> Result<bool, HostError> {
    let name = format!("refs/heads/{query}");
    let found = git(folder, &["show-ref", "--verify", "--quiet", &name], None).await?;
    Ok(found.ok)
}

/// The commits of HEAD, newest first along the first parent, at most `limit`; with `before`, those
/// after that one. A merge is one commit of the branch; what it brought in is not listed, and its
/// lines are counted against its first parent. A `query` that names a local branch lists that
/// branch's commits in place of HEAD's; with any other, only those of HEAD that match it.
pub async fn commit_log(
    folder: &Path,
    limit: usize,
    before: Option<&str>,
    query: Option<&str>,
) -> Result<CommitLog, HostError> {
    if let Some(before) = before {
        check_commit_id(before)?;
    }
    // git reads each line of a pattern as a pattern of its own, so a query is one line.
    if query.is_some_and(|q| q.contains(['\0', '\r', '\n'])) {
        return Err(HostError::bad_request(
            "the query holds a NUL or a line break",
        ));
    }
    let none = |repository| CommitLog {
        repository,
        commits: vec![],
        more: false,
        named: None,
    };
    if !in_repository(folder).await? {
        return Ok(none(false));
    }
    let tip = match query {
        Some(query) if is_branch(folder, query).await? => format!("refs/heads/{query}"),
        Some(query) => return search_commits(folder, query, limit, before).await,
        None => "HEAD".to_string(),
    };
    let head = git(folder, &["rev-parse", "--verify", "--quiet", &tip], None).await?;
    if !head.ok {
        return Ok(none(true));
    }
    // One more than asked for says whether there are more; `before` itself comes first and is dropped.
    let count = (limit + 1 + usize::from(before.is_some())).to_string();
    let from = before.unwrap_or(&tip);
    let log = git(
        folder,
        &[
            "log",
            "--first-parent",
            "--diff-merges=first-parent",
            "--shortstat",
            "--no-color",
            LOG_FORMAT,
            "-n",
            &count,
            from,
            "--",
        ],
        None,
    )
    .await?;
    if !log.ok {
        return Err(no_commit(from));
    }
    let mut commits = parse_commits(&log.stdout);
    if before.is_some() && !commits.is_empty() {
        commits.remove(0);
    }
    let more = commits.len() > limit;
    commits.truncate(limit);
    Ok(CommitLog {
        repository: true,
        commits,
        more,
        named: None,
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

/// Whether a part of a path is git's own folder or file, whose config may hold credentials. The case
/// does not matter, as it does not on the disks of macOS and Windows.
fn is_git_part(part: &str) -> bool {
    part.eq_ignore_ascii_case(".git")
}

/// The reason a version of a file is refused, or none when it may be read. The same rules and
/// messages as the Node host's `refuseVersion`.
fn refuse_version(path: &str, at: Option<&str>, parent: bool) -> Option<&'static str> {
    let bytes = path.as_bytes();
    if path.is_empty() {
        return Some("the path is empty");
    }
    if path.starts_with('/')
        || (bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':')
    {
        return Some("the path must be relative");
    }
    if path.contains('\\') || path.contains('\0') {
        return Some("the path holds a backslash or a NUL");
    }
    if path.split('/').any(|part| part == "..") {
        return Some("the path must stay inside the repository");
    }
    if path.split('/').any(is_git_part) {
        return Some("the path is inside .git");
    }
    if parent && at.is_none() {
        return Some("only a commit has a parent");
    }
    None
}

/// The name of a folder's last part, or the whole path when it has none (the root of the disk).
fn folder_name(folder: &Path) -> String {
    folder
        .file_name()
        .map(|name| name.to_string_lossy().to_string())
        .unwrap_or_else(|| folder.to_string_lossy().to_string())
}

/// Where a folder is, for the bar under a terminal: the repository's root and the name of its folder,
/// where HEAD is, and the lines the tracked files add and remove against the last commit, staged or
/// not (against the empty tree before the first commit). Untracked files are not counted. Outside a
/// repository, the folder's own name and nothing else.
pub async fn folder_position(folder: &Path) -> Result<FolderPosition, HostError> {
    if !in_repository(folder).await? {
        return Ok(FolderPosition {
            repository: false,
            name: folder_name(folder),
            root: None,
            head: None,
            added: 0,
            removed: 0,
        });
    }
    let root = repository_root(folder).await?;
    let head = head_position(folder).await?;
    let (added, removed) = match head_tree(folder).await? {
        Some(tree) => {
            let mut args = DIFF.to_vec();
            args.push("--shortstat");
            args.push(&tree);
            let diff = git(folder, &args, None).await?;
            if !diff.ok {
                return Err(HostError::unavailable(format!(
                    "git diff failed: {}",
                    diff.stderr.trim()
                )));
            }
            shortstat(&diff.stdout)
        }
        None => (0, 0),
    };
    Ok(FolderPosition {
        repository: true,
        name: folder_name(&root),
        root: Some(root.to_string_lossy().to_string()),
        head,
        added,
        removed,
    })
}

/// The root of the working tree the folder is in; refused when there is none.
pub(crate) async fn repository_root(folder: &Path) -> Result<PathBuf, HostError> {
    if !in_repository(folder).await? {
        return Err(HostError::not_found(
            "the folder is not in a git repository",
        ));
    }
    let top = git(folder, &["rev-parse", "--show-toplevel"], None).await?;
    if !top.ok {
        return Err(HostError::unavailable(format!(
            "git rev-parse failed: {}",
            top.stderr.trim()
        )));
    }
    // Only the line's end is dropped: the name of a folder may end in a space.
    let line = top.stdout.strip_suffix('\n').unwrap_or(&top.stdout);
    Ok(PathBuf::from(line.strip_suffix('\r').unwrap_or(line)))
}

fn too_large(size: u64) -> ChangedFileBytes {
    ChangedFileBytes { size, base64: None }
}

fn whole(bytes: &[u8]) -> ChangedFileBytes {
    let size = bytes.len() as u64;
    if bytes.len() > MAX_FILE_BYTES {
        return too_large(size);
    }
    ChangedFileBytes {
        size,
        base64: Some(base64(bytes)),
    }
}

/// One version of a file that is there to be read: the file on disk, or the blob of a repository.
pub(crate) enum FileVersion {
    Disk {
        size: u64,
        file: PathBuf,
    },
    Object {
        size: u64,
        root: PathBuf,
        blob: String,
    },
}

fn no_file(path: &str) -> HostError {
    HostError::not_found(format!("there is no file {path}"))
}

fn missing_file(path: &str, error: io::Error) -> HostError {
    match error.kind() {
        io::ErrorKind::NotFound | io::ErrorKind::NotADirectory => no_file(path),
        _ => HostError::internal(error.to_string()),
    }
}

/// A file of the working tree. A symbolic link is not followed, and neither is a folder on the way
/// that leads out of the repository or into `.git`.
async fn file_on_disk(root: &Path, path: &str) -> Result<FileVersion, HostError> {
    let missing = |error| missing_file(path, error);
    let named = root.join(path);
    let info = tokio::fs::symlink_metadata(&named).await.map_err(missing)?;
    if info.is_symlink() {
        return Err(HostError::forbidden(format!("{path} is a symbolic link")));
    }
    let real = tokio::fs::canonicalize(&named).await.map_err(missing)?;
    let real_root = tokio::fs::canonicalize(root).await.map_err(missing)?;
    let Ok(inside) = real.strip_prefix(&real_root) else {
        return Err(HostError::forbidden(format!(
            "{path} is outside the repository"
        )));
    };
    if inside
        .iter()
        .any(|part| part.to_str().is_some_and(is_git_part))
    {
        return Err(HostError::forbidden(format!("{path} is inside .git")));
    }
    if !info.is_file() {
        return Err(no_file(path));
    }
    Ok(FileVersion::Disk {
        size: info.len(),
        file: real,
    })
}

/// A file as a commit or a tree holds it, or as the first parent of a commit does.
async fn file_in_object(
    root: &Path,
    path: &str,
    at: &str,
    parent: bool,
) -> Result<FileVersion, HostError> {
    let name = if parent {
        format!("{at}^1")
    } else {
        at.to_string()
    };
    let tree = git(
        root,
        &[
            "rev-parse",
            "--verify",
            "--quiet",
            &format!("{name}^{{tree}}"),
        ],
        None,
    )
    .await?;
    if !tree.ok {
        return Err(HostError::not_found(format!(
            "there is no {name} in this repository"
        )));
    }
    // `<mode> <type> <id> <size><TAB><path>`, or nothing when the tree has no such path.
    let entry = git(
        root,
        &["ls-tree", "-z", "--long", tree.stdout.trim(), "--", path],
        None,
    )
    .await?;
    if !entry.ok {
        return Err(HostError::unavailable(format!(
            "git ls-tree failed: {}",
            entry.stderr.trim()
        )));
    }
    let fields = entry.stdout.split('\t').next().unwrap_or("");
    let mut fields = fields.split_whitespace().skip(1);
    let (Some("blob"), Some(id), Some(size)) = (fields.next(), fields.next(), fields.next()) else {
        return Err(HostError::not_found(format!(
            "there is no file {path} in {name}"
        )));
    };
    let size: u64 = size
        .parse()
        .map_err(|_| HostError::unavailable(format!("git ls-tree gave no size for {path}")))?;
    Ok(FileVersion::Object {
        size,
        root: root.to_path_buf(),
        blob: id.to_string(),
    })
}

/// Where one version of a file is: the one on disk, or with `at` the one in that commit or
/// tree, or with `parent` too the one in its first parent. Nothing of its content is read.
pub(crate) async fn find_version(
    folder: &Path,
    path: &str,
    at: Option<&str>,
    parent: bool,
) -> Result<FileVersion, HostError> {
    if let Some(refusal) = refuse_version(path, at, parent) {
        return Err(HostError::bad_request(refusal));
    }
    if let Some(at) = at {
        check_commit_id(at)?;
    }
    let root = repository_root(folder).await?;
    match at {
        None => file_on_disk(&root, path).await,
        Some(at) => file_in_object(&root, path, at, parent).await,
    }
}

/// Writes a blob, of any size, to a file that is not there yet.
pub(crate) async fn write_blob(root: &Path, blob: &str, target: &Path) -> Result<(), HostError> {
    let file = std::fs::File::create_new(target).map_err(|e| HostError::internal(e.to_string()))?;
    let failed = |e: io::Error| HostError::unavailable(format!("git could not be run: {e}"));
    let mut command = git_command(root, &["cat-file", "blob", blob]);
    // Spawned, since `output` would take the standard output back from the file.
    let child = command.stdout(file).spawn().map_err(failed)?;
    let out = tokio::time::timeout(TIMEOUT, child.wait_with_output())
        .await
        .map_err(|_| HostError::unavailable("git took too long"))?
        .map_err(failed)?;
    if !out.status.success() {
        return Err(HostError::unavailable(format!(
            "git cat-file failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        )));
    }
    Ok(())
}

/// The bytes of one version of a file. A version over the limit has its size only.
pub async fn changed_file(
    folder: &Path,
    path: &str,
    at: Option<&str>,
    parent: bool,
) -> Result<ChangedFileBytes, HostError> {
    match find_version(folder, path, at, parent).await? {
        FileVersion::Disk { size, .. } | FileVersion::Object { size, .. }
            if size > MAX_FILE_BYTES as u64 =>
        {
            Ok(too_large(size))
        }
        FileVersion::Disk { file, .. } => {
            let bytes = tokio::fs::read(&file).await;
            Ok(whole(&bytes.map_err(|e| missing_file(path, e))?))
        }
        FileVersion::Object { root, blob, .. } => {
            let args = ["cat-file", "blob", &blob];
            let out = git_bytes(&root, &args, None, MAX_FILE_BYTES).await?;
            if !out.ok {
                return Err(HostError::unavailable(format!(
                    "git cat-file failed: {}",
                    out.stderr.trim()
                )));
            }
            Ok(whole(&out.stdout))
        }
    }
}
