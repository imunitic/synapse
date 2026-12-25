//! Starting a harness with the bundled Synapse loaded for that session only: its skills, commands and
//! hooks come from directories of the app's own, which the harness is pointed at, and nothing is
//! written into the harness's own configuration. A harness that has Synapse installed is used as it
//! is.

use crate::environment::{join_paths, Environment};
use crate::messages::Harness;
use crate::status::{find_content_root, find_executable};
use crate::wrap::{Tracking, WrapPlan, AGENT_MARK, PIPELINE};
use serde_json::{json, Value};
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

#[derive(Clone, Debug)]
pub struct InjectDeps {
    pub environment: Environment,
    /// Where the app keeps what it makes for a harness; one folder for each.
    pub data_dir: PathBuf,
    /// The folders the app is bundled with, where its skills and harness files are when nothing on the
    /// PATH says.
    pub bundled_roots: Vec<PathBuf>,
}

/// Where the app keeps what it makes for the harnesses it injects Synapse into.
pub fn injected_dir(environment: &Environment) -> PathBuf {
    let base = environment
        .var("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| environment.home.join(".local").join("share"));
    base.join("synapse-desktop").join("injected")
}

const HOOK_NAME: &str = "synapse-hook";
/// The program that stands in for each harness in the app's shells.
const WRAP_NAME: &str = "synapse-wrap";

fn command_of(harness: Harness) -> &'static str {
    match harness {
        Harness::Claude => "claude",
        Harness::Codex => "codex",
        Harness::Opencode => "opencode",
    }
}

fn label_of(harness: Harness) -> &'static str {
    match harness {
        Harness::Claude => "Claude Code",
        Harness::Codex => "Codex",
        Harness::Opencode => "OpenCode",
    }
}

fn name_of(harness: Harness) -> &'static str {
    match harness {
        Harness::Claude => "claude",
        Harness::Codex => "codex",
        Harness::Opencode => "opencode",
    }
}

fn path_variable(environment: &Environment) -> &str {
    environment
        .env
        .get("PATH")
        .map(String::as_str)
        .unwrap_or("")
}

/// Whether the harness has Synapse installed: the hook in the file that `synapse-setup configure`
/// writes it to, or the OpenCode plugin it installs.
pub fn is_installed(harness: Harness, home: &Path) -> bool {
    let mentions_hook = |file: PathBuf| {
        fs::read_to_string(file)
            .unwrap_or_default()
            .contains(HOOK_NAME)
    };
    match harness {
        Harness::Claude => mentions_hook(home.join(".claude/settings.json")),
        Harness::Codex => mentions_hook(home.join(".codex/hooks.json")),
        Harness::Opencode => home.join(".config/opencode/plugin/synapse.js").is_file(),
    }
}

/// What a shell would split or read in a path: a space, a quote, an escape or any of the characters it
/// gives a meaning to. A `~` is only read at the start of a word and a path is absolute, so a short
/// Windows name such as `RUNNER~1` is not quoted.
fn needs_quoting(path: &str) -> bool {
    path.chars()
        .any(|c| c.is_whitespace() || "'\"\\$`&;|<>()*?[]{}!#^%".contains(c))
}

/// A path as the first word of a shell command: as it is when nothing in it needs quoting, else in
/// double quotes with `\`, `"`, `$` and the backtick escaped.
pub fn shell_word(path: &str) -> String {
    if !needs_quoting(path) {
        return path.to_string();
    }
    let mut quoted = String::from("\"");
    for c in path.chars() {
        if matches!(c, '\\' | '"' | '$' | '`') {
            quoted.push('\\');
        }
        quoted.push(c);
    }
    quoted.push('"');
    quoted
}

/// `/` between the parts on Windows: the command runs through a shell that may read `\` as an escape.
fn slashed(path: &str) -> String {
    if cfg!(windows) {
        path.replace('\\', "/")
    } else {
        path.to_string()
    }
}

/// A hooks template with the bare `synapse-hook` at the start of each command replaced by where the
/// program is.
pub fn render_hooks(template_path: &Path, hook_binary: &str) -> std::io::Result<Value> {
    let mut template: Value = serde_json::from_str(&fs::read_to_string(template_path)?)
        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
    let prefix = format!("{HOOK_NAME} ");
    if let Some(Value::Object(hooks)) = template.get_mut("hooks") {
        for groups in hooks.values_mut() {
            for group in groups.as_array_mut().into_iter().flatten() {
                for hook in group
                    .get_mut("hooks")
                    .and_then(Value::as_array_mut)
                    .into_iter()
                    .flatten()
                {
                    let Some(command) = hook.get("command").and_then(Value::as_str) else {
                        continue;
                    };
                    if let Some(rest) = command.strip_prefix(&prefix) {
                        let replaced = format!("{} {rest}", shell_word(&slashed(hook_binary)));
                        hook["command"] = json!(replaced);
                    }
                }
            }
        }
    }
    Ok(template)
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

fn skill_names(root: &Path) -> Vec<String> {
    fs::read_dir(root)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| e.path().is_dir())
        .map(|e| e.file_name().to_string_lossy().to_string())
        .collect()
}

