//! Starting a harness with the bundled Synapse loaded for that session only, as
//! `synapse harness session` sets it up in the app's data directory, and starting a shell in which
//! the harnesses typed into it are started that way.

use crate::environment::{join_paths, Environment};
use crate::harness::{harness_run, label_of, name_of, set_up_session, Synapse, HARNESS_PARTS};
use crate::messages::Harness;
use crate::status::find_executable;
use crate::wrap::{Tracking, WrapPlan, AGENT_MARK, PIPELINE};
use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard, PoisonError};

/// How to start something for one session: what to run, and what it is given besides the user's own
/// environment.
#[derive(Clone, Debug, PartialEq)]
pub struct SessionPlan {
    pub command: String,
    pub args: Vec<String>,
    pub env: BTreeMap<String, String>,
    /// The bundled Synapse is loaded for this session.
    pub loaded: bool,
    /// What is said to the person about it.
    pub note: String,
}

/// What planning how to start a harness needs to know of the machine and the app.
#[derive(Clone, Debug)]
pub struct InjectDeps {
    pub environment: Environment,
    /// Where the app keeps what it makes for a harness; one folder for each.
    pub data_dir: PathBuf,
    /// Sets up a session of a harness.
    pub synapse: Synapse,
}

/// Where the app keeps what it makes for the harnesses it injects Synapse into.
pub fn injected_dir(environment: &Environment) -> PathBuf {
    let base = environment
        .var("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| environment.home.join(".local").join("share"));
    base.join("synapse-desktop").join("injected")
}

/// The program that stands in for each harness in the app's shells.
const WRAP_NAME: &str = "synapse-wrap";

fn path_variable(environment: &Environment) -> &str {
    environment
        .env
        .get("PATH")
        .map(String::as_str)
        .unwrap_or("")
}

/// Empties a folder of the app's own, which must be inside its data directory.
fn reset_dir(data_dir: &Path, dir: &Path) -> std::io::Result<()> {
    if !dir.starts_with(data_dir) || dir == data_dir {
        return Err(std::io::Error::other(format!(
            "{} is not inside {}",
            dir.display(),
            data_dir.display()
        )));
    }
    let _ = fs::remove_dir_all(dir);
    fs::create_dir_all(dir)
}

fn strings(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| s.to_string()).collect()
}

fn text(path: &Path) -> String {
    path.to_string_lossy().to_string()
}

#[cfg(unix)]
fn link_file(from: &Path, to: &Path) -> std::io::Result<()> {
    std::os::unix::fs::symlink(from, to)
}

/// Plans are made one at a time: each empties and writes again folders that the others write too.
fn one_at_a_time() -> MutexGuard<'static, ()> {
    static PLANNING: Mutex<()> = Mutex::new(());
    PLANNING.lock().unwrap_or_else(PoisonError::into_inner)
}

/// How to start the harness for one session.
pub fn plan_session(harness: Harness, deps: &InjectDeps) -> std::io::Result<SessionPlan> {
    let _turn = one_at_a_time();
    Ok(make_session(harness, deps))
}

