//! The code indexes of the repositories a page shows: how each stands, and bringing one up to date.
//! What an index holds is read through `cli`; only a refresh, which may take minutes, is started here.

use crate::changes::repository_root;
use crate::cli::{CliRun, CliRunner};
use crate::dispatch::HostError;
use crate::environment::program_path;
use crate::messages::{AppConfig, CliBinary, CodeIndexState, CodeIndexStatus};
use crate::protocol::ErrorCode;
use crate::runs::kill_tree;
use serde::Deserialize;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use tokio::io::AsyncReadExt;

/// The end of what a refresh prints on standard error, which says why it failed.
const MAX_STDERR_BYTES: usize = 16 * 1024;

/// What `synapse index list --json` says of an index, as far as it is used here.
#[derive(Deserialize)]
struct Listed {
    namespace: String,
    root: String,
    built: String,
    head: String,
    state: String,
}

struct Entry {
    namespace: String,
    state: CodeIndexStatus,
    stamp: String,
}

/// By the real path of the repository's top folder: the process of each refresh that runs, and why
/// the last one failed.
#[derive(Default)]
struct Refreshes {
    running: HashMap<PathBuf, Option<u32>>,
    failures: HashMap<PathBuf, String>,
}

/// The refreshes the host started, shared by all its connections.
#[derive(Clone, Default)]
pub struct CodeIndexes(Arc<Mutex<Refreshes>>);

/// The real path of the top folder of the repository the folder is in, or None when it is in none.
async fn top_folder(folder: &Path) -> Result<Option<PathBuf>, HostError> {
    let root = match repository_root(folder).await {
        Ok(root) => root,
        Err(error) if error.code == ErrorCode::NotFound => return Ok(None),
        Err(error) => return Err(error),
    };
    dunce::canonicalize(root)
        .map(Some)
        .map_err(|e| HostError::internal(e.to_string()))
}

fn last_line(text: &str) -> Option<String> {
    text.trim()
        .lines()
        .last()
        .map(|line| line.trim().to_string())
        .filter(|line| !line.is_empty())
}

/// The indexes that can be read, by the real path of their checkout. One that is `gone` is of
/// another branch than the one checked out there, and of one that is `unknown` nothing is known.
async fn readable_indexes(
    cli: &CliRunner,
    config: AppConfig,
) -> Result<HashMap<PathBuf, Entry>, HostError> {
    let failed = |why: String| {
        HostError::unavailable(format!("the code indexes could not be listed: {why}"))
    };
    let run = CliRun::new(CliBinary::Synapse, &["index", "list", "--json"], config);
    let listed = cli.run(run).await.map_err(failed)?;
    if listed.code != 0 {
        return Err(failed(
            last_line(&listed.stderr).unwrap_or(format!("exit code {}", listed.code)),
        ));
    }
    let entries: Vec<Listed> = serde_json::from_str(&listed.stdout)
        .map_err(|_| failed("the answer is not the expected JSON".into()))?;
    let mut found = HashMap::new();
    for listed in entries {
        let state = match listed.state.as_str() {
            "current" => CodeIndexStatus::Current,
            "behind" => CodeIndexStatus::Behind,
            _ => continue,
        };
        if let Ok(real) = dunce::canonicalize(&listed.root) {
            found.entry(real).or_insert(Entry {
                namespace: listed.namespace,
                state,
                stamp: format!("{} {}", listed.built, listed.head),
            });
        }
    }
    Ok(found)
}

impl CodeIndexes {
    /// The code indexes of a host that is refreshing none.
    pub fn new() -> CodeIndexes {
        CodeIndexes::default()
    }

