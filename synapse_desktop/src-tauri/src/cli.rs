//! Running the Synapse programs: only the subcommands listed here, never a shell.

use crate::environment::{join_paths, program_path, split_paths};
use crate::messages::{AppConfig, CliBinary, CliResult};
use std::collections::BTreeMap;
use std::future::Future;
use std::path::Path;
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};

const MAX_ARGS: usize = 32;
/// `import` names each definition it replaces in an argument of its own.
const MAX_IMPORT_ARGS: usize = 1000;
const MAX_ARG_LENGTH: usize = 4096;
const TIMEOUT: Duration = Duration::from_secs(30);
const MAX_OUTPUT_BYTES: usize = 8 * 1024 * 1024;

/// What `cli` may run. Starting a run is `run.start`, not a subcommand of this.
fn allowed_subcommands(binary: CliBinary) -> &'static [&'static str] {
    match binary {
        CliBinary::SynapsePipeline => &[
            "check",
            "show",
            "definitions",
            "list",
            "info",
            "changes",
            "cleanup",
            "name",
            "export",
            "import",
        ],
        CliBinary::Synapse => &[
            "brain",
            "callers",
            "config",
            "index",
            "personality",
            "projects",
            "schema",
            "vault-check",
            "vault-list",
            "vault-read",
            "vault-search",
            "vault-search-text",
            "vault-links",
            "vault-backlinks",
            "vault-doc-map",
        ],
    }
}

/// A setting's name: capitals, digits and underscores.
fn is_setting_key(text: &str) -> bool {
    let mut chars = text.chars();
    chars.next().is_some_and(|c| c.is_ascii_uppercase())
        && chars.all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == '_')
}

fn is_format(rest: &[String]) -> bool {
    rest.len() == 2 && rest[0] == "--format" && (rest[1] == "json" || rest[1] == "text")
}

/// `config list [--format json|text]`, `config set <KEY> <value>` and `config unset <KEY>`, and
/// nothing else of `synapse config`.
fn refuse_config(args: &[String]) -> Option<String> {
    let action = args.get(1).map(String::as_str);
    let rest = args.get(2..).unwrap_or(&[]);
    let refusal = |text: &str| Some(text.to_string());
    match action {
        Some("list") => {
            if rest.is_empty() || is_format(rest) {
                None
            } else {
                refusal("config list takes only --format json or text")
            }
        }
        Some("set") => {
            if rest.len() == 2 && is_setting_key(&rest[0]) {
                None
            } else {
                refusal("config set takes a setting name and a value")
            }
        }
        Some("unset") => {
            if rest.len() == 1 && is_setting_key(&rest[0]) {
                None
            } else {
                refusal("config unset takes a setting name")
            }
        }
        _ => refusal("config takes list, set or unset"),
    }
}

fn is_field_list(text: &str) -> bool {
    (1..=200).contains(&text.len())
        && text
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | ',' | '-'))
}

/// `projects [list] [--format json|text]` and `projects add <name> <prefix>`, and nothing else.
fn refuse_projects(args: &[String]) -> Option<String> {
    let rest = &args[1..];
    if rest.is_empty() || (rest.len() == 1 && rest[0] == "list") || is_format(rest) {
        return None;
    }
    if rest[0] == "list" && is_format(&rest[1..]) {
        return None;
    }
    if rest[0] == "add" {
        let ok = rest.len() == 3 && plain(rest.get(1), 64) && plain(rest.get(2), 32);
        return if ok {
            None
        } else {
            Some("projects add takes a name and a prefix".into())
        };
    }
    Some("projects takes list or add".into())
}

/// The options of `vault-search` and `vault-check`, each at most once, by name; a flag without a
/// value maps to "". None when an option is unknown, repeated or lacks its value.
fn vault_options<'a>(
    rest: &'a [String],
    takes_value: &[&str],
    flags: &[&str],
) -> Option<BTreeMap<&'a str, &'a str>> {
    let mut options = BTreeMap::new();
    let mut at = 0;
    while at < rest.len() {
        let name = rest[at].as_str();
        if options.contains_key(name) {
            return None;
        }
        if flags.contains(&name) {
            options.insert(name, "");
        } else if takes_value.contains(&name) && at + 1 < rest.len() {
            at += 1;
            options.insert(name, rest[at].as_str());
        } else {
            return None;
        }
        at += 1;
    }
    Some(options)
}