/// Every skill of `from` as `<to>/<name>/SKILL.md`.
fn copy_skills(from: &Path, to: &Path) -> std::io::Result<()> {
    for name in skill_names(from) {
        fs::create_dir_all(to.join(&name))?;
        fs::copy(
            from.join(&name).join("SKILL.md"),
            to.join(&name).join("SKILL.md"),
        )?;
    }
    Ok(())
}

fn copy_commands(from: &Path, to: &Path) -> std::io::Result<()> {
    fs::create_dir_all(to)?;
    for entry in fs::read_dir(from)?.flatten() {
        if entry.file_name().to_string_lossy().ends_with(".md") {
            fs::copy(entry.path(), to.join(entry.file_name()))?;
        }
    }
    Ok(())
}

fn copy_dir(from: &Path, to: &Path) -> std::io::Result<()> {
    fs::create_dir_all(to)?;
    for entry in fs::read_dir(from)?.flatten() {
        let target = to.join(entry.file_name());
        if entry.path().is_dir() {
            copy_dir(&entry.path(), &target)?;
        } else {
            fs::copy(entry.path(), target)?;
        }
    }
    Ok(())
}

/// Every skill that is only Codex's, which OpenCode is shown too: a model is shown skills and not
/// commands, so the instructions the commands carry are skills there.
fn copy_codex_skills(root: &Path, to: &Path) -> std::io::Result<()> {
    let from = root.join("harness/codex/skills");
    for name in skill_names(&from) {
        copy_dir(&from.join(&name), &to.join(&name))?;
    }
    Ok(())
}

struct Made {
    args: Vec<String>,
    env: BTreeMap<String, String>,
}

fn strings(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| s.to_string()).collect()
}

fn text(path: &Path) -> String {
    path.to_string_lossy().to_string()
}

fn claude_session(
    dir: &Path,
    root: &Path,
    hook_binary: Option<&Path>,
    data_dir: &Path,
) -> std::io::Result<Made> {
    let overlay = dir.join("overlay");
    reset_dir(data_dir, &overlay)?;
    copy_skills(&root.join("skills"), &overlay.join(".claude/skills"))?;
    copy_commands(&root.join("commands"), &overlay.join(".claude/commands"))?;
    let mut settings = json!({ "env": { "SYNAPSE_CONTENT_ROOT": text(root) } });
    if let Some(hook) = hook_binary {
        settings["hooks"] =
            render_hooks(&root.join("harness/claude/hooks.json"), &text(hook))?["hooks"].clone();
    }
    let settings_file = dir.join("settings.json");
    fs::write(
        &settings_file,
        serde_json::to_string_pretty(&settings).unwrap_or_default() + "\n",
    )?;
    Ok(Made {
        args: strings(&[
            "--add-dir",
            &text(&overlay),
            "--settings",
            &text(&settings_file),
        ]),
        env: BTreeMap::from([("SYNAPSE_CONTENT_ROOT".into(), text(root))]),
    })
}

/// The trust a person gave this home's hooks, which the new config keeps.
fn trust_blocks(config: &str, hooks_file: &Path) -> String {
    let wanted = format!("[hooks.state.\"{}:", hooks_file.display());
    let mut kept = String::new();
    let mut inside = false;
    for line in config.split_inclusive('\n') {
        if line.starts_with("[hooks.state.\"") {
            inside = line.starts_with(&wanted);
        } else if line.starts_with('[') {
            inside = false;
        }
        if inside {
            kept.push_str(line);
        }
    }
    kept
}

#[cfg(unix)]
fn link_file(from: &Path, to: &Path) -> std::io::Result<()> {
    std::os::unix::fs::symlink(from, to)
}

#[cfg(windows)]
fn link_file(from: &Path, to: &Path) -> std::io::Result<()> {
    fs::copy(from, to).map(|_| ())
}

fn codex_session(
    dir: &Path,
    root: &Path,
    hook_binary: Option<&Path>,
    deps: &InjectDeps,
) -> std::io::Result<Made> {
    fs::create_dir_all(dir)?;
    let real = deps.environment.home.join(".codex");
    // The login of the user's own Codex.
    let auth = dir.join("auth.json");
    let _ = fs::remove_file(&auth);
    if real.join("auth.json").is_file() {
        link_file(&real.join("auth.json"), &auth)?;
    }

    // The user's settings, with the trust given to this home's hooks as it was.
    let hooks_file = dir.join("hooks.json");
    let before = fs::read_to_string(dir.join("config.toml")).unwrap_or_default();
    let users = fs::read_to_string(real.join("config.toml")).unwrap_or_default();
    let kept = trust_blocks(&before, &hooks_file);
    let separator = if users.ends_with('\n') || users.is_empty() {
        ""
    } else {
        "\n"
    };
    let tail = if kept.is_empty() {
        String::new()
    } else {
        format!("\n{kept}")
    };
    fs::write(dir.join("config.toml"), format!("{users}{separator}{tail}"))?;

    let skills = dir.join("skills");
    reset_dir(&deps.data_dir, &skills)?;
    copy_skills(&root.join("skills"), &skills)?;
    copy_codex_skills(root, &skills)?;
    if let Some(hook) = hook_binary {
        let hooks = render_hooks(&root.join("harness/codex/hooks.json"), &text(hook))?;
        fs::write(
            &hooks_file,
            serde_json::to_string_pretty(&hooks).unwrap_or_default() + "\n",
        )?;
    } else {
        let _ = fs::remove_file(&hooks_file);
    }
    Ok(Made {
        args: vec![],
        env: BTreeMap::from([
            ("CODEX_HOME".into(), text(dir)),
            ("SYNAPSE_CONTENT_ROOT".into(), text(root)),
        ]),
    })
}