fn make_session(harness: Harness, deps: &InjectDeps) -> SessionPlan {
    match set_up_session(&deps.synapse, &name_of(harness), &deps.data_dir) {
        Ok(session) => SessionPlan {
            command: session.command,
            args: session.args,
            env: session.env,
            loaded: session.loaded,
            note: session.note,
        },
        Err(why) => {
            let label = label_of(harness);
            SessionPlan {
                command: harness_run(harness).tracking.registered_as.name(),
                args: vec![],
                env: BTreeMap::new(),
                loaded: false,
                note: format!(
                    "Synapse could not set {label} up, so this is {label} as it is: {why}"
                ),
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------
// The login shell, with the harnesses wrapped
// ---------------------------------------------------------------------------------------------

/// zsh reads its files from ZDOTDIR. These read the user's own, and then put the folder of the
/// commands first on PATH again, whatever the user's files did to it. The .zshrc also reports the
/// shell's folder as OSC 7 before each prompt, so a `cd` reaches the bar under the terminal.
const ZSH_FILES: [&str; 4] = [".zshenv", ".zprofile", ".zshrc", ".zlogin"];

fn zsh_file(name: &str) -> String {
    let user =
        format!("[ -f \"$SYNAPSE_USER_ZDOTDIR/{name}\" ] && . \"$SYNAPSE_USER_ZDOTDIR/{name}\"");
    // In every file, as a shell that is not interactive does not read .zshrc.
    let first = "if [ -n \"$SYNAPSE_SHIM_DIR\" ]; then\n  path=(\"$SYNAPSE_SHIM_DIR\" ${path:#\"$SYNAPSE_SHIM_DIR\"})\nfi";
    if name != ".zshrc" {
        return format!("{user}\n{first}\n");
    }
    format!(
        "{user}\n{first}\nautoload -Uz add-zsh-hook\n_synapse_osc7() {{ printf '\\033]7;file://%s%s\\033\\\\' \"${{HOST}}\" \"${{PWD}}\" }}\nadd-zsh-hook precmd _synapse_osc7\n"
    )
}

/// How to start the user's login shell: the plan, and the programs that start with Synapse loaded.
#[derive(Clone, Debug)]
pub struct ShellPlan {
    pub plan: SessionPlan,
    pub wrapped: Vec<String>,
}

/// Puts the wrapper program in its folder under the name of a harness: a link to it.
#[cfg(unix)]
fn place_program(program: &Path, shims: &Path, name: &str) -> std::io::Result<()> {
    link_file(program, &shims.join(name))
}

/// Puts the wrapper program in its folder under the name of a harness: a copy of it, as a link
/// takes privileges. Windows lets a program that is running be renamed, and not removed or written
/// over, so such a copy is moved out of the way.
#[cfg(windows)]
fn place_program(program: &Path, shims: &Path, name: &str) -> std::io::Result<()> {
    let file = shims.join(format!("{name}.exe"));
    if fs::remove_file(&file).is_err() && file.exists() {
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |since| since.as_nanos());
        fs::rename(&file, shims.join(format!("{name}.{stamp}.old")))?;
    }
    fs::copy(program, &file).map(|_| ())
}

/// Makes the wrappers folder ready to be written. On Windows it is not emptied, as a wrapper may be
/// running; the copies moved aside earlier go when they can.
fn ready_shims(data_dir: &Path, shims: &Path) -> std::io::Result<()> {
    if !cfg!(windows) {
        return reset_dir(data_dir, shims);
    }
    fs::create_dir_all(shims)?;
    for entry in fs::read_dir(shims)?.flatten() {
        if entry.path().extension().is_some_and(|e| e == "old") {
            let _ = fs::remove_file(entry.path());
        }
    }
    Ok(())
}

/// The shell of the user, and what it is started with. On Windows a shell with no `SHELL` set is
/// `COMSPEC`, which takes no `-l`.
fn user_shell(env: &Environment) -> (String, Vec<String>) {
    match env.var("SHELL") {
        Some(shell) => (shell.to_string(), strings(&["-l"])),
        None if cfg!(windows) => (env.var("COMSPEC").unwrap_or("cmd.exe").to_string(), vec![]),
        None if cfg!(target_os = "macos") => ("/bin/zsh".into(), strings(&["-l"])),
        None => ("/bin/sh".into(), strings(&["-l"])),
    }
}

/// Writes a file of the app's own unless it holds that already, so that a shell or a wrapper that is
/// reading it does not find it half written.
fn write_changed(file: &Path, contents: &str) -> std::io::Result<()> {
    if fs::read_to_string(file).is_ok_and(|held| held == contents) {
        return Ok(());
    }
    fs::write(file, contents)
}

/// For zsh, the files that keep the wrappers folder first on `PATH` whatever the user's files do.
fn zsh_environment(
    deps: &InjectDeps,
    shell: &str,
    vars: &mut BTreeMap<String, String>,
) -> std::io::Result<()> {
    if Path::new(shell).file_name().is_none_or(|n| n != "zsh") {
        return Ok(());
    }
    let env = &deps.environment;
    let zdotdir = deps.data_dir.join("zdotdir");
    fs::create_dir_all(&zdotdir)?;
    for name in ZSH_FILES {
        write_changed(&zdotdir.join(name), &zsh_file(name))?;
    }
    // A shell of the app started from one of its own shells has the app's ZDOTDIR, whose files
    // would read themselves; the user's own folder is the one that shell was given.
    let user = env
        .var("SYNAPSE_USER_ZDOTDIR")
        .or_else(|| env.var("ZDOTDIR"))
        .map(String::from)
        .unwrap_or_else(|| text(&env.home));
    vars.insert("SYNAPSE_USER_ZDOTDIR".into(), user);
    vars.insert("ZDOTDIR".into(), text(&zdotdir));
    Ok(())
}

fn write_plan(folder: &Path, name: &str, plan: &WrapPlan) -> std::io::Result<()> {
    write_changed(
        &folder.join(format!("{name}.json")),
        &serde_json::to_string(plan)?,
    )
}

/// The plan of `synapse-pipeline`'s wrapper, which adds nothing to a call.
fn pipeline_plan() -> WrapPlan {
    WrapPlan {
        env: BTreeMap::new(),
        args: vec![],
        tracking: None,
    }
}

/// Puts the wrapper in a folder that running harnesses use: what is there stays until it is
/// replaced in one step, and several sessions can be starting at once.
#[cfg(unix)]
fn keep_program(program: &Path, folder: &Path, name: &str) -> std::io::Result<()> {
    let file = folder.join(name);
    if fs::read_link(&file).is_ok_and(|target| target == program) {
        return Ok(());
    }
    let mut suffix = [0u8; 8];
    getrandom::fill(&mut suffix).map_err(|e| std::io::Error::other(e.to_string()))?;
    let next = folder.join(format!(".{name}.{}", u64::from_le_bytes(suffix)));
    link_file(program, &next)?;
    fs::rename(next, file)
}

#[cfg(windows)]
fn keep_program(program: &Path, folder: &Path, name: &str) -> std::io::Result<()> {
    let file = folder.join(format!("{name}.exe"));
    if fs::read(&file).ok() == Some(fs::read(program)?) {
        return Ok(());
    }
    place_program(program, folder, name)
}

/// How to start a harness in a tab of its own: as `plan_session`, marked as an agent's, with a
/// folder that has only the wrapper of `synapse-pipeline`, named by `SYNAPSE_SHIM_DIR`, for the
/// caller to put first on the `PATH` the harness is given.
pub fn plan_harness_tab(harness: Harness, deps: &InjectDeps) -> std::io::Result<SessionPlan> {
    let _turn = one_at_a_time();
    let mut plan = make_session(harness, deps);
    plan.env.insert(AGENT_MARK.into(), "1".into());
    let Some(program) = find_executable(WRAP_NAME, path_variable(&deps.environment)) else {
        return Ok(plan);
    };
    let program = std::path::absolute(program)?;
    let folder = deps.data_dir.join("pipeline-shim");
    fs::create_dir_all(&folder)?;
    write_plan(&folder, PIPELINE, &pipeline_plan())?;
    keep_program(&program, &folder, PIPELINE)?;
    plan.env.insert("SYNAPSE_SHIM_DIR".into(), text(&folder));
    zsh_environment(deps, &user_shell(&deps.environment).0, &mut plan.env)?;
    Ok(plan)
}

/// How to start the user's login shell. `claude`, `codex` and `opencode` typed in it load the bundled
/// Synapse for that run, unless it is installed: the folder first on its `PATH` has `synapse-wrap`
/// under each name, with its plan file, and under `synapse-pipeline`.
pub fn plan_shell(deps: &InjectDeps) -> std::io::Result<ShellPlan> {
    let _turn = one_at_a_time();
    let env = &deps.environment;
    let (shell, shell_args) = user_shell(env);
    let plain = |note: &str| ShellPlan {
        plan: SessionPlan {
            command: shell.clone(),
            args: shell_args.clone(),
            env: BTreeMap::new(),
            loaded: false,
            note: note.into(),
        },
        wrapped: vec![],
    };
    let Some(program) = find_executable(WRAP_NAME, path_variable(env)) else {
        return Ok(plain(&format!(
            "Your shell. The harnesses are not wrapped in it: {WRAP_NAME} was not found."
        )));
    };
    // A link to a relative path would be read from the folder the link is in.
    let program = std::path::absolute(program)?;

    // At once, so that a shell starts in the time of one: each writes a folder of its own.
    let wrapped: Vec<(String, SessionPlan, Option<Tracking>)> = std::thread::scope(|scope| {
        // Every harness is wrapped to follow its conversation, whether or not Synapse is loaded
        // into it.
        HARNESS_PARTS
            .map(|parts| {
                let harness = parts.harness;
                let tracking = harness_run(harness).tracking.registered_as;
                (scope.spawn(move || make_session(harness, deps)), tracking)
            })
            .map(|(planning, tracking)| {
                let plan = planning
                    .join()
                    .unwrap_or_else(|e| std::panic::resume_unwind(e));
                (plan.command.clone(), plan, Some(tracking))
            })
            .into()
    });

    let shims = deps.data_dir.join("shims");
    ready_shims(&deps.data_dir, &shims)?;
    for (name, plan, tracking) in &wrapped {
        let file = WrapPlan {
            env: plan.env.clone(),
            args: plan.args.clone(),
            tracking: *tracking,
        };
        // The plan first, so that a name that is there has its plan.
        write_plan(&shims, name, &file)?;
        place_program(&program, &shims, name)?;
    }
    write_plan(&shims, PIPELINE, &pipeline_plan())?;
    place_program(&program, &shims, PIPELINE)?;
    let mut vars: BTreeMap<String, String> = BTreeMap::from([
        (
            "PATH".into(),
            join_paths(
                &[text(&shims), path_variable(env).to_string()]
                    .iter()
                    .filter(|p| !p.is_empty())
                    .collect::<Vec<_>>(),
            ),
        ),
        ("SYNAPSE_SHIM_DIR".into(), text(&shims)),
    ]);
    zsh_environment(deps, &shell, &mut vars)?;
    let names: Vec<String> = wrapped
        .iter()
        .filter(|(_, p, _)| p.loaded)
        .map(|(n, _, _)| n.clone())
        .collect();
    Ok(ShellPlan {
        plan: SessionPlan {
            command: shell,
            args: shell_args,
            env: vars,
            loaded: !names.is_empty(),
            note: String::new(),
        },
        wrapped: names,
    })
}
