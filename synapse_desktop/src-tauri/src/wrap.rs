//! What `synapse-wrap` does. A copy (or link) of it named `claude`, `codex`, `opencode` or
//! `synapse-pipeline` (with `.exe` on Windows) reads the plan file `<name>.json` next to itself and
//! starts the next program of that name on `PATH` that is not such a wrapper, with the plan's
//! variables and arguments added. What a harness runs is marked as an agent's. For a harness whose
//! conversation is followed it first writes a registration of the session: one file in the folder
//! `SYNAPSE_SESSIONS_DIR` names, which the app reads. An agent's interactive pipeline run is not
//! passed on: the app is asked to run it (`handover`).

use crate::handover::{hand_over, App};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::collections::BTreeMap;
use std::ffi::{OsStr, OsString};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

#[cfg(unix)]
use unix as platform;
#[cfg(windows)]
use windows as platform;

/// The command whose interactive runs the app takes over for an agent. Its wrapper passes every
/// other call on as it is.
pub const PIPELINE: &str = "synapse-pipeline";

/// The variable that says a program was started by an agent.
pub const AGENT_MARK: &str = "SYNAPSE_DESKTOP_AGENT";

/// Which harness's sessions are followed.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Tracking {
    Claude,
    Codex,
    Opencode,
}

/// The plan file next to a wrapper.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct WrapPlan {
    pub env: BTreeMap<String, String>,
    pub args: Vec<String>,
    pub tracking: Option<Tracking>,
}

type Variables = BTreeMap<OsString, OsString>;

/// A variable that is set and not empty.
fn var<'a>(variables: &'a Variables, name: &str) -> Option<&'a OsStr> {
    variables
        .get(OsStr::new(name))
        .map(OsString::as_os_str)
        .filter(|v| !v.is_empty())
}

/// The key a variable is kept under: Windows takes a name in any case, and spells `PATH` as `Path`.
fn key(name: OsString) -> OsString {
    if cfg!(windows) {
        name.to_ascii_uppercase()
    } else {
        name
    }
}

/// A folder in the user's home, unless the variable `name` names another.
fn home_folder(variables: &Variables, name: &str, folder: &str) -> String {
    var(variables, name).map_or_else(
        || {
            let home = var(variables, "HOME").or_else(|| var(variables, "USERPROFILE"));
            Path::new(home.unwrap_or_default())
                .join(folder)
                .to_string_lossy()
                .into_owned()
        },
        |dir| dir.to_string_lossy().into_owned(),
    )
}

fn text(value: Option<&OsStr>) -> String {
    value
        .map(|v| v.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// The folders of a `PATH`.
fn on_path(path: &OsStr) -> impl Iterator<Item = PathBuf> + '_ {
    std::env::split_paths(path).filter(|dir| !dir.as_os_str().is_empty())
}

fn read_plan(file: &Path) -> std::io::Result<WrapPlan> {
    serde_json::from_str(&fs::read_to_string(file)?).map_err(std::io::Error::from)
}

/// The folders of `PATH` other than the wrapper's own, however they are spelled, and than any other
/// folder that has a wrapper of the name: two such wrappers would start each other.
fn elsewhere<'a>(
    name: &OsStr,
    own_folder: &'a Path,
    path: &'a OsStr,
) -> impl Iterator<Item = PathBuf> + 'a {
    let own = fs::canonicalize(own_folder).ok();
    let mut plan = name.to_owned();
    plan.push(".json");
    on_path(path).filter(move |dir| {
        dir != own_folder
            && (own.is_none() || fs::canonicalize(dir).ok() != own)
            && read_plan(&dir.join(&plan)).is_err()
    })
}

fn random<const N: usize>() -> Option<[u8; N]> {
    let mut bytes = [0; N];
    getrandom::fill(&mut bytes).ok()?;
    Some(bytes)
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn new_uuid() -> Option<String> {
    let mut bytes = random::<16>()?;
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let digits = hex(&bytes);
    Some(format!(
        "{}-{}-{}-{}-{}",
        &digits[..8],
        &digits[8..12],
        &digits[12..16],
        &digits[16..20],
        &digits[20..]
    ))
}

/// The id in lower case, when it has the shape of a UUID.
fn uuid_of(text: &str) -> Option<String> {
    let lower = text.to_ascii_lowercase();
    let shaped = lower.len() == 36
        && lower.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => b.is_ascii_hexdigit(),
        });
    shaped.then_some(lower)
}

/// Writes `<harness>-<name>.json`, whole or not at all. A registration that cannot be written
/// does not keep the harness from starting.
fn register(sessions: &OsStr, harness: &str, name: &str, fields: Vec<(&str, String)>) {
    let started = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |since| since.as_secs() * 1000);
    let mut record = Map::new();
    record.insert("harness".into(), Value::from(harness));
    for (key, value) in fields {
        record.insert(key.into(), Value::from(value));
    }
    record.insert("startedAt".into(), Value::from(started));
    let folder = Path::new(sessions);
    let _ = fs::create_dir_all(folder);
    let part = folder.join(format!(".{harness}-{name}.tmp"));
    if fs::write(&part, format!("{}\n", Value::Object(record))).is_ok() {
        let _ = fs::rename(part, folder.join(format!("{harness}-{name}.json")));
    }
}

