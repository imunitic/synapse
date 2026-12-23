//! Runs of a pipeline: starting one, continuing one, stopping it, and asking it about itself over its
//! socket. The host draws a new run's id and gives it to `synapse-pipeline run --id`, so the run is known by its id from
//! the start: its record folder, named by the id, is made as the run begins.

use crate::cli::cli_environment;
use crate::environment::program_path;
use crate::home_cards::is_card_records;
use crate::messages::{AppConfig, RunAnswer, RunRequest};
use crate::status::{run_environment, LoginEnvironment};
use serde_json::Value;
use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

const POLL: Duration = Duration::from_millis(50);
const FIND_TIMEOUT: Duration = Duration::from_secs(10);
const MAX_STDERR_BYTES: usize = 8192;

/// The run was not started here, so it is not this app's to stop.
#[derive(Debug, PartialEq)]
pub struct NotStartedHere;

/// The run did not start, with why.
#[derive(Debug, PartialEq)]
pub struct RunNotStarted(pub String);

/// What a person tells a waiting run: text, or to take the edge it waits on.
#[derive(Debug, Clone, PartialEq)]
pub enum RunReply {
    Text(String),
    Take,
}

/// Why a command that tells a run something did not: it refused, saying why on standard error, or
/// could not be run.
#[derive(Debug, PartialEq)]
pub enum CommandError {
    Refused(String),
    NotRun(String),
}

/// What a run's record says: whether it has ended, and the execution id of the run that started
/// it. A record that is missing, unreadable or still `running` has not ended.
fn record_of(record: &Path) -> (bool, Option<String>) {
    let json = std::fs::read_to_string(record.join("execution.json"))
        .ok()
        .and_then(|text| serde_json::from_str::<serde_json::Value>(&text).ok());
    let Some(json) = json else {
        return (false, None);
    };
    let ended = json
        .get("status")
        .and_then(|s| s.as_str())
        .is_some_and(|status| status == "completed" || status == "failed");
    let parent = json
        .get("parent")
        .and_then(|p| p.get("execution"))
        .and_then(|e| e.as_str())
        .map(str::to_owned);
    (ended, parent)
}

/// Removes the ended runs in `<records>/pipelines` except the run `keep` and the child runs below
/// it (a run whose parent, followed up the line, is `keep`), so that the kept run's links to its
/// children still open. A missing folder holds none, and a run that is going on is left alone.
fn remove_other_runs(records: &Path, keep: &str) {
    let Ok(entries) = std::fs::read_dir(records.join("pipelines")) else {
        return;
    };
    let found: std::collections::HashMap<String, (PathBuf, bool, Option<String>)> = entries
        .flatten()
        .filter(|entry| entry.path().is_dir() && !entry.path().is_symlink())
        .map(|entry| {
            let path = entry.path();
            let (ended, parent) = record_of(&path);
            (
                entry.file_name().to_string_lossy().into_owned(),
                (path, ended, parent),
            )
        })
        .collect();
    let below = |name: &str| {
        let mut seen = std::collections::HashSet::new();
        let mut at = Some(name.to_owned());
        while let Some(name) = at {
            if name == keep {
                return true;
            }
            if !seen.insert(name.clone()) {
                return false;
            }
            at = found.get(&name).and_then(|(_, _, parent)| parent.clone());
        }
        false
    };
    for (name, (path, ended, _)) in &found {
        if *ended && !below(name) {
            let _ = std::fs::remove_dir_all(path);
        }
    }
}

fn draw_id() -> String {
    let mut bytes = [0u8; 4];
    getrandom::fill(&mut bytes).expect("the system gives random bytes");
    format!(
        "exec-{}",
        bytes.iter().map(|b| format!("{b:02x}")).collect::<String>()
    )
}

