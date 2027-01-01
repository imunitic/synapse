//! What Claude Code remembers of its own use: the folders it was allowed to work in, from
//! `.claude.json`, and the sessions it kept, from the files under `projects`.

use crate::environment::Environment;
use crate::history::{head, json_line, listed_sessions, modified, newest_first, title_of};
use crate::messages::{PastSession, Workspace};
use crate::time::iso_of;
use serde_json::Value;
use std::fs;
use std::path::PathBuf;

fn workspaces_first(found: &[Workspace]) -> Vec<Workspace> {
    newest_first(found, |w| w.last_used.as_deref())
}

/// The folders of `.claude.json` that Claude Code has been allowed to work in. Only the folder,
/// whether it was allowed and when it was last used are read: the file holds more.
pub fn claude_workspaces(text: &str) -> Vec<Workspace> {
    let Ok(Value::Object(document)) = serde_json::from_str::<Value>(text) else {
        return vec![];
    };
    let Some(Value::Object(projects)) = document.get("projects") else {
        return vec![];
    };
    let mut found = Vec::new();
    for (path, entry) in projects {
        let Value::Object(entry) = entry else {
            continue;
        };
        if entry.get("hasTrustDialogAccepted") != Some(&Value::Bool(true)) {
            continue;
        }
        let used = entry
            .get("lastSessionModified")
            .and_then(Value::as_f64)
            .map(|ms| crate::time::iso_millis(ms as i64));
        found.push(Workspace {
            path: path.clone(),
            last_used: used,
        });
    }
    workspaces_first(&found)
}

/// Where a session file says its folder is, what it is called, and whether it was started
/// headless, from the start of the file. A line that holds a whole request or a file is long and is
/// not read.
pub fn claude_session_head(text: &str) -> (Option<String>, Option<String>, bool) {
    let (mut cwd, mut entrypoint, mut named, mut prompt) = (None, None, None, None);
    for line in text.split('\n') {
        let Some(record) = json_line(line, 200_000) else {
            continue;
        };
        if cwd.is_none() {
            if let Some(Value::String(c)) = record.get("cwd") {
                cwd = Some(c.clone());
            }
        }
        if entrypoint.is_none() {
            if let Some(Value::String(e)) = record.get("entrypoint") {
                entrypoint = Some(e.clone());
            }
        }
        let kind = record.get("type").and_then(Value::as_str);
        if kind == Some("ai-title") {
            if let Some(Value::String(t)) = record.get("aiTitle") {
                named = Some(t.clone());
            }
        }
        if kind == Some("last-prompt") {
            if let Some(Value::String(t)) = record.get("lastPrompt") {
                prompt = Some(t.clone());
            }
        }
    }
    (
        cwd,
        title_of(named.or(prompt).as_deref().unwrap_or("")),
        entrypoint.as_deref() == Some("sdk-cli"),
    )
}

/// How much of the start of a session file is read: the title is in the first few hundred kilobytes
/// of a file that can be tens of megabytes.
const CLAUDE_HEAD_BYTES: usize = 1024 * 1024;

/// The folder of the sessions of a working folder: its path with every character that is not a
/// letter or a digit made a hyphen.
pub fn project_folder_name(path: &str) -> String {
    path.chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect()
}

fn claude_paths(environment: &Environment) -> (PathBuf, PathBuf) {
    let config = environment.var("CLAUDE_CONFIG_DIR");
    let file = config
        .map(PathBuf::from)
        .unwrap_or_else(|| environment.home.clone())
        .join(".claude.json");
    let projects = config
        .map(PathBuf::from)
        .unwrap_or_else(|| environment.home.join(".claude"))
        .join("projects");
    (file, projects)
}

/// The folders Claude Code has worked in, the most recently used first.
pub fn claude_workspaces_of(environment: &Environment) -> Vec<Workspace> {
    let (file, projects) = claude_paths(environment);
    let found = claude_workspaces(&fs::read_to_string(file).unwrap_or_default());
    // A folder the file gives no time for was last used when its sessions folder last changed.
    let timed: Vec<Workspace> = found
        .into_iter()
        .map(|w| {
            if w.last_used.is_some() {
                return w;
            }
            let seen = modified(&projects.join(project_folder_name(&w.path))).map(iso_of);
            Workspace {
                last_used: seen,
                ..w
            }
        })
        .collect();
    workspaces_first(&timed)
}

/// The newest sessions Claude Code kept, the most recently used first.
pub fn claude_sessions_of(environment: &Environment) -> Vec<PastSession> {
    let (_, projects) = claude_paths(environment);
    let mut files: Vec<(String, PathBuf, std::time::SystemTime)> = Vec::new();
    for folder in fs::read_dir(&projects).into_iter().flatten().flatten() {
        for entry in fs::read_dir(folder.path()).into_iter().flatten().flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            let Some(id) = name.strip_suffix(".jsonl") else {
                continue;
            };
            let path = entry.path();
            if path.is_file() {
                if let Some(used) = modified(&path) {
                    files.push((id.to_string(), path, used));
                }
            }
        }
    }
    files.sort_by_key(|file| std::cmp::Reverse(file.2));
    listed_sessions(&files, |(id, file, used)| {
        let (cwd, title, headless) = claude_session_head(&head(file, CLAUDE_HEAD_BYTES));
        cwd.filter(|_| !headless).map(|path| PastSession {
            id: id.clone(),
            path,
            title,
            last_used: Some(iso_of(*used)),
        })
    })
}
