//! What `synapse-wrap` does. A copy (or link) of it named `claude`, `codex`, `opencode` or
//! `synapse-pipeline` (with `.exe` on Windows) reads the plan file `<name>.json` next to itself and
//! starts the next program of that name on `PATH` that is not such a wrapper, with the plan's
//! variables and arguments added. What a harness runs is marked as an agent's. For a harness whose
//! conversation is followed it first writes a registration of the session: one file in the folder
//! `SYNAPSE_SESSIONS_DIR` names, which the app reads. An agent's interactive pipeline run is not
//! passed on: the app is asked to run it (`handover`).

use crate::handover::{hand_over, App};
use crate::harness::harness_run;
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

pub(crate) use platform::current_folder;

/// The command whose interactive runs the app takes over for an agent. Its wrapper passes every
/// other call on as it is.
pub const PIPELINE: &str = "synapse-pipeline";

/// The variable that says a program was started by an agent.
pub const AGENT_MARK: &str = "SYNAPSE_DESKTOP_AGENT";

/// Which harness's sessions are followed.
pub use crate::transcripts::RegisteredHarness as Tracking;

/// The plan file next to a wrapper.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct WrapPlan {
    pub env: BTreeMap<String, String>,
    pub args: Vec<String>,
    pub tracking: Option<Tracking>,
}

pub(crate) type Variables = BTreeMap<OsString, OsString>;

/// A variable that is set and not empty.
pub(crate) fn var<'a>(variables: &'a Variables, name: &str) -> Option<&'a OsStr> {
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
pub(crate) fn home_folder(variables: &Variables, name: &str, folder: &str) -> String {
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

pub(crate) fn text(value: Option<&OsStr>) -> String {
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

pub(crate) fn random<const N: usize>() -> Option<[u8; N]> {
    let mut bytes = [0; N];
    getrandom::fill(&mut bytes).ok()?;
    Some(bytes)
}

pub(crate) fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub(crate) fn new_uuid() -> Option<String> {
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
pub(crate) fn uuid_of(text: &str) -> Option<String> {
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
pub(crate) fn register(sessions: &OsStr, harness: &str, name: &str, fields: Vec<(&str, String)>) {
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
        track = (harness_run(tracking.harness()).tracking.wrap)(sessions, &words, &variables);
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