    /// How the index of each folder's repository stands, in the order asked.
    pub async fn states(
        &self,
        folders: &[String],
        cli: &CliRunner,
        config: AppConfig,
    ) -> Result<Vec<CodeIndexState>, HostError> {
        if folders
            .iter()
            .any(|folder| !Path::new(folder).is_absolute())
        {
            return Err(HostError::bad_request("the folder must be absolute"));
        }
        let mut tops = Vec::new();
        for folder in folders {
            tops.push(top_folder(Path::new(folder)).await?);
        }
        // Looked at before the list is read: a refresh that ends meanwhile may not be in the list.
        let refreshing: HashSet<PathBuf> = self.0.lock().unwrap().running.keys().cloned().collect();
        let indexes = if tops.iter().any(Option::is_some) {
            readable_indexes(cli, config).await?
        } else {
            HashMap::new()
        };
        let mut refreshes = self.0.lock().unwrap();
        let states = folders.iter().zip(tops).map(|(folder, top)| {
            let Some(top) = top else {
                return CodeIndexState {
                    folder: folder.clone(),
                    state: CodeIndexStatus::None,
                    namespace: None,
                    stamp: None,
                    root: None,
                    error: None,
                };
            };
            let entry = indexes.get(&top);
            let (state, error) =
                if refreshing.contains(&top) || refreshes.running.contains_key(&top) {
                    (CodeIndexStatus::Running, None)
                } else {
                    let state = entry.map(|entry| entry.state);
                    // An index that is current again, whoever refreshed it, leaves nothing to say of
                    // a failure.
                    if state == Some(CodeIndexStatus::Current) {
                        refreshes.failures.remove(&top);
                    }
                    let error = refreshes.failures.get(&top).cloned();
                    let without = if error.is_some() {
                        CodeIndexStatus::Failed
                    } else {
                        CodeIndexStatus::Missing
                    };
                    (state.unwrap_or(without), error)
                };
            CodeIndexState {
                folder: folder.clone(),
                state,
                namespace: entry.map(|entry| entry.namespace.clone()),
                stamp: entry.map(|entry| entry.stamp.clone()),
                root: Some(top.to_string_lossy().to_string()),
                error,
            }
        });
        Ok(states.collect())
    }

    /// Starts a refresh of the index of the folder's repository in the environment `env`, unless one
    /// runs, and does not wait for it.
    pub async fn refresh(
        &self,
        folder: &Path,
        env: BTreeMap<String, String>,
    ) -> Result<(), HostError> {
        let top = top_folder(folder)
            .await?
            .ok_or_else(|| HostError::bad_request("the folder is not in a git repository"))?;
        // Held until the program is started, so that two requests start one.
        let mut refreshes = self.0.lock().unwrap();
        if refreshes.running.contains_key(&top) {
            return Ok(());
        }
        refreshes.failures.remove(&top);
        let mut command = tokio::process::Command::new(program_path("synapse", &env));
        command
            .args(["index", "refresh", "--repo"])
            .arg(&top)
            .env_clear()
            .envs(env)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .kill_on_drop(true);
        // Its own process group, so that the whole tree ends with the host.
        #[cfg(unix)]
        command.process_group(0);
        let mut child = match command.spawn() {
            Ok(child) => child,
            Err(error) => {
                let why = format!("synapse could not be run: {error}");
                refreshes.failures.insert(top, why);
                return Ok(());
            }
        };
        refreshes.running.insert(top.clone(), child.id());
        drop(refreshes);

        let shared = self.0.clone();
        tokio::spawn(async move {
            let mut said = Vec::new();
            if let Some(mut stderr) = child.stderr.take() {
                let mut chunk = [0u8; 4096];
                while let Ok(read) = stderr.read(&mut chunk).await {
                    if read == 0 {
                        break;
                    }
                    said.extend_from_slice(&chunk[..read]);
                    let over = said.len().saturating_sub(MAX_STDERR_BYTES);
                    said.drain(..over);
                }
            }
            let status = child.wait().await;
            let mut refreshes = shared.lock().unwrap();
            refreshes.running.remove(&top);
            if status.as_ref().is_ok_and(|status| status.success()) {
                return;
            }
            let how = match status.ok().and_then(|status| status.code()) {
                Some(code) => format!("exit code {code}"),
                None => "a signal".into(),
            };
            let why = last_line(&String::from_utf8_lossy(&said))
                .unwrap_or(format!("synapse index refresh ended with {how}"));
            refreshes.failures.insert(top, why);
        });
        Ok(())
    }

    /// Ends every refresh the host started, and what each started.
    pub fn stop_all(&self) {
        let pids: Vec<u32> = self
            .0
            .lock()
            .unwrap()
            .running
            .values()
            .copied()
            .flatten()
            .collect();
        for pid in pids {
            kill_tree(pid);
        }
    }
}
