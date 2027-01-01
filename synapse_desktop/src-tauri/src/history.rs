//! What a harness remembers of its own use: the folders it works in and the sessions it kept, read
//! from where each keeps them. A file that is missing or cannot be read gives none. Each harness
//! says how in its module under `harness/`.

use crate::environment::Environment;
use crate::harness::parts::HarnessParts;
use crate::harness::HARNESS_PARTS;
use crate::messages::{ByHarness, Harness, PastSession, Workspace};
use serde_json::{Map, Value};
use std::fs;
use std::io::Read;
use std::path::Path;

pub const MAX_WORKSPACES: usize = 50;
/// How many sessions are listed for a harness, and how many of the newest are looked into to find
/// them.
pub const MAX_SESSIONS: usize = 20;
pub const CANDIDATES: usize = 2 * MAX_SESSIONS;

/// The most recently used first; those with no time keep the order they came in, after.
pub fn newest_first<T: Clone>(found: &[T], used: impl Fn(&T) -> Option<&str>) -> Vec<T> {
    let mut dated: Vec<T> = found
        .iter()
        .filter(|w| used(w).is_some())
        .cloned()
        .collect();
    let undated = found.iter().filter(|w| used(w).is_none()).cloned();
    // The sort is stable, so equal times keep their order, as in the page's own.
    dated.sort_by(|a, b| used(b).unwrap_or("").cmp(used(a).unwrap_or("")));
    dated.into_iter().chain(undated).collect()
}

fn sessions_first(found: &[PastSession]) -> Vec<PastSession> {
    newest_first(found, |s| s.last_used.as_deref())
}

/// The first words of a prompt, as a title: one line, cut at a length that fits a row.
pub fn title_of(text: &str) -> Option<String> {
    let line = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if line.is_empty() {
        return None;
    }
    Some(if line.chars().count() > 90 {
        format!("{}…", line.chars().take(89).collect::<String>())
    } else {
        line
    })
}

/// The start of a file, as text: at most `bytes` of it, so that a session file of many megabytes is
/// not read in full.
pub fn head(path: &Path, bytes: usize) -> String {
    let Ok(file) = fs::File::open(path) else {
        return String::new();
    };
    let mut buffer = Vec::new();
    let _ = file.take(bytes as u64).read_to_end(&mut buffer);
    String::from_utf8_lossy(&buffer).to_string()
}

/// A line of JSON that is not too long to be worth reading, or none.
pub fn json_line(line: &str, longest: usize) -> Option<Map<String, Value>> {
    if line.len() > longest || !line.starts_with('{') {
        return None;
    }
    match serde_json::from_str::<Value>(line).ok()? {
        Value::Object(map) => Some(map),
        _ => None,
    }
}

/// The sessions to list from session files that come newest first. `read` gives none for a file
/// with no session to list. The files are read a batch at a time until enough of them have a
/// session whose folder is there, or none are left.
pub(crate) fn listed_sessions<T>(
    files: &[T],
    read: impl Fn(&T) -> Option<PastSession>,
) -> Vec<PastSession> {
    let mut found = Vec::new();
    for batch in files.chunks(CANDIDATES) {
        found.extend(
            batch
                .iter()
                .filter_map(&read)
                .filter(|s| Path::new(&s.path).is_dir()),
        );
        if found.len() >= MAX_SESSIONS {
            break;
        }
    }
    let mut listed = sessions_first(&found);
    listed.truncate(MAX_SESSIONS);
    listed
}

pub(crate) fn modified(path: &Path) -> Option<std::time::SystemTime> {
    fs::metadata(path).ok()?.modified().ok()
}

fn list_of<T>(lists: &mut ByHarness<T>, harness: Harness) -> &mut Vec<T> {
    match harness {
        Harness::Claude => &mut lists.claude,
        Harness::Codex => &mut lists.codex,
        Harness::Opencode => &mut lists.opencode,
    }
}

fn nothing<T>() -> ByHarness<T> {
    ByHarness {
        claude: vec![],
        codex: vec![],
        opencode: vec![],
    }
}

/// The folders each harness already works in, those that are still there.
pub fn list_workspaces(environment: &Environment) -> ByHarness<Workspace> {
    workspaces_from(environment, &HARNESS_PARTS)
}

/// `list_workspaces` of these harnesses; one with no history has none.
pub fn workspaces_from(
    environment: &Environment,
    harnesses: &[HarnessParts],
) -> ByHarness<Workspace> {
    let mut lists = nothing();
    for parts in harnesses {
        let Some(history) = parts.history else {
            continue;
        };
        *list_of(&mut lists, parts.harness) = (history.workspaces)(environment)
            .into_iter()
            .filter(|w| Path::new(&w.path).is_dir())
            .take(MAX_WORKSPACES)
            .collect();
    }
    lists
}

/// The sessions each harness kept, those whose folder is still there to be resumed in.
pub fn list_sessions(environment: &Environment) -> ByHarness<PastSession> {
    sessions_from(environment, &HARNESS_PARTS)
}

/// `list_sessions` of these harnesses; one with no history has none.
pub fn sessions_from(
    environment: &Environment,
    harnesses: &[HarnessParts],
) -> ByHarness<PastSession> {
    let mut lists = nothing();
    for parts in harnesses {
        let Some(history) = parts.history else {
            continue;
        };
        *list_of(&mut lists, parts.harness) = (history.sessions)(environment)
            .into_iter()
            .filter(|s| Path::new(&s.path).is_dir())
            .take(MAX_SESSIONS)
            .collect();
    }
    lists
}