fn opencode_session(
    dir: &Path,
    root: &Path,
    hook_binary: Option<&Path>,
    data_dir: &Path,
) -> std::io::Result<Made> {
    for sub in ["skill", "command", "plugin"] {
        reset_dir(data_dir, &dir.join(sub))?;
    }
    copy_skills(&root.join("skills"), &dir.join("skill"))?;
    copy_codex_skills(root, &dir.join("skill"))?;
    copy_commands(&root.join("commands"), &dir.join("command"))?;
    if let Some(hook) = hook_binary {
        let template = fs::read_to_string(root.join("harness/opencode/plugin/synapse.js"))?;
        let literal = serde_json::to_string(&slashed(&text(hook))).unwrap_or_default();
        fs::write(
            dir.join("plugin/synapse.js"),
            template.replace("\"__SYNAPSE_HOOK_BIN__\"", &literal),
        )?;
    }
    Ok(Made {
        args: vec![],
        env: BTreeMap::from([
            ("OPENCODE_CONFIG_DIR".into(), text(dir)),
            ("SYNAPSE_CONTENT_ROOT".into(), text(root)),
        ]),
    })
}

/// Plans are made one at a time: each empties and writes again folders that the others write too.
fn one_at_a_time() -> MutexGuard<'static, ()> {
    static PLANNING: Mutex<()> = Mutex::new(());
    PLANNING.lock().unwrap_or_else(PoisonError::into_inner)
}

/// How to start the harness for one session.
pub fn plan_session(harness: Harness, deps: &InjectDeps) -> std::io::Result<SessionPlan> {
    let _turn = one_at_a_time();
    make_session(harness, deps)
}

fn make_session(harness: Harness, deps: &InjectDeps) -> std::io::Result<SessionPlan> {
    let command = command_of(harness).to_string();
    let label = label_of(harness);
    if is_installed(harness, &deps.environment.home) {
        return Ok(SessionPlan {
            command,
            args: vec![],
            env: BTreeMap::new(),
            loaded: false,
            note: String::new(),
        });
    }
    let Some(root) = find_content_root(&deps.environment, &deps.bundled_roots) else {
        return Ok(SessionPlan {
            command,
            args: vec![],
            env: BTreeMap::new(),
            loaded: false,
            note: format!("The Synapse content was not found, so this is {label} as it is."),
        });
    };
    let hook_binary = find_executable(HOOK_NAME, path_variable(&deps.environment));
    let dir = deps.data_dir.join(name_of(harness));
    fs::create_dir_all(&dir)?;
    let made = match harness {
        Harness::Claude => claude_session(&dir, &root, hook_binary.as_deref(), &deps.data_dir)?,
        Harness::Codex => codex_session(&dir, &root, hook_binary.as_deref(), deps)?,
        Harness::Opencode => opencode_session(&dir, &root, hook_binary.as_deref(), &deps.data_dir)?,
    };
    let hooks = if hook_binary.is_none() {
        format!(" Its hooks are not loaded: {HOOK_NAME} was not found.")
    } else {
        String::new()
    };
    let trust = if harness == Harness::Codex && hook_binary.is_some() {
        " Codex asks you to trust the hooks the first time."
    } else {
        ""
    };
    Ok(SessionPlan {
        command,
        args: made.args,
        env: made.env,
        loaded: true,
        note: format!("{hooks}{trust}").trim().to_string(),
    })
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
    let mut plan = make_session(harness, deps)?;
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

    let mut wrapped: Vec<(String, SessionPlan, Option<Tracking>)> = Vec::new();
    for harness in [Harness::Claude, Harness::Codex, Harness::Opencode] {
        let plan = make_session(harness, deps)?;
        // Every harness is wrapped to follow its conversation, whether or not Synapse is loaded into it.
        let tracking = match harness {
            Harness::Claude => Tracking::Claude,
            Harness::Codex => Tracking::Codex,
            Harness::Opencode => Tracking::Opencode,
        };
        wrapped.push((plan.command.clone(), plan, Some(tracking)));
    }
    if wrapped.is_empty() {
        return Ok(plain(""));
    }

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
