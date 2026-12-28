//! Follows what happens in the brain for the clients that subscribe to the `brain` topic. One
//! `synapse brain log --follow` runs for the whole host, from the first subscriber to the last. The
//! same as the Node host's `server/brain.ts`; the messages are those of `shared/brain.ts`.

use crate::cli::cli_environment;
use crate::config::load_config;
use crate::environment::{program_path, Environment};
use crate::time::{iso_millis, millis};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};
use tokio::io::{AsyncBufReadExt, AsyncRead, BufReader};
use tokio::task::AbortHandle;
use tokio::time::{interval_at, Instant, Interval, MissedTickBehavior};

/// A line of the log. Every member is always there, and empty when there is nothing to say. An
/// `event` this version does not know is kept: the page only reads the list again on it.
#[derive(Serialize, Deserialize)]
struct BrainEvent {
    at: String,
    topic: String,
    harness: String,
    session: String,
    event: String,
    id: String,
    other: String,
    cue: String,
    query: String,
}

/// The event of a line of the log, or none when it is not one.
fn event_of(line: &[u8]) -> Option<Value> {
    let event: BrainEvent = serde_json::from_str(&String::from_utf8_lossy(line)).ok()?;
    serde_json::to_value(event).ok()
}

/// The host follows the brain from here on, and what a page shows may be older.
fn began() -> Value {
    json!({ "began": true })
}

/// The command that runs.
pub struct BrainLog {
    /// What it prints; the end of it is the end of the command.
    pub output: Box<dyn AsyncRead + Send + Unpin>,
    /// Ends the command when it is dropped.
    pub process: Box<dyn Send>,
}

/// Given each event of the `brain` topic to hand to one subscriber.
pub type BrainPush = Arc<dyn Fn(Value) + Send + Sync>;

/// Starts the command with the time it prints from.
pub type StartLog = Box<dyn Fn(&str) -> Result<BrainLog, String> + Send + Sync>;

/// What a follower runs, and how it is timed; the tests make the times short.
pub struct BrainOptions {
    /// Starts the command, which prints what happened from the given time on and then goes on.
    pub start: StartLog,
    /// What the command is started with, to see a change of it.
    pub settings: Box<dyn Fn() -> Result<String, String> + Send + Sync>,
    /// The milliseconds since 1970.
    pub now: Box<dyn Fn() -> i64 + Send + Sync>,
    /// How long to wait after the command ended, doubled after each end up to the longest.
    pub first_pause: Duration,
    pub longest_pause: Duration,
    /// How often the settings are looked at.
    pub relook: Duration,
}

impl BrainOptions {
    /// With the clock of this machine and the default timing.
    pub fn new(
        start: impl Fn(&str) -> Result<BrainLog, String> + Send + Sync + 'static,
        settings: impl Fn() -> Result<String, String> + Send + Sync + 'static,
    ) -> BrainOptions {
        BrainOptions {
            start: Box::new(start),
            settings: Box::new(settings),
            now: Box::new(|| millis(SystemTime::now())),
            first_pause: Duration::from_secs(1),
            longest_pause: Duration::from_secs(60),
            relook: Duration::from_secs(10),
        }
    }
}

fn start_log(
    environment: &Environment,
    config_file: &Path,
    since: &str,
) -> Result<BrainLog, String> {
    let config = load_config(config_file, environment).map_err(|e| e.message)?;
    let env = cli_environment(&environment.env, &config);
    let mut child = tokio::process::Command::new(program_path("synapse", &env))
        .args(["brain", "log", "--follow", "--format", "json"])
        .args(["--since", since])
        .env_clear()
        .envs(&env)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| e.to_string())?;
    let output = child.stdout.take().ok_or("no standard output")?;
    Ok(BrainLog {
        output: Box::new(output),
        process: Box::new(child),
    })
}

#[derive(Default)]
struct State {
    subscribers: BTreeMap<u64, BrainPush>,
    next_id: u64,
    stopped: bool,
    /// Changes with each first and last subscriber, so that a task of before does nothing more.
    turn: u64,
    task: Option<AbortHandle>,
    process: Option<Box<dyn Send>>,
}

impl State {
    /// Ends the command and what waits to start it.
    fn halt(&mut self) {
        self.turn += 1;
        self.process = None;
        if let Some(task) = self.task.take() {
            task.abort();
        }
    }
}

struct Inner {
    options: BrainOptions,
    state: Mutex<State>,
}

impl Inner {
    /// Now in UTC, as `--since` takes it. Without the fractions it is a little earlier, never later.
    fn this_second(&self) -> String {
        iso_millis((self.options.now)().div_euclid(1000) * 1000).replace(".000Z", "Z")
    }

    fn tell(&self, turn: u64, message: &Value) {
        let subscribers: Vec<BrainPush> = {
            let state = self.state.lock().unwrap();
            if state.turn != turn {
                return;
            }
            state.subscribers.values().cloned().collect()
        };
        for push in subscribers {
            push(message.clone());
        }
    }