/// Registers a Claude Code session and gives the arguments that go before the typed ones. A new
/// session is given an id of the wrapper's choosing, so that the file is known before it exists;
/// so is a resumed one that is forked. A session resumed by its id keeps that id. A session
/// resumed without one (`--continue`, the picker, a name) is written down with no id, under the
/// wrapper's process id, and the app finds its file by where and when it was written.
fn claude(sessions: &OsStr, typed: &[String], variables: &Variables) -> Vec<String> {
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
    fields.push(("cwd", platform::current_folder(variables)));
    fields.push(("configDir", config));
    register(sessions, "claude", &name, fields);
    added
}

/// Codex has no way to be given a session id, so it is found by where and when it started. A run
/// that is a command and not a session is not followed.
fn codex(sessions: &OsStr, typed: &[String], variables: &Variables) {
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
        return;
    }
    let home = home_folder(variables, "CODEX_HOME", ".codex");
    let fields = vec![("cwd", platform::current_folder(variables)), ("home", home)];
    register(sessions, "codex", &std::process::id().to_string(), fields);
}

/// OpenCode creates the session it is given with `--session` when there is none of that id, so
/// the wrapper chooses the id and the conversation is found by it. A first argument that is not
/// a flag is a command or a folder, and a run that names or continues a session of its own is
/// not followed.
fn opencode(sessions: &OsStr, typed: &[String], variables: &Variables) -> Vec<String> {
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
        ("cwd", platform::current_folder(variables)),
    ];
    register(sessions, "opencode", &id, fields);
    vec!["--session".to_string(), id]
}

/// The exit code of an agent's call the app took over, none when the program is to run.
fn taken_over(typed: &[OsString], variables: &Variables) -> Option<i32> {
    var(variables, AGENT_MARK)?;
    let app = App {
        address: var(variables, "SYNAPSE_DESKTOP_RUNS")?.to_str()?,
        token: var(variables, "SYNAPSE_DESKTOP_RUNS_TOKEN")?.to_str()?,
    };
    // Arguments that are not Unicode text cannot be sent as they are.
    let args: Vec<String> = typed
        .iter()
        .map(|a| a.to_str().map(str::to_owned))
        .collect::<Option<_>>()?;
    hand_over(&args, &platform::current_folder(variables), &app)
}

/// Starts the program the wrapper stands for and gives its exit code. On Unix it takes over this
/// process, so that it keeps the process id, and this returns only when that fails.
pub fn run(argv0: &OsStr, typed: Vec<OsString>) -> i32 {
    let mut variables: Variables = std::env::vars_os()
        .map(|(name, value)| (key(name), value))
        .collect();
    let path = var(&variables, "PATH")
        .map(OsStr::to_owned)
        .unwrap_or_default();
    let Some((folder, name)) = platform::own_name(argv0, &path) else {
        eprintln!("synapse-wrap: cannot tell what it was started as");
        return 126;
    };
    let shown = name.to_string_lossy().into_owned();
    let file = folder.join(format!("{shown}.json"));
    let plan = match read_plan(&file) {
        Ok(plan) => plan,
        Err(why) => {
            eprintln!("{shown}: cannot read {}: {why}", file.display());
            return 126;
        }
    };
    if name == PIPELINE {
        if let Some(code) = taken_over(&typed, &variables) {
            return code;
        }
    }
    let Some(program) = platform::next_program(&name, &folder, &path, &variables) else {
        eprintln!("{shown}: command not found");
        return 127;
    };

    let mut added: BTreeMap<String, String> = plan.env;
    if name != PIPELINE {
        added.insert(AGENT_MARK.into(), "1".into());
    }
    variables.extend(added.iter().map(|(k, v)| (key(k.into()), v.into())));

    let mut track = vec![];
    if let (Some(tracking), Some(sessions)) =
        (plan.tracking, var(&variables, "SYNAPSE_SESSIONS_DIR"))
    {
        let words: Vec<String> = typed
            .iter()
            .map(|a| a.to_string_lossy().into_owned())
            .collect();
        match tracking {
            Tracking::Claude => track = claude(sessions, &words, &variables),
            Tracking::Codex => codex(sessions, &words, &variables),
            Tracking::Opencode => track = opencode(sessions, &words, &variables),
        }
    }

    let mut command = Command::new(&program);
    command.args(&plan.args).args(track).args(typed).envs(added);
    match platform::start(&mut command) {
        Ok(code) => code,
        Err(why) => {
            eprintln!("{shown}: cannot run {}: {why}", program.display());
            126
        }
    }
}

#[cfg(unix)]
mod unix {
    use super::{elsewhere, on_path, var, Variables};
    use std::ffi::{OsStr, OsString};
    use std::fs;
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::fs::{MetadataExt, PermissionsExt};
    use std::os::unix::process::CommandExt;
    use std::path::{Path, PathBuf};
    use std::process::Command;