/// `vault-search` in the forms the CLI accepts: a rule on standard input with `--fields`; a view
/// or a report by its id, from its file or from standard input with `--source -`; or the list of
/// views or reports. Each may add `--format json|text`.
fn vault_search_fits(rest: &[String]) -> bool {
    let Some(options) = vault_options(
        rest,
        &["--fields", "--format", "--view", "--report", "--source"],
        &["--views", "--reports"],
    ) else {
        return false;
    };
    if options
        .get("--format")
        .is_some_and(|format| *format != "json" && *format != "text")
    {
        return false;
    }
    let source = options.get("--source").copied();
    if source.is_some_and(|source| source != "-") {
        return false;
    }
    let modes: Vec<&str> = ["--view", "--report", "--views", "--reports"]
        .into_iter()
        .filter(|mode| options.contains_key(mode))
        .collect();
    let fields = options.get("--fields").copied();
    match modes.as_slice() {
        [] => fields.is_some_and(is_field_list) && source.is_none(),
        [mode] if fields.is_none() => match *mode {
            "--view" | "--report" => is_definition_name(options[mode]),
            _ => source.is_none(),
        },
        _ => false,
    }
}

/// `vault-check --format json [--source -]`: the audit as JSON, of the vault or of the view or
/// report text on standard input.
fn vault_check_fits(rest: &[String]) -> bool {
    vault_options(rest, &["--format", "--source"], &[]).is_some_and(|options| {
        options.get("--format") == Some(&"json")
            && options.get("--source").is_none_or(|source| *source == "-")
    })
}

/// The read-only commands of the vault. `vault-list` takes nothing; `vault-search` and
/// `vault-check` take their options; each of the others takes one argument that is not a flag, a
/// note's path or a search.
fn refuse_vault(args: &[String]) -> Option<String> {
    let subcommand = args[0].as_str();
    let rest = &args[1..];
    if subcommand == "vault-list" {
        return if rest.is_empty() {
            None
        } else {
            Some("vault-list takes no arguments".into())
        };
    }
    if subcommand == "vault-search" {
        return if vault_search_fits(rest) {
            None
        } else {
            Some(
                "vault-search takes only --fields, --view or --report with --source -, --views or --reports, and --format json or text"
                    .into(),
            )
        };
    }
    if subcommand == "vault-check" {
        return if vault_check_fits(rest) {
            None
        } else {
            Some("vault-check takes only --format json and --source -".into())
        };
    }
    if rest.len() != 1 || rest[0].starts_with('-') || rest[0].is_empty() {
        return Some(format!(
            "{subcommand} takes one argument that is not a flag"
        ));
    }
    None
}

/// A namespace of the code index, `repo@branch`, which is also the name of a folder. The name of a
/// repository without a remote is that of its folder, so it can hold spaces.
fn is_namespace(text: &str) -> bool {
    !text.starts_with('-')
        && !text
            .chars()
            .any(|c| c.is_control() || c == '/' || c == '\\')
        && text
            .char_indices()
            .any(|(at, c)| c == '@' && at > 0 && at + 1 < text.len())
}

/// What is looked for in a code index: one argument that is not a flag, at most 1024 characters,
/// counted in UTF-16 units as the Node host counts.
fn is_term(text: &str) -> bool {
    !text.is_empty() && !text.starts_with('-') && text.encode_utf16().count() <= 1024
}

fn is_count(text: &str) -> bool {
    (1..=6).contains(&text.len()) && text.bytes().all(|b| b.is_ascii_digit())
}

