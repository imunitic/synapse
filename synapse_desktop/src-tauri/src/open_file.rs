//! Opening one version of an image in the system's default application for it. A version that is in
//! a commit is written to a temporary file outside the repository, which is left for the
//! application. This is `server/open-file.ts` for the Rust host.

use crate::changes::{find_version, write_blob, FileVersion};
use crate::dispatch::HostError;
use crate::environment::program_path;
use std::collections::BTreeMap;
use std::ffi::OsString;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::process::Stdio;
use std::sync::Arc;
use std::time::Duration;

type OpenRun = Pin<Box<dyn Future<Output = Result<(), String>> + Send>>;

/// Opens the file at an absolute path, or says why it could not.
#[derive(Clone)]
pub struct Opener(Arc<dyn Fn(PathBuf) -> OpenRun + Send + Sync>);

impl Opener {
    /// An opener that opens each file with `open`.
    pub fn new<F, Fut>(open: F) -> Opener
    where
        F: Fn(PathBuf) -> Fut + Send + Sync + 'static,
        Fut: Future<Output = Result<(), String>> + Send + 'static,
    {
        Opener(Arc::new(move |path| Box::pin(open(path))))
    }

    /// Opens the file at `path` in its application.
    pub fn open(&self, path: PathBuf) -> OpenRun {
        (self.0)(path)
    }

    /// The system's own opener, run in the environment `env`.
    pub fn system(env: BTreeMap<String, String>) -> Opener {
        Opener::new(move |path| {
            let command = open_command(std::env::consts::OS, &path, &env);
            let env = env.clone();
            async move { run_opener(command, env, OPEN_WAIT).await }
        })
    }
}

/// The program that opens a file, and how to read what it answers.
#[derive(Debug, Clone, PartialEq)]
pub struct OpenCommand {
    pub file: String,
    pub args: Vec<OsString>,
    /// The arguments go to a Windows program as they are written here.
    pub verbatim: bool,
    /// The program's exit code says whether it opened the file.
    pub exit_tells: bool,
}

/// The system's own opener on `os`, named as `std::env::consts::OS` names it, started with no
/// command line interpreter.
pub fn open_command(os: &str, path: &Path, env: &BTreeMap<String, String>) -> OpenCommand {
    if os == "windows" {
        // Explorer splits an unquoted argument at a comma, and no Windows name holds a quote. It is
        // named by its full path so that none beside the host is run, and exits with 1 when it
        // works. The name of a variable has no case on Windows.
        let system = env
            .iter()
            .find(|(name, _)| name.eq_ignore_ascii_case("SystemRoot"))
            .map_or("C:\\Windows", |(_, value)| value);
        let mut quoted = OsString::from("\"");
        quoted.push(path);
        quoted.push("\"");
        return OpenCommand {
            file: format!("{}\\explorer.exe", system.trim_end_matches('\\')),
            args: vec![quoted],
            verbatim: true,
            exit_tells: false,
        };
    }
    let file = if os == "macos" { "open" } else { "xdg-open" };
    OpenCommand {
        file: file.to_string(),
        args: vec![path.into()],
        verbatim: false,
        exit_tells: true,
    }
}

/// An opener still running after this long is taken to have opened the file: `xdg-open` may last as
/// long as the application it starts.
const OPEN_WAIT: Duration = Duration::from_secs(5);

/// Runs the opening program and waits at most `wait` for it; a program that is still running then
/// counts as having opened the file.
pub async fn run_opener(
    request: OpenCommand,
    env: BTreeMap<String, String>,
    wait: Duration,
) -> Result<(), String> {
    let mut command = tokio::process::Command::new(program_path(&request.file, &env));
    command
        .env_clear()
        .envs(&env)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    for arg in &request.args {
        if request.verbatim {
            command.raw_arg(arg);
        } else {
            command.arg(arg);
        }
    }
    #[cfg(not(windows))]
    command.args(&request.args);
    // The application it starts does not end with the host.
    #[cfg(unix)]
    command.process_group(0);
    let mut child = command
        .spawn()
        .map_err(|e| format!("{} could not be run: {e}", request.file))?;
    // Waited for on its own task, so that one that outlasts the wait is still reaped.
    let ended = tokio::spawn(async move { child.wait().await });
    let Ok(ended) = tokio::time::timeout(wait, ended).await else {
        return Ok(());
    };
    let status = ended
        .map_err(|e| e.to_string())?
        .map_err(|e| e.to_string())?;
    if status.success() || !request.exit_tells {
        return Ok(());
    }
    let code = status
        .code()
        .map_or_else(|| "a signal".to_string(), |code| code.to_string());
    Err(format!("{} ended with {code}", request.file))
}

/// What is opened outside the app. An SVG is not: an application that opens one may run its scripts.
fn is_openable(path: &str) -> bool {
    path.rsplit_once('.').is_some_and(|(_, end)| {
        matches!(
            end.to_ascii_lowercase().as_str(),
            "png" | "jpg" | "jpeg" | "gif" | "webp"
        )
    })
}

async fn open(opener: &Opener, file: PathBuf) -> Result<(), HostError> {
    opener
        .open(file)
        .await
        .map_err(|why| HostError::unavailable(format!("the file could not be opened: {why}")))
}

/// A new folder of the system's temporary directory, for this user alone. It is removed when it is
/// dropped without having been kept.
fn scratch_folder() -> Result<tempfile::TempDir, HostError> {
    let mut builder = tempfile::Builder::new();
    builder.prefix("synapse-open-");
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        builder.permissions(std::fs::Permissions::from_mode(0o700));
    }
    builder
        .tempdir()
        .map_err(|e| HostError::internal(e.to_string()))
}

/// Opens one version of a file, named as for reading it.
pub async fn open_changed_file(
    opener: &Opener,
    folder: &Path,
    path: &str,
    at: Option<&str>,
    parent: bool,
) -> Result<(), HostError> {
    if !is_openable(path) {
        return Err(HostError::bad_request(
            "only a PNG, JPEG, GIF or WebP image can be opened",
        ));
    }
    match find_version(folder, path, at, parent).await? {
        // Without the `\\?\` of a resolved Windows path, which not every application takes.
        FileVersion::Disk { file, .. } => open(opener, dunce::simplified(&file).into()).await,
        FileVersion::Object { root, blob, .. } => {
            let scratch = scratch_folder()?;
            let name = path.rsplit('/').next().unwrap_or(path);
            let copy = scratch.path().join(name);
            write_blob(&root, &blob, &copy).await?;
            open(opener, copy).await?;
            let _ = scratch.keep();
            Ok(())
        }
    }
}