/// Ends the process and everything it started. The `synapse-pipeline` that is on PATH after an npm
/// install is a shim that runs the real binary as its child and passes no signal on, so killing the
/// shim alone leaves the run going. A process that leads no process group, such as a child run in
/// its parent's group, is ended with every process below it, read from `ps`, so that its agent does
/// not go on alone. An id of 1 or less is never signalled: -1 would reach every process of the user,
/// and 0 this app's own group.
pub(crate) fn kill_tree(pid: u32) {
    if pid <= 1 || pid > i32::MAX as u32 {
        return;
    }
    #[cfg(windows)]
    {
        let _ = std::process::Command::new("taskkill")
            .args(["/pid", &pid.to_string(), "/T", "/F"])
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn();
    }
    #[cfg(unix)]
    {
        // SAFETY: `kill` takes no pointers; a process group that is gone is an error, not a fault.
        if unsafe { libc::kill(-(pid as i32), libc::SIGTERM) } == 0 {
            return;
        }
        // Read before the process ends, as its children are then no longer its own.
        let below = descendants_of(pid);
        for each in std::iter::once(pid).chain(below) {
            // SAFETY: as above.
            unsafe {
                libc::kill(each as i32, libc::SIGTERM);
            }
        }
    }
}

/// The processes below `pid`, its children and theirs, from `ps`; none when `ps` cannot be read.
#[cfg(unix)]
fn descendants_of(pid: u32) -> Vec<u32> {
    let Ok(listed) = std::process::Command::new("ps")
        .args(["-A", "-o", "pid=,ppid="])
        .stderr(std::process::Stdio::null())
        .output()
    else {
        return Vec::new();
    };
    if !listed.status.success() {
        return Vec::new();
    }
    let mut children_of: HashMap<u32, Vec<u32>> = HashMap::new();
    for line in String::from_utf8_lossy(&listed.stdout).lines() {
        let mut fields = line.split_whitespace().map(str::parse::<u32>);
        if let (Some(Ok(child)), Some(Ok(parent))) = (fields.next(), fields.next()) {
            children_of.entry(parent).or_default().push(child);
        }
    }
    let mut found: Vec<u32> = Vec::new();
    let mut queue = vec![pid];
    while let Some(next) = queue.pop() {
        for &child in children_of
            .get(&next)
            .map(Vec::as_slice)
            .unwrap_or_default()
        {
            if child <= 1 || child == pid || found.contains(&child) {
                continue;
            }
            found.push(child);
            queue.push(child);
        }
    }
    found
}

/// The process id of a child run that its record says is still going: a record with a `parent`
/// object, a `pid` above 1 and the status `running`. Any other run, a top-level one included, has
/// none, so it is never stopped by its process id.
fn running_child_pid(record: &Path) -> Option<u32> {
    let text = std::fs::read_to_string(record.join("execution.json")).ok()?;
    let json = serde_json::from_str::<Value>(&text).ok()?;
    if !json.get("parent")?.is_object() || json.get("status")?.as_str()? != "running" {
        return None;
    }
    json.get("pid")?
        .as_u64()
        .and_then(|pid| u32::try_from(pid).ok())
        .filter(|&pid| pid > 1 && pid <= i32::MAX as u32)
}

/// The folders of the runs' records in the work directory: its own `pipelines` and the `pipelines`
/// of each Home card's records folder, where a card's run and its child runs are recorded.
pub fn runs_folders(work_dir: &Path) -> Vec<PathBuf> {
    let mut folders = vec![work_dir.join("pipelines")];
    if let Ok(entries) = std::fs::read_dir(work_dir.join("home-records")) {
        let mut cards: Vec<PathBuf> = entries
            .flatten()
            .map(|entry| entry.path())
            .filter(|records| records.is_dir() && is_card_records(work_dir, records))
            .collect();
        cards.sort();
        folders.extend(cards.into_iter().map(|records| records.join("pipelines")));
    }
    folders
}

