//! Claude Code in a terminal: how a session is started or resumed, the file its conversation is
//! read from, and what its wrapper writes down of it.

use crate::harness::parts::{Conversation, HarnessTracking, TabSession};
use crate::terminal::uuid;
use crate::time::millis;
use crate::transcripts::{RegisteredHarness, Registration, SLACK_MS};
use crate::wrap::{current_folder, home_folder, new_uuid, register, text, uuid_of, var, Variables};
use std::collections::BTreeSet;
use std::ffi::OsStr;
use std::fs;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

pub const TRACKING: HarnessTracking = HarnessTracking {
    registered_as: RegisteredHarness::Claude,
    session_variables: &[
        "CLAUDECODE",
        "CLAUDE_CODE_CHILD_SESSION",
        "CLAUDE_CODE_SESSION_ID",
        "CLAUDE_CODE_SESSION_ATTENDED",
        "CLAUDE_CODE_MESSAGING_SOCKET",
        "CLAUDE_CODE_MESSAGING_TOKEN",
        "CLAUDE_CODE_ENTRYPOINT",
        "CLAUDE_CODE_EXECPATH",
        "CLAUDE_PID",
    ],
    tab_session,
    started_with: Some(claude_start),
    conversation: Conversation::File(find),
    wrap,
};

/// A session of a name of our own, so that its file is known before it exists; a session that is
/// resumed has its own, and its file is the one that grows.
fn tab_session(resume: Option<&str>) -> TabSession {
    let id = resume.map_or_else(uuid, String::from);
    let flag = if resume.is_none() {
        "--session-id"
    } else {
        "--resume"
    };
    TabSession {
        args: vec![flag.to_string(), id.clone()],
        session_id: Some(id.clone()),
        id,
        home_variable: None,
    }
}

fn find(
    registration: &Registration,
    default_home: &Path,
    taken: &BTreeSet<PathBuf>,
) -> Option<PathBuf> {
    if registration.session_id.is_some() {
        claude_file(registration, default_home)
    } else {
        resumed_claude_file(registration, default_home, taken)
    }
}

/// The file of a Claude session: `<config>/projects/<folder of the project>/<id>.jsonl`, in whichever
/// folder it is.
fn claude_file(registration: &Registration, default_home: &Path) -> Option<PathBuf> {
    let id = registration.session_id.as_ref()?;
    let projects = registration
        .config_dir
        .as_ref()
        .map(PathBuf::from)
        .unwrap_or_else(|| default_home.join(".claude"))
        .join("projects");
    for folder in fs::read_dir(projects).into_iter().flatten().flatten() {
        let file = folder.path().join(format!("{id}.jsonl"));
        if file.is_file() {
            return Some(file);
        }
    }
    None
}

/// How much of the end of a session file is read to see the folder its last lines were written in.
const TAIL_BYTES: u64 = 256 * 1024;

/// Whether a line near the end of the file was written by a run in `cwd`.
fn written_in(path: &Path, cwd: &str) -> bool {
    let Ok(mut file) = fs::File::open(path) else {
        return false;
    };
    let size = file.metadata().map(|m| m.len()).unwrap_or(0);
    if file
        .seek(SeekFrom::Start(size.saturating_sub(TAIL_BYTES)))
        .is_err()
    {
        return false;
    }
    let mut buffer = Vec::new();
    let _ = file.take(TAIL_BYTES).read_to_end(&mut buffer);
    String::from_utf8_lossy(&buffer).lines().rev().any(|line| {
        serde_json::from_str::<serde_json::Value>(line)
            .is_ok_and(|value| value["cwd"].as_str() == Some(cwd))
    })
}

/// The file of a Claude session resumed without its id (`--continue`, the picker, a name): of the
/// session files of every project, one written to since the run started, that no other run here has,
/// and whose last lines were written in the run's folder. The newest of them, when there are more.
fn resumed_claude_file(
    registration: &Registration,
    default_home: &Path,
    taken: &BTreeSet<PathBuf>,
) -> Option<PathBuf> {
    let projects = registration
        .config_dir
        .as_ref()
        .map(PathBuf::from)
        .unwrap_or_else(|| default_home.join(".claude"))
        .join("projects");
    let mut found: Vec<(PathBuf, i64)> = Vec::new();
    for folder in fs::read_dir(projects).into_iter().flatten().flatten() {
        for entry in fs::read_dir(folder.path()).into_iter().flatten().flatten() {
            let file = entry.path();
            if file.extension().is_none_or(|e| e != "jsonl") || taken.contains(&file) {
                continue;
            }
            let Ok(info) = entry.metadata() else {
                continue;
            };
            let modified = info.modified().map(millis).unwrap_or(0);
            if !info.is_file() || modified < registration.started_at - SLACK_MS {
                continue;
            }
            if written_in(&file, &registration.cwd) {
                found.push((file, modified));
            }
        }
    }
    found.sort_by_key(|(_, modified)| std::cmp::Reverse(*modified));
    found.into_iter().next().map(|(file, _)| file)
}