/// The only forms of `index` and `callers` that run: they read an index that is there. A refresh is
/// `code.refresh`, which has no time limit.
fn refuse_index(args: &[String]) -> Option<String> {
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    let fits = match words.as_slice() {
        [form @ .., "--namespace", namespace] if is_namespace(namespace) => match form {
            ["index", "map", "--json"] => true,
            ["index", "show", key, "--json"] | ["index", "show", key, "--cluster", "--json"] => {
                is_term(key)
            }
            ["index", "find", text, "--limit", count, "--json"] => is_term(text) && is_count(count),
            ["callers", name, "--json", "--limit", count]
            | ["callers", name, "--defs", "--json", "--limit", count] => {
                is_term(name) && is_count(count)
            }
            _ => false,
        },
        _ => false,
    };
    if fits {
        None
    } else {
        Some(
            "of the code index only map, show, find and callers run, with --json and --namespace"
                .into(),
        )
    }
}

/// The name of a definition, such as a pipeline, an agent or a view.
fn is_definition_name(text: &str) -> bool {
    text.starts_with(|c: char| c.is_ascii_alphabetic())
        && text.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
}

/// `export <name> [--out <path>]`. The path is the one the system's save dialog gave the window, so
/// it is absolute and that of a JSON file. The Node host has no `--out`.
fn refuse_export(args: &[String]) -> Option<String> {
    let (name, out) = match &args[1..] {
        [name] => (name, None),
        [name, flag, path] if flag == "--out" => (name, Some(path)),
        _ => return Some("export takes one pipeline name".into()),
    };
    if !is_definition_name(name) {
        return Some("export takes one pipeline name".into());
    }
    if out.is_some_and(|path| !Path::new(path).is_absolute() || !path.ends_with(".json")) {
        return Some("export --out takes an absolute path that ends in .json".into());
    }
    None
}

/// `import - --json [--dry-run] [--replace <name>...]`. The page sends the text of an export, so a
/// file is never read here.
fn refuse_import(args: &[String]) -> Option<String> {
    let words: Vec<&str> = args[1..].iter().map(String::as_str).collect();
    let ["-", given @ ..] = words.as_slice() else {
        return Some("import reads only standard input".into());
    };
    let fits = match given {
        ["--json"] | ["--json", "--dry-run"] => true,
        ["--json", "--dry-run", "--replace", names @ ..] | ["--json", "--replace", names @ ..] => {
            !names.is_empty() && names.iter().all(|name| is_definition_name(name))
        }
        _ => false,
    };
    if fits {
        None
    } else {
        Some("import takes only - and --json, then --dry-run and --replace with names".into())
    }
}

/// A search term or a path: one argument that is not a flag.
fn plain(arg: Option<&String>, max: usize) -> bool {
    arg.is_some_and(|a| !a.is_empty() && !a.starts_with('-') && a.len() <= max)
}

fn name_of(binary: CliBinary) -> &'static str {
    match binary {
        CliBinary::SynapsePipeline => "synapse-pipeline",
        CliBinary::Synapse => "synapse",
    }
}

/// A schema's id: two or more `/`-separated segments of letters, digits, `_` and `-`, as
/// `Is_Safe_Schema_Id` of the CLI has it.
pub fn is_schema_id(text: &str) -> bool {
    let segments: Vec<&str> = text.split('/').collect();
    segments.len() >= 2
        && segments.iter().all(|segment| {
            !segment.is_empty()
                && segment
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
        })
}

/// The kind of a new schema: lower case, digits and `-`, starting with a letter.
fn is_schema_kind(text: &str) -> bool {
    text.starts_with(|c: char| c.is_ascii_lowercase())
        && text
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
}

/// `schema list --json`, `schema show <id> --json`, `schema check - --json` and
/// `schema new <kind> --json`, and nothing else of `synapse schema`.
fn refuse_schema(args: &[String]) -> Option<String> {
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    let fits = match words.as_slice() {
        ["schema", "list", "--json"] | ["schema", "check", "-", "--json"] => true,
        ["schema", "show", id, "--json"] => is_schema_id(id),
        ["schema", "new", kind, "--json"] => is_schema_kind(kind),
        _ => false,
    };
    if fits {
        None
    } else {
        Some("schema takes list, show <id>, check - or new <kind>, each with --json".into())
    }
}