/// Stops a child run this host did not start, one another run started for a pipeline step: the
/// first of `folders` (folders of runs' records) that holds its record is read, and the run is
/// stopped only when the record has a parent, a process id and says it is running, and the run
/// answers on its socket. A record a run left behind when it was killed can name an id the system
/// has since given to another process, which is then left alone. Otherwise `NotStartedHere`.
pub async fn stop_child_run(execution_id: &str, folders: &[PathBuf]) -> Result<(), NotStartedHere> {
    for folder in folders {
        let Some(pid) = running_child_pid(&folder.join(execution_id)) else {
            continue;
        };
        let path = socket_path(folder, execution_id, cfg!(windows));
        let listening = matches!(ask_run(&path, &RunRequest::Info).await, Ok(answer) if answer.ok);
        if !listening {
            break;
        }
        kill_tree(pid);
        return Ok(());
    }
    Err(NotStartedHere)
}

/// Whether the events in `path` have a `run.continued` after their first `known` bytes.
fn went_on(path: &Path, known: usize) -> bool {
    let events = std::fs::read(path).unwrap_or_default();
    String::from_utf8_lossy(events.get(known..).unwrap_or_default())
        .lines()
        .filter_map(|line| serde_json::from_str::<Value>(line).ok())
        .any(|event| event.get("kind").and_then(Value::as_str) == Some("run.continued"))
}

/// What a program that is started for a run is given.
struct Launch<'a> {
    args: Vec<&'a str>,
    folder: &'a Path,
    config: &'a AppConfig,
    /// The folder the run's record is under.
    records: &'a str,
    /// Written to the standard input; `None` gives the program none.
    input: Option<String>,
    /// Called when the program ended well.
    on_success: Option<Box<dyn FnOnce() + Send>>,
}

/// Why a program that was started for a run did not begin it: it could not be run, or it ended first
/// or took too long, with what it said on standard error.
enum LaunchError {
    NotRun(String),
    Ended(String),
}

/// Starts runs of `binary` and stops the ones it started.
#[derive(Clone)]
pub struct RunStarter {
    binary: String,
    base_env: BTreeMap<String, String>,
    login_environment: Option<LoginEnvironment>,
    children: Arc<Mutex<HashMap<String, u32>>>,
}

impl RunStarter {
    /// `binary` is looked up on PATH unless it is a path.
    pub fn new(binary: &str, base_env: BTreeMap<String, String>) -> RunStarter {
        RunStarter {
            binary: binary.into(),
            base_env,
            login_environment: None,
            children: Arc::new(Mutex::new(HashMap::new())),
        }
    }

    /// The same starter, which gives each run what the user's start-up files export, such as the
    /// token of a server its agents use: an app opened from Finder or the Dock has none of it. It is
    /// read for each run, so a change to those files reaches the next one.
    pub fn with_login_environment(mut self, login: LoginEnvironment) -> RunStarter {
        self.login_environment = Some(login);
        self
    }

    /// The folder a run given `folder` works in: a missing or blank one is the home folder of the
    /// starter's environment (`HOME`, or `USERPROFILE` on Windows); one that is not absolute is
    /// refused, so that it never resolves against the app's own folder; one that is not a directory
    /// is refused.
    pub fn folder(&self, folder: Option<&str>) -> Result<PathBuf, RunNotStarted> {
        let folder = match folder.filter(|given| !given.trim().is_empty()) {
            Some(given) if !Path::new(given).is_absolute() => {
                return Err(RunNotStarted(format!(
                    "the folder {given} is not an absolute path"
                )))
            }
            Some(given) => PathBuf::from(given),
            None => self
                .base_env
                .get("HOME")
                .or_else(|| self.base_env.get("USERPROFILE"))
                .map(PathBuf::from)
                .unwrap_or_default(),
        };
        if folder.is_dir() {
            Ok(folder)
        } else {
            Err(RunNotStarted(format!(
                "the folder {} does not exist",
                folder.display()
            )))
        }
    }