    /// The name of the program itself, which a link to it resolves to on Linux.
    const PROGRAM: &str = "synapse-wrap";

    fn runs(file: &Path) -> bool {
        fs::metadata(file).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
    }

    /// The path the wrapper was started as. A copy is what runs; a link is the program's own file
    /// to Linux, so there the path comes from how it was called.
    fn own_path(argv0: &OsStr, path: &OsStr) -> Option<PathBuf> {
        let running = std::env::current_exe().ok();
        if let Some(running) = &running {
            if running.file_name() != Some(OsStr::new(PROGRAM)) {
                return std::path::absolute(running).ok();
            }
        }
        if argv0.as_bytes().contains(&b'/') {
            return std::path::absolute(argv0).ok();
        }
        on_path(path)
            .map(|dir| dir.join(argv0))
            .find(|file| runs(file))
            .and_then(|file| std::path::absolute(file).ok())
            .or(running)
    }

    /// The wrapper's folder and the name it stands for.
    pub fn own_name(argv0: &OsStr, path: &OsStr) -> Option<(PathBuf, OsString)> {
        let own = own_path(argv0, path)?;
        Some((own.parent()?.to_path_buf(), own.file_name()?.to_owned()))
    }

    /// The next program of the name on `PATH` that is not in the wrapper's own folder.
    pub fn next_program(
        name: &OsStr,
        own_folder: &Path,
        path: &OsStr,
        _variables: &Variables,
    ) -> Option<PathBuf> {
        elsewhere(name, own_folder, path)
            .map(|dir| dir.join(name))
            .find(|file| runs(file))
    }

    /// The folder as a shell's `pwd` says it: `PWD`, links and all, when it names the current
    /// folder.
    pub fn current_folder(variables: &Variables) -> String {
        let real = std::env::current_dir().unwrap_or_default();
        let same = |a: &Path, b: &Path| match (fs::metadata(a), fs::metadata(b)) {
            (Ok(a), Ok(b)) => a.dev() == b.dev() && a.ino() == b.ino(),
            _ => false,
        };
        var(variables, "PWD")
            .map(Path::new)
            .filter(|p| p.is_absolute() && same(p, &real))
            .unwrap_or(&real)
            .to_string_lossy()
            .into_owned()
    }

    /// Takes over this process. Returns only when that fails.
    pub fn start(command: &mut Command) -> std::io::Result<i32> {
        Err(command.exec())
    }
}

#[cfg(windows)]
mod windows {
    use super::{elsewhere, var, Variables};
    use std::ffi::{OsStr, OsString};
    use std::path::{Path, PathBuf};
    use std::process::Command;

    /// The extensions a program can be started by; `PATHEXT` also names scripts that cannot.
    const RUNNABLE: [&str; 4] = [".com", ".exe", ".bat", ".cmd"];

    /// The wrapper's folder and the name it stands for, without the `.exe`.
    pub fn own_name(_argv0: &OsStr, _path: &OsStr) -> Option<(PathBuf, OsString)> {
        let own = std::env::current_exe().ok()?;
        Some((own.parent()?.to_path_buf(), own.file_stem()?.to_owned()))
    }

    /// The next program of the name on `PATH` that is not in the wrapper's own folder, with the
    /// extensions of `PATHEXT` in its order: npm installs a `.cmd` file.
    pub fn next_program(
        name: &OsStr,
        own_folder: &Path,
        path: &OsStr,
        variables: &Variables,
    ) -> Option<PathBuf> {
        let extensions = var(variables, "PATHEXT").map_or_else(
            || RUNNABLE.join(";"),
            |v| v.to_string_lossy().to_lowercase(),
        );
        let extensions: Vec<&str> = extensions
            .split(';')
            .filter(|e| RUNNABLE.contains(e))
            .collect();
        elsewhere(name, own_folder, path)
            .flat_map(|dir| {
                extensions.iter().map(move |extension| {
                    let mut file = name.to_owned();
                    file.push(extension);
                    dir.join(file)
                })
            })
            .find(|file| file.is_file())
    }

    /// The folder the program runs in.
    pub fn current_folder(_variables: &Variables) -> String {
        std::env::current_dir()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned()
    }

    #[link(name = "kernel32")]
    extern "system" {
        fn SetConsoleCtrlHandler(
            handler: Option<unsafe extern "system" fn(u32) -> i32>,
            add: i32,
        ) -> i32;
    }

    /// Says that Ctrl+C and Ctrl+Break are handled, so that they do not end the wrapper while the
    /// program it waits for decides what they do.
    unsafe extern "system" fn leave_to_child(event: u32) -> i32 {
        i32::from(event <= 1)
    }

    /// Runs the program as a child, which Windows has no way to put in this process's place, and
    /// gives its exit code.
    pub fn start(command: &mut Command) -> std::io::Result<i32> {
        // SAFETY: the handler is a function of the program that touches nothing.
        unsafe { SetConsoleCtrlHandler(Some(leave_to_child), 1) };
        Ok(command.status()?.code().unwrap_or(1))
    }
}