/// The id of an entry of the brain: its letter, a hyphen and 8 lower-case hex digits.
fn is_brain_id(text: &str, letter: char) -> bool {
    text.strip_prefix(letter)
        .and_then(|rest| rest.strip_prefix('-'))
        .is_some_and(|digits| {
            digits.len() == 8
                && digits
                    .bytes()
                    .all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
        })
}

/// A time in UTC, such as `2026-01-31T09:00:00Z`.
fn is_utc_time(text: &str) -> bool {
    let shape = b"0000-00-00T00:00:00Z";
    text.len() == shape.len()
        && text.bytes().zip(shape).all(|(b, s)| match s {
            b'0' => b.is_ascii_digit(),
            _ => b == *s,
        })
}

/// Five forms and nothing else of `synapse brain`: `brain list --format json`,
/// `brain log --since <time> --format json`, `brain pin <fragment>`, `brain unpin <fragment>`
/// and `brain forget <fragment, intention or experience>`.
fn refuse_brain(args: &[String]) -> Option<String> {
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    let fits = match words.as_slice() {
        ["brain", "list", "--format", "json"] => true,
        ["brain", "log", "--since", time, "--format", "json"] => is_utc_time(time),
        ["brain", "pin" | "unpin", id] => is_brain_id(id, 'f'),
        ["brain", "forget", id] => ['f', 'e', 'i'].iter().any(|&kind| is_brain_id(id, kind)),
        _ => false,
    };
    if fits {
        None
    } else {
        Some(
            "brain takes only list with --format json, log with --since <time> and --format json, \
             or pin, unpin or forget with an id"
                .into(),
        )
    }
}

/// `personality show --format json` and nothing else of `synapse personality`: the app only looks.
fn refuse_personality(args: &[String]) -> Option<String> {
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    if words == ["personality", "show", "--format", "json"] {
        None
    } else {
        Some("personality takes only show with --format json".to_string())
    }
}

/// The reason the call is refused, or none when it may run.
pub fn refuse_cli(binary: CliBinary, args: &[String]) -> Option<String> {
    let Some(subcommand) = args.first() else {
        return Some("a subcommand is required".into());
    };
    if !allowed_subcommands(binary).contains(&subcommand.as_str()) {
        return Some(format!("{} {subcommand} is not allowed", name_of(binary)));
    }
    let importing = binary == CliBinary::SynapsePipeline && subcommand == "import";
    let max_args = if importing { MAX_IMPORT_ARGS } else { MAX_ARGS };
    if args.len() > max_args {
        return Some("too many arguments".into());
    }
    if args
        .iter()
        .any(|a| a.chars().count() > MAX_ARG_LENGTH || a.contains('\0'))
    {
        return Some("an argument is too long or holds a NUL".into());
    }
    if binary == CliBinary::SynapsePipeline {
        return match subcommand.as_str() {
            "export" => refuse_export(args),
            "import" => refuse_import(args),
            _ => None,
        };
    }
    match subcommand.as_str() {
        "brain" => refuse_brain(args),
        "personality" => refuse_personality(args),
        "projects" => refuse_projects(args),
        "schema" => refuse_schema(args),
        "index" | "callers" => refuse_index(args),
        s if s.starts_with("vault-") => refuse_vault(args),
        _ => refuse_config(args),
    }
}

/// One run of a program.
#[derive(Clone, Debug)]
pub struct CliRun {
    pub binary: CliBinary,
    pub args: Vec<String>,
    pub stdin: Option<String>,
    pub config: AppConfig,
    /// Variables set after the others, to point the program somewhere else.
    pub env: BTreeMap<String, String>,
    /// The folder to run in, for the commands that work on the repository there.
    pub cwd: Option<String>,
}

impl CliRun {
    /// A run of `binary` with `args`: no stdin, no variables of its own and no working folder.
    pub fn new(binary: CliBinary, args: &[&str], config: AppConfig) -> CliRun {
        CliRun {
            binary,
            args: args.iter().map(|a| a.to_string()).collect(),
            stdin: None,
            config,
            env: BTreeMap::new(),
            cwd: None,
        }
    }
}