    /// Starts a run that works in `folder`, as `folder` resolves it. A run given `records` is a Home
    /// card's: nobody watches it, so it is unattended, and does not wait for an answer.
    pub async fn start(
        &self,
        pipeline: &str,
        input: &Value,
        config: &AppConfig,
        folder: Option<&str>,
        run_name: Option<&str>,
        records: Option<&str>,
    ) -> Result<String, RunNotStarted> {
        let work_dir = config
            .work_dir
            .as_ref()
            .ok_or_else(|| RunNotStarted("no work directory is set".into()))?;
        let folder = self.folder(folder)?;
        if let Some(records) = records {
            if !is_card_records(Path::new(work_dir), Path::new(records)) {
                return Err(RunNotStarted(format!(
                    "{records} is not a card's records folder"
                )));
            }
        }
        let id = draw_id();
        let record = Path::new(records.unwrap_or(work_dir))
            .join("pipelines")
            .join(&id);

        let mut args = vec!["run", pipeline, "--input", "-", "--id", &id];
        if let Some(name) = run_name {
            args.extend(["--name", name]);
        }
        if records.is_some() {
            args.push("--unattended");
        }
        let card = records.map(|records| (PathBuf::from(records), id.clone()));
        let launch = Launch {
            args,
            folder: &folder,
            config,
            records: records.unwrap_or(work_dir),
            input: Some(input.to_string()),
            // A card keeps only its last completed run: the run that ended well replaces the others.
            on_success: card.map(|(records, kept)| {
                Box::new(move || remove_other_runs(&records, &kept)) as Box<dyn FnOnce() + Send>
            }),
        };
        // The run makes its record folder as it begins; a run that is refused exits without making it,
        // and says why on standard error.
        match self.launch(&id, launch, || record.is_dir()).await {
            Ok(()) => Ok(id),
            Err(LaunchError::Ended(said)) if said.is_empty() => {
                Err(RunNotStarted("the run left no record".into()))
            }
            Err(LaunchError::NotRun(why) | LaunchError::Ended(why)) => Err(RunNotStarted(why)),
        }
    }

    /// Goes on with a run that failed or was interrupted: runs `run --continue <id>`, without a
    /// terminal, and returns once its events say that it goes on. It is then a run this app started. A
    /// run that cannot be continued is `Refused`, with what the program said.
    pub async fn continue_run(
        &self,
        execution_id: &str,
        config: &AppConfig,
    ) -> Result<(), CommandError> {
        let work_dir = config
            .work_dir
            .as_ref()
            .ok_or_else(|| CommandError::NotRun("no work directory is set".into()))?;
        // The run works in the folder its record names.
        let folder = self
            .folder(None)
            .map_err(|error| CommandError::NotRun(error.0))?;
        let events = Path::new(work_dir)
            .join("pipelines")
            .join(execution_id)
            .join("events.jsonl");
        let known = std::fs::metadata(&events).map_or(0, |held| held.len() as usize);
        let launch = Launch {
            args: vec!["run", "--continue", execution_id],
            folder: &folder,
            config,
            records: work_dir,
            input: None,
            on_success: None,
        };
        match self
            .launch(execution_id, launch, || went_on(&events, known))
            .await
        {
            Ok(()) => Ok(()),
            Err(LaunchError::NotRun(why)) => Err(CommandError::NotRun(why)),
            Err(LaunchError::Ended(said)) if said.is_empty() => {
                Err(CommandError::Refused("the run did not go on".into()))
            }
            Err(LaunchError::Ended(said)) => Err(CommandError::Refused(said)),
        }
    }

