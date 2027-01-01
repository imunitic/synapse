//! The harnesses of the host: the parts the app has of each, how it starts and follows them, and
//! what `synapse harness` says of them. This is the file that names the harnesses.

pub mod claude;
pub mod codex;
mod note_access;
pub mod opencode;
pub mod parts;

use crate::messages::{CliResult, Harness};
use parts::{HarnessHistory, HarnessParts, HarnessRun};
use serde::Deserialize;
use std::collections::BTreeMap;
use std::fmt;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

const TIMEOUT: Duration = Duration::from_secs(10);

/// In the order the app lists the harnesses.
pub const HARNESS_PARTS: [HarnessParts; 3] = [
    HarnessParts {
        harness: Harness::Claude,
        label: "Claude Code",
        history: Some(HarnessHistory {
            workspaces: claude::history::claude_workspaces_of,
            sessions: claude::history::claude_sessions_of,
        }),
        usage: Some(claude::usage::usage),
        models: Some(claude::models::models),
    },
    HarnessParts {
        harness: Harness::Codex,
        label: "Codex",
        history: Some(HarnessHistory {
            workspaces: codex::history::codex_workspaces_of,
            sessions: codex::history::codex_sessions_of,
        }),
        usage: Some(codex::usage::usage),
        models: Some(codex::models::models),
    },
    HarnessParts {
        harness: Harness::Opencode,
        label: "OpenCode",
        history: Some(HarnessHistory {
            workspaces: opencode::history::opencode_workspaces_of,
            sessions: opencode::history::opencode_sessions_of,
        }),
        usage: Some(opencode::usage::usage),
        models: Some(opencode::models::models),
    },
];

/// The name a person knows the harness by.
pub fn label_of(harness: Harness) -> &'static str {
    HARNESS_PARTS
        .iter()
        .find(|parts| parts.harness == harness)
        .map_or("", |parts| parts.label)
}

/// The harness as `synapse` names it.
pub fn name_of(harness: Harness) -> String {
    serde_json::to_value(harness)
        .ok()
        .and_then(|name| name.as_str().map(String::from))
        .unwrap_or_default()
}

/// How each harness is started and followed.
pub fn harness_run(harness: Harness) -> HarnessRun {
    match harness {
        Harness::Claude => HarnessRun {
            launch: claude::launch::LAUNCH,
            tracking: claude::tracking::TRACKING,
        },
        Harness::Codex => HarnessRun {
            launch: codex::launch::LAUNCH,
            tracking: codex::tracking::TRACKING,
        },
        Harness::Opencode => HarnessRun {
            launch: opencode::launch::LAUNCH,
            tracking: opencode::tracking::TRACKING,
        },
    }
}

/// The arguments of `synapse` that list the harnesses.
pub const LIST_ARGS: [&str; 3] = ["harness", "list", "--json"];

#[derive(Clone, Debug, PartialEq)]
pub struct HarnessState {
    pub harness: Harness,
    /// Synapse is installed in it.
    pub installed: bool,
    /// The hook program its configuration names.
    pub hook: Option<String>,
}

/// The harnesses could not be had from `synapse`; the text says why.
#[derive(Debug, PartialEq)]
pub struct HarnessesUnlisted(pub String);

impl fmt::Display for HarnessesUnlisted {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "synapse did not list the harnesses: {}", self.0)
    }
}

type Run = Arc<dyn Fn(&[&str]) -> Result<CliResult, String> + Send + Sync>;

/// Runs `synapse` with some arguments and waits for it. A non-zero exit is a result; an error says
/// why it gave none.
#[derive(Clone)]
pub struct Synapse(Run);

impl fmt::Debug for Synapse {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Synapse")
    }
}

impl Synapse {
    /// Runs each call with `run`.
    pub fn new<F>(run: F) -> Synapse
    where
        F: Fn(&[&str]) -> Result<CliResult, String> + Send + Sync + 'static,
    {
        Synapse(Arc::new(run))
    }

    /// The `synapse` on the PATH of `env`, run with `home` as the home directory.
    pub fn system(mut env: BTreeMap<String, String>, home: PathBuf) -> Synapse {
        env.insert("HOME".into(), home.to_string_lossy().into_owned());
        Synapse::new(move |args| run_program(&env, args))
    }

    pub fn run(&self, args: &[&str]) -> Result<CliResult, String> {
        (self.0)(args)
    }
}

