//! How much of each harness's limit is used, or what it has cost today, as the host reads it and
//! publishes it on the `usage` topic. The same shape as `shared/usage.ts`. The usage is read every 5
//! minutes while a client watches, and nothing is read while none is subscribed; a provider that
//! read well once and then fails keeps its figures, marked `Stale`. The Node host does the same in
//! `server/usage.ts`. Each harness says how its usage is read in its module under `harness/`.

use crate::environment::{Environment, NO_BRAIN};
use crate::harness::parts::{HarnessParts, Pending, UsageHost};
use crate::harness::HARNESS_PARTS;
use crate::login_path::{resolve_path, Source, LIMIT};
use crate::messages::Harness;
use crate::status::{find_executable, LoginPath};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime};
use tokio::io::AsyncReadExt;

/// `Ok`: read just now. `Stale`: the last good figures, kept after a read failed. The other three
/// say why there is no figure at all.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum UsageState {
    Ok,
    Stale,
    NotSignedIn,
    Unavailable,
    NotInstalled,
}

/// One limit of a harness: a session, a week, the 5 hours of Codex.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct UsageWindow {
    pub name: String,
    pub percent: f64,
    /// ISO 8601 UTC, `None` when the text gave none.
    pub resets_at: Option<String>,
    /// Counts toward the bar item's colour and figure.
    pub decides: bool,
}

/// Whether a harness's usage is a share of a limit or a cost.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum UsageKind {
    Limit,
    Spend,
}

/// What the cost of a `Spend` is the total of.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum SpendPeriod {
    Today,
    Session,
}

/// What has been spent.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Spend {
    pub amount: f64,
    pub period: SpendPeriod,
}

/// What is known of one harness's usage.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct UsageReading {
    pub harness: Harness,
    pub kind: UsageKind,
    /// Empty for spend.
    pub windows: Vec<UsageWindow>,
    pub spend: Option<Spend>,
    /// When the figures were read; `None` when never read.
    pub observed_at: Option<String>,
    pub state: UsageState,
    /// In words, for any state but `Ok`.
    pub reason: Option<String>,
}

/// The readings of every harness, as published on the `usage` topic.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct UsageEvent {
    pub readings: Vec<UsageReading>,
}

pub const USAGE_INTERVAL: Duration = Duration::from_secs(300);
pub const USAGE_NUDGE_QUIET: Duration = Duration::from_secs(30);

/// What a program that ran printed, and its exit code.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RunOutput {
    pub code: i32,
    pub stdout: String,
    pub stderr: String,
}

/// Runs a program with nothing on stdin, in `cwd` and with `path` as its PATH; an error when it
/// cannot be started or takes longer than `timeout`, and then it is killed. The PATH is the one the
/// program was found on: an app opened from Finder or the Dock has only the system's short one, and
/// what the program starts in turn, such as `npx`, would not be found on it. The brain is kept out.
pub fn run_program(
    program: PathBuf,
    args: Vec<String>,
    cwd: PathBuf,
    path: String,
    timeout: Duration,
) -> Pending<Result<RunOutput, String>> {
    Box::pin(async move {
        let mut child = tokio::process::Command::new(program)
            .args(args)
            .current_dir(cwd)
            .env("PATH", path)
            .env(NO_BRAIN.0, NO_BRAIN.1)
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| e.to_string())?;
        let mut stdout = child.stdout.take().ok_or_else(|| "no stdout".to_string())?;
        let mut stderr = child.stderr.take().ok_or_else(|| "no stderr".to_string())?;
        let work = async {
            let (mut out, mut err) = (Vec::new(), Vec::new());
            let (read_out, read_err) =
                tokio::join!(stdout.read_to_end(&mut out), stderr.read_to_end(&mut err));
            read_out.and(read_err).map_err(|e| e.to_string())?;
            let status = child.wait().await.map_err(|e| e.to_string())?;
            Ok(RunOutput {
                code: status.code().unwrap_or(1),
                stdout: String::from_utf8_lossy(&out).to_string(),
                stderr: String::from_utf8_lossy(&err).to_string(),
            })
        };
        match tokio::time::timeout(timeout, work).await {
            Ok(done) => done,
            Err(_) => Err(format!("timed out after {} seconds", timeout.as_secs())),
        }
    })
}

/// Reads one harness's usage now.
pub type Provider = Arc<dyn Fn() -> Pending<UsageReading> + Send + Sync>;
/// Given each event that is published.
pub type UsagePush = Arc<dyn Fn(UsageEvent) + Send + Sync>;

/// What reading the usage takes.
pub struct UsageOptions {
    /// One for each harness that has usage, in the order of the harnesses.
    pub providers: Vec<Provider>,
    pub interval: Duration,
    pub nudge_quiet: Duration,
}