/// The environment a Synapse program runs in: the work directory and the definition directories the
/// user set up in the app come before those the process already had, and the variables the user set
/// are over all of it.
pub fn cli_environment(
    base: &BTreeMap<String, String>,
    config: &AppConfig,
) -> BTreeMap<String, String> {
    let mut env = base.clone();
    if let Some(work_dir) = &config.work_dir {
        env.insert("SYNAPSE_WORK_DIR".into(), work_dir.clone());
    }
    if !config.definition_paths.is_empty() {
        let inherited = split_paths(
            base.get("SYNAPSE_PIPELINE_PATH")
                .map(String::as_str)
                .unwrap_or(""),
        );
        let all: Vec<&str> = config
            .definition_paths
            .iter()
            .map(String::as_str)
            .chain(inherited)
            .filter(|p| !p.is_empty())
            .collect();
        env.insert("SYNAPSE_PIPELINE_PATH".into(), join_paths(&all));
    }
    // The variables the user set in the app come last, so that they win.
    for (name, value) in &config.env {
        env.insert(name.clone(), value.clone());
    }
    env
}

type Run = Pin<Box<dyn Future<Output = Result<CliResult, String>> + Send>>;

/// Runs a program and says what it printed. A failure to run it at all is an error; a non-zero exit
/// is a result.
#[derive(Clone)]
pub struct CliRunner(Arc<dyn Fn(CliRun) -> Run + Send + Sync>);

impl CliRunner {
    /// A runner that runs each request with `run`.
    pub fn new<F, Fut>(run: F) -> CliRunner
    where
        F: Fn(CliRun) -> Fut + Send + Sync + 'static,
        Fut: Future<Output = Result<CliResult, String>> + Send + 'static,
    {
        CliRunner(Arc::new(move |request| Box::pin(run(request))))
    }

    /// Runs the request. An error says why the program gave no result; an exit code that is not zero is
    /// in the result.
    pub fn run(&self, request: CliRun) -> Run {
        (self.0)(request)
    }

    /// The runner that starts the programs, looked up on the PATH the run has.
    pub fn system(base: BTreeMap<String, String>) -> CliRunner {
        CliRunner::new(move |request| run_program(base.clone(), request))
    }
}

/// Reads all of `from`, up to `cap` bytes; the flag says the cap was passed, and the read stopped.
async fn read_capped<R: tokio::io::AsyncRead + Unpin>(
    mut from: R,
    cap: usize,
) -> Result<(Vec<u8>, bool), String> {
    let mut kept = Vec::new();
    let mut chunk = [0u8; 16 * 1024];
    loop {
        let read = from.read(&mut chunk).await.map_err(|e| e.to_string())?;
        if read == 0 {
            return Ok((kept, false));
        }
        kept.extend_from_slice(&chunk[..read]);
        if kept.len() > cap {
            return Ok((kept, true));
        }
    }
}

/// What a program printed, as bytes. `too_large` says an output passed its cap, and the program was
/// ended; its code is then -1.
struct RawRun {
    code: i32,
    stdout: Vec<u8>,
    stderr: Vec<u8>,
    too_large: bool,
}