    /// Starts the program for the run `id` and waits until `begun` says the run has begun, which
    /// makes it a run this app started.
    async fn launch(
        &self,
        id: &str,
        run: Launch<'_>,
        begun: impl Fn() -> bool,
    ) -> Result<(), LaunchError> {
        let captured = match &self.login_environment {
            Some(login) => {
                let captured = login.read().await;
                if captured.is_none() && !cfg!(windows) {
                    eprintln!(
                        "run {id}: the login shell did not answer, so the run starts without what your start-up files export"
                    );
                }
                captured
            }
            None => None,
        };
        let mut env = cli_environment(
            &run_environment(captured.as_ref(), &self.base_env),
            run.config,
        );
        // Always said, so that one the user's start-up files export does not move the record.
        env.insert("SYNAPSE_PIPELINE_WORK_DIR".into(), run.records.into());
        let mut command = tokio::process::Command::new(program_path(&self.binary, &env));
        command
            .args(&run.args)
            .current_dir(run.folder)
            .env_clear()
            .envs(env)
            .stdin(if run.input.is_some() {
                std::process::Stdio::piped()
            } else {
                std::process::Stdio::null()
            })
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::piped())
            .kill_on_drop(false);
        // Its own process group, so that stop can end the whole tree.
        #[cfg(unix)]
        command.process_group(0);
        let mut child = command
            .spawn()
            .map_err(|_| LaunchError::NotRun(format!("{} could not be run", self.binary)))?;
        let pid = child.id();

        let stderr = Arc::new(Mutex::new(String::new()));
        if let Some(mut out) = child.stderr.take() {
            let kept = stderr.clone();
            tokio::spawn(async move {
                let mut chunk = [0u8; 1024];
                while let Ok(n) = out.read(&mut chunk).await {
                    if n == 0 {
                        break;
                    }
                    let mut text = kept.lock().unwrap();
                    if text.len() < MAX_STDERR_BYTES {
                        text.push_str(&String::from_utf8_lossy(&chunk[..n]));
                    }
                }
            });
        }
        if let (Some(mut stdin), Some(text)) = (child.stdin.take(), run.input) {
            tokio::spawn(async move {
                let _ = stdin.write_all(text.as_bytes()).await;
                // Closing it says the input is all there is.
                drop(stdin);
            });
        }
        let exited = Arc::new(AtomicBool::new(false));
        let (done, children, run_id) = (exited.clone(), self.children.clone(), id.to_owned());
        let on_success = run.on_success;
        tokio::spawn(async move {
            let status = child.wait().await;
            if let (Ok(status), Some(on_success)) = (status, on_success) {
                if status.success() {
                    on_success();
                }
            }
            done.store(true, Ordering::SeqCst);
            let mut children = children.lock().unwrap();
            // The same run may have been continued since, by another program.
            if children.get(&run_id).copied() == pid {
                children.remove(&run_id);
            }
        });