    /// Starts the command and gives its output. The state is held meanwhile, so that a stop of the
    /// host cannot come between the start and the keeping of the process.
    fn start(&self, turn: u64, since: &str) -> Option<Box<dyn AsyncRead + Send + Unpin>> {
        let mut state = self.state.lock().unwrap();
        if state.turn != turn {
            return None;
        }
        let log = (self.options.start)(since).ok()?;
        state.process = Some(log.process);
        Some(log.output)
    }

    /// Tells the events of the output until it ends.
    async fn read(&self, turn: u64, output: Box<dyn AsyncRead + Send + Unpin>) {
        let mut output = BufReader::new(output);
        let mut line = Vec::new();
        while output.read_until(b'\n', &mut line).await.is_ok() && line.ends_with(b"\n") {
            if let Some(event) = event_of(&line) {
                self.tell(turn, &event);
            }
            line.clear();
        }
    }

    /// Returns when the settings are others than those the command was started with.
    async fn change(&self, relook: &mut Interval, started_with: &Option<String>) {
        loop {
            relook.tick().await;
            let settings = (self.options.settings)().ok();
            if settings.is_some() && settings != *started_with {
                return;
            }
        }
    }

    /// Keeps the command running, from `since` on, until the task is ended.
    async fn follow(self: Arc<Self>, turn: u64, mut since: String) {
        let options = &self.options;
        let mut pause = options.first_pause;
        let mut relook = interval_at(Instant::now() + options.relook, options.relook);
        relook.set_missed_tick_behavior(MissedTickBehavior::Delay);
        let mut again = false;
        loop {
            let started_with = (options.settings)().ok();
            let output = started_with.as_ref().and_then(|_| self.start(turn, &since));
            let mut changed = false;
            // When nothing ran, the next start still begins at the time of this one.
            if let Some(output) = output {
                let started_at = Instant::now();
                if again {
                    self.tell(turn, &began());
                }
                changed = tokio::select! {
                    _ = self.read(turn, output) => false,
                    _ = self.change(&mut relook, &started_with) => true,
                };
                since = self.this_second();
                if started_at.elapsed() > options.longest_pause {
                    pause = options.first_pause;
                }
                let mut state = self.state.lock().unwrap();
                if state.turn != turn {
                    return;
                }
                state.process = None;
            }
            again = true;
            if !changed {
                changed = tokio::select! {
                    _ = tokio::time::sleep(pause) => false,
                    _ = self.change(&mut relook, &started_with) => true,
                };
                pause = (pause * 2).min(options.longest_pause);
            }
            if changed {
                pause = options.first_pause;
            }
        }
    }
}

/// The events of the brain, as the clients that subscribe to `brain` are given them.
#[derive(Clone)]
pub struct BrainFollower(Arc<Inner>);

impl BrainFollower {
    /// A follower of the brain with no subscribers and nothing running.
    pub fn new(options: BrainOptions) -> BrainFollower {
        BrainFollower(Arc::new(Inner {
            options,
            state: Mutex::default(),
        }))
    }

    /// The follower of this machine: `synapse` on the host's PATH, with the work directory and the
    /// variables of the app's configuration.
    pub fn system(environment: Environment, config_file: PathBuf) -> BrainFollower {
        let (settings_environment, settings_file) = (environment.clone(), config_file.clone());
        BrainFollower::new(BrainOptions::new(
            move |since| start_log(&environment, &config_file, since),
            move || {
                let config =
                    load_config(&settings_file, &settings_environment).map_err(|e| e.message)?;
                Ok(json!([config.work_dir, config.env]).to_string())
            },
        ))
    }

    /// A follower that starts nothing, for tests of other things.
    pub fn none() -> BrainFollower {
        let refuse = || "the brain is not followed".to_string();
        let follower = BrainFollower::new(BrainOptions::new(
            move |_| Err(refuse()),
            move || Err(refuse()),
        ));
        follower.stop();
        follower
    }

    /// Tells `push` at once that the brain is followed, and every event until the returned stop is
    /// called.
    pub fn subscribe(&self, push: BrainPush) -> Box<dyn FnOnce() + Send> {
        let inner = self.0.clone();
        let (id, first) = {
            let mut state = inner.state.lock().unwrap();
            if state.stopped {
                return Box::new(|| {});
            }
            let id = state.next_id;
            state.next_id += 1;
            state.subscribers.insert(id, push.clone());
            let first = (state.subscribers.len() == 1).then(|| {
                state.turn += 1;
                (state.turn, inner.this_second())
            });
            (id, first)
        };
        push(began());
        if let Some((turn, since)) = first {
            let mut state = inner.state.lock().unwrap();
            if state.turn == turn {
                let task = tokio::spawn(inner.clone().follow(turn, since));
                state.task = Some(task.abort_handle());
            }
        }
        Box::new(move || {
            let mut state = inner.state.lock().unwrap();
            if state.subscribers.remove(&id).is_some() && state.subscribers.is_empty() {
                state.halt();
            }
        })
    }

    /// Ends the command for good, when the host ends.
    pub fn stop(&self) {
        let mut state = self.0.state.lock().unwrap();
        state.stopped = true;
        state.subscribers.clear();
        state.halt();
    }
}