/// Runs on a thread with a runtime of its own, so that it can be called from inside one as well as
/// without one.
fn run_program(env: &BTreeMap<String, String>, args: &[&str]) -> Result<CliResult, String> {
    let failed = |why: String| format!("synapse could not be run: {why}");
    let run = || {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(|e| failed(e.to_string()))?;
        runtime.block_on(async {
            let mut command =
                tokio::process::Command::new(crate::environment::program_path("synapse", env));
            command
                .args(args)
                .env_clear()
                .envs(env)
                .stdin(std::process::Stdio::null())
                .kill_on_drop(true);
            let output = tokio::time::timeout(TIMEOUT, command.output())
                .await
                .map_err(|_| failed("it took too long".into()))?
                .map_err(|e| failed(e.to_string()))?;
            Ok(CliResult {
                code: output
                    .status
                    .code()
                    .ok_or_else(|| failed("it was ended".into()))?,
                stdout: String::from_utf8_lossy(&output.stdout).into_owned(),
                stderr: String::from_utf8_lossy(&output.stderr).into_owned(),
            })
        })
    };
    std::thread::scope(|scope| scope.spawn(run).join())
        .unwrap_or_else(|_| Err(failed("its thread failed".into())))
}

#[derive(Deserialize)]
struct List {
    format: String,
    harnesses: Vec<Entry>,
}

#[derive(Deserialize)]
struct Entry {
    name: String,
    installed: bool,
    hook: Option<String>,
}

/// What a run of `synapse` with `LIST_ARGS` says of each harness, in its order. A harness this app
/// has no name for is left out.
pub fn parse_list(
    answer: Result<CliResult, String>,
) -> Result<Vec<HarnessState>, HarnessesUnlisted> {
    let result = answer.map_err(HarnessesUnlisted)?;
    if result.code != 0 {
        return Err(HarnessesUnlisted(
            match result.stderr.trim().lines().next() {
                Some(why) => why.to_string(),
                None => format!("it ended with {}", result.code),
            },
        ));
    }
    let list: List =
        serde_json::from_str(&result.stdout).map_err(|e| HarnessesUnlisted(e.to_string()))?;
    if list.format != "synapse-harnesses/v1" {
        return Err(HarnessesUnlisted(format!(
            "the format {} is not one this app knows",
            list.format
        )));
    }
    Ok(list
        .harnesses
        .into_iter()
        .filter_map(|entry| {
            let harness = serde_json::from_value(entry.name.into()).ok()?;
            Some(HarnessState {
                harness,
                installed: entry.installed,
                hook: entry.hook,
            })
        })
        .collect())
}

/// How `synapse` says to start a harness for one session.
#[derive(Debug, PartialEq, Deserialize)]
pub struct HarnessSession {
    pub command: String,
    pub args: Vec<String>,
    pub env: BTreeMap<String, String>,
    pub loaded: bool,
    pub note: String,
}

/// `synapse` did not set a session up; the text says why.
#[derive(Debug, PartialEq)]
pub struct SessionNotSetUp(pub String);

impl fmt::Display for SessionNotSetUp {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

const SESSION_FORMAT: &str = "synapse-harness-session/v1";

/// Has `synapse` make, in `dir`, what a session of the harness needs. A run that ends badly is told
/// by the first line it said, as a usage text may follow it.
pub fn set_up_session(
    synapse: &Synapse,
    harness: &str,
    dir: &Path,
) -> Result<HarnessSession, SessionNotSetUp> {
    let dir = dir.to_string_lossy();
    let result = synapse
        .run(&["harness", "session", harness, "--dir", &dir, "--json"])
        .map_err(SessionNotSetUp)?;
    if result.code != 0 {
        return Err(SessionNotSetUp(match result.stderr.trim().lines().next() {
            Some(why) => why.to_string(),
            None => format!("it ended with {}", result.code),
        }));
    }
    let unread = |why: serde_json::Error| SessionNotSetUp(why.to_string());
    let answer: serde_json::Value = serde_json::from_str(&result.stdout).map_err(unread)?;
    if answer["format"] != SESSION_FORMAT {
        return Err(SessionNotSetUp(format!(
            "its answer is not {SESSION_FORMAT}"
        )));
    }
    serde_json::from_value(answer).map_err(unread)
}