async fn run_raw(
    base: BTreeMap<String, String>,
    request: CliRun,
    stdout_cap: usize,
) -> Result<RawRun, String> {
    let name = name_of(request.binary);
    let mut env = cli_environment(&base, &request.config);
    env.extend(request.env.clone());
    let mut command = tokio::process::Command::new(program_path(name, &env));
    command
        .args(&request.args)
        .env_clear()
        .envs(&env)
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .kill_on_drop(true);
    if let Some(cwd) = &request.cwd {
        command.current_dir(cwd);
    }
    let failed = |why: String| format!("{name} could not be run: {why}");
    let mut child = command.spawn().map_err(|e| failed(e.to_string()))?;
    let mut stdin = child
        .stdin
        .take()
        .ok_or_else(|| failed("no standard input".into()))?;
    let stdout = child
        .stdout
        .take()
        .ok_or_else(|| failed("no standard output".into()))?;
    let stderr = child
        .stderr
        .take()
        .ok_or_else(|| failed("no standard error".into()))?;
    let input = request.stdin.clone().unwrap_or_default();

    let work = async {
        // The input is written and the end of it said, while the output is read.
        let write = async move {
            let _ = stdin.write_all(input.as_bytes()).await;
            drop(stdin);
        };
        let (_, out, err) = tokio::join!(
            write,
            read_capped(stdout, stdout_cap),
            read_capped(stderr, MAX_OUTPUT_BYTES)
        );
        let ((out, out_over), (err, err_over)) = (out?, err?);
        if out_over || err_over {
            let _ = child.kill().await;
            return Ok::<_, String>((None, out, err));
        }
        let status = child.wait().await.map_err(|e| e.to_string())?;
        Ok((Some(status), out, err))
    };
    let (status, stdout, stderr) = match tokio::time::timeout(TIMEOUT, work).await {
        Ok(done) => done.map_err(failed)?,
        Err(_) => return Err(failed("it did not finish in time".into())),
    };
    let Some(status) = status else {
        return Ok(RawRun {
            code: -1,
            stdout,
            stderr,
            too_large: true,
        });
    };
    let Some(code) = status.code() else {
        return Err(failed("it was ended by a signal".into()));
    };
    Ok(RawRun {
        code,
        stdout,
        stderr,
        too_large: false,
    })
}

async fn run_program(base: BTreeMap<String, String>, request: CliRun) -> Result<CliResult, String> {
    let name = name_of(request.binary);
    let raw = run_raw(base, request, MAX_OUTPUT_BYTES).await?;
    if raw.too_large {
        return Err(format!("{name} could not be run: the output is too large"));
    }
    Ok(CliResult {
        code: raw.code,
        stdout: String::from_utf8_lossy(&raw.stdout).to_string(),
        stderr: String::from_utf8_lossy(&raw.stderr).to_string(),
    })
}

/// The most of an image that is read from the vault.
pub const MAX_IMAGE_BYTES: usize = 10 * 1024 * 1024;

/// What a program printed on its standard output, as bytes, and whether it passed the cap of an
/// image.
#[derive(Clone, Debug, PartialEq)]
pub struct CliBytes {
    pub code: i32,
    pub stdout: Vec<u8>,
    pub stderr: String,
    pub too_large: bool,
}

type BytesRun = Pin<Box<dyn Future<Output = Result<CliBytes, String>> + Send>>;

/// Runs a program whose output is bytes, such as an image, kept up to `MAX_IMAGE_BYTES`. A failure
/// to run it at all is an error; a non-zero exit and an output past the cap are results.
#[derive(Clone)]
pub struct CliBytesRunner(Arc<dyn Fn(CliRun) -> BytesRun + Send + Sync>);

impl CliBytesRunner {
    /// A runner that runs each request with `run`.
    pub fn new<F, Fut>(run: F) -> CliBytesRunner
    where
        F: Fn(CliRun) -> Fut + Send + Sync + 'static,
        Fut: Future<Output = Result<CliBytes, String>> + Send + 'static,
    {
        CliBytesRunner(Arc::new(move |request| Box::pin(run(request))))
    }

    /// Runs the request, keeping the output as bytes.
    pub fn run(&self, request: CliRun) -> BytesRun {
        (self.0)(request)
    }

    /// The runner that starts the programs, looked up on the PATH the run has.
    pub fn system(base: BTreeMap<String, String>) -> CliBytesRunner {
        CliBytesRunner::new(move |request| {
            let base = base.clone();
            async move {
                let raw = run_raw(base, request, MAX_IMAGE_BYTES).await?;
                Ok(CliBytes {
                    code: raw.code,
                    stdout: raw.stdout,
                    stderr: String::from_utf8_lossy(&raw.stderr).to_string(),
                    too_large: raw.too_large,
                })
            }
        })
    }
}
