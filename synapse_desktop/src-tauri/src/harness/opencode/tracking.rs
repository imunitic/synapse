//! OpenCode in a terminal: how a session is started or resumed, the export its conversation is
//! read from, and what its wrapper writes down of it.

use crate::environment::Environment;
use crate::harness::parts::{Conversation, HarnessTracking, Pending, TabSession};
use crate::status::find_executable;
use crate::terminal::random_hex;
use crate::transcripts::{RegisteredHarness, Registration};
use crate::wrap::{current_folder, hex, random, register, Variables};
use std::collections::BTreeMap;
use std::ffi::OsStr;
use std::path::PathBuf;
use std::time::Duration;

pub const TRACKING: HarnessTracking = HarnessTracking {
    registered_as: RegisteredHarness::Opencode,
    session_variables: &[],
    tab_session,
    started_with: None,
    conversation: Conversation::Export {
        read,
        changed: changed_messages,
    },
    wrap,
};

/// A session of an id of our own, which OpenCode makes when there is none: its messages are asked
/// for by it. The same flag continues a session that is there.
fn tab_session(resume: Option<&str>) -> TabSession {
    let id = resume.map_or_else(|| format!("ses_{}", random_hex(10)), String::from);
    TabSession {
        args: vec!["--session".to_string(), id.clone()],
        session_id: Some(id.clone()),
        id,
        home_variable: None,
    }
}

fn read(
    environment: Environment,
    registration: Registration,
    id: String,
) -> Pending<Option<String>> {
    Box::pin(export_opencode_session(environment, registration, id))
}

/// The session of OpenCode as JSON, or none when it cannot be exported, as before its first message,
/// when it is not there yet.
pub async fn export_opencode_session(
    environment: Environment,
    registration: Registration,
    id: String,
) -> Option<String> {
    let path = environment.env.get("PATH").map_or("", String::as_str);
    let program = find_executable("opencode", path).unwrap_or_else(|| PathBuf::from("opencode"));
    let mut command = tokio::process::Command::new(program);
    command
        .envs(&environment.env)
        .args(["session", "export", &id, "--standalone"])
        .current_dir(&registration.cwd)
        .stdin(std::process::Stdio::null())
        .kill_on_drop(true);
    let output = tokio::time::timeout(Duration::from_secs(15), command.output())
        .await
        .ok()?
        .ok()?;
    output
        .status
        .success()
        .then(|| String::from_utf8_lossy(&output.stdout).to_string())
}

/// The messages of an exported session that are new, or are not as they were when they were last sent,
/// each as a line. `sent` is brought up to date.
pub fn changed_messages(exported: &str, sent: &mut BTreeMap<String, String>) -> Vec<String> {
    let Ok(parsed) = serde_json::from_str::<serde_json::Value>(exported) else {
        return vec![];
    };
    let Some(messages) = parsed.get("messages").and_then(|m| m.as_array()) else {
        return vec![];
    };
    let mut lines = Vec::new();
    for message in messages {
        let Some(id) = message.get("id").and_then(|i| i.as_str()) else {
            continue;
        };
        let line = message.to_string();
        if sent.get(id) == Some(&line) {
            continue;
        }
        sent.insert(id.to_string(), line.clone());
        lines.push(line);
    }
    lines
}

/// OpenCode creates the session it is given with `--session` when there is none of that id, so
/// the wrapper chooses the id and the conversation is found by it. A first argument that is not
/// a flag is a command or a folder, and a run that names or continues a session of its own is
/// not followed.
fn wrap(sessions: &OsStr, typed: &[String], variables: &Variables) -> Vec<String> {
    let first = typed.first().map(String::as_str).unwrap_or_default();
    let line = format!(" {} ", typed.join(" "));
    let own = [
        " -s ",
        " --session",
        " -c ",
        " --continue",
        " --server",
        " --version",
        " -v ",
        " --help",
        " -h ",
        " --completions",
        " --wizard",
    ];
    if !(first.is_empty() || first.starts_with('-')) || own.iter().any(|flag| line.contains(flag)) {
        return vec![];
    }
    let Some(bytes) = random::<10>() else {
        return vec![];
    };
    let id = format!("ses_{}", hex(&bytes));
    let fields = vec![
        ("sessionId", id.clone()),
        ("cwd", current_folder(variables)),
    ];
    register(sessions, "opencode", &id, fields);
    vec!["--session".to_string(), id]
}
