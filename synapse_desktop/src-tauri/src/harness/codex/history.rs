//! What Codex remembers of its own use: the folders its configuration trusts and the sessions in
//! its rollout files.

use crate::environment::Environment;
use crate::history::{head, json_line, listed_sessions, modified, title_of};
use crate::messages::{PastSession, Workspace};
use crate::time::iso_of;
use serde_json::Value;
use std::fs;
use std::path::{Path, PathBuf};

fn toml_key_of(quoted: &str) -> Option<String> {
    if let Some(inner) = quoted.strip_prefix('\'') {
        return inner.strip_suffix('\'').map(String::from);
    }
    match serde_json::from_str::<Value>(quoted) {
        Ok(Value::String(text)) => Some(text),
        _ => None,
    }
}

/// The folders of `config.toml` that Codex trusts: a `[projects."<folder>"]` table with
/// `trust_level = "trusted"`. The file keeps no time of use, so they come the newest approved first,
/// which is the end of the file, where Codex appends.
pub fn codex_workspaces(text: &str) -> Vec<Workspace> {
    let table =
        regex::Regex::new(r#"^\[projects\.("(?:[^"\\]|\\.)*"|'[^']*')\]\s*(#.*)?$"#).unwrap();
    let trusted = regex::Regex::new(r#"^trust_level\s*=\s*["']trusted["']\s*(#.*)?$"#).unwrap();
    let mut found = Vec::new();
    let mut current: Option<String> = None;
    for raw in text.split('\n') {
        let line = raw.trim();
        if line.starts_with('[') {
            current = table.captures(line).and_then(|c| toml_key_of(&c[1]));
        } else if current.is_some() && trusted.is_match(line) {
            found.push(Workspace {
                path: current.take().unwrap(),
                last_used: None,
            });
        }
    }
    found.reverse();
    found
}

/// What a rollout file says of its session in its first lines: the id and the folder, the first
/// prompt, which is the first message of the user that is not context the harness added (those are
/// in tags), and whether it was started headless.
pub fn codex_session_head(text: &str) -> (Option<String>, Option<String>, Option<String>, bool) {
    let (mut id, mut cwd, mut title, mut headless) = (None, None, None, false);
    for line in text.split('\n') {
        let Some(record) = json_line(line, 500_000) else {
            continue;
        };
        let Some(Value::Object(payload)) = record.get("payload") else {
            continue;
        };
        let kind = record.get("type").and_then(Value::as_str);
        if kind == Some("session_meta") {
            if let Some(Value::String(v)) = payload.get("id") {
                id = Some(v.clone());
            }
            if let Some(Value::String(v)) = payload.get("cwd") {
                cwd = Some(v.clone());
            }
            if payload.get("source").and_then(Value::as_str) == Some("exec") {
                headless = true;
            }
        } else if title.is_none()
            && kind == Some("response_item")
            && payload.get("type").and_then(Value::as_str) == Some("message")
            && payload.get("role").and_then(Value::as_str) == Some("user")
        {
            for part in payload
                .get("content")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
            {
                if let Some(text) = part.get("text").and_then(Value::as_str) {
                    if !text.trim_start().starts_with('<') {
                        title = title_of(text);
                        break;
                    }
                }
            }
        }
        if id.is_some() && cwd.is_some() && title.is_some() {
            break;
        }
    }
    (id, cwd, title, headless)
}

fn names_newest_first(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().to_string())
        .collect();
    names.sort();
    names.reverse();
    names
}

/// The newest rollout files, found by their folders of year, month and day and their names, which
/// start with the time.
fn newest_rollouts(
    root: &Path,
    limit: usize,
    matches: impl Fn(&str, &Path) -> bool,
) -> Vec<PathBuf> {
    let mut found = Vec::new();
    for year in names_newest_first(root) {
        for month in names_newest_first(&root.join(&year)) {
            for day in names_newest_first(&root.join(&year).join(&month)) {
                for name in names_newest_first(&root.join(&year).join(&month).join(&day)) {
                    if !name.starts_with("rollout-") || !name.ends_with(".jsonl") {
                        continue;
                    }
                    let path = root.join(&year).join(&month).join(&day).join(&name);
                    if !matches(&name, &path) {
                        continue;
                    }
                    found.push(path);
                    if found.len() >= limit {
                        return found;
                    }
                }
            }
        }
    }
    found
}

const CODEX_HEAD_BYTES: usize = 512 * 1024;

/// The newest rollout file of the Codex session `id` under `sessions`.
pub(crate) fn codex_session_file(sessions: &Path, id: &str) -> Option<PathBuf> {
    let suffix = format!("-{id}.jsonl");
    newest_rollouts(sessions, 1, |name, path| {
        name.ends_with(&suffix)
            && codex_session_head(&head(path, CODEX_HEAD_BYTES))
                .0
                .as_deref()
                == Some(id)
    })
    .into_iter()
    .next()
}

fn codex_home(environment: &Environment) -> PathBuf {
    environment
        .var("CODEX_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| environment.home.join(".codex"))
}

/// The folders Codex's configuration names.
pub fn codex_workspaces_of(environment: &Environment) -> Vec<Workspace> {
    codex_workspaces(
        &fs::read_to_string(codex_home(environment).join("config.toml")).unwrap_or_default(),
    )
}

/// The newest sessions Codex kept, without the headless ones.
pub fn codex_sessions_of(environment: &Environment) -> Vec<PastSession> {
    let home = codex_home(environment);
    let files = newest_rollouts(&home.join("sessions"), usize::MAX, |_, _| true);
    listed_sessions(&files, |path| {
        let (id, cwd, title, headless) = codex_session_head(&head(path, CODEX_HEAD_BYTES));
        if headless {
            return None;
        }
        Some(PastSession {
            id: id?,
            path: cwd?,
            title,
            last_used: modified(path).map(iso_of),
        })
    })
}