impl UsageOptions {
    /// The providers, with the default timing.
    pub fn new(providers: Vec<Provider>) -> UsageOptions {
        UsageOptions {
            providers,
            interval: USAGE_INTERVAL,
            nudge_quiet: USAGE_NUDGE_QUIET,
        }
    }

    /// The providers as they read this machine: programs on the PATH of the login shell and the
    /// host's own, run in the work directory, or the home folder when none is set.
    pub fn system(
        environment: Environment,
        config_file: PathBuf,
        login_path: LoginPath,
    ) -> UsageOptions {
        UsageOptions::system_from(environment, config_file, login_path, &HARNESS_PARTS)
    }

    /// `system` for these harnesses; one with no usage has no provider.
    pub fn system_from(
        environment: Environment,
        config_file: PathBuf,
        login_path: LoginPath,
        harnesses: &[HarnessParts],
    ) -> UsageOptions {
        let machine = Arc::new(Machine {
            environment,
            config_file,
            login_path,
            path: tokio::sync::OnceCell::new(),
            unanswered: Mutex::default(),
        });
        let providers = harnesses
            .iter()
            .filter_map(|parts| parts.usage)
            .map(|read| {
                let machine = machine.clone();
                let provider: Provider = Arc::new(move || {
                    let machine = machine.clone();
                    Box::pin(async move { read(Arc::new(machine.deps().await)).await })
                });
                provider
            })
            .collect();
        UsageOptions::new(providers)
    }
}

struct UsageStore {
    subscribers: BTreeMap<u64, UsagePush>,
    next_id: u64,
    last: Option<UsageEvent>,
    finished_at: Option<Instant>,
    reading: bool,
    /// The last reading of each provider that was `Ok`, kept for when a later read fails.
    good: Vec<Option<UsageReading>>,
    /// Changes whenever the reads at the interval stop, so that a timer of before ends.
    generation: u64,
    /// The runtime of the subscribers, for a nudge that comes from elsewhere.
    runtime: Option<tokio::runtime::Handle>,
}

struct UsageInner {
    providers: Vec<Provider>,
    interval: Duration,
    nudge_quiet: Duration,
    state: Mutex<UsageStore>,
}

/// The usage of the harnesses, as the clients that subscribe to `usage` are given it.
#[derive(Clone)]
pub struct Usage(Arc<UsageInner>);

impl Usage {
    /// Reads the usage of the providers; nothing is read until a client subscribes.
    pub fn new(options: UsageOptions) -> Usage {
        let good = options.providers.iter().map(|_| None).collect();
        Usage(Arc::new(UsageInner {
            providers: options.providers,
            interval: options.interval,
            nudge_quiet: options.nudge_quiet,
            state: Mutex::new(UsageStore {
                subscribers: BTreeMap::new(),
                next_id: 0,
                last: None,
                finished_at: None,
                reading: false,
                good,
                generation: 0,
                runtime: None,
            }),
        }))
    }

    /// Usage with no provider, for a host that does not read any.
    pub fn none() -> Usage {
        Usage::new(UsageOptions::new(vec![]))
    }

    /// The usage of the harnesses on this machine.
    pub fn system(environment: Environment, config_file: PathBuf, login_path: LoginPath) -> Usage {
        Usage::new(UsageOptions::system(environment, config_file, login_path))
    }

    /// Gives `push` the last event at once, and every later one until the returned stop is called.
    /// A read starts when the last one is older than the interval.
    pub fn subscribe(&self, push: UsagePush) -> Box<dyn FnOnce() + Send> {
        let (id, last, read_now, start_timer) = {
            let mut state = self.0.state.lock().unwrap();
            state.runtime = tokio::runtime::Handle::try_current().ok();
            let id = state.next_id;
            state.next_id += 1;
            let start_timer = state.subscribers.is_empty();
            state.subscribers.insert(id, push.clone());
            let read_now = state
                .finished_at
                .is_none_or(|at| at.elapsed() >= self.0.interval);
            (id, state.last.clone(), read_now, start_timer)
        };
        if let Some(event) = last {
            push(event);
        }
        if read_now {
            self.start_read();
        }
        if start_timer {
            self.start_timer();
        }
        let usage = self.clone();
        Box::new(move || {
            let mut state = usage.0.state.lock().unwrap();
            state.subscribers.remove(&id);
            if state.subscribers.is_empty() {
                state.generation += 1;
            }
        })
    }

    /// Reads now, unless no client watches, a read is running or the last one finished under the
    /// quiet time ago.
    pub fn nudge(&self) {
        {
            let state = self.0.state.lock().unwrap();
            if state.subscribers.is_empty() || state.reading {
                return;
            }
            if state
                .finished_at
                .is_some_and(|at| at.elapsed() < self.0.nudge_quiet)
            {
                return;
            }
        }
        self.start_read();
    }

    fn spawn<F>(&self, work: F)
    where
        F: std::future::Future<Output = ()> + Send + 'static,
    {
        let runtime = tokio::runtime::Handle::try_current()
            .ok()
            .or_else(|| self.0.state.lock().unwrap().runtime.clone());
        if let Some(runtime) = runtime {
            runtime.spawn(work);
        }
    }