        let deadline = Instant::now() + FIND_TIMEOUT;
        loop {
            // Read first: a run that begins and ends while it is looked for has begun.
            let over = exited.load(Ordering::SeqCst) || Instant::now() > deadline;
            if begun() {
                let mut children = self.children.lock().unwrap();
                if let Some(pid) = pid.filter(|_| !exited.load(Ordering::SeqCst)) {
                    children.insert(id.to_owned(), pid);
                }
                return Ok(());
            }
            if over {
                if let Some(pid) = pid {
                    kill_tree(pid);
                }
                // What the program printed may still be on its way out.
                tokio::time::sleep(POLL).await;
                let said = stderr.lock().unwrap().trim().to_string();
                return Err(LaunchError::Ended(said));
            }
            tokio::time::sleep(POLL).await;
        }
    }

    /// Stops a run this app started, and what it started; a run it did not start is
    /// `NotStartedHere` (see `stop_child_run`).
    pub fn stop(&self, execution_id: &str) -> Result<(), NotStartedHere> {
        let pid = self
            .children
            .lock()
            .unwrap()
            .get(execution_id)
            .copied()
            .ok_or(NotStartedHere)?;
        kill_tree(pid);
        Ok(())
    }

    /// Answers a run that waits without a terminal, or tells it to take its edge: runs
    /// `answer <id> -- <text>` or `answer <id> --take`.
    pub async fn answer_run(
        &self,
        execution_id: &str,
        answer: &RunReply,
        config: &AppConfig,
    ) -> Result<(), CommandError> {
        // `--` keeps a text that is `--take` a text.
        let last: &[&str] = match answer {
            RunReply::Text(text) => &["--", text.as_str()],
            RunReply::Take => &["--take"],
        };
        self.tell_run("answer", execution_id, last, config).await
    }

    /// Holds a run before its next step: runs `pause <id>`.
    pub async fn pause_run(
        &self,
        execution_id: &str,
        config: &AppConfig,
    ) -> Result<(), CommandError> {
        self.tell_run("pause", execution_id, &[], config).await
    }

    /// Lets a paused run go on: runs `resume <id>`.
    pub async fn resume_run(
        &self,
        execution_id: &str,
        config: &AppConfig,
    ) -> Result<(), CommandError> {
        self.tell_run("resume", execution_id, &[], config).await
    }

    /// Runs a command that tells a run something through its record, and waits for it to end. The
    /// command finds the record in the work directory of `config`.
    async fn tell_run(
        &self,
        command: &str,
        execution_id: &str,
        last: &[&str],
        config: &AppConfig,
    ) -> Result<(), CommandError> {
        let env = cli_environment(&self.base_env, config);
        let output = tokio::process::Command::new(program_path(&self.binary, &env))
            .args([command, execution_id])
            .args(last)
            .env_clear()
            .envs(env)
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::piped())
            .output()
            .await
            .map_err(|_| CommandError::NotRun(format!("{} could not be run", self.binary)))?;
        if output.status.success() {
            return Ok(());
        }
        let said = String::from_utf8_lossy(&output.stderr).trim().to_string();
        Err(CommandError::Refused(if said.is_empty() {
            format!("{} {command} ended with {}", self.binary, output.status)
        } else {
            said
        }))
    }

    /// Stops every run this app started, and what each started. Runs started outside the app are
    /// never in `children`, so they are left alone.
    pub fn stop_all(&self) {
        let pids: Vec<u32> = self.children.lock().unwrap().values().copied().collect();
        for pid in pids {
            kill_tree(pid);
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Asking a run about itself
// ---------------------------------------------------------------------------------------------

const ASK_TIMEOUT: Duration = Duration::from_secs(3);
const MAX_ANSWER_BYTES: usize = 2 * 1024 * 1024;

/// The longest path a run's socket is given, with room to spare under the limit of a Unix socket's
/// path (`sun_path`: 104 bytes on macOS, 108 on Linux).
pub const MAX_SOCKET_PATH: usize = 100;

/// The 64-bit FNV-1a hash of `bytes`, as 16 lowercase hex digits.
pub fn fnv1a_64_hex(bytes: &[u8]) -> String {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in bytes {
        hash = (hash ^ u64::from(*byte)).wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{hash:016x}")
}

/// The folder that holds the sockets whose paths would be too long: `/tmp/synapse-pipeline-<uid>`.
pub fn short_socket_folder(uid: u32) -> PathBuf {
    PathBuf::from(format!("/tmp/synapse-pipeline-{uid}"))
}

fn path_bytes(path: &Path) -> Vec<u8> {
    #[cfg(unix)]
    {
        use std::os::unix::ffi::OsStrExt;
        path.as_os_str().as_bytes().to_vec()
    }
    #[cfg(not(unix))]
    {
        path.to_string_lossy().as_bytes().to_vec()
    }
}

/// Where the run whose record folder is `record_folder` listens: `execution.sock` in that folder when
/// the path fits, else in `short_socket_folder(uid)`, named by the hash of the folder. The same rule
/// as `synapse-pipeline`'s `Synapse.Pipeline.Socket_Paths` and the Node host's `run-socket.ts`; the
/// three must give the same path, byte for byte.
pub fn socket_endpoint(record_folder: &Path, uid: u32) -> PathBuf {
    let in_record = record_folder.join("execution.sock");
    if path_bytes(&in_record).len() <= MAX_SOCKET_PATH {
        in_record
    } else {
        short_socket_folder(uid).join(format!("{}.sock", fnv1a_64_hex(&path_bytes(record_folder))))
    }
}

fn current_uid() -> u32 {
    #[cfg(unix)]
    {
        // SAFETY: getuid takes nothing and cannot fail.
        unsafe { libc::getuid() }
    }
    #[cfg(not(unix))]
    {
        0
    }
}

/// Where the run listens: by `socket_endpoint`, or a named pipe on Windows. The record folder is
/// resolved with realpath(3), which `canonicalize` calls, so that the hash is of the path as it is
/// on disk, with links resolved and each name in its own case, as `synapse-pipeline` hashes it.
pub fn socket_path(records_dir: &Path, execution_id: &str, windows: bool) -> PathBuf {
    if windows {
        return PathBuf::from(format!("\\\\.\\pipe\\synapse-pipeline-{execution_id}"));
    }
    let folder = records_dir.join(execution_id);
    let real = std::fs::canonicalize(&folder).unwrap_or(folder);
    socket_endpoint(&real, current_uid())
}

/// Whether `folder` is one only this user can use: a directory, not a symbolic link, owned by this
/// user, with no permissions for anyone else. A socket in the short folder is connected to only then:
/// the folder is in `/tmp`, where another user could have made it to answer in a run's place.
#[cfg(unix)]
pub fn is_private_folder(folder: &Path, uid: u32) -> bool {
    use std::os::unix::fs::MetadataExt;
    match std::fs::symlink_metadata(folder) {
        Ok(meta) => meta.is_dir() && meta.uid() == uid && meta.mode() & 0o077 == 0,
        Err(_) => false,
    }
}

/// Nothing answers: the run is over, or it died.
#[derive(Debug, PartialEq)]
pub struct NotListening(pub String);

/// The ways asking can fail.
#[derive(Debug, PartialEq)]
pub enum AskError {
    NotListening(NotListening),
    /// It answered, with what is not an answer.
    Unreadable(String),
}

async fn exchange<S: tokio::io::AsyncRead + tokio::io::AsyncWrite + Unpin>(
    mut stream: S,
    line: &str,
) -> Result<Vec<u8>, AskError> {
    stream
        .write_all(line.as_bytes())
        .await
        .map_err(|e| AskError::NotListening(NotListening(e.to_string())))?;
    let mut kept = Vec::new();
    let mut chunk = [0u8; 16 * 1024];
    loop {
        let n = stream
            .read(&mut chunk)
            .await
            .map_err(|e| AskError::NotListening(NotListening(e.to_string())))?;
        if n == 0 {
            return Ok(kept);
        }
        kept.extend_from_slice(&chunk[..n]);
        if kept.len() > MAX_ANSWER_BYTES {
            return Err(AskError::Unreadable("the answer is too large".into()));
        }
    }
}

/// One request, one answer: the request is a JSON line, the answer is JSON ended by the end of the
/// connection.
pub async fn ask_run(path: &Path, request: &RunRequest) -> Result<RunAnswer, AskError> {
    let line = format!("{}\n", serde_json::to_string(request).unwrap_or_default());
    let not_listening = |why: String| AskError::NotListening(NotListening(why));
    #[cfg(unix)]
    {
        let uid = current_uid();
        let short = short_socket_folder(uid);
        if path.parent() == Some(short.as_path()) && !is_private_folder(&short, uid) {
            return Err(not_listening(format!(
                "{} is not a folder only this user can use",
                short.display()
            )));
        }
    }
    let work = async {
        #[cfg(unix)]
        let stream = tokio::net::UnixStream::connect(path)
            .await
            .map_err(|e| not_listening(e.to_string()))?;
        #[cfg(windows)]
        let stream = tokio::net::windows::named_pipe::ClientOptions::new()
            .open(path)
            .map_err(|e| not_listening(e.to_string()))?;
        exchange(stream, &line).await
    };
    let bytes = tokio::time::timeout(ASK_TIMEOUT, work)
        .await
        .map_err(|_| not_listening("the run did not answer in time".into()))??;
    serde_json::from_slice::<RunAnswer>(&bytes)
        .map_err(|_| AskError::Unreadable("the run sent an answer that is not JSON".into()))
}