/// The `settings.json` in a Claude run's folder of Claude; null when it cannot be read.
fn claude_settings(registration: &Registration, default_home: &Path) -> serde_json::Value {
    let settings = registration
        .config_dir
        .as_ref()
        .map(PathBuf::from)
        .unwrap_or_else(|| default_home.join(".claude"))
        .join("settings.json");
    fs::read_to_string(settings)
        .ok()
        .and_then(|text| serde_json::from_str(&text).ok())
        .unwrap_or(serde_json::Value::Null)
}

/// The effort and the model a Claude run was started with: the ones its registration names, else
/// `effortLevel` and `model` of the `settings.json` in its folder of Claude, else none. The file is
/// only read when the registration lacks one of them.
fn claude_start(
    registration: &Registration,
    default_home: &Path,
) -> (Option<String>, Option<String>) {
    let (effort, model) = (registration.effort.clone(), registration.model.clone());
    if effort.is_some() && model.is_some() {
        return (effort, model);
    }
    let settings = claude_settings(registration, default_home);
    let setting = |key: &str| settings.get(key)?.as_str().map(str::to_string);
    (
        effort.or_else(|| setting("effortLevel")),
        model.or_else(|| setting("model")),
    )
}

/// Registers a Claude Code session and gives the arguments that go before the typed ones. A new
/// session is given an id of the wrapper's choosing, so that the file is known before it exists;
/// so is a resumed one that is forked. A session resumed by its id keeps that id. A session
/// resumed without one (`--continue`, the picker, a name) is written down with no id, under the
/// wrapper's process id, and the app finds its file by where and when it was written.
fn wrap(sessions: &OsStr, typed: &[String], variables: &Variables) -> Vec<String> {
    let first = typed.first().map(String::as_str).unwrap_or_default();
    let line = format!(" {} ", typed.join(" "));
    if matches!(
        first,
        "mcp"
            | "plugin"
            | "plugins"
            | "config"
            | "doctor"
            | "update"
            | "install"
            | "setup-token"
            | "migrate-installer"
            | "auth"
            | "agents"
            | "api-key"
            | "help"
    ) || [" -p ", " --print", " --version", " -v ", " --help", " -h "]
        .iter()
        .any(|flag| line.contains(flag))
    {
        return vec![];
    }

    let (mut resumed, mut fork) = (false, false);
    let (mut named, mut given, mut effort, mut model) = ("", "", "", "");
    let mut after = "";
    for arg in typed {
        match after {
            "resume" if !arg.starts_with('-') => named = arg,
            "id" => given = arg,
            "effort" => effort = arg,
            "model" => model = arg,
            _ => {}
        }
        after = "";
        match arg.as_str() {
            "-r" | "--resume" => (resumed, after) = (true, "resume"),
            "-c" | "--continue" | "--from-pr" => resumed = true,
            "--fork-session" => fork = true,
            "--session-id" => after = "id",
            "--effort" => after = "effort",
            "--model" => after = "model",
            other => {
                if let Some(value) = other.strip_prefix("--resume=") {
                    (resumed, named) = (true, value);
                } else if other.starts_with("--from-pr=") {
                    resumed = true;
                } else if let Some(value) = other.strip_prefix("--session-id=") {
                    given = value;
                } else if let Some(value) = other.strip_prefix("--effort=") {
                    effort = value;
                } else if let Some(value) = other.strip_prefix("--model=") {
                    model = value;
                }
            }
        }
    }
    let fallback = |value: &str, name: &str| match value {
        "" => text(var(variables, name)),
        value => value.to_string(),
    };
    let effort = fallback(effort, "CLAUDE_CODE_EFFORT_LEVEL");
    let model = fallback(model, "ANTHROPIC_MODEL");

    let mut added = vec![];
    let (id, unnamed) = if !given.is_empty() {
        (Some(given.to_string()), false)
    } else if resumed && !fork {
        (uuid_of(named), true)
    } else {
        let id = new_uuid();
        if let Some(id) = &id {
            added = vec!["--session-id".to_string(), id.clone()];
        }
        (id, false)
    };
    let name = match &id {
        Some(id) => id
            .bytes()
            .map(|b| match b {
                b'-' => '-',
                b if b.is_ascii_alphanumeric() => b as char,
                _ => '_',
            })
            .collect(),
        None if unnamed => std::process::id().to_string(),
        None => return added,
    };
    let mut fields = vec![];
    if let Some(id) = id {
        fields.push(("sessionId", id));
    }
    if !effort.is_empty() {
        fields.push(("effort", effort));
    }
    if !model.is_empty() {
        fields.push(("model", model));
    }
    let config = home_folder(variables, "CLAUDE_CONFIG_DIR", ".claude");
    fields.push(("cwd", current_folder(variables)));
    fields.push(("configDir", config));
    register(sessions, "claude", &name, fields);
    added
}