    fn start_timer(&self) {
        let generation = self.0.state.lock().unwrap().generation;
        let usage = self.clone();
        self.spawn(async move {
            loop {
                tokio::time::sleep(usage.0.interval).await;
                if usage.0.state.lock().unwrap().generation != generation {
                    return;
                }
                usage.read().await;
            }
        });
    }

    fn start_read(&self) {
        let usage = self.clone();
        self.spawn(async move { usage.read().await });
    }

    async fn read(&self) {
        {
            let mut state = self.0.state.lock().unwrap();
            if state.reading {
                return;
            }
            state.reading = true;
        }
        let tasks: Vec<_> = self
            .0
            .providers
            .iter()
            .map(|provider| tokio::spawn(provider()))
            .collect();
        let mut readings = Vec::with_capacity(tasks.len());
        for task in tasks {
            readings.push(task.await.ok());
        }
        let (event, subscribers) = {
            let mut state = self.0.state.lock().unwrap();
            let readings = readings
                .into_iter()
                .enumerate()
                .filter_map(|(index, reading)| {
                    reading.map(|reading| settled(&mut state.good[index], reading))
                })
                .collect();
            let event = UsageEvent { readings };
            state.last = Some(event.clone());
            state.finished_at = Some(Instant::now());
            state.reading = false;
            let subscribers: Vec<UsagePush> = state.subscribers.values().cloned().collect();
            (event, subscribers)
        };
        for push in subscribers {
            push(event.clone());
        }
    }
}

/// The reading as it is published: an `Ok` one is kept, and an `Unavailable` one after it gives
/// the kept figures as `Stale`, with the new reason. `NotSignedIn` and `NotInstalled` drop the
/// kept figures, so they never come back after a sign-out or an uninstall.
fn settled(good: &mut Option<UsageReading>, reading: UsageReading) -> UsageReading {
    if reading.state == UsageState::Ok {
        *good = Some(reading.clone());
        return reading;
    }
    if matches!(
        reading.state,
        UsageState::NotSignedIn | UsageState::NotInstalled
    ) {
        *good = None;
    }
    match good {
        Some(kept) if reading.state == UsageState::Unavailable => UsageReading {
            state: UsageState::Stale,
            reason: reading.reason,
            ..kept.clone()
        },
        _ => reading,
    }
}

/// This machine, as the providers read it.
struct Machine {
    environment: Environment,
    config_file: PathBuf,
    login_path: LoginPath,
    /// The PATH of the login shell joined with the host's own, kept once the shell gave it.
    path: tokio::sync::OnceCell<String>,
    /// How many times the shell did not answer, and the PATH that was used instead the last time.
    unanswered: Mutex<(u64, String)>,
}

impl Machine {
    /// The PATH the shell gave, or the one to use for this read, after which the shell is asked
    /// again. The providers read at the same time, so one that waited while the shell was asked takes
    /// what came of it and does not ask too.
    async fn path(&self) -> String {
        let before = self.unanswered.lock().unwrap().0;
        let found = self
            .path
            .get_or_try_init(|| async {
                {
                    let last = self.unanswered.lock().unwrap();
                    if last.0 != before {
                        return Err(last.1.clone());
                    }
                }
                let resolved = resolve_path(&self.environment, &self.login_path, LIMIT).await;
                if resolved.from == Source::Shell {
                    return Ok(resolved.path);
                }
                let mut last = self.unanswered.lock().unwrap();
                *last = (last.0 + 1, resolved.path.clone());
                Err(resolved.path)
            })
            .await;
        match found {
            Ok(path) => path.clone(),
            Err(path) => path,
        }
    }

    async fn deps(&self) -> SystemDeps {
        let path = self.path().await;
        let work_dir = crate::config::load_config(&self.config_file, &self.environment)
            .ok()
            .and_then(|config| config.work_dir)
            .map(PathBuf::from)
            .unwrap_or_else(|| self.environment.home.clone());
        SystemDeps { path, work_dir }
    }
}

struct SystemDeps {
    path: String,
    work_dir: PathBuf,
}

impl UsageHost for SystemDeps {
    fn find_program(&self, name: &str) -> Option<PathBuf> {
        find_executable(name, &self.path)
    }
    fn run(
        &self,
        program: PathBuf,
        args: Vec<String>,
        cwd: PathBuf,
        timeout: Duration,
    ) -> Pending<Result<RunOutput, String>> {
        run_program(program, args, cwd, self.path.clone(), timeout)
    }
    fn work_dir(&self) -> Pending<PathBuf> {
        let work_dir = self.work_dir.clone();
        Box::pin(async move { work_dir })
    }
    fn path(&self) -> String {
        self.path.clone()
    }
    fn now(&self) -> SystemTime {
        SystemTime::now()
    }
}
