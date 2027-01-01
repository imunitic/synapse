//! Codex in a terminal: how a session is resumed, the rollout file its conversation is read from,
//! and what its wrapper writes down of it.

use crate::harness::codex::history::codex_session_file;
use crate::harness::parts::{Conversation, HarnessTracking, TabSession};
use crate::terminal::random_hex;
use crate::time::millis;
use crate::transcripts::{RegisteredHarness, Registration, SLACK_MS};
use crate::wrap::{current_folder, home_folder, register, Variables};
use std::collections::BTreeSet;
use std::ffi::OsStr;
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};

pub const TRACKING: HarnessTracking = HarnessTracking {
    registered_as: RegisteredHarness::Codex,
    session_variables: &[],
    tab_session,
    started_with: None,
    conversation: Conversation::File(codex_file),
    wrap,
};

/// Codex names a new session itself, so a new run is known by a name of the app's own.
fn tab_session(resume: Option<&str>) -> TabSession {
    TabSession {
        args: resume.map_or_else(Vec::new, |id| vec!["resume".to_string(), id.to_string()]),
        id: resume.map_or_else(|| format!("codex-{}", random_hex(3)), String::from),
        session_id: resume.map(String::from),
        home_variable: Some("CODEX_HOME"),
    }
}

fn first_line(path: &Path) -> String {
    let Ok(file) = fs::File::open(path) else {
        return String::new();
    };
    let mut buffer = Vec::new();
    let _ = file.take(64 * 1024).read_to_end(&mut buffer);
    String::from_utf8_lossy(&buffer)
        .split('\n')
        .next()
        .unwrap_or("")
        .to_string()
}

/// The newest day folders of the sessions of a Codex home, as paths.
fn recent_days(sessions: &Path) -> Vec<PathBuf> {
    let sorted = |dir: &Path| -> Vec<String> {
        let mut names: Vec<String> = fs::read_dir(dir)
            .into_iter()
            .flatten()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().to_string())
            .filter(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
            .collect();
        names.sort();
        names.reverse();
        names
    };
    let mut days = Vec::new();
    for year in sorted(sessions) {
        for month in sorted(&sessions.join(&year)) {
            for day in sorted(&sessions.join(&year).join(&month)) {
                days.push(sessions.join(&year).join(&month).join(day));
                if days.len() >= 3 {
                    return days;
                }
            }
        }
    }
    days
}

/// Find a resumed session by id. A new session is found by where and when the run started.
fn codex_file(
    registration: &Registration,
    default_home: &Path,
    taken: &BTreeSet<PathBuf>,
) -> Option<PathBuf> {
    let sessions = registration
        .home
        .as_ref()
        .map(PathBuf::from)
        .unwrap_or_else(|| default_home.join(".codex"))
        .join("sessions");
    if let Some(id) = &registration.session_id {
        return codex_session_file(&sessions, id);
    }
    let mut found: Vec<(PathBuf, i64)> = Vec::new();
    for day in recent_days(&sessions) {
        for entry in fs::read_dir(&day).into_iter().flatten().flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if !name.starts_with("rollout-") || !name.ends_with(".jsonl") {
                continue;
            }
            let file = entry.path();
            if taken.contains(&file) {
                continue;
            }
            let Ok(info) = fs::metadata(&file) else {
                continue;
            };
            let modified = info.modified().map(millis).unwrap_or(0);
            if modified < registration.started_at - SLACK_MS {
                continue;
            }
            // A file that is not begun is looked at again.
            let Ok(meta) = serde_json::from_str::<serde_json::Value>(&first_line(&file)) else {
                continue;
            };
            if meta["payload"]["cwd"].as_str() == Some(registration.cwd.as_str()) {
                let born = info.created().map(millis).unwrap_or(modified);
                found.push((file, born));
            }
        }
    }
    found.sort_by_key(|(_, born)| *born);
    found.into_iter().next().map(|(file, _)| file)
}

/// Codex has no way to be given a session id, so it is found by where and when it started. A run
/// that is a command and not a session is not followed.
fn wrap(sessions: &OsStr, typed: &[String], variables: &Variables) -> Vec<String> {
    let first = typed.first().map(String::as_str).unwrap_or_default();
    if matches!(
        first,
        "exec"
            | "e"
            | "review"
            | "login"
            | "logout"
            | "mcp"
            | "plugin"
            | "app-server"
            | "completion"
            | "update"
            | "doctor"
            | "sandbox"
            | "debug"
            | "apply"
            | "features"
            | "help"
            | "cloud"
    ) {
        return vec![];
    }
    let home = home_folder(variables, "CODEX_HOME", ".codex");
    let fields = vec![("cwd", current_folder(variables)), ("home", home)];
    register(sessions, "codex", &std::process::id().to_string(), fields);
    vec![]
}
